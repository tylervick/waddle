import XCTest

/// Issue #754, end to end: with Show Minimap switched on in Settings, the
/// engine draws its minimap in the picture's top-left corner and the MAP
/// button is that minimap. A tap on it opens the full map; the engine hides
/// the minimap then, and MAP stands in the same place as an ordinary disc, so
/// a second tap without moving the finger closes the map again.
///
/// The config is this test's own (`WADDLE_TEST_ENGINE_CONFIG`), so the
/// switch it throws never reaches another test's session.
final class MinimapMapButtonTests: XCTestCase {
    /// On its side: the picture fills the window there, so the minimap is in
    /// its corner. Upright there is room outside the picture and the map is
    /// drawn there instead (issue #765, `MapStripScreenTests`).
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    func testTheMinimapIsTheMapButton() throws {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "30"
        app.holdAutoquit()
        app.launchEnvironment["WADDLE_DEBUG_INPUT_COUNTS"] = "1"
        app.launchEnvironment["WADDLE_FORCE_TOUCH_OVERLAY"] = "1"
        app.launchEnvironment["WADDLE_TEST_WARP"] = "1"
        app.launchEnvironment["WADDLE_TEST_ENGINE_CONFIG"] = "minimap-\(UUID().uuidString).cfg"
        app.launch()

        let play = app.buttons["playFreedoom1"]
        XCTAssertTrue(play.waitForExistence(timeout: 90), "the shelf never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 2) { ok.tap() }

        // Settings: the switch starts off, and is thrown here.
        app.buttons["touchSchemeMenu"].tap()
        let toggle = app.switches["minimapToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "no Show Minimap switch in Settings")
        XCTAssertEqual(toggle.value as? String, "0", "Show Minimap did not start off")
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "1", "the switch did not go on")
        app.buttons["Done"].tap()

        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.tap()
        let map = app.buttons["automapButton"]
        let menu = app.buttons["menuButton"]
        XCTAssertTrue(map.waitForExistence(timeout: 30), "overlay never installed")
        // The level's first frames, and the overlay's poll after them.
        Thread.sleep(forTimeInterval: 3)

        // MAP is the minimap: far larger than a disc, in the window's
        // top-left quarter, inside the window.
        let disc = menu.frame.width
        let window = app.windows.firstMatch.frame
        let over = map.frame
        XCTAssertEqual(map.label, "MAP")
        XCTAssertGreaterThan(over.width, disc * 1.5, "MAP is not over a minimap: \(over)")
        XCTAssertGreaterThan(over.height, disc * 1.5, "MAP is not over a minimap: \(over)")
        XCTAssertGreaterThanOrEqual(over.width, 44)
        XCTAssertGreaterThanOrEqual(over.height, 44)
        XCTAssertTrue(window.contains(over), "the minimap leaves the window: \(over) in \(window)")
        XCTAssertLessThan(over.maxX, window.midX, "the minimap is not on the left: \(over)")
        XCTAssertLessThan(over.maxY, window.midY, "the minimap is not at the top: \(over)")

        // A tap on the minimap's corner, off any disc, opens the full map:
        // the engine stops drawing the minimap, and MAP is a disc of its
        // ordinary size centred where the minimap was.
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
        Thread.sleep(forTimeInterval: 1.5)
        let close = map.frame
        XCTAssertLessThan(close.width, over.width * 0.75, "the full map did not open: MAP is still \(close)")
        XCTAssertEqual(close.midX, over.midX, accuracy: 1, "the disc is not where the minimap was")
        XCTAssertEqual(close.midY, over.midY, accuracy: 1, "the disc is not where the minimap was")

        // The same place closes it, and the minimap is back under MAP.
        map.tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(map.frame.width, over.width, accuracy: 1, "the full map did not close: \(map.frame)")
        XCTAssertEqual(map.frame.minX, over.minX, accuracy: 1)
        XCTAssertEqual(map.frame.minY, over.minY, accuracy: 1)

        releaseAutoquit()
        let writes = app.staticTexts["touchWritesLabel"]
        XCTAssertTrue(writes.waitForExistence(timeout: 60), "no per-control write readout after the session")
        // The taps reached the engine as MAP's button and as nothing else:
        // no stick axis, no turn.
        let names = writes.label.split(separator: " ").compactMap { $0.split(separator: ":").first.map(String.init) }
        XCTAssertTrue(names.filter { $0.hasPrefix("a") }.isEmpty,
                      "a tap on the minimap moved the stick: \(writes.label)")
    }
}
