import XCTest

/// Issue #608: which MIDI device a session plays when SoundFonts come and go.
///
/// Each test hands the app SoundFonts it generates itself (`SoundFontFixture`:
/// one sine sample, one preset; no third-party SoundFont ships with the
/// tests) through `WADDLE_TEST_SOUNDFONT_DIR`, which the app mirrors into its
/// SoundFont folder before every session, and gives the engine a config file
/// of its own (`WADDLE_TEST_ENGINE_CONFIG`) so its music choice never reaches
/// another test class. After each session it reads `musicStateLabel`
/// (`WoofIOS_DebugMusicState`): the device that played, the format of the
/// last song registered, the SoundFont that fell back, and how many
/// FluidSynth devices the session listed.
final class SoundFontSessionTests: XCTestCase {

    private let autoquitSeconds = 8.0
    private var soundFonts: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        soundFonts = FileManager.default.temporaryDirectory
            .appendingPathComponent("soundfonts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: soundFonts, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: soundFonts)
    }

    // MARK: - Cases

    /// Case 5: a valid SoundFont that is chosen plays through FluidSynth.
    @MainActor
    func testChosenSoundFontPlaysThroughFluidSynth() throws {
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent("Alpha.sf2"))
        let app = launch(choosing: "FluidSynth: Alpha.sf2")
        let state = play(app, name: "chosen")
        XCTAssertEqual(state["dev"], "FluidSynth: Alpha.sf2", "\(state)")
        XCTAssertEqual(state["fmt"], "MIDI (FluidSynth)", "\(state)")
        XCTAssertEqual(state["fallback"], "", "\(state)")
        XCTAssertFalse(noticeShown(app), "a notice appeared although the chosen SoundFont played")
    }

    /// Case 1, and the review of #613's stale-list note. With Alpha and Beta
    /// and Alpha chosen, deleting Alpha between two sessions of one launch
    /// plays SONiVOX by name and says so. Upstream's fallback, the saved menu
    /// index, would now point at Beta (Alpha's old slot), so this is the
    /// shape that tells the two apart; deleting the LAST SoundFont would
    /// leave the index past the end and fall to SONiVOX either way. Putting
    /// Alpha back in a third session plays it again, because the choice was
    /// kept and the device list is rebuilt per session.
    @MainActor
    func testDeletedChoiceFallsBackToSONiVOXByNameAndReturns() throws {
        let alpha = soundFonts.appendingPathComponent("Alpha.sf2")
        let beta = soundFonts.appendingPathComponent("Beta.sf2")
        try SoundFontFixture.write(to: alpha)
        try SoundFontFixture.write(to: beta)
        let app = launch(choosing: "FluidSynth: Alpha.sf2")

        let first = play(app, name: "s1-both")
        XCTAssertEqual(first["dev"], "FluidSynth: Alpha.sf2", "\(first)")
        XCTAssertEqual(first["fldevices"], "2", "\(first)")

        try FileManager.default.removeItem(at: alpha)
        let second = play(app, name: "s2-alpha-deleted")
        XCTAssertEqual(second["dev"], "SONiVOX EAS Wavetable",
                       "a missing choice played something other than SONiVOX: \(second)")
        XCTAssertEqual(second["fmt"], "MIDI (EAS)", "\(second)")
        XCTAssertEqual(second["fallback"], "Alpha.sf2", "\(second)")
        XCTAssertEqual(second["fldevices"], "1",
                       "the device list was not rebuilt after a SoundFont was deleted: \(second)")
        XCTAssertTrue(noticeShown(app, containing: "Alpha.sf2 couldn't be loaded"),
                      "no notice named the missing SoundFont")

        try SoundFontFixture.write(to: alpha)
        let third = play(app, name: "s3-alpha-back")
        XCTAssertEqual(third["dev"], "FluidSynth: Alpha.sf2",
                       "the player's choice did not survive the session that fell back: \(third)")
        XCTAssertEqual(third["fallback"], "", "\(third)")
    }

    /// Case 2: an unreadable SoundFont chosen plays SONiVOX, with no engine
    /// box holding the session, and the notice names it.
    @MainActor
    func testUnreadableChoicePlaysSONiVOXWithoutAnEngineBox() throws {
        var bytes = [UInt8](repeating: 0, count: 64 * 1024)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        try Data(bytes).write(to: soundFonts.appendingPathComponent("Broken.sf2"))
        let app = launch(choosing: "FluidSynth: Broken.sf2")
        // `play` fails if the session ends before its autoquit window, which
        // an engine box waiting for a tap would not let it reach either.
        let state = play(app, name: "unreadable", failOnAlert: true)
        XCTAssertEqual(state["dev"], "SONiVOX EAS Wavetable", "\(state)")
        XCTAssertEqual(state["fallback"], "Broken.sf2", "\(state)")
        XCTAssertTrue(noticeShown(app, containing: "Broken.sf2 couldn't be loaded"),
                      "no notice named the unreadable SoundFont")
    }

    /// Case 3: a SoundFont in the folder upstream Woof scans
    /// (`Library/Application Support/woof/soundfonts/`) is not listed.
    @MainActor
    func testEnginesOwnSoundFontFolderIsNotRead() throws {
        let stray = FileManager.default.temporaryDirectory
            .appendingPathComponent("Stray-\(UUID().uuidString.prefix(6)).sf2")
        try SoundFontFixture.write(to: stray)
        defer { try? FileManager.default.removeItem(at: stray) }
        let app = launch(choosing: nil,
                         extra: ["WADDLE_TEST_ENGINE_PREF_SOUNDFONT": stray.path])
        let state = play(app, name: "pref-folder")
        XCTAssertEqual(state["fldevices"], "0",
                       "a SoundFont outside the app's SoundFont folder was listed: \(state)")
        XCTAssertEqual(state["dev"], "SONiVOX EAS Wavetable", "\(state)")
    }

    /// Case 4: a WAD carrying a SNDFONT lump, on a fresh config, plays
    /// SONiVOX; the lump is listed but used only by a player who chose
    /// FluidSynth. And for one who did, it plays the lump.
    @MainActor
    func testSNDFONTLumpPlaysOnlyForAPlayerWhoChoseFluidSynth() throws {
        let wad = FileManager.default.temporaryDirectory
            .appendingPathComponent("sndfont-\(UUID().uuidString.prefix(6)).wad")
        try SoundFontFixture.pwad(lumpName: "SNDFONT", lump: SoundFontFixture.data()).write(to: wad)
        defer { try? FileManager.default.removeItem(at: wad) }

        let fresh = launch(choosing: nil, extra: ["WADDLE_TEST_PWAD_1": wad.path])
        let state = play(fresh, name: "sndfont-fresh")
        XCTAssertEqual(state["fldevices"], "1", "the SNDFONT lump was not listed: \(state)")
        XCTAssertEqual(state["dev"], "SONiVOX EAS Wavetable",
                       "a SNDFONT lump changed the music of a player who never chose FluidSynth: \(state)")
        XCTAssertEqual(state["fallback"], "", "\(state)")
        fresh.terminate()

        try SoundFontFixture.write(to: soundFonts.appendingPathComponent("Alpha.sf2"))
        let chose = launch(choosing: "FluidSynth: Alpha.sf2", extra: ["WADDLE_TEST_PWAD_1": wad.path])
        let chosen = play(chose, name: "sndfont-chosen")
        XCTAssertEqual(chosen["dev"], "FluidSynth: SNDFONT", "\(chosen)")
        XCTAssertEqual(chosen["fmt"], "MIDI (FluidSynth)", "\(chosen)")
        XCTAssertEqual(chosen["fallback"], "", "\(chosen)")
    }

    // MARK: - Review of PR #620

    /// Finding 1: re-initialising the playing device mid-session (what the
    /// engine menu does when FluidSynth Reverb or Chorus is toggled) in a
    /// game with a SNDFONT lump must not save "FluidSynth: SNDFONT" over the
    /// player's SoundFont: the next game must play that SoundFont again.
    @MainActor
    func testAWADsSoundFontNeverReplacesTheSavedChoice() throws {
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent("Alpha.sf2"))
        let wad = try temporaryWAD(lump: SoundFontFixture.data())
        defer { try? FileManager.default.removeItem(at: wad) }
        let app = launch(choosing: "FluidSynth: Alpha.sf2",
                         extra: ["WADDLE_TEST_PWAD_1": wad.path,
                                 "WADDLE_TEST_MIDI_REAPPLY_AFTER": "3"])

        let first = play(app, name: "s1-sndfont-reapplied")
        XCTAssertEqual(first["dev"], "FluidSynth: SNDFONT", "\(first)")
        XCTAssertEqual(first["reapplied"], "1", "the seam did not re-apply the device: \(first)")
        XCTAssertEqual(first["saved"], "FluidSynth: Alpha.sf2",
                       "a re-initialised SNDFONT session saved the WAD's SoundFont: \(first)")

        let second = play(app, name: "s2-plain")
        XCTAssertEqual(second["dev"], "FluidSynth: Alpha.sf2",
                       "the next game did not play the player's SoundFont: \(second)")
        XCTAssertEqual(second["fallback"], "", "\(second)")
    }

    /// Finding 2: two SoundFonts whose names share their first 25 characters
    /// are two devices, the saved name is the full file name, and a missing
    /// one is announced by its full name.
    @MainActor
    func testSoundFontsAreKnownByTheirFullNames() throws {
        let full = "Arachno SoundFont - Version 1.0.sf2"
        let lite = "Arachno SoundFont - Version 1.0 lite.sf2"
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent(full))
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent(lite))
        let app = launch(choosing: "FluidSynth: \(lite)")

        let first = play(app, name: "s1-lite")
        XCTAssertEqual(first["dev"], "FluidSynth: \(lite)", "\(first)")
        XCTAssertEqual(first["saved"], "FluidSynth: \(lite)", "\(first)")
        XCTAssertEqual(first["fldevices"], "2", "\(first)")

        try FileManager.default.removeItem(at: soundFonts.appendingPathComponent(lite))
        let second = play(app, name: "s2-lite-deleted")
        XCTAssertEqual(second["dev"], "SONiVOX EAS Wavetable",
                       "a missing SoundFont restored to its namesake: \(second)")
        XCTAssertEqual(second["fallback"], lite, "\(second)")
        XCTAssertTrue(noticeShown(app, containing: "\(lite) couldn't be loaded"),
                      "the notice did not give the SoundFont's full name")
    }

    /// Finding 2, existing configs: a name saved in the old 25-character form
    /// restores to the one SoundFont it begins, and is saved in full after.
    @MainActor
    func testANameSavedShortenedStillRestores() throws {
        let lite = "Arachno SoundFont - Version 1.0 lite.sf2"
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent(lite))
        let app = launch(choosing: "FluidSynth: " + String(lite.prefix(25)))
        let state = play(app, name: "shortened")
        XCTAssertEqual(state["dev"], "FluidSynth: \(lite)", "\(state)")
        XCTAssertEqual(state["saved"], "FluidSynth: \(lite)", "\(state)")
        XCTAssertEqual(state["fallback"], "", "\(state)")
    }

    /// Review of PR #620, round 2 (nit B): a name saved in the old cut form
    /// that two SoundFonts begin is ambiguous. It plays SONiVOX, says so,
    /// and keeps the saved name rather than picking one of the two.
    @MainActor
    func testAnAmbiguousShortenedNamePlaysSONiVOXAndKeepsTheChoice() throws {
        let full = "Arachno SoundFont - Version 1.0.sf2"
        let lite = "Arachno SoundFont - Version 1.0 lite.sf2"
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent(full))
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent(lite))
        let cut = "FluidSynth: " + String(lite.prefix(25))
        let app = launch(choosing: cut)
        let state = play(app, name: "ambiguous")
        XCTAssertEqual(state["dev"], "SONiVOX EAS Wavetable",
                       "an ambiguous shortened name picked one of its SoundFonts: \(state)")
        XCTAssertEqual(state["saved"], cut, "\(state)")
        XCTAssertEqual(state["fallback"], String(lite.prefix(25)), "\(state)")
    }

    /// Review of PR #620, round 2 (finding A): woof.cfg carries a full
    /// SoundFont name of any length a file can have. Upstream read the
    /// config 256 bytes a line, so a name over ~211 bytes came back cut and
    /// played SONiVOX with a notice every session. Seventy CJK characters
    /// (214 bytes with ".sf2") is just past that; eighty (244) is well past.
    @MainActor
    func testALongMultiByteNameSurvivesTheConfig() throws {
        try assertNameSurvivesTheConfig(String(repeating: "音", count: 70) + ".sf2", name: "cjk-70")
    }

    @MainActor
    func testANameNearTheFileSystemLimitSurvivesTheConfig() throws {
        try assertNameSurvivesTheConfig(String(repeating: "音", count: 80) + ".sf2", name: "cjk-80")
    }

    /// Two sessions: the first reads the name from the config the test
    /// wrote, the second from the config the engine itself saved.
    @MainActor
    private func assertNameSurvivesTheConfig(_ file: String, name: String,
                                             line: UInt = #line) throws {
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent(file))
        let app = launch(choosing: "FluidSynth: \(file)")
        let first = play(app, name: "\(name)-s1")
        XCTAssertEqual(first["dev"], "FluidSynth: \(file)", "\(first)", line: line)
        let second = play(app, name: "\(name)-s2")
        XCTAssertEqual(second["dev"], "FluidSynth: \(file)",
                       "a \(file.utf8.count)-byte name did not survive the engine's own config: \(second)",
                       line: line)
        XCTAssertEqual(second["fallback"], "", "\(second)", line: line)
    }

    /// Review of PR #620, round 3: a re-apply request that arrives after a
    /// session's last tic must not fire in the next session. The seam arms
    /// one just before the session starts, which is where such a request
    /// would be left.
    @MainActor
    func testALeftOverReapplyRequestDoesNotFireInTheNextSession() throws {
        let app = launch(choosing: nil, extra: ["WADDLE_TEST_MIDI_REAPPLY_LEFT_OVER": "1"])
        let state = play(app, name: "left-over-reapply")
        XCTAssertEqual(state["reapplied"], "0",
                       "a request left from before the session re-applied the device: \(state)")
    }

    /// Review of PR #630, finding 2: an interrupted copy's hidden
    /// `.partial-` file in the SoundFont folder is not offered as a device.
    @MainActor
    func testAHiddenPartialCopyIsNotListed() throws {
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent("Alpha.sf2"))
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent(".partial-Beta.sf2"))
        let app = launch(choosing: nil)
        let state = play(app, name: "partial")
        XCTAssertEqual(state["fldevices"], "1", "a hidden partial copy was listed: \(state)")
    }

    /// Review of PR #634: what Files saves after the player deletes the
    /// SoundFont the music played. A game with its own SNDFONT lump keeps
    /// playing it, and every other game plays SONiVOX with no notice.
    @MainActor
    func testAfterTheChosenSoundFontIsDeletedGamesKeepTheirOwnSoundFonts() throws {
        let wad = try temporaryWAD(lump: SoundFontFixture.data())
        defer { try? FileManager.default.removeItem(at: wad) }
        let app = launch(choosing: "FluidSynth: SNDFONT", extra: ["WADDLE_TEST_PWAD_1": wad.path])
        let own = play(app, name: "s1-wad-soundfont")
        XCTAssertEqual(own["dev"], "FluidSynth: SNDFONT", "\(own)")
        XCTAssertEqual(own["fmt"], "MIDI (FluidSynth)", "\(own)")
        let plain = play(app, name: "s2-no-lump")
        XCTAssertEqual(plain["dev"], "SONiVOX EAS Wavetable", "\(plain)")
        XCTAssertEqual(plain["fallback"], "", "a notice would follow a delete the player chose: \(plain)")
    }

    /// Finding 3: a session that ends before its music starts (an engine
    /// error loading its WADs) reports no fallback, not the previous
    /// session's.
    @MainActor
    func testASessionThatErrorsEarlyReportsNoFallback() throws {
        let bad = FileManager.default.temporaryDirectory
            .appendingPathComponent("notawad-\(UUID().uuidString.prefix(6)).wad")
        try Data("XWAD this is not a WAD file".utf8).write(to: bad)
        defer { try? FileManager.default.removeItem(at: bad) }
        let app = launch(choosing: "FluidSynth: Gone.sf2",
                         extra: ["WADDLE_TEST_PWAD_2": bad.path, "WADDLE_TEST_NOGUI": "1"])

        let first = play(app, name: "s1-missing")
        XCTAssertEqual(first["fallback"], "Gone.sf2", "\(first)")
        let ok = app.descendants(matching: .any).matching(identifier: "importNoticeBanner").firstMatch
        if ok.waitForExistence(timeout: 5) { ok.tap() }

        let tile = app.buttons.matching(NSPredicate(format:
            "identifier BEGINSWITH 'game-' AND identifier CONTAINS 'Freedoom Phase 2'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "tile missing")
        tile.tap()
        let alert = app.alerts["Couldn't run this game"]
        XCTAssertTrue(alert.waitForExistence(timeout: 60), "the bad WAD did not end the session in an error")
        alert.buttons.firstMatch.tap()
        let label = app.staticTexts["musicStateLabel"]
        XCTAssertTrue(label.waitForExistence(timeout: 10), "no music state")
        let second = Self.fields(label.label)
        XCTAssertEqual(second["fallback"], "",
                       "a session that never started its music reported the previous fallback: \(second)")
    }

    /// Finding 4: a WAD's own SoundFont that cannot be read is announced as
    /// the game's SoundFont, not as a file called SNDFONT.
    @MainActor
    func testABrokenSNDFONTLumpIsAnnouncedAsTheGamesSoundFont() throws {
        try SoundFontFixture.write(to: soundFonts.appendingPathComponent("Alpha.sf2"))
        var junk = [UInt8](repeating: 0, count: 32 * 1024)
        for i in junk.indices { junk[i] = UInt8.random(in: 0...255) }
        let wad = try temporaryWAD(lump: Data(junk))
        defer { try? FileManager.default.removeItem(at: wad) }
        let app = launch(choosing: "FluidSynth: Alpha.sf2", extra: ["WADDLE_TEST_PWAD_1": wad.path])
        let state = play(app, name: "broken-sndfont", failOnAlert: true)
        XCTAssertEqual(state["dev"], "SONiVOX EAS Wavetable", "\(state)")
        XCTAssertEqual(state["fallbackwad"], "1", "\(state)")
        XCTAssertEqual(state["saved"], "FluidSynth: Alpha.sf2", "\(state)")
        XCTAssertTrue(noticeShown(app, containing: "This game's own SoundFont couldn't be loaded"),
                      "the notice did not say it was the game's own SoundFont")
    }

    private func temporaryWAD(lump: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sndfont-\(UUID().uuidString.prefix(6)).wad")
        try SoundFontFixture.pwad(lumpName: "SNDFONT", lump: lump).write(to: url)
        return url
    }

    // MARK: - Helpers

    /// Launches with Freedoom, this test's SoundFont folder and a fresh
    /// engine config of its own, choosing `device` if one is given.
    @MainActor
    private func launch(choosing device: String?, extra: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "\(Int(autoquitSeconds))"
        app.launchEnvironment["WADDLE_DEBUG_MUSIC"] = "1"
        app.launchEnvironment["WADDLE_TEST_SOUNDFONT_DIR"] = soundFonts.path
        app.launchEnvironment["WADDLE_TEST_ENGINE_CONFIG"] = "soundfont-tests.cfg"
        app.launchEnvironment["WADDLE_TEST_FRESH_ENGINE_CONFIG"] = "1"
        if let device { app.launchEnvironment["WADDLE_TEST_MIDI_PLAYER"] = device }
        app.launchEnvironment.merge(extra) { _, new in new }
        app.launch()
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }
        return app
    }

    /// Plays Freedoom Phase 2 for one autoquit window and returns the
    /// session's music state as fields.
    @MainActor
    private func play(_ app: XCUIApplication, name: String, failOnAlert: Bool = false,
                      file: StaticString = #filePath, line: UInt = #line) -> [String: String] {
        let tile = app.buttons.matching(NSPredicate(format:
            "identifier BEGINSWITH 'game-' AND identifier CONTAINS 'Freedoom Phase 2'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "\(name): tile missing", file: file, line: line)
        let exitLabel = app.staticTexts["engineExitLabel"]
        let start = Date()
        tile.tap()
        XCTAssertTrue(exitLabel.waitForNonExistence(timeout: 15),
                      "\(name): previous exit label never cleared", file: file, line: line)
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90),
                      "\(name): engine never returned to the launcher", file: file, line: line)
        if failOnAlert {
            XCTAssertEqual(app.alerts.count, 0,
                           "\(name): an alert is up after the session: \(app.alerts.firstMatch.label)",
                           file: file, line: line)
        }
        XCTAssertEqual(exitLabel.label, "Engine exited: 0", "\(name): engine exit code was not 0",
                       file: file, line: line)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(elapsed, autoquitSeconds - 1.0,
            "\(name): session ended before its autoquit window (\(elapsed)s)", file: file, line: line)

        let label = app.staticTexts["musicStateLabel"]
        XCTAssertTrue(label.waitForExistence(timeout: 5), "\(name): no music state", file: file, line: line)
        let attachment = XCTAttachment(string: label.label)
        attachment.name = "\(name)-music-state"
        attachment.lifetime = .keepAlways
        add(attachment)
        return Self.fields(label.label)
    }

    /// "dev=A|fmt=B|fallback=|fldevices=1" as a dictionary.
    static func fields(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in text.split(separator: "|", omittingEmptySubsequences: false) {
            guard let eq = part.firstIndex(of: "=") else { continue }
            out[String(part[..<eq])] = String(part[part.index(after: eq)...])
        }
        return out
    }

    @MainActor
    private func noticeShown(_ app: XCUIApplication, containing text: String? = nil) -> Bool {
        let banner = app.descendants(matching: .any).matching(identifier: "importNoticeBanner").firstMatch
        guard banner.waitForExistence(timeout: text == nil ? 2 : 10) else { return false }
        guard let text else { return true }
        return banner.label.contains(text)
            || banner.descendants(matching: .staticText).allElementsBoundByIndex.contains { $0.label.contains(text) }
    }
}

