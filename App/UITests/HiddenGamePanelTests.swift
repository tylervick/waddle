import XCTest

/// A base game hidden from the shelf while its page is the column beside it
/// (issue #574).
///
/// The page's own Hide from Shelf closes the page. The tile's long-press
/// menu hides from the shelf, which only reloaded itself: the tile went and
/// the column stayed, with Rename, Play and Hide from Shelf for a game no
/// longer on the shelf. `ShelfPanelModel.gameHidden` is the fix, and
/// `ShelfPanelTests` pins the rule; this drives the shelf's call of it.
///
/// Only a window wide enough for the column can show it, so it skips on a
/// phone, where the page is pushed over the shelf and no tile is in reach.
/// An extension of `PlayTabTests` so it sits beside
/// `testDeletingAGameFromTheShelfClosesItsPageInTheColumn`.
extension PlayTabTests {

    @MainActor
    func testHidingAGameFromTheShelfClosesItsPageInTheColumn() throws {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        XCTAssertTrue(waitForShelf(in: app), "the shelf never appeared")

        // Phase 1's page, beside the shelf.
        let shown = app.buttons["playFreedoom1"]
        let other = app.buttons["game-Freedoom Phase 2"]
        openGamePage(app, tile: "playFreedoom1")
        let done = app.buttons["panelDoneButton"]
        guard done.waitForExistence(timeout: 3) else {
            throw XCTSkip("the page was pushed, not opened beside the shelf: no column on this device")
        }
        let name = app.buttons["gameNameButton"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), "the page has no name")
        XCTAssertEqual(name.label, "Rename Freedoom Phase 1")
        XCTAssertTrue(shown.isHittable, "Phase 1's tile is not beside its page")

        // Another game hidden: no business of the open page's.
        hideFromShelf(other, in: app, "Phase 2, Phase 1's page open")
        XCTAssertTrue(other.waitForNonExistence(timeout: 5), "Phase 2's tile is still on the shelf")
        XCTAssertTrue(done.exists, "hiding another game closed the open page")
        XCTAssertEqual(name.label, "Rename Freedoom Phase 1", "the column is no longer Phase 1's page")
        print("issue 574, column before the hide: \(hiddenGameColumnSummary(of: app))")

        // The game whose page is open.
        hideFromShelf(shown, in: app, "Phase 1, its page open")

        XCTAssertTrue(shown.waitForNonExistence(timeout: 5), "Phase 1's tile is still on the shelf")
        XCTAssertTrue(done.waitForNonExistence(timeout: 5),
                      "the hidden game's page is still open beside the shelf: \(hiddenGameColumnSummary(of: app))")
        XCTAssertFalse(name.exists, "the hidden game's name is still on screen")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "gamePage").firstMatch.exists,
                       "a game page is still on screen")
        print("issue 574, column after the hide: \(hiddenGameColumnSummary(of: app))")
        // And the shelf is whole and in use.
        XCTAssertTrue(app.buttons["touchSchemeMenu"].isHittable, "the shelf is not usable after the hide")
    }

    /// Chooses Hide from Shelf in `tile`'s long-press menu.
    ///
    /// The open page has a Hide from Shelf of its own (`hideGameButton`),
    /// which closes the page whatever the shelf does; the menu's is the one
    /// without that identifier.
    @MainActor
    private func hideFromShelf(_ tile: XCUIElement, in app: XCUIApplication, _ what: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "\(what): not on screen", file: file, line: line)
        tile.press(forDuration: 1.0)
        let hide = app.buttons
            .matching(NSPredicate(format: "label == 'Hide from Shelf' AND identifier != 'hideGameButton'"))
            .firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "\(what): the long-press menu has no Hide from Shelf",
                      file: file, line: line)
        hide.tap()
    }

    /// What the column shows, in words, for the test log.
    @MainActor
    private func hiddenGameColumnSummary(of app: XCUIApplication) -> String {
        let page = app.descendants(matching: .any).matching(identifier: "gamePage").firstMatch
        guard page.exists else { return "no game page; Done button exists: \(app.buttons["panelDoneButton"].exists)" }
        let ids = ["gameNameButton", "playButton", "duplicateButton", "hideGameButton", "panelDoneButton"]
        let shown = ids.filter { app.buttons[$0].exists }
            .map { "\($0) \"\(app.buttons[$0].label)\"" }
        return "game page with " + shown.joined(separator: ", ")
    }
}
