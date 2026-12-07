import XCTest
@testable import Waddle

/// Issue #611: what Settings > Music shows as chosen, and how a choice
/// reaches `woof.cfg`, the engine's own file and the only record of it.
final class MusicChoiceTests: XCTestCase {
    private var tmp: URL!
    private var config: EngineConfig!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("music-choice-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        config = EngineConfig(url: tmp.appendingPathComponent("woof/woof.cfg"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func resolve(_ saved: String?, _ soundFonts: [String] = ["Alpha.sf2", "Beta.sf3"],
                         migrated: Bool = true) -> MusicSelection {
        MusicSelection.resolve(saved: saved, migrated: migrated, soundFonts: soundFonts)
    }

    // MARK: What the picker shows

    func testTheEngineNamesAreTheOnesItLists() {
        XCTAssertEqual(MusicDevice.builtIn.map(\.engineName),
                       ["SONiVOX EAS Wavetable", "OPL3 Emulation: GENMIDI", "OPL3 Emulation: DMXOPL"])
        XCTAssertEqual(MusicDevice.soundFont("Alpha.sf2").engineName, "FluidSynth: Alpha.sf2")
        XCTAssertEqual(MusicDevice.builtIn.map(\.title), ["SONiVOX", "OPL3 (Doom's original)", "OPL3 (DMXOPL patches)"])
    }

    func testNoSavedDeviceIsSONiVOX() {
        XCTAssertEqual(resolve(nil), MusicSelection(device: .sonivox, note: nil))
    }

    func testEachSavedDeviceIsShownAsItself() {
        XCTAssertEqual(resolve("SONiVOX EAS Wavetable").device, .sonivox)
        XCTAssertEqual(resolve("OPL3 Emulation: GENMIDI").device, .oplGENMIDI)
        XCTAssertEqual(resolve("OPL3 Emulation: DMXOPL").device, .oplDMXOPL)
        XCTAssertEqual(resolve("FluidSynth: Beta.sf3"), MusicSelection(device: .soundFont("Beta.sf3"), note: nil))
    }

    /// The engine matches names ignoring case (`strcasecmp`), so a choice it
    /// would restore is not shown as missing.
    func testNamesMatchIgnoringCaseAsTheEngineDoes() {
        XCTAssertEqual(resolve("sonivox eas wavetable").device, .sonivox)
        XCTAssertEqual(resolve("fluidsynth: alpha.SF2").device, .soundFont("Alpha.sf2"))
    }

    /// A choice that no longer exists shows as SONiVOX with a note in the
    /// present tense, not as a blank selection.
    func testAMissingSoundFontShowsAsSONiVOXWithTheNotice() {
        let selection = resolve("FluidSynth: Gone.sf2")
        XCTAssertEqual(selection.device, .sonivox)
        XCTAssertEqual(selection.note, "Gone.sf2 is missing, so music plays with SONiVOX.")
        // The notice after a session keeps its own wording.
        XCTAssertEqual(SoundFontFolder.fallbackNotice(soundFont: "Gone.sf2"),
                       "Gone.sf2 couldn't be loaded, so music played with SONiVOX.")
    }

    /// What Files saves after the chosen SoundFont is deleted (#610).
    func testTheWADSoundFontsOnlyValueShowsAsSONiVOXWithItsNote() {
        let selection = resolve(EngineConfig.wadSoundFontsOnly)
        XCTAssertEqual(selection.device, .sonivox)
        XCTAssertEqual(selection.note, "Games that bring their own SoundFont still play it.")
    }

    /// A name cut to 25 characters before #620 restores when exactly one
    /// SoundFont begins with it, and not when two do.
    func testALegacyCutNameRestoresOnlyWhenUnique() {
        let long = "A Very Long SoundFont Name v2.sf2"
        let cut = "FluidSynth: " + String(long.prefix(25))
        XCTAssertEqual(resolve(cut, [long, "Beta.sf3"]).device, .soundFont(long))
        let twin = "A Very Long SoundFont Name v3.sf2"
        XCTAssertEqual(resolve(cut, [long, twin]).device, .sonivox)
    }

    func testAnUnknownDeviceIsSONiVOX() {
        XCTAssertEqual(resolve("Some Other Synth"), MusicSelection(device: .sonivox, note: nil))
    }

