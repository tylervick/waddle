import XCTest

/// A panel's sheet the player swipes away is closed, and stays closed when
/// the window widens (issue #579).
///
/// On a compact window the shelf's panel is the inspector's sheet. Swiped
/// away, the inspector writes `false`, as it does when the system takes the
/// panel down, and `ShelfPanelModel` kept what it showed: the page came back
/// as the column when the window next became regular width, at any time
/// later, with nothing hidden or deleted. Seen on an iPad Pro 13-inch (M4),
/// iOS 27.0, 2026-11-29. UIKit says which dismissals are the player's
/// (`PanelSheetDismissal`), and the model closes the panel for those.
///
/// Only an iPad with windowed apps can do this: the test narrows the window
/// by SpringBoard's resize grabber, and skips where there is none (every
/// phone, so the iPhone run in CI skips it). An extension of `PlayTabTests`
/// for `WindowWidthPanelTests`' window helpers.
extension PlayTabTests {

    @MainActor
    func testASheetSwipedAwayDoesNotComeBackAsTheColumnWhenTheWindowWidens() throws {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        XCTAssertTrue(waitForShelf(in: app), "the shelf never appeared")
        guard let grabber = Self.resizeGrabber(in: springboard) else {
            throw XCTSkip("this device has no window to resize (no SpringBoard resize grabber)")
        }
        restoreFullWidth(app, grabber: grabber, springboard: springboard)
        // Whatever happens below, the next test gets a whole window back:
        // the size a window is left at is the size it launches at.
        addTeardownBlock { @MainActor in
            let app = XCUIApplication()
            app.provideFreedoom()
            if app.state != .runningForeground { app.launch() }
            self.restoreFullWidth(app, grabber: grabber, springboard: springboard)
        }

        let done = app.buttons["panelDoneButton"]
        let page = app.descendants(matching: .any).matching(identifier: "gamePage").firstMatch
        let tile = app.buttons["playFreedoom1"]

        // Regular width: the page opens as the column beside the shelf.
        openGamePage(app, tile: "playFreedoom1")
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the page did not open as the panel")

        // Narrowed to a phone's width, the panel is the inspector's sheet:
        // the system took the column down, and the panel is kept across it.
        let full = app.windows.firstMatch.frame.width
        drag(grabber, toWidth: 375, of: app)
        XCTAssertTrue(waitUntilTrue { app.windows.firstMatch.frame.width < full * 0.6 },
                      "the window did not narrow: \(app.windows.firstMatch.frame)")
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        XCTAssertTrue(waitUntilTrue(timeout: 12) { done.exists && done.isHittable },
                      "narrowed, the panel did not come back as a sheet")

        // Swiped away: the player's close.
        swipeThePanelsSheetAway(in: app)
        XCTAssertTrue(waitUntilTrue { tile.exists && tile.isHittable }, "the shelf is not back under the sheet")

        // Well past the model's pairing of a take-down with a change of
        // width class, so the widening is not what closes it.
        Thread.sleep(forTimeInterval: 2)

        // Widened: the system writes `true` to the inspector. Nothing is
        // left for it to show.
        restoreFullWidth(app, grabber: grabber, springboard: springboard)
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        let cameBack = waitUntilTrue(timeout: 5) { page.exists || done.exists }
        XCTAssertFalse(cameBack,
                       "widened, the page the player swiped away came back: Done \(done.exists), "
                       + "name \"\(app.buttons["gameNameButton"].exists ? app.buttons["gameNameButton"].label : "")\"")
        XCTAssertTrue(app.buttons["touchSchemeMenu"].isHittable, "the shelf is not usable afterwards")
        // No empty column either: the shelf has the whole window.
        let window = app.windows.firstMatch.frame
        let add = app.buttons["importButton"].frame
        XCTAssertGreaterThan(add.maxX, window.maxX - 200,
                             "the shelf's bar stops short of the window's edge, as beside a column: \(add) in \(window)")

        // And the panel still opens, as the column, when asked for.
        openGamePage(app, tile: "playFreedoom1")
        XCTAssertTrue(done.waitForExistence(timeout: 10), "after all that, the page no longer opens as the panel")
        XCTAssertTrue(tile.isHittable, "the page is not the column beside the shelf")
    }

    /// The same on a large iPhone, where turning the device is what changes
    /// the width class: the panel open as the column in landscape, turned to
    /// portrait (SwiftUI carries it over as the sheet), swiped away, turned
    /// back. Skips where landscape is compact too (an iPhone 18 Pro, CI's
    /// phone: Details then pushes the page) and on an iPad.
    @MainActor
    func testASheetSwipedAwayInPortraitDoesNotComeBackTurnedToLandscape() throws {
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 30), "the shelf never appeared")
        guard XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .descendants(matching: .any).matching(identifier: "resize-grabber").firstMatch.exists == false else {
            throw XCTSkip("an iPad: its window is regular in both orientations")
        }
        openGamePage(app, tile: "playFreedoom1")
        let done = app.buttons["panelDoneButton"]
        guard done.waitForExistence(timeout: 3) else {
            throw XCTSkip("landscape is compact on this device: the page was pushed, there is no panel")
        }
        let page = app.descendants(matching: .any).matching(identifier: "gamePage").firstMatch
        let tile = app.buttons["playFreedoom1"]

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        XCTAssertTrue(waitUntilTrue(timeout: 8) { done.exists && done.isHittable },
                      "turned to portrait, the open panel was lost")

        swipeThePanelsSheetAway(in: app)
        XCTAssertTrue(waitUntilTrue { tile.exists && tile.isHittable }, "the shelf is not back under the sheet")
        Thread.sleep(forTimeInterval: 2)

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        let cameBack = waitUntilTrue(timeout: 5) { page.exists || done.exists }
        XCTAssertFalse(cameBack, "turned to landscape, the page the player swiped away came back")
        XCTAssertTrue(app.buttons["importButton"].isHittable, "the shelf is not usable afterwards")

        // And the panel still opens, as the column, when asked for.
        openGamePage(app, tile: "playFreedoom1")
        XCTAssertTrue(done.waitForExistence(timeout: 10), "after all that, the page no longer opens as the panel")
        XCTAssertTrue(tile.isHittable, "the page is not the column beside the shelf")
    }

    /// Swipes the inspector's sheet away by its bar, at the height of its
    /// Done button and the window's middle, down to the window's foot.
    @MainActor
    func swipeThePanelsSheetAway(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let done = app.buttons["panelDoneButton"]
        for velocity in [XCUIGestureVelocity.fast, .default, .slow] where done.exists {
            let window = app.windows.firstMatch.frame
            let bar = done.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: window.midX - done.frame.midX, dy: 0))
            let bottom = bar.withOffset(CGVector(dx: 0, dy: window.maxY - done.frame.midY - 20))
            bar.press(forDuration: 0.1, thenDragTo: bottom, withVelocity: velocity, thenHoldForDuration: 0)
            _ = waitUntilTrue(timeout: 3) { !done.exists }
        }
        XCTAssertFalse(done.exists, "the sheet could not be swiped away", file: file, line: line)
    }
}
