import XCTest
@testable import Waddle

/// The Show Minimap switch is parked (issue #777). A `minimap 1` it saved
/// in `woof.cfg` is set back to the engine's default once per install, so
/// the engine does not go on drawing a minimap no Settings switch controls.
final class ParkedMinimapConfigTests: XCTestCase {
    private var tmp: URL!
    private var config: EngineConfig!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("parked-minimap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("woof"),
                                                withIntermediateDirectories: true)
        config = EngineConfig(url: tmp.appendingPathComponent("woof/woof.cfg"))
        suite = "parked-minimap-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
        defaults.removePersistentDomain(forName: suite)
    }

    private func write(_ text: String) throws {
        try text.write(to: config.url, atomically: true, encoding: .utf8)
    }

    private func text() throws -> String { try String(contentsOf: config.url, encoding: .utf8) }

    /// The key is the one the engine binds (`st_stuff.c`, "Show minimap").
    func testTheKeyIsTheEnginesOwn() {
        XCTAssertEqual(EngineConfig.minimapKey, "minimap")
    }

    /// A config the engine wrote with the switch on comes back with only
    /// that line changed, its padding kept.
    func testAMinimapTheSwitchLeftOnIsSwitchedOffAndNothingElseChanges() throws {
        let off = "minimap                      0"
        let on = "minimap                      1"
        XCTAssertTrue(EngineWrittenConfigFixture.text.contains(off + "\n"), "the fixture has no minimap line")
        try write(EngineWrittenConfigFixture.text.replacingOccurrences(of: off, with: on))
        config.switchOffParkedMinimapOnce(defaults: defaults)
        XCTAssertEqual(try text(), EngineWrittenConfigFixture.text)
    }

    /// A CRLF line keeps its ending, and a longer key is another setting.
    func testOnlyTheMinimapLineIsTouched() throws {
        try write("minimap_size 1\r\nminimap 1\r\nscreenblocks 10\r\n")
        config.switchOffParkedMinimapOnce(defaults: defaults)
        XCTAssertEqual(try text(), "minimap_size 1\r\nminimap 0\r\nscreenblocks 10\r\n")
    }

    /// It happens once: a minimap the player turns on afterwards in the
    /// engine's own menu is theirs.
    func testAMinimapTurnedOnAfterwardsIsLeftOn() throws {
        try write("minimap 1\n")
        config.switchOffParkedMinimapOnce(defaults: defaults)
        XCTAssertEqual(try text(), "minimap 0\n")
        try write("minimap 1\n")
        config.switchOffParkedMinimapOnce(defaults: defaults)
        XCTAssertEqual(try text(), "minimap 1\n")
    }

    /// A config with the minimap off, or with no such line, is not rewritten.
    func testAConfigWithNoMinimapOnIsNotWritten() throws {
        for content in ["minimap 0\n", "screenblocks 10"] {
            defaults.removeObject(forKey: EngineConfig.parkedMinimapSwitchedOffKey)
            try write(content)
            let before = try FileManager.default.attributesOfItem(atPath: config.url.path)[.systemFileNumber] as? Int
            config.switchOffParkedMinimapOnce(defaults: defaults)
            XCTAssertEqual(try text(), content)
            let after = try FileManager.default.attributesOfItem(atPath: config.url.path)[.systemFileNumber] as? Int
            XCTAssertEqual(before, after, "the file was written again")
            XCTAssertTrue(defaults.bool(forKey: EngineConfig.parkedMinimapSwitchedOffKey))
        }
    }

    /// A new install has no config: none is made, and the look is over.
    func testNoConfigIsNotCreated() {
        config.switchOffParkedMinimapOnce(defaults: defaults)
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.url.path))
        XCTAssertTrue(defaults.bool(forKey: EngineConfig.parkedMinimapSwitchedOffKey))
    }

    /// A config that cannot be read is left as it is and looked at again at
    /// the next launch.
    func testAnUnreadableConfigIsLeftAloneAndTriedAgain() throws {
        let bytes = Data([0x6d, 0xff, 0xfe, 0x0a])
        try bytes.write(to: config.url)
        config.switchOffParkedMinimapOnce(defaults: defaults)
        XCTAssertEqual(try Data(contentsOf: config.url), bytes)
        XCTAssertFalse(defaults.bool(forKey: EngineConfig.parkedMinimapSwitchedOffKey))
        try write("minimap 1\n")
        config.switchOffParkedMinimapOnce(defaults: defaults)
        XCTAssertEqual(try text(), "minimap 0\n")
    }
}