    // MARK: Saving

    func testAChoiceIsSavedAsTheEngineName() throws {
        XCTAssertEqual(MusicSettings.save(.soundFont("Alpha.sf2"), config: config, sessionRunning: false), .saved)
        XCTAssertEqual(config.midiPlayer(), "FluidSynth: Alpha.sf2")
        XCTAssertEqual(MusicSettings.save(.sonivox, config: config, sessionRunning: false), .saved)
        XCTAssertEqual(config.midiPlayer(), "SONiVOX EAS Wavetable")
    }

    /// With no woof.cfg yet the file is made with just that line; the engine
    /// supplies its defaults for the rest.
    func testWithNoConfigTheFileIsJustTheLine() throws {
        XCTAssertEqual(MusicSettings.save(.soundFont("Alpha.sf2"), config: config, sessionRunning: false), .saved)
        XCTAssertEqual(try String(contentsOf: config.url, encoding: .utf8),
                       "midi_player_string \"FluidSynth: Alpha.sf2\"\n")
    }

    /// While a session runs, nothing is written: the engine saves woof.cfg
    /// when the session ends and would overwrite it.
    func testAChoiceIsRefusedWhileASessionRuns() throws {
        try FileManager.default.createDirectory(at: config.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let before = Data("midi_player_string \"SONiVOX EAS Wavetable\"\n".utf8)
        try before.write(to: config.url)
        XCTAssertEqual(MusicSettings.save(.soundFont("Alpha.sf2"), config: config, sessionRunning: true),
                       .refusedWhileRunning)
        XCTAssertEqual(try Data(contentsOf: config.url), before)
    }

    /// A config the app cannot read is reported and left as it was.
    func testAnUnreadableConfigIsReportedAndLeftAlone() throws {
        try FileManager.default.createDirectory(at: config.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let bytes = Data([0x6D, 0xFF, 0x0A])
        try bytes.write(to: config.url)
        XCTAssertEqual(MusicSettings.save(.sonivox, config: config, sessionRunning: false), .unreadable)
        XCTAssertEqual(try Data(contentsOf: config.url), bytes)
    }

    /// The engine's #116 migration moves a saved OPL3 onto SONiVOX at a
    /// session start until its marker is set. A choice of OPL3 made here
    /// sets it, so the next session keeps it; other choices leave it alone.
    func testChoosingOPL3MarksTheMigrationDone() throws {
        XCTAssertEqual(MusicSettings.save(.oplDMXOPL, config: config, sessionRunning: false), .saved)
        XCTAssertTrue(config.isMigrated())
        XCTAssertEqual(try String(contentsOf: config.url, encoding: .utf8),
                       "midi_player_string \"OPL3 Emulation: DMXOPL\"\nwaddle_midi_migrated 1\n")

        let other = EngineConfig(url: tmp.appendingPathComponent("other.cfg"))
        XCTAssertEqual(MusicSettings.save(.sonivox, config: other, sessionRunning: false), .saved)
        XCTAssertFalse(other.isMigrated())
    }

    func testAnUnsetMarkerIsReplacedInPlace() throws {
        try FileManager.default.createDirectory(at: config.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try "waddle_midi_migrated 0\nmidi_player_string \"SONiVOX EAS Wavetable\"\n"
            .write(to: config.url, atomically: true, encoding: .utf8)
        XCTAssertFalse(config.isMigrated())
        _ = MusicSettings.save(.oplGENMIDI, config: config, sessionRunning: false)
        XCTAssertEqual(try String(contentsOf: config.url, encoding: .utf8),
                       "waddle_midi_migrated 1\nmidi_player_string \"OPL3 Emulation: GENMIDI\"\n")
    }

    // MARK: A real engine-written woof.cfg

    /// The rewrite keeps every other line of a config the engine itself
    /// wrote (`EngineWrittenConfigFixture`, saved from a simulator session),
    /// byte for byte, and changes only the device line.
    func testARealEngineConfigKeepsEveryOtherLine() throws {
        let original = EngineWrittenConfigFixture.text
        XCTAssertGreaterThan(original.components(separatedBy: "\n").count, 1000, "not a whole engine config")
        try FileManager.default.createDirectory(at: config.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try original.write(to: config.url, atomically: true, encoding: .utf8)
        XCTAssertEqual(config.midiPlayer(), EngineWrittenConfigFixture.savedDevice)

        XCTAssertEqual(MusicSettings.save(.soundFont("Alpha.sf2"), config: config, sessionRunning: false), .saved)
        let rewritten = try String(contentsOf: config.url, encoding: .utf8)
        let before = original.components(separatedBy: "\n")
        let after = rewritten.components(separatedBy: "\n")
        XCTAssertEqual(after.count, before.count, "lines were added or lost")
        var changed: [Int] = []
        for index in before.indices where before[index] != after[index] { changed.append(index) }
        XCTAssertEqual(changed.count, 1, "more than the device line changed: \(changed)")
        // The engine pads its keys into a column; the padding stays.
        XCTAssertEqual(changed.first.map { after[$0] }, "midi_player_string           \"FluidSynth: Alpha.sf2\"")
        XCTAssertEqual(config.midiPlayer(), "FluidSynth: Alpha.sf2")
    }

    // MARK: Review of PR #636

    /// Until the engine's #116 marker is set, a session start moves a saved
    /// OPL3 onto SONiVOX and saves that, so Settings shows SONiVOX. Once it
    /// is set, OPL3 stands and is shown.
    func testAnOPL3TheMigrationWillReplaceShowsAsSONiVOX() throws {
        XCTAssertEqual(resolve("OPL3 Emulation: GENMIDI", migrated: false), MusicSelection(device: .sonivox, note: nil))
        XCTAssertEqual(resolve("OPL3 Emulation: DMXOPL", migrated: false).device, .sonivox)
        XCTAssertEqual(resolve("OPL3 Emulation: DMXOPL", migrated: true).device, .oplDMXOPL)
        // Only OPL3 is moved: other devices show as themselves either way.
        XCTAssertEqual(resolve("FluidSynth: Alpha.sf2", migrated: false).device, .soundFont("Alpha.sf2"))

        // Read from the file as Settings reads it.
        try FileManager.default.createDirectory(at: config.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try "midi_player_string           \"OPL3 Emulation: GENMIDI\"\nwaddle_midi_migrated         0\n"
            .write(to: config.url, atomically: true, encoding: .utf8)
        XCTAssertFalse(config.isMigrated())
        XCTAssertEqual(MusicSelection.resolve(saved: config.midiPlayer(), migrated: config.isMigrated(),
                                              soundFonts: []).device, .sonivox)
    }

    /// The pre-#620 cut, and the engine's test for it, count bytes. A name
    /// with non-ASCII letters cut to 25 bytes restores; one cut to 25
    /// characters (more than 25 bytes) does not, as in the engine.
    func testALegacyCutNameIsCountedInBytes() {
        let long = "\u{C9}\u{E9} Very Long SoundFont Name v2.sf2"   // "Éé…": 2 letters, 4 bytes
        let bytes = Array(long.utf8)
        let byteCut = String(decoding: bytes.prefix(25), as: UTF8.self)
        XCTAssertEqual(byteCut.count, 23)
        XCTAssertEqual(resolve("FluidSynth: " + byteCut, [long, "Beta.sf3"]).device, .soundFont(long))

        let characterCut = String(long.prefix(25))
        XCTAssertEqual(characterCut.utf8.count, 27)
        let selection = resolve("FluidSynth: " + characterCut, [long, "Beta.sf3"])
        XCTAssertEqual(selection.device, .sonivox, "the engine does not restore a cut that is not 25 bytes")
        XCTAssertNotNil(selection.note)
    }

    /// The engine's `strncasecmp` folds ASCII letters only.
    func testALegacyCutNameFoldsASCIICaseOnly() {
        let long = "\u{C9}\u{E9} Very Long SoundFont Name v2.sf2"
        let cut = String(decoding: Array(long.utf8).prefix(25), as: UTF8.self)
        XCTAssertEqual(resolve("FluidSynth: " + cut.uppercased(), [long]).device, .sonivox,
                       "\u{E9} and \u{C9} differ to the engine")
        let ascii = "A Very Long SoundFont Name v2.sf2"
        XCTAssertEqual(resolve("FluidSynth: " + String(ascii.prefix(25)).lowercased(), [ascii]).device,
                       .soundFont(ascii))
    }
}
