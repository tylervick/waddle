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
        // The list itself is dragged, not the app: on an iPad Settings is a
        // column at the window's right, and a swipe from the window's centre
        // scrolls the shelf beside it (run 52039523248). By slow drags, so
        // the row is not thrown under the navigation bar (run 52067405440).
        dragIntoView(app.buttons["filesButton"], in: app, dragging: app.collectionViews["settingsList"])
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
        dragSwipeActionsOpen(on: cell)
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

        dragSwipeActionsOpen(on: cell)
        let swipeDelete = app.buttons["Delete"]
        XCTAssertTrue(swipeDelete.waitForExistence(timeout: 5), "swiping the Freedoom row revealed no Delete action")
        swipeDelete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "a delete that takes a save did not ask first")
        XCTAssertTrue(alert.staticTexts["Its 1 save will be deleted too. This can't be undone."].exists,
                      "the confirmation does not say what goes with the file")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Cancel deleted the file anyway")

        dragSwipeActionsOpen(on: cell)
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

    // MARK: SoundFonts (#610)

    /// Launches with two SoundFonts the test writes (`SoundFontFixture`) and
    /// `device` saved as the engine's MIDI device, and opens Files.
    @MainActor
    private func launchWithSoundFonts(_ names: [String], saving device: String) throws -> XCUIApplication {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("files-soundfonts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        for name in names { try SoundFontFixture.write(to: dir.appendingPathComponent(name)) }
        do {
            // woof.cfg and the SoundFont folder outlive the class: leave
            // SONiVOX saved and the folder empty (the reset clears it), or a
            // later class's game would play a missing SoundFont and post a
            // notice, and its Files screen would list ours.
            addTeardownBlock {
                // Since #505 a reset store is empty: provide Freedoom, as
                // the other classes' launches leave it.
                EngineSessionControl.endIfRunning()
                let cleanup = XCUIApplication()
                cleanup.provideFreedoom()
                cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
                cleanup.launchEnvironment["WADDLE_TEST_SAVED_MIDI_PLAYER"] = "SONiVOX EAS Wavetable"
                cleanup.launch()
                cleanup.terminate()
            }
        }
        let app = XCUIApplication()
        // The app bundles no Freedoom since #505; the Base games group the
        // tests look for comes from the runner's copy.
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_SOUNDFONT_DIR"] = dir.path
        app.launchEnvironment["WADDLE_TEST_SAVED_MIDI_PLAYER"] = device
        app.launch()
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 10), "Add missing from the shelf")
        openFiles(app)
        return app
    }

    @MainActor
    private func soundFontRow(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "fileRow-\(name)").firstMatch
    }

    @MainActor
    private func swipeToDelete(_ app: XCUIApplication, _ name: String) {
        let row = soundFontRow(app, name)
        scrollTo(row, in: app)
        let cell = app.cells.containing(.staticText, identifier: "fileRow-\(name)").firstMatch
        let target = cell.waitForExistence(timeout: 5) ? cell : row
        dragSwipeActionsOpen(on: target)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "swiping \(name) revealed no Delete action")
        delete.tap()
    }

    /// The group lists each SoundFont with its size, and says they are not
    /// in device backups.
    @MainActor
    func testSoundFontsAreListedWithTheirSizes() throws {
        let app = try launchWithSoundFonts(["Alpha.sf2", "Beta.sf3"], saving: "SONiVOX EAS Wavetable")
        let alpha = soundFontRow(app, "Alpha.sf2")
        scrollTo(alpha, in: app)
        XCTAssertTrue(alpha.waitForExistence(timeout: 5), "no SoundFont row")
        XCTAssertTrue(app.staticTexts["SoundFonts"].exists, "no SoundFonts header")
        XCTAssertNotNil(alpha.label.range(of: #"\d+(\.\d+)? (bytes|[kKMG]B)"#, options: .regularExpression),
                        "the row has no size; label = '\(alpha.label)'")
        XCTAssertFalse(alpha.label.contains("Plays the music"), "label = '\(alpha.label)'")
        XCTAssertTrue(soundFontRow(app, "Beta.sf3").exists)
        let footer = app.descendants(matching: .any).matching(identifier: "soundFontsFooter").firstMatch
        scrollTo(footer, in: app)
        XCTAssertEqual(footer.label, "SoundFonts are not included in device backups.")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "files-soundfonts-group"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A SoundFont that does not play the music goes at once, as a WAD does.
    @MainActor
    func testDeletingASoundFontThatIsNotChosenAsksNothing() throws {
        let app = try launchWithSoundFonts(["Alpha.sf2", "Beta.sf3"], saving: "FluidSynth: Alpha.sf2")
        swipeToDelete(app, "Beta.sf3")
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "deleting Beta asked something")
        XCTAssertTrue(soundFontRow(app, "Beta.sf3").waitForNonExistence(timeout: 5), "Beta.sf3 is still listed")
        XCTAssertTrue(soundFontRow(app, "Alpha.sf2").exists)
    }

    /// The SoundFont that plays the music says so, asks first, and after the
    /// delete is gone from the list (the config side is in
    /// `SoundFontFilesTests`).
    @MainActor
    func testDeletingTheChosenSoundFontSaysMusicReturnsToSONiVOX() throws {
        let app = try launchWithSoundFonts(["Alpha.sf2"], saving: "FluidSynth: Alpha.sf2")
        let alpha = soundFontRow(app, "Alpha.sf2")
        scrollTo(alpha, in: app)
        XCTAssertTrue(alpha.label.contains("Plays the music"), "label = '\(alpha.label)'")
        swipeToDelete(app, "Alpha.sf2")
        let alert = app.alerts["Delete the SoundFont that plays the music?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "no confirmation before deleting the chosen SoundFont")
        XCTAssertTrue(alert.staticTexts["Music uses this SoundFont. After deleting it, music plays with SONiVOX, or with a game's own SoundFont if it brings one."].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "files-delete-chosen-soundfont"
        shot.lifetime = .keepAlways
        add(shot)
        alert.buttons["Delete"].tap()
        XCTAssertTrue(alpha.waitForNonExistence(timeout: 5), "the chosen SoundFont is still listed")
        XCTAssertFalse(app.staticTexts["SoundFonts"].exists, "an empty SoundFonts header stayed")
    }

    /// No SoundFonts, no group.
    @MainActor
    func testThereIsNoSoundFontGroupWithoutSoundFonts() throws {
        let app = try launchWithSoundFonts([], saving: "SONiVOX EAS Wavetable")
        XCTAssertTrue(app.staticTexts["Base games"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["SoundFonts"].exists, "a SoundFonts header with nothing under it")
    }
}
