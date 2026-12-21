import XCTest

/// The game page (spec §3.2) end to end on the bundled Freedoom Phase 1, so no
/// provisioned fixtures are needed.
final class GamePageTests: XCTestCase {
    @MainActor
    func testDuplicateFromABaseGameAddsATile() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()

        openGamePage(app, tile: "playFreedoom1")
        scrollTo(app.buttons["duplicateButton"], in: app)
        app.buttons["duplicateButton"].tap()

        // Duplicate pops back to the shelf, where the copy is a fresh tile.
        XCTAssertTrue(app.buttons["game-Freedoom Phase 1 copy"].waitForExistence(timeout: 5),
                      "the copy never appeared on the shelf")
        XCTAssertTrue(app.buttons["playFreedoom1"].exists, "the original is untouched")
    }

    @MainActor
    func testRenameFromThePageUpdatesTheTile() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()

        openGamePage(app, tile: "playFreedoom1")
        scrollTo(app.buttons["duplicateButton"], in: app)
        app.buttons["duplicateButton"].tap()
        openGamePage(app, tile: "game-Freedoom Phase 1 copy")

        app.buttons["gameNameButton"].tap()
        let field = renameField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "rename field never appeared")
        clearAndType(field, "Renamed Game")
        app.buttons["Save"].tap()
        returnToShelf(app)

        XCTAssertTrue(app.buttons["game-Renamed Game"].waitForExistence(timeout: 5),
                      "the tile did not pick up the new name")
    }

    @MainActor
    func testDeleteFromThePageRemovesTheTile() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()

        openGamePage(app, tile: "playFreedoom1")
        scrollTo(app.buttons["duplicateButton"], in: app)
        app.buttons["duplicateButton"].tap()
        openGamePage(app, tile: "game-Freedoom Phase 1 copy")
        scrollTo(app.buttons["deleteGameButton"], in: app)
        app.buttons["deleteGameButton"].tap()
        // Confirmation-dialog buttons surface twice in the accessibility tree
        // (docs/learnings/alert-textfield-identifiers-are-dropped.md) — `.firstMatch`
        // avoids the "multiple matching elements" ambiguity error.
        app.buttons.matching(identifier: "deleteGameAndSavesAction").firstMatch.tap()

        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 5), "did not pop to the shelf")
        XCTAssertFalse(app.buttons["game-Freedoom Phase 1 copy"].waitForExistence(timeout: 2),
                       "the deleted game is still on the shelf")
    }

    /// A page wider than it is tall puts its art beside the title and the
    /// buttons (design-system spec §8). Whether it may is decided from a
    /// measurement of the caption's widest word, taken from a hidden copy of
    /// it (issue #425), so a measurement that never arrived, or came out too
    /// wide, would stack every landscape page and nothing else would say so:
    /// the first version of that rule did exactly that to a closed iPhone
    /// Duo at the largest text size (review of pull request 435).
    @MainActor
    func testTheHeroIsSideBySideOnALandscapePhone() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let landscape = NSPredicate { _, _ in app.frame.width > app.frame.height }
        expectation(for: landscape, evaluatedWith: nil)
        waitForExpectations(timeout: 15)

        openGamePage(app, tile: "playFreedoom1")
        let title = app.buttons["gameNameButton"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the page's title is missing")
        // Stacked, the title starts at the page's leading edge, under the
        // art. Beside the art it starts past the art, which is up to half
        // the row and never less than its 96 pt floor's width.
        let beside = NSPredicate { _, _ in title.frame.minX > app.frame.width * 0.25 }
        expectation(for: beside, evaluatedWith: nil)
        waitForExpectations(timeout: 5)
        let play = app.buttons["playButton"]
        XCTAssertGreaterThan(play.frame.minX, app.frame.width * 0.25,
                             "the Play button is not beside the art; frame \(play.frame)")
    }

    /// At an accessibility text size the page builds its menu rows by hand
    /// (issue #425: the system's row is sized for a one-line value). A
    /// hand-built row has to stay the control the system's is: the same
    /// label and value for VoiceOver, a touch anywhere on the row opening
    /// the menu, and a choice from it taking effect.
    @MainActor
    func testTheMenuRowsAtAnAccessibilitySizeBehaveLikeTheSystemPicker() {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        openGamePage(app, tile: "playFreedoom1")
        // The page's own scroll view, which on an iPad is a panel beside the
        // shelf rather than the whole window (issue #519).
        let page = app.collectionViews["gamePage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the game page's scroll view is missing")
        let system = app.buttons["schemePicker"]
        scrollTo(system, in: app, swiping: page)
        let systemLabel = system.label
        let systemValue = system.value as? String
        // Where the system's row takes a touch: its frame is the row's
        // content, inset from the card's edges, and a touch in that inset
        // opens nothing (16 pt each side on iOS 27.0, 20 pt on 27.2).
        let systemFrame = system.frame
        XCTAssertTrue(systemLabel.contains("Touch layout") && systemLabel.contains("Default"),
                      "the system picker no longer reads its title and choice as its label; label '\(systemLabel)', value '\(systemValue ?? "nil")'")
        app.terminate()

        app.launchArguments += ["-UIPreferredContentSizeCategoryName",
                                "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        openGamePage(app, tile: "playFreedoom1")
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the game page's scroll view is missing")
        let row = app.buttons["schemePicker"]
        scrollTo(row, in: app, swiping: page)
        XCTAssertEqual(row.label, systemLabel, "the hand-built row is labelled differently from the system picker")
        XCTAssertEqual(row.value as? String, systemValue, "the hand-built row's value differs from the system picker's")

        // The part of the row that takes a touch is the menu's label, the
        // button inside the element that carries the identifier. That
        // element's own frame is the whole card, insets and all, and says
        // nothing about where a touch opens the menu (issue #730: a tap
        // placed by it, 18.5 pt from the card's edge, was inside a 16 pt
        // inset's content on iOS 27.0 and in the 20 pt inset on 27.2).
        let control = row.buttons.firstMatch
        XCTAssertTrue(control.exists, "the hand-built row has no button inside it to take a touch")
        // It spans the card, not just the words of the value: the system's
        // row opens from anywhere on its content. Measured against the page,
        // which is the window on a phone and a 376 pt panel on an iPad.
        XCTAssertGreaterThan(control.frame.width, page.frame.width * 0.6,
                             "only part of the row is the control; frame \(control.frame), page \(page.frame)")
        // And from edge to edge it is where the system's row is.
        XCTAssertEqual(control.frame.minX, systemFrame.minX, accuracy: 1,
                       "the hand-built row starts somewhere other than the system picker; \(control.frame), system \(systemFrame)")
        XCTAssertEqual(control.frame.maxX, systemFrame.maxX, accuracy: 1,
                       "the hand-built row ends somewhere other than the system picker; \(control.frame), system \(systemFrame)")
        // The far end of the title's line, where the row has no text at all:
        // 4 pt inside the control's trailing edge.
        control.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.2))
            .withOffset(CGVector(dx: -4, dy: 0)).tap()
        // Classic, not the default (Modern): the row already reads "Default
        // (Modern)", so choosing Modern could not show that the choice took.
        let classic = app.buttons["Classic"]
        XCTAssertTrue(classic.waitForExistence(timeout: 5), "a touch on the row's empty end did not open the menu")
        classic.tap()
        XCTAssertTrue(app.buttons["schemePicker"].waitForExistence(timeout: 5))
        let chosen = app.buttons["schemePicker"]
        let predicate = NSPredicate(format: "value CONTAINS 'Classic' OR label CONTAINS 'Classic'")
        expectation(for: predicate, evaluatedWith: chosen)
        waitForExpectations(timeout: 5)
    }

    /// The title of a game with no space in its name is drawn with invisible
    /// breaks after its underscores, so that it wraps there and is not
    /// hyphenated inside a syllable at an accessibility text size (issue
    /// #441). None of that may reach what the title says: VoiceOver, and
    /// every test that finds the title, reads "Rename" and the plain name.
    ///
    /// Where the lines end cannot be asserted here; the accessibility tree
    /// has a text's string and frame and nothing about its lines.
    @MainActor
    func testAOneTokenTitleReadsItsPlainNameAtAnAccessibilityTextSize() {
        let name = "sunlust_final_v13"
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        openGamePage(app, tile: "playFreedoom1")
        scrollTo(app.buttons["duplicateButton"], in: app)
        app.buttons["duplicateButton"].tap()
        openGamePage(app, tile: "game-Freedoom Phase 1 copy")
        app.buttons["gameNameButton"].tap()
        let field = renameField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "rename field never appeared")
        clearAndType(field, name)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["gameNameButton"].waitForExistence(timeout: 5))
        app.terminate()

        // Same store, largest text size.
        app.launchEnvironment["WADDLE_RESET_STORE"] = nil
        app.launchArguments += ["-UIPreferredContentSizeCategoryName",
                                "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let tile = app.buttons["game-\(name)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "the renamed game is not on the shelf")
        scrollTo(tile, in: app, maxSwipes: 12)
        openGamePage(app, tile: "game-\(name)")

        let title = app.buttons["gameNameButton"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the page's title is missing")
        XCTAssertEqual(title.label, "Rename \(name)")
        XCTAssertFalse(title.label.unicodeScalars.contains("\u{200B}"), "the title reads an invisible character")
        // And nothing under it reads one either: the drawn text carries its
        // own label, the plain name.
        let drawn = title.staticTexts.allElementsBoundByIndex.map(\.label) + app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'sunlust'")).allElementsBoundByIndex.map(\.label)
        for label in drawn {
            XCTAssertFalse(label.unicodeScalars.contains("\u{200B}"), "a text on the page reads an invisible character: '\(label)'")
        }
    }

    /// The page's height, and the hero art sized from it, stay the same
    /// while the navigation bar minimizes over a page scrolled under it
    /// (issue #624). On a closed iPhone Duo the bar minimizes by itself, and
    /// the safe area followed it: the page's height grew with every frame of
    /// a scroll, and the art, capped by that height, grew with it.
    ///
    /// CI has no Duo for UI tests, so `WADDLE_TEST_MINIMIZE_BAR` makes the
    /// bar minimize on this phone too: the real bar, under real drags. With
    /// the fix taken out the page's height went 724, 724.33, 725 … 778 pt
    /// on an iPhone 18 Pro (iOS 27.0), and 562 to 620 pt on a closed Duo
    /// (iOS 27.1). The art is not capped by the height on the iPhone 18 Pro
    /// at this text size, so the height itself is what is asserted; it is
    /// read from the seam's probe on the art. A size at which the art is
    /// capped could not be used: at the accessibility sizes that cap it,
    /// these drags either did not scroll the page or did not minimize the bar.
    ///
    /// Where its premise does not hold it skips, and says so: before iOS 27
    /// nothing minimizes the bar, and where the page opens as the column
    /// beside the shelf (an iPad, an open Duo, a large phone held sideways)
    /// it is not pushed under the stack's bar, and in an iPad's portrait
    /// column it fits and does not scroll. `GamePageScrollTests` checks the
    /// page's setting on every device the unit tests run on.
    @MainActor
    func testTheArtKeepsItsSizeWhileTheBarMinimizes() throws {
        guard #available(iOS 27.0, *) else {
            throw XCTSkip("no navigation bar minimizes before iOS 27, so the seam cannot make one")
        }
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_TEST_MINIMIZE_BAR"] = "1"
        app.launch()
        openGamePage(app, tile: "playFreedoom1")
        if app.buttons["panelDoneButton"].waitForExistence(timeout: 2) {
            throw XCTSkip("the page opened as the column beside the shelf, not pushed under a bar it scrolls beneath")
        }

        let page = app.collectionViews["gamePage"]
        let art = app.descendants(matching: .any).matching(identifier: "heroArtProbe").firstMatch
        let title = app.buttons["gameNameButton"]
        // The bar's own title. Minimized, the bar drops it: on an iPhone with
        // the back button, on a closed Duo while the back button stays in the
        // status column.
        let barTitle = app.navigationBars.staticTexts["Freedoom Phase 1"]
        XCTAssertTrue(art.waitForExistence(timeout: 5), "the art's probe is missing")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the page's title is missing")
        XCTAssertTrue(barTitle.waitForExistence(timeout: 5), "the bar shows no title at rest")
        sleep(1)
        let rest = art.frame
        let restHeight = try XCTUnwrap(art.value as? String, "the probe carries no height")
        let restGap = title.frame.minY - rest.maxY

        var barMinimized = false
        for step in 1...10 {
            let start = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -25)),
                        withVelocity: 25, thenHoldForDuration: 0.5)
            if !barTitle.exists || !barTitle.isHittable { barMinimized = true }
            let now = art.frame
            XCTAssertEqual(art.value as? String, restHeight,
                           "drag \(step): the page's height moved with the bar, so the art's cap did")
            XCTAssertEqual(now.height, rest.height, accuracy: 0.5,
                           "drag \(step): the art is \(now.height) pt tall, \(rest.height) at rest")
            XCTAssertEqual(now.width, rest.width, accuracy: 0.5, "drag \(step): the art's width changed")
            XCTAssertEqual(title.frame.minY - now.maxY, restGap, accuracy: 0.5,
                           "drag \(step): the title moved against the art")
        }
        XCTAssertLessThan(art.frame.minY, rest.minY - 40, "the page never scrolled, so nothing here was tested")
        XCTAssertTrue(barMinimized, "the bar never minimized, so nothing here was tested")
    }
}
