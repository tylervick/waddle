import XCTest
@testable import Waddle

/// Settings > Show Minimap: how the switch reads and writes the engine's
/// `minimap` line in `woof.cfg`, the only record of it.
final class MinimapSettingTests: XCTestCase {
    private var tmp: URL!
    private var config: EngineConfig!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("minimap-setting-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        config = EngineConfig(url: tmp.appendingPathComponent("woof/woof.cfg"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func write(_ text: String) throws {
        try FileManager.default.createDirectory(at: config.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try text.write(to: config.url, atomically: true, encoding: .utf8)
    }

    /// The key is the one the engine binds (`st_stuff.c`, "Show minimap").
    func testTheKeyIsTheEnginesOwn() {
        XCTAssertEqual(EngineConfig.minimapKey, "minimap")
    }

    /// Off until the player turns it on: with no config, with a config that
    /// has no such line, and with the line the engine writes by default.
    func testItIsOffUntilTurnedOn() throws {
        XCTAssertFalse(config.showsMinimap(), "no config")
        try write("screenblocks                 10\n")
        XCTAssertFalse(config.showsMinimap(), "no minimap line")
        try write(EngineWrittenConfigFixture.text)
        XCTAssertFalse(config.showsMinimap(), "the engine's own default")
    }

    func testTurningItOnAndOffIsSavedAsOneAndZero() throws {
        XCTAssertEqual(MinimapSetting.save(true, config: config, sessionRunning: false), .saved)
        XCTAssertTrue(config.showsMinimap())
        XCTAssertEqual(try String(contentsOf: config.url, encoding: .utf8), "minimap 1\n")
        XCTAssertEqual(MinimapSetting.save(false, config: config, sessionRunning: false), .saved)
        XCTAssertFalse(config.showsMinimap())
        XCTAssertEqual(try String(contentsOf: config.url, encoding: .utf8), "minimap 0\n")
    }

    /// A key that only begins with "minimap" is another setting.
    func testALongerKeyIsNotTheMinimap() throws {
        try write("minimap_size 1\nminimap 0\n")
        XCTAssertFalse(config.showsMinimap())
        XCTAssertEqual(MinimapSetting.save(true, config: config, sessionRunning: false), .saved)
        XCTAssertEqual(try String(contentsOf: config.url, encoding: .utf8), "minimap_size 1\nminimap 1\n")
    }

    /// The rewrite keeps every other line of a config the engine itself
    /// wrote, byte for byte, and the padding on its own line.
    func testARealEngineConfigKeepsEveryOtherLine() throws {
        let original = EngineWrittenConfigFixture.text
        try write(original)

        XCTAssertEqual(MinimapSetting.save(true, config: config, sessionRunning: false), .saved)
        let before = original.components(separatedBy: "\n")
        let after = try String(contentsOf: config.url, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertEqual(after.count, before.count, "lines were added or lost")
        var changed: [Int] = []
        for index in before.indices where before[index] != after[index] { changed.append(index) }
        XCTAssertEqual(changed.count, 1, "more than the minimap line changed: \(changed)")
        XCTAssertEqual(changed.first.map { before[$0] }, "minimap                      0")
        XCTAssertEqual(changed.first.map { after[$0] }, "minimap                      1")
        XCTAssertTrue(config.showsMinimap())
        XCTAssertEqual(config.midiPlayer(), EngineWrittenConfigFixture.savedDevice, "the music choice moved")
    }

    /// While a session runs, nothing is written: the engine saves woof.cfg
    /// when the session ends and would overwrite it.
    func testAChangeIsRefusedWhileASessionRuns() throws {
        try write("minimap 0\n")
        let before = try Data(contentsOf: config.url)
        XCTAssertEqual(MinimapSetting.save(true, config: config, sessionRunning: true), .refusedWhileRunning)
        XCTAssertEqual(try Data(contentsOf: config.url), before)
    }

    /// A config the app cannot read is reported and left as it was, and
    /// reads as off.
    func testAnUnreadableConfigIsReportedAndLeftAlone() throws {
        try FileManager.default.createDirectory(at: config.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let bytes = Data([0x6D, 0xFF, 0x0A])
        try bytes.write(to: config.url)
        let result = MinimapSetting.save(true, config: config, sessionRunning: false)
        XCTAssertEqual(result, .unreadable)
        XCTAssertEqual(MinimapSetting.message(for: result), MinimapSetting.unreadableMessage)
        XCTAssertEqual(try Data(contentsOf: config.url), bytes)
        XCTAssertFalse(config.showsMinimap())
    }

    /// Only a save that did not happen while Settings was up has words.
    func testOnlyAFailedSaveHasAMessage() {
        XCTAssertNil(MinimapSetting.message(for: .saved))
        XCTAssertNil(MinimapSetting.message(for: .refusedWhileRunning))
        XCTAssertEqual(MinimapSetting.message(for: .failed), MinimapSetting.failedMessage)
    }
}
