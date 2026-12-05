import XCTest
// THROWAWAY (issue #617 demonstration): this line is removed before merge.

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
/// How the panel gets "taken down and kept" here. These were written with
/// a swipe on the sheet, which kept the panel then. Since issue #579 the
/// swipe is the player's close and keeps nothing, and with it these passed
/// with #577's fix taken out (review of pull request 584). What still keeps
/// a panel is the inspector's `false` with nothing to bring the panel back:
/// first seen on an open iPhone Duo turned from wide to tall (issue #586,
/// since fixed), and still made there by a tap on the shelf beside the
/// panel while the Duo is held tall
/// (`swiftui-inspector-writes-its-own-binding.md`), a pose only Device
/// Hub's hinge can reach. No gesture on an iPad or an iPhone
/// simulator makes that write: narrowing an iPad's window through 832, 752,
/// 625 and 375 pt, each `false` came with a change of width class or was
/// followed by SwiftUI's own `true`. So the tests press a debug-only button
/// on the panel (`WADDLE_TEST_PANEL_TAKE_DOWN`, `panelTakeDownButton`) that
/// writes that `false` itself, and the sheet goes down in code, as the
/// system takes it.
///
/// What fails them (iPad Pro 13-inch (M4), iOS 27.0, 2026-11-29). #577 has
/// three layers, and each test fails only with every layer that covers it
/// taken out, because any one of them is enough:
///
/// - hidden from its own page: the page's `gameHidden` and the shelf
///   reload's `shelfReloaded`. With both out, "a page came back", named
///   Freedoom Phase 1.
/// - deleted from its own page: the page's `gameDeleted`, `shelfReloaded`,
///   and the page closing itself when its game is gone (`reload`'s
///   `isGone`). With all three out, "a page came back" for the copy.
/// - its IWAD deleted in Files: `shelfReloaded` and `isGone`. With both
///   out, the app crashes.
///
/// With `shelfReloaded` alone out, or the page's two calls alone out, all
/// three pass: the page's own calls and the reload do the same job here.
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

    /// The route nobody told the model about: the kept panel's game deleted
    /// by deleting its IWAD in Settings' Files. Widened, the page came back
    /// for the deleted game and its `onAppear` read the row, which trapped
    /// inside SwiftData: the app crashed (review of pull request 577). The
    /// shelf's reload now tells the model (`shelfReloaded`), and the page
    /// closes if its game is gone.
    @MainActor
    func testAKeptPanelDoesNotComeBackForAGameWhoseIWADWasDeletedInFiles() throws {
        try assertAKeptPanelStaysAway(copy: false, onItsOwnPage: false) { app in
            self.openFiles(app)
            let row = app.descendants(matching: .any).matching(identifier: "fileRow-freedoom1.wad").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "Files has no row for freedoom1.wad")
            row.press(forDuration: 1.0)
            let delete = app.buttons["Delete"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 5), "the row's menu has no Delete")
            delete.tap()
            XCTAssertTrue(row.waitForNonExistence(timeout: 5), "freedoom1.wad is still listed")
            self.closeSettings(app)
        }
    }

    /// Opens a game's page as the column, narrows the window, has the
    /// sheet taken down and kept, runs `remove` (on the same game's pushed page, opened
    /// first, unless `onItsOwnPage` is false), then widens the window: no
    /// page may come back, and the app is still running.
    ///
    /// `copy` uses a duplicate of Freedoom Phase 1, which can be deleted; a
    /// base game is only ever hidden.
    @MainActor
    private func assertAKeptPanelStaysAway(copy: Bool, onItsOwnPage: Bool = true,
                                           remove: (XCUIApplication) -> Void) throws {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_PANEL_TAKE_DOWN"] = "1"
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

        // Taken down as the system takes it, with nothing to bring it
        // back: kept, out of sight.
        let takeDown = app.buttons["panelTakeDownButton"]
        XCTAssertTrue(takeDown.waitForExistence(timeout: 5), "the panel has no take-down seam")
        takeDown.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 8), "the sheet did not go down")
        XCTAssertTrue(waitUntilTrue { tile.exists && tile.isHittable }, "the shelf is not back under the sheet")

        // Well past the model's pairing of a take-down with a change of
        // width class: what is kept now is kept for good.
        Thread.sleep(forTimeInterval: 2)

        if onItsOwnPage {
            // The same game's own page, pushed on a compact window.
            openGamePage(app, tile: tileID)
            XCTAssertFalse(done.exists, "the page opened as the panel on a compact window")
        }
        remove(app)
        XCTAssertTrue(tile.waitForNonExistence(timeout: 8), "the tile is still on the shelf")
        XCTAssertTrue(page.waitForNonExistence(timeout: 5), "the pushed page did not close")

        // Widened: the system writes `true` to the inspector. Nothing is
        // left for it to show.
        restoreFullWidth(app, grabber: grabber, springboard: springboard)
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        let cameBack = waitUntilTrue(timeout: 5) { page.exists || done.exists || app.state != .runningForeground }
        XCTAssertEqual(app.state, .runningForeground, "widened, the app is no longer running")
        guard app.state == .runningForeground else { return }
        XCTAssertFalse(cameBack,
                       "widened, a page came back for a game that is gone: Done \(done.exists), "
                       + "name \"\(app.buttons["gameNameButton"].exists ? app.buttons["gameNameButton"].label : "")\"")
        XCTAssertTrue(app.buttons["touchSchemeMenu"].isHittable, "the shelf is not usable afterwards")
    }
}
