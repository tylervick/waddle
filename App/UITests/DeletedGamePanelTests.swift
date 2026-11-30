import XCTest

/// A game deleted from the shelf while its page is the column beside it
/// (issue #570).
///
/// The page's own Delete Game closes the page. The tile's long-press menu
/// deletes from the shelf, which only reloaded itself: the tile went and the
/// column stayed, with Rename, Play and Delete Game for a game the store no
/// longer had. `ShelfPanelModel.gameDeleted` is the fix, and
/// `ShelfPanelTests` pins the rule; this drives the shelf's call of it.
///
/// Only a window wide enough for the column can show it, so it skips on a
/// phone, where the page is pushed over the shelf and no tile is in reach.
/// An extension of `PlayTabTests` so it sits beside the panel's other
/// checks.
extension PlayTabTests {

    @MainActor
    func testDeletingAGameFromTheShelfClosesItsPageInTheColumn() throws {
        let copy = "Freedoom Phase 1 copy"
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        XCTAssertTrue(waitForShelf(in: app), "the shelf never appeared")

        // Something that can be deleted: a base game is only ever hidden.
        openGamePage(app, tile: "playFreedoom1")
        let done = app.buttons["panelDoneButton"]
        guard done.waitForExistence(timeout: 3) else {
            throw XCTSkip("the page was pushed, not opened beside the shelf: no column on this device")
        }
        scrollTo(app.buttons["duplicateButton"], in: app)
        app.buttons["duplicateButton"].tap()
        let tile = app.buttons["game-\(copy)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "the copy never appeared")

        // Its page, beside the shelf.
        openGamePage(app, tile: "game-\(copy)")
        let name = app.buttons["gameNameButton"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the copy's page did not open as the panel")
        XCTAssertTrue(name.waitForExistence(timeout: 5), "the copy's page has no name")
        XCTAssertTrue(tile.isHittable, "the copy's tile is not beside its page")
        print("issue 570, column before the delete: \(columnSummary(of: app))")

        openDelete(on: tile, in: app, "the copy, its page open").tap()

        XCTAssertTrue(tile.waitForNonExistence(timeout: 5), "the copy's tile is still on the shelf")
        XCTAssertTrue(done.waitForNonExistence(timeout: 5),
                      "the deleted game's page is still open beside the shelf: \(columnSummary(of: app))")
        XCTAssertFalse(name.exists, "the deleted game's name is still on screen")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "gamePage").firstMatch.exists,
                       "a game page is still on screen")
        print("issue 570, column after the delete: \(columnSummary(of: app))")
        // And the shelf is whole and in use.
        XCTAssertTrue(app.buttons["playFreedoom1"].isHittable, "the shelf is not usable after the delete")
    }

    /// What the column shows, in words, for the test log.
    @MainActor
    private func columnSummary(of app: XCUIApplication) -> String {
        let page = app.descendants(matching: .any).matching(identifier: "gamePage").firstMatch
        guard page.exists else { return "no game page; Done button exists: \(app.buttons["panelDoneButton"].exists)" }
        let ids = ["gameNameButton", "playButton", "duplicateButton", "deleteGameButton", "panelDoneButton"]
        let shown = ids.filter { app.buttons[$0].exists }
            .map { "\($0) \"\(app.buttons[$0].label)\"" }
        return "game page with " + shown.joined(separator: ", ")
    }
}
