import XCTest

/// A panel taken down and kept, when its game is hidden or deleted from the
/// game's own page (issue #574).
///
/// `ShelfPanelModel` keeps what the panel showed when the inspector is taken
/// down, to put it back on the system's next `true`. The page's own Hide
/// from Shelf and Delete Game close the page they are on, which can be a
/// pushed page while the panel holds the same game out of sight. Then the
/// panel's copy came back. Seen on an iPad Pro 13-inch (M4), iOS 27.0,
/// 2026-11-29: the page open as the column, the window narrowed (the page
/// becomes the inspector's sheet), the sheet swiped away, the game hidden or
/// deleted from its pushed page, the window widened. The column came back
/// with the page: for the hidden game with no tile behind it, and for the
/// deleted one with Rename, Play and Delete Game on a row the store no
/// longer had. The page's routes now tell the model, as the shelf's do.
///
/// With nothing hidden or deleted the swiped-away sheet comes back as the
/// column too when the window widens. That is the keeping itself, not this
/// issue, and nothing here pins it either way.
///
/// Only an iPad with windowed apps can do this: the tests narrow the window
/// by SpringBoard's resize grabber, and skip where there is none (every
/// phone, so the iPhone run in CI skips them). An extension of
/// `PlayTabTests` for `WindowWidthPanelTests`' window helpers.
extension PlayTabTests {

    @MainActor
    func testAKeptPanelDoesNotComeBackForAGameHiddenFromItsOwnPage() throws {
        try assertAKeptPanelStaysAway(copy: false) { app in
            self.scrollTo(app.buttons["hideGameButton"], in: app)
            app.buttons["hideGameButton"].tap()
        }
    }

    @MainActor
    func testAKeptPanelDoesNotComeBackForAGameDeletedFromItsOwnPage() throws {
        try assertAKeptPanelStaysAway(copy: true) { app in
            self.scrollTo(app.buttons["deleteGameButton"], in: app)
            app.buttons["deleteGameButton"].tap()
            let confirm = app.buttons.matching(identifier: "deleteGameAndSavesAction").firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the Delete confirmation never came up")
            confirm.tap()
        }
    }

    /// Opens a game's page as the column, narrows the window, swipes the
    /// sheet away, opens the same game's pushed page and runs `remove` on
    /// it, then widens the window: no page may come back.
    ///
    /// `copy` uses a duplicate of Freedoom Phase 1, which can be deleted; a
    /// base game is only ever hidden.
    @MainActor
    private func assertAKeptPanelStaysAway(copy: Bool, remove: (XCUIApplication) -> Void) throws {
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
        var tileID = "playFreedoom1"
        if copy {
            openGamePage(app, tile: "playFreedoom1")
            XCTAssertTrue(done.waitForExistence(timeout: 10), "the page did not open as the panel")
            scrollTo(app.buttons["duplicateButton"], in: app)
            app.buttons["duplicateButton"].tap()
            tileID = "game-Freedoom Phase 1 copy"
            XCTAssertTrue(app.buttons[tileID].waitForExistence(timeout: 5), "the copy never appeared")
        }
        let tile = app.buttons[tileID]

        // Regular width: the page opens as the column beside the shelf.
        openGamePage(app, tile: tileID)
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the page did not open as the panel")

        // Narrowed to a phone's width, the panel is the inspector's sheet.
        let full = app.windows.firstMatch.frame.width
        drag(grabber, toWidth: 375, of: app)
        XCTAssertTrue(waitUntilTrue { app.windows.firstMatch.frame.width < full * 0.6 },
                      "the window did not narrow: \(app.windows.firstMatch.frame)")
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        XCTAssertTrue(waitUntilTrue(timeout: 12) { done.exists && done.isHittable },
                      "narrowed, the panel did not come back as a sheet")

        // Swiped away by its bar: taken down, and kept.
        for velocity in [XCUIGestureVelocity.fast, .default, .slow] where done.exists {
            let window = app.windows.firstMatch.frame
            let bar = done.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: window.midX - done.frame.midX, dy: 0))
            let bottom = bar.withOffset(CGVector(dx: 0, dy: window.maxY - done.frame.midY - 20))
            bar.press(forDuration: 0.1, thenDragTo: bottom, withVelocity: velocity, thenHoldForDuration: 0)
            _ = waitUntilTrue(timeout: 3) { !done.exists }
        }
        XCTAssertFalse(done.exists, "the sheet could not be swiped away")
        XCTAssertTrue(waitUntilTrue { tile.exists && tile.isHittable }, "the shelf is not back under the sheet")

        // The same game's own page, pushed on a compact window.
        openGamePage(app, tile: tileID)
        XCTAssertFalse(done.exists, "the page opened as the panel on a compact window")
        remove(app)
        XCTAssertTrue(tile.waitForNonExistence(timeout: 8), "the tile is still on the shelf")
        XCTAssertTrue(page.waitForNonExistence(timeout: 5), "the pushed page did not close")

        // Widened: the system writes `true` to the inspector. Nothing is
        // left for it to show.
        restoreFullWidth(app, grabber: grabber, springboard: springboard)
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        XCTAssertFalse(waitUntilTrue(timeout: 5) { page.exists || done.exists },
                       "widened, a page came back for a game that is gone: Done \(done.exists), "
                       + "name \"\(app.buttons["gameNameButton"].exists ? app.buttons["gameNameButton"].label : "")\"")
        XCTAssertTrue(app.buttons["touchSchemeMenu"].isHittable, "the shelf is not usable afterwards")
    }
}
