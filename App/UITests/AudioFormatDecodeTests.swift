import XCTest

/// Issue #779: every audio format a player's WAD can carry still turns into
/// sound. Six of the native libraries the app links are on this path (libogg,
/// libvorbis, libFLAC, libopus, libsndfile, FluidSynth) and a bump of any of
/// them could stop one decoding with every other suite green.
///
/// Each case plays one session of Freedoom Phase 2, warped to MAP01, with a
/// one-lump PWAD built here from a fixture: the map's music (`D_RUNNIN`) in
/// the format under test, or a sound effect (`DSPISTOL`) as a WAV file. After
/// the session it reads `musicStateLabel` (`WoofIOS_DebugMusicState`), which
/// since this issue carries the loudest sample the music device rendered
/// (`musicpeak`) and the loudest in each effect libsndfile decoded, by lump
/// name (`sfxpeaks`), all on a 16-bit scale and taken before any volume. A case
/// passes on the samples, not on the absence of an error: a decoder that
/// returns zeros reports a peak of 0 and fails.
///
/// The fixtures are `App/UITests/Fixtures/audio-*`, a one-second 440 Hz tone
/// at half scale (or one note, for MUS and MIDI) made by
/// `Scripts/make-audio-test-fixtures.py`; `Fixtures/README.md` says what each
/// is. They ride in the test runner's bundle and reach the app by path
/// (`docs/learnings/ui-tests-hand-the-app-files-by-path.md`); none is in the
/// app.
final class AudioFormatDecodeTests: XCTestCase {

    /// The floor a peak must clear: 1,000 of 32,767, about -30 dBFS. The
    /// fixtures measured 16,384 to 20,103 through the decoders, 17,711
    /// through SONiVOX and 2,810 through the SF3 SoundFont (FluidSynth's
    /// gain is low); the same files holding silence measured under the floor
    /// in every case (both tables are in the pull request of #779).
    private static let floor = 1000

