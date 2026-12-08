import XCTest

/// Settings → Files (spec §3.4): the Freedoom base games appear under
/// "Base games" with their on-disk filename and status, and there is no
/// import button here — Add lives on the shelf. Since #505 the app bundles
/// no Freedoom, so it is an imported file like any other (`provideFreedoom()`
/// stands in for the Get Freedoom download) and reads "Imported".
final class FilesScreenTests: XCTestCase {
    @MainActor
    func testFilesShowsGroupedBaseGames() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()

        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 10), "Add missing from the shelf")
        openFiles(app)

        XCTAssertTrue(app.staticTexts["Base games"].waitForExistence(timeout: 5), "grouped section header missing")
        let row = app.descendants(matching: .any).matching(identifier: "fileRow-freedoom1.wad").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "freedoom1.wad row missing")
        XCTAssertTrue(row.label.contains("Imported"), "row does not surface its status; label = '\(row.label)'")
        XCTAssertFalse(row.label.contains("Bundled"), "nothing is bundled since #505; label = '\(row.label)'")
        XCTAssertTrue(row.label.contains("Used by Freedoom Phase 1"), "row does not say who uses it; label = '\(row.label)'")
        let filesScreen = app.descendants(matching: .any).matching(identifier: "filesScreen").firstMatch
        XCTAssertFalse(filesScreen.buttons["importButton"].exists, "Files must not carry its own import button")
        XCTAssertFalse(app.navigationBars["Files"].buttons["importButton"].exists, "…nor in its toolbar")
    }

    /// At an accessibility text size a row's name is drawn with an invisible
    /// break in front of its extension, and its size and status are one text
    /// (issue #425). Neither may change what the row says: the name as it is
    /// on disk, with nothing invisible in it, and the status and users.
    @MainActor
    func testARowReadsTheSameAtAnAccessibilityTextSize() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName",
                                "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 10), "Add missing from the shelf")
        // Not `openFiles`: at this size Settings shows about three rows, and
        // a lazy list leaves the Files row out of the hierarchy until it is
        // scrolled to (docs/learnings/lazy-form-hides-rows-from-uitests.md).
        app.buttons["touchSchemeMenu"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "touchSchemePicker").firstMatch
            .waitForExistence(timeout: 5), "Settings never appeared")
        scrollTo(app.buttons["filesButton"], in: app, maxSwipes: 10)
        app.buttons["filesButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "filesScreen").firstMatch
            .waitForExistence(timeout: 5), "Files screen never appeared")

        let row = app.descendants(matching: .any).matching(identifier: "fileRow-freedoom1.wad").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "bundled freedoom1.wad row missing")
        XCTAssertTrue(row.label.contains("freedoom1.wad"), "the row does not read its file's name; label = '\(row.label)'")
        XCTAssertFalse(row.label.unicodeScalars.contains("\u{200B}"), "the row reads an invisible character; label = '\(row.label)'")
        XCTAssertTrue(row.label.contains("Imported"), "row does not surface its status; label = '\(row.label)'")
        XCTAssertTrue(row.label.contains("Used by Freedoom Phase 1"), "row does not say who uses it; label = '\(row.label)'")
    }

    /// Swipe-to-delete on a tall Files row. The assertion is that the swipe
    /// reveals a Delete action at all; the screenshot is for a human, because
    /// the *shape* of that action is what
    /// `docs/learnings/ios26-list-swipe-actions-row-height.md` is about and
    /// no assertion can see it (issue #244 re-measured it on iOS 27).
    ///
    /// This needs a tall row, so a real WAD provisioned by
    /// `Scripts/provision-test-wads.sh`, and skips without it, exactly as
    /// the DOOM2 gate in `DemoLoopReplayTests` does. Swipes the list CELL:
    /// the row's combined accessibility element does not carry the gesture.
    @MainActor
    func testSwipingATallImportedRowRevealsDelete() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 10), "Add missing from the shelf")
        openFiles(app)

        let rowID = "fileRow-SCYTHE.WAD"
        let row = app.descendants(matching: .any).matching(identifier: rowID).firstMatch
        guard row.waitForExistence(timeout: 10) else {
            throw XCTSkip("SCYTHE.WAD not provisioned into the simulator — see " +
                          "Scripts/provision-test-wads.sh. Skipping.")
        }
        scrollTo(row, in: app)
        let cell = app.cells.containing(.staticText, identifier: rowID).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "no list cell contains the SCYTHE.WAD row")
        cell.swipeLeft()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "swiping an imported row revealed no Delete action")
        Thread.sleep(forTimeInterval: 1) // let the reveal animation settle before the shot

        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "files-row-swipe-ios\(UIDevice.current.systemVersion)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Since #505 Freedoom is a file like any other, so the swipe that
    /// deletes a file deletes it too, with its game and that game's saves.
    /// With a save to lose, Files asks first: Cancel keeps everything, and
    /// Delete takes the row and puts the Get Freedoom tile, the way back,
    /// on the shelf beside the phase that is left.
    @MainActor
    func testDeletingFreedoomWithASaveAsksFirstAndTheTileOffersItBack() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_SEED_SAVE_FOR"] = "Freedoom Phase 1"
        app.launch()
        XCTAssertTrue(app.buttons["game-Freedoom Phase 2"].waitForExistence(timeout: 10), "no Freedoom on the shelf")
        XCTAssertFalse(app.buttons["getFreedoomButton"].exists, "the tile is offered although both phases are here")
        openFiles(app)

        let rowID = "fileRow-freedoom1.wad"
        let row = app.descendants(matching: .any).matching(identifier: rowID).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "freedoom1.wad row missing")
        let cell = app.cells.containing(.staticText, identifier: rowID).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "no list cell contains the freedoom1.wad row")
        let alert = app.alerts["Delete Freedoom Phase 1?"]

        cell.swipeLeft()
        let swipeDelete = app.buttons["Delete"]
        XCTAssertTrue(swipeDelete.waitForExistence(timeout: 5), "swiping the Freedoom row revealed no Delete action")
        swipeDelete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "a delete that takes a save did not ask first")
        XCTAssertTrue(alert.staticTexts["Its 1 save will be deleted too. This can't be undone."].exists,
                      "the confirmation does not say what goes with the file")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Cancel deleted the file anyway")

        cell.swipeLeft()
        XCTAssertTrue(swipeDelete.waitForExistence(timeout: 5), "the row could not be swiped again after Cancel")
        swipeDelete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the second delete did not ask")
        alert.buttons["confirmFileDelete"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "Delete left the file in Files")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "fileRow-freedoom2.wad").firstMatch.exists,
                      "the other phase went too")

        closeSettings(app)
        XCTAssertTrue(app.buttons["getFreedoomButton"].waitForExistence(timeout: 5),
                      "with one phase deleted, the shelf does not offer Freedoom back")
        XCTAssertFalse(app.buttons["playFreedoom1"].exists, "the deleted game is still on the shelf")
        XCTAssertTrue(app.buttons["game-Freedoom Phase 2"].exists, "the phase that was not deleted left the shelf")
    }
}