/// A minimal valid SoundFont 2 file, written by the test (issue #608 forbids
/// shipping a third-party one): one 1,000-sample sine at 22,050 Hz, looped,
/// in one instrument, in preset 0 of bank 0.
enum SoundFontFixture {
    static func write(to url: URL) throws { try data().write(to: url) }

    static func data() -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xffff) + le16((v >> 16) & 0xffff) }
        func name20(_ s: String) -> [UInt8] {
            Array(s.utf8.prefix(19)) + [UInt8](repeating: 0, count: 20 - min(19, s.utf8.count))
        }
        func chunk(_ id: String, _ body: [UInt8]) -> [UInt8] {
            Array(id.utf8) + le32(body.count) + body + (body.count % 2 == 1 ? [0] : [])
        }
        func list(_ type: String, _ chunks: [[UInt8]]) -> [UInt8] {
            chunk("LIST", Array(type.utf8) + chunks.flatMap { $0 })
        }

        let count = 1000
        var smpl: [UInt8] = []
        for i in 0..<count {
            let v = Int(sin(Double(i) * 2 * .pi * 10 / Double(count)) * 12000)
            smpl += le16(v & 0xffff)
        }
        smpl += [UInt8](repeating: 0, count: 46 * 2) // the 46 zero samples SF2 requires after each

        let info = list("INFO", [chunk("ifil", le16(2) + le16(1)),
                                 chunk("isng", Array("EMU8000".utf8) + [0]),
                                 chunk("INAM", Array("Waddle test".utf8) + [0])])
        let sdta = list("sdta", [chunk("smpl", smpl)])
        let phdr = name20("Sine") + le16(0) + le16(0) + le16(0) + le32(0) + le32(0) + le32(0)
                 + name20("EOP") + le16(0) + le16(0) + le16(1) + le32(0) + le32(0) + le32(0)
        let pbag = le16(0) + le16(0) + le16(1) + le16(0)
        let pmod = [UInt8](repeating: 0, count: 10)
        let pgen = le16(41) + le16(0) + le16(0) + le16(0)         // instrument 0; terminal
        let inst = name20("Sine") + le16(0) + name20("EOI") + le16(1)
        let ibag = le16(0) + le16(0) + le16(2) + le16(0)
        let imod = [UInt8](repeating: 0, count: 10)
        let igen = le16(54) + le16(1) + le16(53) + le16(0)        // sampleModes loop, sampleID 0
                 + le16(0) + le16(0)                             // terminal
        let shdr = name20("Sine") + le32(0) + le32(count) + le32(100) + le32(900)
                 + le32(22050) + [60, 0] + le16(0) + le16(1)
                 + name20("EOS") + le32(0) + le32(0) + le32(0) + le32(0) + le32(0) + [0, 0] + le16(0) + le16(0)
        let pdta = list("pdta", [chunk("phdr", phdr), chunk("pbag", pbag), chunk("pmod", pmod),
                                 chunk("pgen", pgen), chunk("inst", inst), chunk("ibag", ibag),
                                 chunk("imod", imod), chunk("igen", igen), chunk("shdr", shdr)])
        let body = Array("sfbk".utf8) + info + sdta + pdta
        return Data(Array("RIFF".utf8) + le32(body.count) + body)
    }

    /// A PWAD holding one lump.
    static func pwad(lumpName: String, lump: Data) -> Data {
        func le32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * $0)) & 0xff) } }
        var name = Array(lumpName.utf8.prefix(8))
        name += [UInt8](repeating: 0, count: 8 - name.count)
        let header = Array("PWAD".utf8) + le32(1) + le32(12 + lump.count)
        return Data(header) + lump + Data(le32(12) + le32(lump.count) + name)
    }
}
