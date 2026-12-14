import XCTest

final class PlayTabTests: XCTestCase {
    /// Every art tile stays inside its grid cell. The 2026-08-21 design pass
    /// measured ~190 pt of tile in a 175 pt cell: the `scaledToFill` bitmap
    /// negotiated the tile's size past its column, every tile painted over
    /// the gap beside it, and no spacing constant could widen what was being
    /// painted over — the shelf read as having no padding at any gap value.
    /// Pure-geometry tests cannot see a rendered frame, so this measures the
    /// live accessibility hierarchy, the way `LiveDeviceOverlayLayoutTests`
    /// measures the overlay. Reintroduce image-driven sizing in
    /// `TitleArtView` and the gap and margin assertions here both fail.
    @MainActor
    func testTilesStayInsideTheirGridCells() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        let one = app.buttons["playFreedoom1"]
        XCTAssertTrue(one.waitForExistence(timeout: 10))
        // Phase 2 has no stable identifier (only Phase 1 is load-bearing for
        // launch tests), so find it by its accessibility label.
        let two = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Freedoom Phase 2'")).firstMatch
        XCTAssertTrue(two.waitForExistence(timeout: 5))

        let lhs = one.frame, rhs = two.frame
        // Same row (portrait phones and every iPad width give at least two
        // columns, pinned by ShelfHeroLayoutTests), so these are neighbours.
        XCTAssertEqual(lhs.minY, rhs.minY, accuracy: 2, "tiles are not in one row")
        // The gap must survive rendering: 20 pt by Theme; anything under 12
        // means a tile is painting over it (the defect measured 5 pt).
        XCTAssertGreaterThanOrEqual(rhs.minX - lhs.maxX, 12,
                                    "inter-tile gap collapsed: \(lhs) vs \(rhs)")
        // The leading content margin must survive too: 16 pt by ShelfView;
        // the defect left 8.5. And the two cells must be the same width.
        XCTAssertGreaterThanOrEqual(lhs.minX, 12, "leading margin collapsed: \(lhs)")
        XCTAssertEqual(lhs.width, rhs.width, accuracy: 1)
    }

    @MainActor
    func testBaseGameDetailControlsOverridePersists() {
        let app = XCUIApplication()
        app.provideFreedoom()
        // Reset so the base game starts with no override (the "Default" state).
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()

        // Open the game page and set the Controls override to CLASSIC. Classic
        // is distinct from the global default (Modern, on the new install the
        // reset makes), so a persisted Classic is unambiguous — the
        // no-override label renders as "Default (Modern)", which must NOT be
        // mistaken for a saved selection. `schemePicker` sits
        // in the page's settings section, below the header/base/files sections,
        // so it needs scrolling into view first (lazy Form — see
        // docs/learnings/lazy-form-hides-rows-from-uitests.md).
        openGamePage(app, tile: "playFreedoom1")
        let picker = app.buttons["schemePicker"]
        scrollTo(picker, in: app)
        XCTAssertTrue(picker.label.contains("Default (Modern)"),
                      "a new install's global default is not Modern; picker label = '\(picker.label)'")
        picker.tap()
        app.buttons["Classic"].tap()

        // Pop back to the shelf (the game page is pushed, not a sheet, so this
        // replaces the old drag-to-dismiss gesture) and confirm it's gone.
        returnToShelf(app)
        XCTAssertFalse(app.buttons["schemePicker"].exists, "game page did not pop as expected")

        // Reopen the page — the override must have persisted as Modern.
        openGamePage(app, tile: "playFreedoom1")
        let reopened = app.buttons["schemePicker"]
        scrollTo(reopened, in: app)
        XCTAssertTrue(reopened.label.contains("Classic") && !reopened.label.contains("Default"),
                      "scheme override did not persist across reopen; picker label = '\(reopened.label)'")
    }

    /// Add is a menu of two doors (#500): From Files… and From a Link….
    /// The link sheet refuses a plain `http` link in place, with the reason,
    /// and fetches nothing; Cancel closes it. No step here touches the
    /// network.
    /// A new install (#505): the app bundles no game, so the shelf holds the
    /// welcome card over the Get Freedoom tile, which shows the download's
    /// size before any tap (App Review guideline 4.2.3(ii)), and no Freedoom
    /// game. Nothing here taps Get, so no step touches the network.
    @MainActor
    func testANewInstallOffersFreedoomUnderTheWelcomeCard() {
        let app = XCUIApplication()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()

        let get = app.buttons["getFreedoomButton"]
        XCTAssertTrue(get.waitForExistence(timeout: 10), "a new install's shelf has no Get Freedoom tile")
        XCTAssertTrue(get.isHittable, "Get is not reachable under the welcome card")
        XCTAssertTrue(get.label.contains("24.1 MB"), "Get does not say how big the download is; label = '\(get.label)'")
        let card = app.descendants(matching: .any).matching(identifier: "welcomeCard").firstMatch
        XCTAssertTrue(card.exists, "a new install's shelf has no welcome card")
        XCTAssertTrue(app.staticTexts["Bring your own WADs, or get Freedoom below. It's free."].exists,
                      "the welcome card does not point at the Get Freedoom tile")
        XCTAssertFalse(app.buttons["playFreedoom1"].exists, "a Freedoom game is on a new install's shelf")
        XCTAssertFalse(app.buttons["game-Freedoom Phase 2"].exists, "a Freedoom game is on a new install's shelf")
        XCTAssertTrue(app.buttons["importButton"].exists, "Add missing from the shelf")
    }

    /// A new install with no network (#505): the tile looks as it does
    /// online until Get is tapped; the tap fails at once, the tile says
    /// "You're offline" and the banner says what to do, nothing is added,
    /// and Get is still there to try again. `WADDLE_TEST_NETWORK=offline`
    /// fails every request as a device with no connection does, so this is
    /// the real tap on the real download path, and it touches no network.
    @MainActor
    func testGetFreedoomOfflineSaysSoAndCanBeTriedAgain() {
        let app = XCUIApplication()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_NETWORK"] = "offline"
        app.launch()

        let get = app.buttons["getFreedoomButton"]
        XCTAssertTrue(get.waitForExistence(timeout: 10), "a new install's shelf has no Get Freedoom tile")
        let failure = app.staticTexts["getFreedoomFailure"]
        XCTAssertFalse(failure.exists, "the tile reports a failure before any tap")
        get.tap()

        XCTAssertTrue(failure.waitForExistence(timeout: 15), "an offline Get reported nothing on the tile")
        XCTAssertEqual(failure.label, "You're offline")
        let banner = app.staticTexts.containing(NSPredicate(
            format: "label CONTAINS %@", "you appear to be offline")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "no banner says why Freedoom was not downloaded")
        XCTAssertTrue(get.waitForExistence(timeout: 5), "Get is gone after a failed download")
        XCTAssertFalse(app.buttons["playFreedoom1"].exists, "a game arrived with no network")

        get.tap()
        XCTAssertTrue(failure.waitForExistence(timeout: 15), "the second tap did not try again")
        XCTAssertTrue(get.exists)
    }

    /// The shelf of a player who updated straight from a build that bundled
    /// Freedoom (#505): both games are there, with their saves, and their
    /// files are not. A game in that state says it needs a download, with
    /// the size, and never starts a session: every launch route offers the
    /// Get Freedoom download instead. Before this, a tap reached the engine,
    /// whose alert was a file path ("IWAD file '…' not found!").
    ///
    /// Offline (`WADDLE_TEST_NETWORK`), so accepting the offer runs the real
    /// download path to its failure state and touches no network.
    @MainActor
    func testAFreedoomGameWithoutItsFileOffersTheDownloadOnEveryLaunchRoute() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_FREEDOOM_FILES_MISSING"] = "1"
        app.launchEnvironment["WADDLE_TEST_NETWORK"] = "offline"
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "3"
        app.launch()

        let phase1 = app.buttons["playFreedoom1"]
        XCTAssertTrue(phase1.waitForExistence(timeout: 10), "the game left the shelf with its file")
        XCTAssertTrue(phase1.label.contains("needs a download, 24.1 MB"),
                      "the tile reads as playable; label = '\(phase1.label)'")
        XCTAssertTrue(app.buttons["getFreedoomButton"].exists, "no Get Freedoom tile beside the games")
        let offer = app.alerts["Get Freedoom?"]
        let engineExit = app.staticTexts["engineExitLabel"]

        // Route 1: the tile's tap. The offer names the size before anything
        // downloads; Cancel starts nothing.
        phase1.tap()
        XCTAssertTrue(offer.waitForExistence(timeout: 5), "tapping the game did not offer the download")
        XCTAssertTrue(offer.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "24.1 MB"))
            .firstMatch.exists, "the offer does not say how big the download is")
        offer.buttons["Cancel"].tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["getFreedoomFailure"].exists, "Cancel started a download")

        // Route 2: New Game from the other game's long-press menu.
        let phase2 = app.buttons["game-Freedoom Phase 2"]
        XCTAssertTrue(phase2.waitForExistence(timeout: 5))
        phase2.press(forDuration: 1.0)
        let newGame = app.buttons["New Game"]
        XCTAssertTrue(newGame.waitForExistence(timeout: 5), "no New Game in the tile's menu")
        newGame.tap()
        XCTAssertTrue(offer.waitForExistence(timeout: 5), "New Game did not offer the download")
        offer.buttons["Cancel"].tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))

        // Route 3: Play on the game's page.
        openGamePage(app, tile: "playFreedoom1")
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 5), "the game's page has no Play button")
        play.tap()
        XCTAssertTrue(offer.waitForExistence(timeout: 5), "Play on the game's page did not offer the download")

        // Accepting it is the Get Freedoom tile's own download, with its
        // own failure state, and the page says so itself, in the tile's
        // words, with nobody going back to the shelf for it (issue #568).
        // Play is back beside it, to offer the download again.
        offer.buttons["freedoomOfferGet"].firstMatch.tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
        let pageFailure = app.descendants(matching: .any).matching(identifier: "gamePageFreedoomFailure").firstMatch
        XCTAssertTrue(pageFailure.waitForExistence(timeout: 15),
                      "the download failed and the game's page does not say so")
        XCTAssertEqual(pageFailure.label, "You're offline")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "gamePage").firstMatch.exists,
                      "the failure was not read on the game's page")
        XCTAssertTrue(play.exists, "the page has no Play to offer the download again")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "game-page-freedoom-failed"
        shot.lifetime = .keepAlways
        add(shot)
        returnToShelf(app)
        let failure = app.staticTexts["getFreedoomFailure"]
        XCTAssertTrue(failure.waitForExistence(timeout: 15), "accepting the offer did not run the tile's download")
        XCTAssertEqual(failure.label, "You're offline")

        // No session ran on any route, and the engine never raised its own
        // alert about the file.
        XCTAssertFalse(engineExit.exists, "a session ran for a game with no file")
        XCTAssertFalse(app.alerts.firstMatch.exists, "an alert is up after the download failed")
        XCTAssertTrue(phase1.exists && phase2.exists, "a game left the shelf")
    }

    /// On a game's pushed page the offer comes back after a download has
    /// started and ended under the page: Play, Get, the download fails, Play
    /// again. The page's alert once showed a prompt handed to it when the
    /// page was pushed, which the download made stale, so the second Play
    /// showed nothing and the offer came up on the return to the shelf
    /// (review of pull request 656; the trap in
    /// `docs/learnings/an-alert-under-a-pushed-page-waits-for-the-pop.md`).
    @MainActor
    func testPlayOnAGamesPageOffersFreedoomAgainAfterAFailedDownload() throws {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_FREEDOOM_FILES_MISSING"] = "1"
        app.launchEnvironment["WADDLE_TEST_NETWORK"] = "offline"
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "3"
        app.launch()

        openGamePage(app, tile: "playFreedoom1")
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 5), "the game's page has no Play button")
        let offer = app.alerts["Get Freedoom?"]
        play.tap()
        XCTAssertTrue(offer.waitForExistence(timeout: 5), "Play on the game's page did not offer the download")
        offer.buttons["freedoomOfferGet"].firstMatch.tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))

        // The download fails at once, offline, with the page still up. While
        // it runs the page shows the download where Play was (issue #568),
        // so Play is tapped once the page says it has failed.
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "gamePageFreedoomFailure").firstMatch
            .waitForExistence(timeout: 20), "the download failed and the game's page does not say so")
        XCTAssertTrue(play.waitForExistence(timeout: 5), "Play did not come back after the download failed")
        play.tap()
        XCTAssertTrue(offer.waitForExistence(timeout: 5),
                      "Play on the game's page offered nothing after the download failed")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "gamePage").firstMatch.exists,
                      "the offer is not on the game's page")
        offer.buttons["Cancel"].tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))

        // Nothing was left waiting for the return to the shelf.
        returnToShelf(app)
        XCTAssertFalse(offer.waitForExistence(timeout: 3), "an offer came up on the shelf, detached from any tap")
        XCTAssertEqual(app.staticTexts["getFreedoomFailure"].label, "You're offline")
    }

    /// While the Get Freedoom download runs, the page of a game waiting on
    /// it shows the download where its Play was: the tile's own progress
    /// words and its Cancel, and no button that looks as if it starts a
    /// game (issue #568). Before, the page stood unchanged for the whole
    /// download, with a Play that did nothing.
    ///
    /// The download is held in its downloading state by the tile's own seam
    /// (`WADDLE_TEST_GET_FREEDOOM`), so nothing is fetched. A game that is
    /// not waiting on the download keeps its Play whatever the tile does:
    /// `testPlayOnAGamesPageSaysAFileIsMissingOnThePage` and the rest of
    /// the suite open pages with no download in sight.
    @MainActor
    func testAGamesPageShowsTheFreedoomDownloadWhereItsPlayWas() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_FREEDOOM_FILES_MISSING"] = "1"
        app.launchEnvironment["WADDLE_TEST_GET_FREEDOOM"] = "downloading"
        app.launch()

        openGamePage(app, tile: "playFreedoom1")
        let status = app.descendants(matching: .any).matching(identifier: "gamePageFreedoomStatus").firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5), "the page does not show that Freedoom is downloading")
        XCTAssertEqual(status.label, "Freedoom, downloading, 10.2 MB of 24.1 MB")
        let cancel = app.buttons["gamePageFreedoomCancel"]
        XCTAssertTrue(cancel.exists, "the page's download has no Cancel")
        XCTAssertEqual(cancel.label, "Cancel Download")
        XCTAssertFalse(app.buttons["playButton"].exists, "Play is still on the page while Freedoom downloads")
        XCTAssertFalse(app.buttons["continueButton"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "game-page-freedoom-downloading"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// What the shelf draws follows the files when they arrive, with nobody
    /// touching it: the "Needs download" badges go, the labels stop saying
    /// it, and the Get Freedoom tile leaves. After a real download the tile
    /// kept its badge (and blank art) through a whole session, although its
    /// label was right and the game played (#505's second review); the test
    /// before this one runs offline, so its files never arrive, and could
    /// not see that. Here they come back by themselves a few seconds after
    /// launch (`WADDLE_TEST_FREEDOOM_FILES_RETURN_AFTER`), through the store
    /// and the rows as a download's import does, with no network.
    @MainActor
    func testTheNeedsDownloadBadgeGoesWhenTheFilesArrive() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_FREEDOOM_FILES_MISSING"] = "1"
        app.launchEnvironment["WADDLE_TEST_FREEDOOM_FILES_RETURN_AFTER"] = "12"
        app.launch()

        let phase1 = app.buttons["playFreedoom1"]
        XCTAssertTrue(phase1.waitForExistence(timeout: 10))
        let badges = app.descendants(matching: .any).matching(identifier: "needsDownloadBadge")
        XCTAssertEqual(badges.count, 2, "precondition: both games are drawn as needing the download")
        XCTAssertTrue(phase1.label.contains("needs a download"), "precondition; label = '\(phase1.label)'")
        XCTAssertTrue(app.buttons["getFreedoomButton"].exists, "precondition: the Get Freedoom tile is offered")

        XCTAssertTrue(badges.firstMatch.waitForNonExistence(timeout: 30),
                      "the files came back and a tile still draws \"Needs download\"")
        XCTAssertEqual(badges.count, 0)
        XCTAssertFalse(app.staticTexts["Needs download · 24.1 MB"].exists)
        XCTAssertFalse(phase1.label.contains("needs a download"), "label = '\(phase1.label)'")
        XCTAssertTrue(app.buttons["getFreedoomButton"].waitForNonExistence(timeout: 5),
                      "Freedoom is here and the tile still offers it")
    }

    /// Play on a game's page, when a file of the game is missing, says so
    /// on the page. The alert used to hang on the shelf alone, which does
    /// not show it from under a pushed page: Play did nothing visible, and
    /// the alert then appeared when the player went back, detached from the
    /// tap (#505's second review; it predates that pull request).
    @MainActor
    func testPlayOnAGamesPageSaysAFileIsMissingOnThePage() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_BROKEN_GAME"] = "1"
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "3"
        app.launch()

        XCTAssertTrue(app.buttons["game-Broken"].waitForExistence(timeout: 10), "the seam's game is not on the shelf")
        openGamePage(app, tile: "game-Broken")
        let play = app.buttons["playButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 5), "the game's page has no Play button")
        play.tap()

        let missing = app.alerts.staticTexts["A file in this game is missing from the library."]
        XCTAssertTrue(missing.waitForExistence(timeout: 5), "Play on the page said nothing")
        XCTAssertTrue(app.buttons["playButton"].exists, "the alert came up somewhere other than the page")
        XCTAssertFalse(app.alerts["Get Freedoom?"].exists, "a file no download brings back offered the download")
        app.alerts.buttons["OK"].firstMatch.tap()
        XCTAssertTrue(missing.waitForNonExistence(timeout: 5))

        returnToShelf(app)
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "the alert came up again on the shelf")
        // The exit label shows for a launch that could not start, too: what
        // must not be there is a session's clean exit.
        XCTAssertNotEqual(labelIfPresent(app.staticTexts["engineExitLabel"]), "Engine exited: 0",
                          "a session ran for a game with a missing file")
    }

    @MainActor
    func testAddFromALinkRefusesAPlainHTTPLink() {
        let app = XCUIApplication()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        let add = app.buttons["importButton"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "Add missing from the shelf")
        add.tap()
        XCTAssertTrue(app.buttons["importFromFiles"].waitForExistence(timeout: 5), "Add's menu has no From Files…")
        let fromLink = app.buttons["importFromLink"]
        XCTAssertTrue(fromLink.waitForExistence(timeout: 5), "Add's menu has no From a Link…")
        fromLink.tap()

        let field = app.textFields["linkImportField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the link sheet never opened")
        field.tap()
        field.typeText("http://example.com/map.wad")
        app.buttons["linkImportDownload"].tap()

        let error = app.staticTexts["linkImportError"]
        XCTAssertTrue(error.waitForExistence(timeout: 5), "a plain http link was not refused")
        XCTAssertTrue(error.label.contains("https://"), "the refusal does not say what to do; label = '\(error.label)'")
        XCTAssertFalse(app.buttons["linkImportCancel"].exists, "a refused link started a download")

        app.navigationBars["Add From a Link"].buttons["Cancel"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Cancel did not close the link sheet")
    }
}
