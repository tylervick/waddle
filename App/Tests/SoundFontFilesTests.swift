import XCTest
@testable import Waddle

/// Issue #610: SoundFonts on the Files screen. What a delete does to the
/// folder and to the engine's saved device, and the config file it goes
/// through (`EngineConfig`), tested without a view.
final class SoundFontFilesTests: XCTestCase {
    var tmp: URL!
    var store: SoundFontStore!
    var config: EngineConfig!

    /// Lines as the engine's M_SaveDefaults writes them: the key padded to a
    /// column, strings quoted.
    let engineLines = [
        "net_player_name              \"player\"",
        "midi_player_string           \"FluidSynth: Alpha.sf2\"",
        "fl_reverb                    0",
        "",
    ]

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        store = SoundFontStore(directory: tmp.appendingPathComponent("SoundFonts", isDirectory: true))
        try store.prepare()
        config = EngineConfig(url: tmp.appendingPathComponent("woof/woof.cfg"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func writeConfig(_ lines: [String]) throws {
        try FileManager.default.createDirectory(at: config.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(to: config.url, atomically: true, encoding: .utf8)
    }

    private func addSoundFont(_ name: String, bytes: Int) throws {
        try Data(repeating: 1, count: bytes).write(to: store.directory.appendingPathComponent(name))
    }

    // MARK: EngineConfig

    func testTheSavedDeviceIsReadFromTheEnginesOwnLine() throws {
        try writeConfig(engineLines)
        XCTAssertEqual(config.midiPlayer(), "FluidSynth: Alpha.sf2")
        XCTAssertEqual(config.chosenSoundFont(), "Alpha.sf2")
    }

    func testNoConfigOrAnotherDeviceChoosesNoSoundFont() throws {
        XCTAssertNil(config.midiPlayer())
        XCTAssertNil(config.chosenSoundFont())
        try writeConfig(["midi_player_string           \"SONiVOX EAS Wavetable\""])
        XCTAssertNil(config.chosenSoundFont())
    }

    func testSettingTheDeviceRewritesOnlyItsLine() throws {
        try writeConfig(engineLines)
        try config.setMidiPlayer(EngineConfig.sonivox)
        let lines = try String(contentsOf: config.url, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // The key keeps the engine's padding (#611).
        XCTAssertEqual(lines, [engineLines[0], "midi_player_string           \"SONiVOX EAS Wavetable\"",
                               engineLines[2], engineLines[3]])
    }

    func testSettingTheDeviceCreatesAMissingConfig() throws {
        try config.setMidiPlayer(EngineConfig.sonivox)
        XCTAssertEqual(config.midiPlayer(), EngineConfig.sonivox)
    }

    // MARK: Deleting

    func testTheGroupListsEachSoundFontWithItsSize() throws {
        try addSoundFont("Beta.sf3", bytes: 300)
        try addSoundFont("Alpha.sf2", bytes: 1200)
        XCTAssertEqual(store.entries(), [SoundFontStore.Entry(filename: "Alpha.sf2", size: 1200),
                                         SoundFontStore.Entry(filename: "Beta.sf3", size: 300)])
    }

    func testOnlyTheChosenSoundFontAsksBeforeItIsDeleted() {
        XCTAssertTrue(FilesView.deletesChosenSoundFont(["Beta.sf3", "Alpha.sf2"], chosen: "Alpha.sf2"))
        XCTAssertFalse(FilesView.deletesChosenSoundFont(["Beta.sf3"], chosen: "Alpha.sf2"))
        XCTAssertFalse(FilesView.deletesChosenSoundFont(["Alpha.sf2"], chosen: nil))
    }

    func testDeletingASoundFontThatIsNotChosenLeavesTheConfigAlone() throws {
        try addSoundFont("Alpha.sf2", bytes: 10)
        try addSoundFont("Beta.sf3", bytes: 10)
        try writeConfig(engineLines)
        let before = try Data(contentsOf: config.url)
        FilesView.deletingSoundFonts(["Beta.sf3"], store: store, config: config)
        XCTAssertEqual(store.filenames(), ["Alpha.sf2"])
        XCTAssertEqual(try Data(contentsOf: config.url), before)
    }

    /// The chosen one: the file goes, and the saved device becomes
    /// FluidSynth with no SoundFont of the player's, so games play SONiVOX
    /// without #608's missing-SoundFont notice while a game with its own
    /// SNDFONT lump keeps playing it (review of PR #634: saving SONiVOX took
    /// those games' own music away).
    func testDeletingTheChosenSoundFontKeepsGamesOwnSoundFonts() throws {
        try addSoundFont("Alpha.sf2", bytes: 10)
        try writeConfig(engineLines)
        FilesView.deletingSoundFonts(["Alpha.sf2"], store: store, config: config)
        XCTAssertEqual(store.filenames(), [])
        XCTAssertEqual(config.midiPlayer(), "FluidSynth: SNDFONT")
        XCTAssertNil(config.chosenSoundFont(), "the WAD-SoundFont value marked a file as chosen")
        let text = try String(contentsOf: config.url, encoding: .utf8)
        XCTAssertTrue(text.contains(engineLines[0]) && text.contains(engineLines[2]), text)
    }

    func testADeleteNeverLeavesTheFolder() throws {
        let outside = tmp.appendingPathComponent("outside.sf2")
        try Data([1]).write(to: outside)
        try? store.delete(filename: "../outside.sf2")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    // MARK: Review of PR #634: a rewrite never loses what it cannot read

    /// A file that is there but not UTF-8 is never rewritten: setMidiPlayer
    /// throws and the bytes stay as they were. A delete still removes the
    /// SoundFont and leaves the file as it was too (re-review of PR #634:
    /// nothing tells the player; the engine's notice does at the next
    /// session).
    func testAConfigThatIsNotUTF8IsLeftUntouched() throws {
        var bytes = Data(engineLines.joined(separator: "\n").utf8)
        bytes.insert(0xFF, at: 5)
        try FileManager.default.createDirectory(at: config.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try bytes.write(to: config.url)
        XCTAssertThrowsError(try config.setMidiPlayer(EngineConfig.sonivox)) { error in
            XCTAssertEqual(error as? EngineConfig.ConfigError, .unreadable)
        }
        XCTAssertEqual(try Data(contentsOf: config.url), bytes)
        XCTAssertNil(config.midiPlayer())
        try addSoundFont("Alpha.sf2", bytes: 10)
        FilesView.deletingSoundFonts(["Alpha.sf2"], store: store, config: config)
        XCTAssertEqual(store.filenames(), [])
        XCTAssertEqual(try Data(contentsOf: config.url), bytes)
    }

    /// CRLF lines: the key is found, replaced in place with its CRLF kept,
    /// and not added a second time.
    func testACRLFConfigIsEditedInPlace() throws {
        try writeConfig(engineLines.map { $0.isEmpty ? $0 : $0 + "\r" })
        XCTAssertEqual(config.midiPlayer(), "FluidSynth: Alpha.sf2")
        try config.setMidiPlayer(EngineConfig.sonivox)
        let text = try String(contentsOf: config.url, encoding: .utf8)
        XCTAssertEqual(text, [engineLines[0] + "\r", "midi_player_string           \"SONiVOX EAS Wavetable\"\r",
                              engineLines[2] + "\r", ""].joined(separator: "\n"))
    }

    /// With the key twice, the engine applies the last; so is it read here,
    /// and a write leaves no line saying otherwise.
    func testADuplicatedKeyIsReadLikeTheEngineAndRewrittenEverywhere() throws {
        try writeConfig(["midi_player_string \"FluidSynth: Alpha.sf2\"", "fl_reverb 0",
                         "midi_player_string \"FluidSynth: Beta.sf3\"", ""])
        XCTAssertEqual(config.chosenSoundFont(), "Beta.sf3")
        try config.setMidiPlayer(EngineConfig.sonivox)
        let text = try String(contentsOf: config.url, encoding: .utf8)
        XCTAssertEqual(text, ["midi_player_string \"SONiVOX EAS Wavetable\"", "fl_reverb 0",
                              "midi_player_string \"SONiVOX EAS Wavetable\"", ""].joined(separator: "\n"))
    }

    /// An existing config without the key gets it before its final newline.
    func testAMissingKeyIsAddedBeforeTheFinalNewline() throws {
        try writeConfig(["net_player_name \"player\"", ""])
        try config.setMidiPlayer(EngineConfig.sonivox)
        XCTAssertEqual(try String(contentsOf: config.url, encoding: .utf8),
                       "net_player_name \"player\"\nmidi_player_string \"SONiVOX EAS Wavetable\"\n")
    }
}