    /// Long enough for the level to load and its music to start on a slow
    /// runner; the first four buffers are rendered as the song starts.
    private let autoquitSeconds = 10.0
    private var scratch: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("audio-decode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    // MARK: - Streamed music (libsndfile, and minimp3 for MP3)

    @MainActor
    func testOggVorbisMusicDecodes() throws {
        try assertMusicDecodes(fixture: "audio-music.ogg", format: "Ogg Vorbis (Xiph Foundation)")
    }

    @MainActor
    func testFLACMusicDecodes() throws {
        try assertMusicDecodes(fixture: "audio-music.flac", format: "FLAC 16 bit")
    }

    @MainActor
    func testOpusMusicDecodes() throws {
        try assertMusicDecodes(fixture: "audio-music.opus", format: "Ogg Opus (Xiph Foundation)")
    }

    @MainActor
    func testWAVMusicDecodes() throws {
        try assertMusicDecodes(fixture: "audio-music.wav", format: "WAV (Microsoft 16 bit PCM)")
    }

    @MainActor
    func testMP3MusicDecodes() throws {
        try assertMusicDecodes(fixture: "audio-music.mp3", format: "MP3")
    }

    // MARK: - MUS and MIDI, through the default device

    @MainActor
    func testMUSMusicPlays() throws {
        let state = try assertMusicDecodes(fixture: "audio-music.mus", format: "MUS (EAS)")
        XCTAssertEqual(state["dev"], "SONiVOX EAS Wavetable", "\(state)")
    }

    @MainActor
    func testMIDIMusicPlays() throws {
        let state = try assertMusicDecodes(fixture: "audio-music.mid", format: "MIDI (EAS)")
        XCTAssertEqual(state["dev"], "SONiVOX EAS Wavetable", "\(state)")
    }

    // MARK: - SoundFont 3 (FluidSynth decoding Vorbis samples through libsndfile)

    /// The SoundFont's one sample is an Ogg Vorbis stream. A FluidSynth that
    /// cannot read SF3 (one built without libsndfile, measured for this
    /// issue) refuses the file and the session plays SONiVOX, which is loud:
    /// so the device is part of the verdict.
    @MainActor
    func testSF3SoundFontPlaysAMIDIThroughFluidSynth() throws {
        let soundFonts = scratch.appendingPathComponent("soundfonts", isDirectory: true)
        try FileManager.default.createDirectory(at: soundFonts, withIntermediateDirectories: true)
        try Self.fixture("audio-soundfont.sf3").write(to: soundFonts.appendingPathComponent("Tone.sf3"))
        let state = try play(lump: "D_RUNNIN", fixture: "audio-music.mid", name: "sf3",
                             environment: ["WADDLE_TEST_SOUNDFONT_DIR": soundFonts.path,
                                           "WADDLE_TEST_MIDI_PLAYER": "FluidSynth: Tone.sf3"])
        XCTAssertEqual(state["dev"], "FluidSynth: Tone.sf3",
                       "the SF3 SoundFont was not the device that played: \(state)")
        XCTAssertEqual(state["fallback"], "", "\(state)")
        XCTAssertEqual(state["fmt"], "MIDI (FluidSynth)", "\(state)")
        assertPeak(state, "musicpeak", what: "a MIDI through the SF3 SoundFont")
    }

    // MARK: - A sound effect that is not in DMX format

    /// The engine caches every effect as its sound starts, so the WAV lump is
    /// decoded (`I_OAL_CacheSound` to `I_SND_LoadFile`) whether or not the
    /// pistol is fired. Freedoom's pistol is a DMX lump, which never reaches
    /// that path, so a `DSPISTOL` entry is this fixture's; `woof.pk3` has
    /// WAV effects of its own, which is why the peaks are by name.
    @MainActor
    func testWAVSoundEffectDecodes() throws {
        let state = try play(lump: "DSPISTOL", fixture: "audio-sfx.wav", name: "sfx-wav")
        let mine = (state["sfxpeaks"] ?? "").split(separator: ",")
            .first { $0.hasPrefix("DSPISTOL:") }
            .map { String($0.dropFirst("DSPISTOL:".count)) }
        XCTAssertNotNil(mine, "the WAV sound effect was never decoded: \(state)")
        assertPeak(["sfxpeak": mine ?? ""], "sfxpeak", what: "a WAV sound effect")
    }

    // MARK: - Helpers

    @MainActor @discardableResult
    private func assertMusicDecodes(fixture: String, format: String,
                                    line: UInt = #line) throws -> [String: String] {
        let state = try play(lump: "D_RUNNIN", fixture: fixture, name: fixture, line: line)
        XCTAssertEqual(state["fmt"], format,
                       "\(fixture) was not the song that played, or another decoder took it: \(state)",
                       line: line)
        assertPeak(state, "musicpeak", what: fixture, line: line)
        return state
    }

    private func assertPeak(_ state: [String: String], _ field: String, what: String,
                            line: UInt = #line) {
        let peak = state[field].flatMap { Int($0) }
        XCTAssertNotNil(peak, "the engine reported no \(field): \(state)", line: line)
        // In the log of a green run too, so a drift towards the floor shows.
        print("AudioFormatDecodeTests: \(what) \(field)=\(peak.map(String.init) ?? "none")")
        XCTAssertGreaterThan(peak ?? 0, Self.floor,
                             "\(what) decoded to silence (\(field) of 32767, floor \(Self.floor)): \(state)",
                             line: line)
    }

    private static func fixture(_ file: String) throws -> Data {
        let name = (file as NSString).deletingPathExtension
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: name, withExtension: (file as NSString).pathExtension),
            "\(file) is not in the test bundle; see App/UITests/Fixtures/README.md")
        return try Data(contentsOf: url)
    }

    /// One session of Freedoom Phase 2 on MAP01 with `fixture` as `lump`, on
    /// an engine config of this class's own, fresh each time; returns the
    /// session's music state as fields.
    @MainActor
    private func play(lump: String, fixture: String, name: String,
                      environment: [String: String] = [:],
                      line: UInt = #line) throws -> [String: String] {
        let wad = scratch.appendingPathComponent("\(lump)-\(UUID().uuidString.prefix(6)).wad")
        try SoundFontFixture.pwad(lumpName: lump, lump: Self.fixture(fixture)).write(to: wad)

        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "\(Int(autoquitSeconds))"
        app.launchEnvironment["WADDLE_DEBUG_MUSIC"] = "1"
        app.launchEnvironment["WADDLE_TEST_WARP"] = "1"
        app.launchEnvironment["WADDLE_TEST_ENGINE_CONFIG"] = "audio-decode-tests.cfg"
        app.launchEnvironment["WADDLE_TEST_FRESH_ENGINE_CONFIG"] = "1"
        app.launchEnvironment["WADDLE_TEST_PWAD_1"] = wad.path
        app.launchEnvironment.merge(environment) { _, new in new }
        app.launch()
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "\(name): launcher UI never appeared", line: line)
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }

        let tile = app.buttons.matching(NSPredicate(format:
            "identifier BEGINSWITH 'game-' AND identifier CONTAINS 'Freedoom Phase 2'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "\(name): tile missing", line: line)
        let exitLabel = app.staticTexts["engineExitLabel"]
        let start = Date()
        tile.tap()
        XCTAssertTrue(exitLabel.waitForNonExistence(timeout: 15),
                      "\(name): previous exit label never cleared", line: line)
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90),
                      "\(name): engine never returned to the launcher", line: line)
        XCTAssertEqual(app.alerts.count, 0,
                       "\(name): an alert is up after the session: \(app.alerts.firstMatch.label)",
                       line: line)
        XCTAssertEqual(exitLabel.label, "Engine exited: 0", "\(name): engine exit code was not 0",
                       line: line)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(elapsed, autoquitSeconds - 1.0,
            "\(name): session ended before its autoquit window (\(elapsed)s)", line: line)

        let label = app.staticTexts["musicStateLabel"]
        XCTAssertTrue(label.waitForExistence(timeout: 5), "\(name): no music state", line: line)
        return SoundFontSessionTests.fields(label.label)
    }
}
