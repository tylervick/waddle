import XCTest

/// Issue #765, end to end: with Show Minimap on, a window with room outside
/// the picture gets the map there, and the picture's corner stays clean.
/// The strip is the engine's own minimap handed over as line segments; these
/// tests can only see that it is on screen and where, which is what a
/// session alone can show. `MapStripTests` (unit) pins the placement rule.
///
/// The config is each test's own (`WADDLE_TEST_ENGINE_CONFIG`).
final class MapStripScreenTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    /// Launches, throws the Show Minimap switch in Settings, and starts
    /// Freedoom Phase 1: in its first level, or with `warp` false at the
    /// title screen, as a player's session starts.
    @MainActor
    private func startSessionWithMinimap(halfOpen: Bool, warp: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "30"
        app.holdAutoquit()
        app.launchEnvironment["WADDLE_DEBUG_INPUT_COUNTS"] = "1"
        app.launchEnvironment["WADDLE_DEBUG_SESSION_START"] = "1"
        app.launchEnvironment["WADDLE_FORCE_TOUCH_OVERLAY"] = "1"
        if warp { app.launchEnvironment["WADDLE_TEST_WARP"] = "1" }
        app.launchEnvironment["WADDLE_TEST_ENGINE_CONFIG"] = "map-strip-\(UUID().uuidString).cfg"
        if halfOpen { app.launchEnvironment["WADDLE_TEST_HALF_OPEN"] = "1" }
        app.launch()

        let play = app.buttons["playFreedoom1"]
        XCTAssertTrue(play.waitForExistence(timeout: 90), "the shelf never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 2) { ok.tap() }

        app.buttons["touchSchemeMenu"].tap()
        let toggle = app.switches["minimapToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "no Show Minimap switch in Settings")
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "1", "the switch did not go on")
        app.buttons["Done"].tap()

        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.tap()
        XCTAssertTrue(app.buttons["automapButton"].waitForExistence(timeout: 30), "overlay never installed")
        return app
    }

    @MainActor
    private func strip(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "mapStrip").firstMatch
    }

    @MainActor
    private func endSession(_ app: XCUIApplication) {
        releaseAutoquit()
        XCTAssertTrue(app.staticTexts["touchWritesLabel"].waitForExistence(timeout: 60),
                      "the session never ended")
    }

    /// Upright, the picture is centred and the band above it holds the map.
    /// MAP is the ordinary button, not laid over a minimap in the picture,
    /// and still opens the full map; the engine shows no minimap while the
    /// full map is up, so the strip goes with it and comes back after.
    @MainActor
    func testUprightTheMapIsAboveThePictureAndMapIsAnOrdinaryButton() throws {
        let app = startSessionWithMinimap(halfOpen: false)
        let map = app.buttons["automapButton"]
        let menu = app.buttons["menuButton"]
        let strip = strip(app)
        XCTAssertTrue(strip.waitForExistence(timeout: 10), "no map outside the picture")

        let window = app.windows.firstMatch.frame
        let frame = strip.frame
        XCTAssertGreaterThanOrEqual(frame.width, 160, "\(frame)")
        XCTAssertGreaterThanOrEqual(frame.height, 80, "\(frame)")
        XCTAssertTrue(window.contains(frame), "the strip leaves the window: \(frame)")
        XCTAssertLessThan(frame.maxY, window.midY, "the strip is not above the picture: \(frame)")
        for id in ["automapButton", "menuButton", "fireButton", "useButton",
                   "weaponPrevButton", "weaponNextButton"] {
            XCTAssertFalse(frame.intersects(app.buttons[id].frame), "the strip is under \(id)")
        }
        // The ordinary disc: MAP over a minimap is several times this size.
        XCTAssertEqual(map.frame.width, menu.frame.width, accuracy: 1, "MAP is not the ordinary button: \(map.frame)")

        map.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !strip.exists }, "the strip stayed while the full map was up")
        XCTAssertEqual(map.frame.width, menu.frame.width, accuracy: 1)
        map.tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 5), "the strip did not come back with the full map closed")

        endSession(app)

        // What was handed over, which the screen cannot show a test: that
        // there were lines at all, and that a square in the level comes out
        // square. The engine squashes the map by 5/6 for a picture whose
        // rows are shown 6/5 tall; the strip's points are square, so the
        // recorder has to undo it. The probe sends a square about the
        // minimap's centre down the path every map line takes.
        let numbers = try readout(app)
        XCTAssertGreaterThan(numbers.lines, 0, "no line was ever handed over")
        XCTAssertGreaterThan(numbers.square.width, 20, "the probe square was not drawn")
        XCTAssertEqual(numbers.square.width, numbers.square.height, accuracy: 2, "a square room is not square")
        XCTAssertEqual(numbers.framesInPicture, 0, Self.jumped)
    }

    /// The session these tests start goes straight into a level, as Continue
    /// does. Its first frame is drawn before the overlay has had a turn of
    /// the run loop, and the melt holds that frame for over a second. The
    /// engine drew its minimap in the picture's corner for it, MAP went to
    /// lie over that, and then the map moved out to the strip and MAP back.
    private static let jumped = "the minimap was drawn in the picture in a window with a strip: it jumps from there to the strip"

    private struct Unreadable: Error { let label: String }

    /// The engine's readout of the last session, on the launcher after it.
    @MainActor
    private func readout(_ app: XCUIApplication) throws -> (lines: Int, square: CGSize, framesInPicture: Int) {
        let label = app.staticTexts["mapStripLabel"]
        XCTAssertTrue(label.waitForExistence(timeout: 10), "no map strip readout")
        let numbers = label.label.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count == 4 else { throw Unreadable(label: label.label) }
        return (numbers[0], CGSize(width: numbers[1], height: numbers[2]), numbers[3])
    }

    /// Standing half open (the test seam's 40 pt band across the middle),
    /// the map is in the lower half, at its top, between MAP and the menu
    /// button.
    @MainActor
    func testHalfOpenTheMapIsBelowTheFoldBetweenMapAndMenu() throws {
        let app = startSessionWithMinimap(halfOpen: true)
        XCTAssertTrue(app.otherElements["halfOpenSplit"].waitForExistence(timeout: 10), "the overlay never split")
        let strip = strip(app)
        XCTAssertTrue(strip.waitForExistence(timeout: 10), "no map below the fold")

        let window = app.windows.firstMatch.frame
        let frame = strip.frame
        let map = app.buttons["automapButton"].frame
        let menu = app.buttons["menuButton"].frame
        XCTAssertGreaterThanOrEqual(frame.minY, window.midY + 20, "the strip is on or above the fold: \(frame)")
        XCTAssertLessThan(frame.maxY, app.buttons["weaponNextButton"].frame.minY, "\(frame)")
        XCTAssertGreaterThan(frame.minX, map.maxX, "\(frame) against MAP \(map)")
        XCTAssertLessThan(frame.maxX, menu.minX, "\(frame) against the menu button \(menu)")
        XCTAssertGreaterThanOrEqual(map.minY, window.midY + 20, "MAP left the lower half: \(map)")
        XCTAssertEqual(map.width, menu.width, accuracy: 1, "MAP is not the ordinary button: \(map)")

        endSession(app)
        XCTAssertEqual(try readout(app).framesInPicture, 0, Self.jumped)
    }

    /// The title screen plays demos behind it, and the engine draws the
    /// status bar, minimap and all, over them. A map of a level nobody is
    /// playing, scrolling above the title, is not wanted: nothing is handed
    /// over until the player is in a level. The first demo starts about
    /// five seconds after the title picture.
    @MainActor
    func testTheTitleScreensDemoHasNoMap() throws {
        let app = startSessionWithMinimap(halfOpen: false, warp: false)
        let strip = strip(app)
        XCTAssertFalse(waitUntil(timeout: 25) { strip.exists }, "a map of the title screen's demo")
        endSession(app)
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }
}
