import XCTest

/// The map is in one place from the first frame of a level on, however the
/// player got there: a new game chosen in the engine's own menu, Continue on
/// a suspend save, and a change of level in a running session. A session
/// warped into a level from the launcher is not among them on purpose: that
/// is how a fix for this was once judged done while a new game still showed
/// the map in the picture first.
///
/// What a frame showed is the engine's own count (`WoofIOS_DebugMapStrip`),
/// read on the launcher after the session: a UI test's samples are a fifth
/// of a second apart and the frame in question is one, though the screen
/// melt holds it for over a second.
final class MapPlaceSessionTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    /// The fields of the `mapStripLabel` readout that count frames.
    struct MapReadout {
        let text: String
        private let fields: [String: Int]

        init(_ text: String) {
            self.text = text
            var fields: [String: Int] = [:]
            for token in text.split(separator: " ") {
                let pair = token.split(separator: "=")
                if pair.count == 2, let value = Int(pair[1]) { fields[String(pair[0])] = value }
            }
            self.fields = fields
        }

        subscript(_ key: String) -> Int { fields[key] ?? -1 }
    }

    @MainActor
    private func launch(warp: Bool = false, halfOpen: Bool = false,
                        typing: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "30"
        app.holdAutoquit()
        app.launchEnvironment["WADDLE_DEBUG_SESSION_START"] = "1"
        app.launchEnvironment["WADDLE_FORCE_TOUCH_OVERLAY"] = "1"
        if warp { app.launchEnvironment["WADDLE_TEST_WARP"] = "1" }
        if halfOpen { app.launchEnvironment["WADDLE_TEST_HALF_OPEN"] = "1" }
        if let typing { app.launchEnvironment["WADDLE_TEST_TYPE_1"] = typing }
        app.launchEnvironment["WADDLE_TEST_ENGINE_CONFIG"] = "map-place-\(UUID().uuidString).cfg"
        app.launch()

        let play = app.buttons["playFreedoom1"]
        XCTAssertTrue(play.waitForExistence(timeout: 90), "the shelf never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 2) { ok.tap() }

        // The gear where it is in the bar, and through the bar's More where
        // the system has moved it there, as on a bent iPhone Duo (#541).
        let gear = app.buttons["touchSchemeMenu"]
        if gear.waitForExistence(timeout: 5) {
            gear.tap()
        } else {
            app.buttons["BottomOverflowBarButtonItem"].tap()
            let item = app.buttons
                .matching(NSPredicate(format: "identifier == 'touchSchemeMenu' OR label == 'Settings'")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "the bar's More has no Settings")
            item.tap()
        }
        // Half a Duo's screen is too short a sheet to show the switch.
        let toggle = app.switches["minimapToggle"]
        dragIntoView(toggle, in: app, dragging: app.collectionViews["settingsList"])
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "1", "the switch did not go on")
        // A bent Duo shows Settings in its lower half, beside the shelf,
        // with nothing to close.
        let done = app.navigationBars["Settings"].buttons["Done"]
        if done.exists { done.tap() }
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        return app
    }

    /// From the title screen: the menu button, then a touch on New Game, on
    /// the first episode and on the first skill, each the first row of its
    /// menu, 72 of the picture's 200 rows down.
    @MainActor
    private func startANewGameFromTheMenu(_ app: XCUIApplication, pictureMidY: (CGRect) -> CGFloat) {
        app.buttons["playFreedoom1"].tap()
        let menu = app.buttons["menuButton"]
        let map = app.buttons["automapButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "overlay never installed")
        Thread.sleep(forTimeInterval: 2)
        menu.tap()
        // MAP is hidden while a menu is up.
        XCTAssertTrue(map.waitForNonExistence(timeout: 10), "the menu never opened")
        let window = app.windows.firstMatch.frame
        let height = window.width * 3 / 4
        let row = CGVector(dx: window.midX, dy: pictureMidY(window) - height / 2 + height * 72 / 200)
        for _ in 0..<3 {
            Thread.sleep(forTimeInterval: 1)
            app.coordinate(withNormalizedOffset: .zero).withOffset(row).press(forDuration: 0.25)
        }
        XCTAssertTrue(map.waitForExistence(timeout: 30), "the new game never started")
        Thread.sleep(forTimeInterval: 4)
    }

    @MainActor
    private func endSession(_ app: XCUIApplication) -> MapReadout {
        releaseAutoquit()
        let exitLabel = app.staticTexts["engineExitLabel"]
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90), "the session never ended")
        XCTAssertEqual(exitLabel.label, "Engine exited: 0")
        let label = app.staticTexts["mapStripLabel"]
        XCTAssertTrue(label.waitForExistence(timeout: 10), "no map readout")
        return MapReadout(label.label)
    }

    /// The map was outside the picture in every frame of the level, and
    /// every one of those frames had lines to draw there.
    private func assertTheMapWasOnlyEverInItsPlaceOutside(_ map: MapReadout,
                                                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(map["recorded"], 0, "no frame handed the map over: \(map.text)", file: file, line: line)
        XCTAssertEqual(map["inpicture"], 0,
                       "the minimap was drawn in the picture, in a window with a place for it outside: \(map.text)",
                       file: file, line: line)
        XCTAssertEqual(map["empty"], 0,
                       "a frame handed over a map with no lines; they were drawn into the picture instead: \(map.text)",
                       file: file, line: line)
        XCTAssertEqual(map["handovers"], 0, "the map changed places: \(map.text)", file: file, line: line)
        XCTAssertEqual(map["unanswered"], 0,
                       "a frame was drawn before the app had said where the map goes: \(map.text)",
                       file: file, line: line)
        XCTAssertEqual(map["heldstale"], 0,
                       "a frame went into the screen melt with the last frame's map still in the strip: \(map.text)",
                       file: file, line: line)
    }

    /// Upright, where the map has the band above the picture.
    @MainActor
    func testANewGameFromTheMenuShowsTheMapInOnePlace() throws {
        let app = launch()
        startANewGameFromTheMenu(app) { $0.midY }
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "mapStrip").firstMatch.exists,
                      "no map outside the picture")
        assertTheMapWasOnlyEverInItsPlaceOutside(endSession(app))
    }

    /// Standing half open (the test seam's fold across the middle), where
    /// the picture is the upper half and the map is below the fold.
    @MainActor
    func testHalfOpenANewGameFromTheMenuShowsTheMapInOnePlace() throws {
        let app = launch(halfOpen: true)
        // The upper half, less the seam's 40 pt band.
        startANewGameFromTheMenu(app) { ($0.midY - 20 + $0.minY) / 2 }
        XCTAssertTrue(app.otherElements["halfOpenSplit"].exists, "the overlay never split")
        assertTheMapWasOnlyEverInItsPlaceOutside(endSession(app))
    }

    /// On its side there is no place outside, and the minimap is in the
    /// picture's corner: in one rect from its first frame.
    @MainActor
    func testOnItsSideANewGameFromTheMenuShowsTheMinimapInOnePlace() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        guard app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height else {
            throw XCTSkip("this simulator does not turn")
        }
        app.buttons["playFreedoom1"].tap()
        let menu = app.buttons["menuButton"]
        let map = app.buttons["automapButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "overlay never installed")
        Thread.sleep(forTimeInterval: 2)
        menu.tap()
        XCTAssertTrue(map.waitForNonExistence(timeout: 10), "the menu never opened")
        // The picture fills the window's height here.
        let window = app.windows.firstMatch.frame
        let row = CGVector(dx: window.midX, dy: window.minY + window.height * 72 / 200)
        for _ in 0..<3 {
            Thread.sleep(forTimeInterval: 1)
            app.coordinate(withNormalizedOffset: .zero).withOffset(row).press(forDuration: 0.25)
        }
        XCTAssertTrue(map.waitForExistence(timeout: 30), "the new game never started")
        Thread.sleep(forTimeInterval: 4)

        let readout = endSession(app)
        XCTAssertGreaterThan(readout["inpicture"], 0, "no minimap in the picture: \(readout.text)")
        XCTAssertEqual(readout["recorded"], 0, "a map was handed over with no place for it: \(readout.text)")
        XCTAssertEqual(readout["cornermoves"], 0, "the minimap moved: \(readout.text)")
        XCTAssertEqual(readout["unanswered"], 0, "a frame was drawn before the app answered: \(readout.text)")
    }

    /// Turned on its side in a level and back: the map goes to the picture's
    /// corner and comes back out, once each, and is never in the corner of a
    /// picture that has room outside, nor handed over with no lines. The
    /// engine asks before the first frame it draws in the turned window.
    @MainActor
    func testATurnMovesTheMapOnceEachWay() throws {
        let app = launch(warp: true)
        app.buttons["playFreedoom1"].tap()
        XCTAssertTrue(app.buttons["automapButton"].waitForExistence(timeout: 30), "the session never reached a level")
        let strip = app.descendants(matching: .any).matching(identifier: "mapStrip").firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 10), "no map outside the picture, upright")
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 3)
        guard app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height else {
            throw XCTSkip("this simulator does not turn")
        }
        XCTAssertFalse(strip.exists, "a strip in a window on its side")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(strip.waitForExistence(timeout: 10), "the strip did not come back upright")
        Thread.sleep(forTimeInterval: 2)

        let readout = endSession(app)
        XCTAssertGreaterThan(readout["inpicture"], 0, "no minimap in the picture on its side: \(readout.text)")
        XCTAssertEqual(readout["handovers"], 2, "the map changed places more than once each way: \(readout.text)")
        XCTAssertEqual(readout["cornermoves"], 0,
                       "the minimap was drawn in the corner of a picture it does not belong in: \(readout.text)")
        XCTAssertEqual(readout["empty"], 0, "a frame handed over a map with no lines: \(readout.text)")
        XCTAssertEqual(readout["unanswered"], 0, "a frame was drawn before the app answered: \(readout.text)")
    }

    /// Continue, on the save a real trip to the Home screen wrote: the
    /// session starts in the level, with no title screen before it.
    @MainActor
    func testContinueShowsTheMapInOnePlace() throws {
        let app = launch(warp: true)
        app.buttons["playFreedoom1"].tap()
        let map = app.buttons["automapButton"]
        XCTAssertTrue(map.waitForExistence(timeout: 30), "the first session never reached its level")
        Thread.sleep(forTimeInterval: 3)
        XCUIDevice.shared.press(.home)
        if !app.wait(for: .runningBackground, timeout: 5) {
            // The iPhone Duo simulator does not leave an app for Home.
            // Another app coming forward is the same trip to the app.
            XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "the app never left the foreground")
        }
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        XCTAssertTrue(app.buttons["menuButton"].waitForExistence(timeout: 15), "no session after the trip Home")
        _ = endSession(app)

        let hero = app.descendants(matching: .any)["continueHero"]
        let saved = app.staticTexts["backgroundStateLabel"]
        XCTAssertTrue(hero.waitForExistence(timeout: 10),
                      "no Continue on the save the trip Home wrote: \(labelIfPresent(saved) ?? "no readout")")
        hero.tap()
        XCTAssertTrue(app.staticTexts["engineExitLabel"].waitForNonExistence(timeout: 15))
        XCTAssertTrue(map.waitForExistence(timeout: 30), "Continue never reached the level")
        Thread.sleep(forTimeInterval: 4)
        assertTheMapWasOnlyEverInItsPlaceOutside(endSession(app))
    }

    /// A change of level in a running session, here by the engine's own
    /// level cheat typed as a player would: each level's first frame is the
    /// one that went wrong.
    @MainActor
    func testAChangeOfLevelShowsTheMapInOnePlace() throws {
        let app = launch(warp: true, typing: "idclev13")
        app.buttons["playFreedoom1"].tap()
        XCTAssertTrue(app.buttons["automapButton"].waitForExistence(timeout: 30), "the session never reached a level")
        // The cheat is typed once the level takes text; the new level then
        // loads and melts in.
        Thread.sleep(forTimeInterval: 8)
        let readout = endSession(app)
        XCTAssertEqual(readout["levels"], 2, "the level never changed: \(readout.text)")
        assertTheMapWasOnlyEverInItsPlaceOutside(readout)
    }
}
