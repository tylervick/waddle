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
        XCTAssertEqual(lines, [engineLines[0], "midi_player_string \"SONiVOX EAS Wavetable\"",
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

    /// The chosen one: the file goes, and the saved device becomes SONiVOX,
    /// so the next session plays it without #608's missing-SoundFont notice.
    func testDeletingTheChosenSoundFontSetsSONiVOX() throws {
        try addSoundFont("Alpha.sf2", bytes: 10)
        try writeConfig(engineLines)
        FilesView.deletingSoundFonts(["Alpha.sf2"], store: store, config: config)
        XCTAssertEqual(store.filenames(), [])
        XCTAssertEqual(config.midiPlayer(), EngineConfig.sonivox)
        XCTAssertNil(config.chosenSoundFont())
        let text = try String(contentsOf: config.url, encoding: .utf8)
        XCTAssertTrue(text.contains(engineLines[0]) && text.contains(engineLines[2]), text)
    }

    func testADeleteNeverLeavesTheFolder() throws {
        let outside = tmp.appendingPathComponent("outside.sf2")
        try Data([1]).write(to: outside)
        try? store.delete(filename: "../outside.sf2")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }
}
