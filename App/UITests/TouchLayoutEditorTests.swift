import XCTest

/// End to end for issue #115: a button dragged in the layout editor is where
/// the player left it in the next engine session, after the app has been
/// relaunched; Reset All puts it back. The editor and the session overlay share
/// `TouchOverlayLayout`, so the in-game frame is compared against the frame
/// the editor showed after the drag, not against a number.
final class TouchLayoutEditorTests: XCTestCase {

    /// Everything this test persists is wiped before it starts and after it
    /// ends, so a failure mid-way cannot leave a moved FIRE button for the
    /// rest of the suite.
    ///
    /// Portrait is set, not assumed (issue #382). The simulator keeps whatever
    /// orientation the last test left, and on a landscape phone the Edit
    /// Layout row is below the fold of Control Feel's lazy `Form`, so it is
    /// absent from the hierarchy and `openLayoutEditor` fails on it.
    private func launchClean(arguments: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchArguments += arguments
        app.launch()
        return app
    }

    @MainActor
    private func openLayoutEditor(_ app: XCUIApplication) {
        let gear = app.buttons["touchSchemeMenu"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10), "gear missing from the shelf")
        gear.tap()
        let controlFeel = app.buttons["controlFeelButton"]
        // Below the fold on a closed iPhone Duo at an accessibility size.
        for _ in 0..<8 where !controlFeel.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(controlFeel.waitForExistence(timeout: 10), "Control Feel row missing")
        controlFeel.tap()
        let edit = app.buttons["editLayoutButton"]
        // Control Feel's form is lazy, and at an accessibility text size
        // the row is below what it has built: scroll until it is there.
        for _ in 0..<8 where !edit.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "Edit Layout button missing from Control Feel")
        edit.tap()
        XCTAssertTrue(app.buttons["layoutEditor.fireButton"].waitForExistence(timeout: 10),
                      "the layout editor never showed FIRE")
    }

    /// Moves a slider to `position` (0 to 1 along its track) and returns once
    /// the slider itself says it is there: exactly, at either end, and within
    /// a tenth of the track anywhere between.
    ///
    /// A drag is tried, the slider is read, and the drag is repeated from
    /// where the thumb stopped until the reading is right. One drag aimed at
    /// the spot is not enough, held at its end or not: on the iOS 27
    /// simulator the thumb does not travel the distance the touch does. The
    /// same 60 pt drag moved it 22 pt, 59 pt or 93 pt depending on nothing
    /// but the speed of the touch, and how fast a synthesized touch arrives
    /// is the runner's load. A drag from FIRE's default to the track's end
    /// needs the thumb to travel 0.87 of the touch; on `main`'s iPad leg it
    /// travelled 0.75 and FIRE stopped at 149 of 160, with the touch held on
    /// the end of the track the whole time (run 48951260817).
    ///
    /// So an end is aimed past, by half the track where the window has the
    /// room: the thumb stops at the end however much further the touch goes.
    /// And nothing is believed until it is read back
    /// (docs/learnings/xcuitest-slider-drag-distance-is-not-thumb-travel.md).
    ///
    /// Returns how many drags it made, which is how many times the slider
    /// was touched.
    @MainActor
    @discardableResult
    private func slide(_ slider: XCUIElement, to position: CGFloat,
                       file: StaticString = #filePath, line: UInt = #line) -> Int {
        let app = XCUIApplication()
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let atAnEnd = position <= 0 || position >= 1
        let tolerance: CGFloat = atAnEnd ? 0.001 : 0.1
        var readings: [CGFloat] = []
        for _ in 0..<8 {
            let now = settledPosition(of: slider)
            readings.append(now)
            if abs(now - position) <= tolerance { return readings.count - 1 }

            let frame = slider.frame, window = app.frame
            // The thumb's centre stops half a thumb short of each end of the
            // frame, and a drag begun on the frame's very edge, where
            // position 1 is, closed the editor instead of moving the thumb.
            // Half the frame's height is near enough to half a thumb.
            let inset = min(frame.height, frame.width) / 2
            let travel = frame.width - 2 * inset
            let thumb = frame.minX + inset + now * travel
            var target = thumb + (position - now) * travel
            if position >= 1 { target = min(frame.maxX + frame.width / 2, window.maxX - 2) }
            if position <= 0 { target = max(frame.minX - frame.width / 2, window.minX + 2) }
            origin.withOffset(CGVector(dx: thumb, dy: frame.midY))
                .press(forDuration: 0.25, thenDragTo: origin.withOffset(CGVector(dx: target, dy: frame.midY)))
        }
        let last = settledPosition(of: slider)
        if abs(last - position) <= tolerance { return readings.count }
        XCTFail("the slider never reached \(position): it read \(readings + [last]) after each of eight drags",
                file: file, line: line)
        return readings.count
    }

    /// Opens the layouts menu (issue #677), does `work` in it, and closes
    /// it by a tap outside.
    @MainActor
    private func inLayoutsMenu(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line,
                               _ work: () -> Void) {
        let toggle = app.switches["layoutEditorSameToggle"]
        app.buttons["layoutEditorLayoutsButton"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the layouts menu did not open", file: file, line: line)
        work()
        app.buttons["layoutEditorLayoutsButton"].tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 5), "the layouts menu stayed up", file: file, line: line)
    }

    /// Reset All, in the layouts menu.
    @MainActor
    private func resetAll(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        inLayoutsMenu(app, file: file, line: line) { app.buttons["layoutEditorResetAllButton"].tap() }
    }

    /// Switches Same in Every Shape off, so that a change is made in the
    /// layout on screen and in no other.
    @MainActor
    private func keepLayoutsApart(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        inLayoutsMenu(app, file: file, line: line) {
            let toggle = app.switches["layoutEditorSameToggle"]
            XCTAssertEqual(toggle.value as? String, "1", "the layouts start kept apart", file: file, line: line)
            toggle.switches.firstMatch.tap()
            XCTAssertEqual(toggle.value as? String, "0", "the switch did not go off", file: file, line: line)
        }
    }

    /// Leaves the editor by its X and says yes to losing the changes.
    @MainActor
    private func discard(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["layoutEditorCancelButton"].tap()
        let discard = app.alerts.buttons["Discard"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "closing with changes did not ask", file: file, line: line)
        discard.tap()
    }

    /// The same where the test has not kept count of what it changed.
    @MainActor
    private func discardIfAsked(in app: XCUIApplication) {
        app.buttons["layoutEditorCancelButton"].tap()
        let discard = app.alerts.buttons["Discard"].firstMatch
        if discard.waitForExistence(timeout: 2) { discard.tap() }
    }

    /// What the layouts button says is on screen, held upright and
    /// sideways: a phone's and an iPad's words, or a closed iPhone Duo's.
    private let uprightNames = ["Layouts, Portrait", "Layouts, Closed"]
    private let sidewaysNames = ["Layouts, Landscape", "Layouts, Closed, turned"]

    /// The slider's position once two readings in a row agree. The thumb
    /// goes on moving for a moment after a touch lifts (on that run, from
    /// 163% to 177% over 0.4 s), and a reading taken while it does is not
    /// where the slider ends up.
    @MainActor
    private func settledPosition(of slider: XCUIElement) -> CGFloat {
        var last = slider.normalizedSliderPosition
        for _ in 0..<20 {
            let next = slider.normalizedSliderPosition
            if next == last { return next }
            last = next
        }
        return last
    }

    @MainActor
    func testDraggedButtonSurvivesRelaunchAndResetRestoresIt() throws {
        var app = launchClean()
        addTeardownBlock {
            // Wipe the persisted layout whatever happened above.
            EngineSessionControl.endIfRunning()
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }

        openLayoutEditor(app)
        let editorFire = app.buttons["layoutEditor.fireButton"]
        let before = editorFire.frame

        // Drag FIRE up and to the left by a distance no layout jitter could
        // explain. Coordinates, not the element: the editor's buttons pass
        // touches to the canvas underneath, which owns the drag.
        let from = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: before.midX, dy: before.midY))
        let to = from.withOffset(CGVector(dx: -120, dy: -160))
        from.press(forDuration: 0.3, thenDragTo: to)

        let after = editorFire.frame
        XCTAssertEqual(after.midX, before.midX - 120, accuracy: 24, "FIRE did not follow the drag horizontally")
        XCTAssertEqual(after.midY, before.midY - 160, accuracy: 24, "FIRE did not follow the drag vertically")

        app.buttons["layoutEditorDoneButton"].tap()
        XCTAssertTrue(app.buttons["controlFeelDoneButton"].waitForExistence(timeout: 5))
        app.buttons["controlFeelDoneButton"].tap()

        // Relaunch (no reset) and start a session: the overlay installs with
        // the persisted layout.
        app.terminate()
        app = XCUIApplication()
        app.provideFreedoom(keepingStore: true)
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "12"
        app.holdAutoquit()
        app.launchEnvironment["WADDLE_FORCE_TOUCH_OVERLAY"] = "1"
        app.launch()
        let play = app.buttons["playFreedoom1"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.tap()
        let fire = app.buttons["fireButton"]
        XCTAssertTrue(fire.waitForExistence(timeout: 20), "overlay never installed")
        let inGame = fire.frame
        XCTAssertEqual(inGame.midX, after.midX, accuracy: 24,
                       "in-game FIRE is not where the editor left it: \(inGame) vs \(after)")
        XCTAssertEqual(inGame.midY, after.midY, accuracy: 24,
                       "in-game FIRE is not where the editor left it: \(inGame) vs \(after)")
        XCTAssertGreaterThan(hypot(inGame.midX - before.midX, inGame.midY - before.midY), 80,
                             "in-game FIRE is still at its default position")
        releaseAutoquit()
        let exit = app.staticTexts["engineExitLabel"]
        XCTAssertTrue(exit.waitForExistence(timeout: 90), "session did not end")

        // Reset All in the editor restores the default position, live.
        openLayoutEditor(app)
        let movedStill = editorFire.frame
        XCTAssertEqual(movedStill.midX, after.midX, accuracy: 24, "the editor forgot the saved layout")
        resetAll(in: app)
        let restored = editorFire.frame
        XCTAssertEqual(restored.midX, before.midX, accuracy: 24, "Reset did not restore FIRE horizontally")
        XCTAssertEqual(restored.midY, before.midY, accuracy: 24, "Reset did not restore FIRE vertically")
        app.buttons["layoutEditorDoneButton"].tap()
    }

    /// The X discards the drag, once the player has said so: the next
    /// editor opening shows the saved layout, not the abandoned one. With
    /// nothing changed it asks nothing.
    @MainActor
    func testCancelDiscardsTheDrag() throws {
        let app = launchClean()
        addTeardownBlock {
            EngineSessionControl.endIfRunning()
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }
        openLayoutEditor(app)
        let editorUse = app.buttons["layoutEditor.useButton"]
        let before = editorUse.frame
        let from = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: before.midX, dy: before.midY))
        from.press(forDuration: 0.3, thenDragTo: from.withOffset(CGVector(dx: -100, dy: -120)))
        let moved = editorUse.frame
        XCTAssertLessThan(moved.midY, before.midY - 60, "USE did not move in the editor")

        // Keep Editing keeps it all.
        app.buttons["layoutEditorCancelButton"].tap()
        let keep = app.alerts.buttons["Keep Editing"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "closing with changes did not ask")
        attachScreenshot(named: "editor-leaving")
        keep.tap()
        XCTAssertTrue(keep.waitForNonExistence(timeout: 5))
        XCTAssertEqual(editorUse.frame.midY, moved.midY, accuracy: 0.5, "Keep Editing lost the drag")

        discard(in: app)

        XCTAssertTrue(app.buttons["editLayoutButton"].waitForExistence(timeout: 5))
        app.buttons["editLayoutButton"].tap()
        XCTAssertTrue(editorUse.waitForExistence(timeout: 10))
        XCTAssertEqual(editorUse.frame.midX, before.midX, accuracy: 4, "Cancel kept the abandoned drag")
        XCTAssertEqual(editorUse.frame.midY, before.midY, accuracy: 4, "Cancel kept the abandoned drag")
        app.buttons["layoutEditorCancelButton"].tap()
    }

    /// End to end for issue #647: a button resized in the editor is that
    /// size in the next session after a relaunch, is pressed by a touch
    /// inside its new circle and not by one outside it, and Reset puts the
    /// size back. FIRE is made as big as the slider goes and USE as small.
    ///
    /// The in-game frames are compared with the frames the editor showed,
    /// not with numbers: the two share `TouchOverlayLayout`, and its scale
    /// differs by device. The press is read from the post-session counter
    /// `testCornerTapMissesCircularButton` reads, for its reason: the
    /// overlay is gone by the time anything can be asked.
    @MainActor
    func testResizedButtonsSurviveRelaunchAndAreHitAtTheirNewSize() throws {
        var app = launchClean()
        addTeardownBlock {
            EngineSessionControl.endIfRunning()
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }

        openLayoutEditor(app)
        let editorFire = app.buttons["layoutEditor.fireButton"]
        let editorUse = app.buttons["layoutEditor.useButton"]
        let slider = app.sliders["layoutEditorSizeSlider"]
        let fireBefore = editorFire.frame
        let useBefore = editorUse.frame
        XCTAssertFalse(slider.exists, "a size slider with no button selected")

        // Out of the corner first, so that FIRE at full size has room and
        // covers nothing. The drag selects it, which brings up the slider.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: fireBefore.midX, dy: fireBefore.midY))
        // In FIRE's own widths, not points: the controls and the gaps
        // between them scale with the screen, and a phone's distance leaves
        // an iPad's FIRE on top of the weapon buttons.
        from.press(forDuration: 0.3, thenDragTo: from.withOffset(
            CGVector(dx: -1.5 * fireBefore.width, dy: -2.8 * fireBefore.width)))
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "dragging FIRE did not offer its size")
        slide(slider, to: 1)

        let fireAfter = editorFire.frame
        let range = (min: 44.0, max: 160.0), base = (fire: 84.0, use: 64.0)
        XCTAssertEqual(fireAfter.width / fireBefore.width, range.max / base.fire, accuracy: 0.08,
                       "FIRE is not at the largest size: \(fireAfter) from \(fireBefore)")
        XCTAssertEqual(fireAfter.width, fireAfter.height, accuracy: 0.5)

        // A tap selects USE where it stands, and the slider is now USE's.
        origin.withOffset(CGVector(dx: useBefore.midX, dy: useBefore.midY)).tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slide(slider, to: 0)
        let useAfter = editorUse.frame
        // The smallest size is the range's, scaled as the default is, and
        // never under 44 pt on screen: on a phone narrower than the layout's
        // reference device the scale is below 1 and the floor is what shows.
        let smallest = max(useBefore.width * range.min / base.use, 44)
        XCTAssertEqual(useAfter.width, smallest, accuracy: 2,
                       "USE is not at the smallest size: \(useAfter) from \(useBefore)")
        // How far that is depends on the screen, so the least that counts as
        // shrinking is half of it and not a number of points. A closed
        // iPhone Duo draws USE at 47.2 pt and stops it at 44.2: the 3 pt
        // between them is all the shrinking there is, and "by more than
        // 8 pt" failed there on an app that was right (issue #674).
        let room = useBefore.width - smallest
        XCTAssertGreaterThan(room, 2, "USE has no room to shrink on this screen, so this proves nothing: "
                             + "\(useBefore) with a smallest size of \(smallest)")
        XCTAssertLessThan(useAfter.width, useBefore.width - room / 2,
                          "USE did not shrink: \(useAfter) from \(useBefore)")
        XCTAssertEqual(editorFire.frame.width, fireAfter.width, accuracy: 0.5,
                       "resizing USE changed FIRE")

        // A button that is drawn under 44 pt untouched, as the 48 pt ones
        // are on a phone, does not grow when its slider is taken to the
        // bottom (review of #648: it went from 42.7 pt to 44 pt and read
        // 92%). On an iPad it starts over 44 pt and shrinks.
        let editorWeaponPrev = app.buttons["layoutEditor.weaponPrevButton"]
        let prevBefore = editorWeaponPrev.frame
        origin.withOffset(CGVector(dx: prevBefore.midX, dy: prevBefore.midY)).tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        // Up first: 48 is near the bottom of the slider already (3% along
        // on an iPad), and the way down has to be far enough to show that
        // this slider is this button's.
        slide(slider, to: 0.5)
        XCTAssertGreaterThan(editorWeaponPrev.frame.width, prevBefore.width + 8,
                             "the slider is not the previous-weapon button's")
        slide(slider, to: 0)
        let prevAfter = editorWeaponPrev.frame
        XCTAssertLessThanOrEqual(prevAfter.width, prevBefore.width + 0.01,
                                 "sliding to the smallest size made the button bigger: \(prevBefore) to \(prevAfter)")
        XCTAssertEqual(prevAfter.width, min(prevBefore.width, max(prevBefore.width * range.min / 48, 44)),
                       accuracy: 0.5, "the previous-weapon button is not at the smallest size")
        if prevBefore.width < 44 {
            XCTAssertEqual(slider.value as? String, "100 percent", "the card does not say what is drawn")
        }

        // Back to USE, so the screenshot shows the one that was shrunk.
        origin.withOffset(CGVector(dx: useAfter.midX, dy: useAfter.midY)).tap()
        let editorWeaponNext = app.buttons["layoutEditor.weaponNextButton"].frame
        attachScreenshot(named: "editor-mid-resize")

        app.buttons["layoutEditorDoneButton"].tap()
        XCTAssertTrue(app.buttons["controlFeelDoneButton"].waitForExistence(timeout: 5))
        app.buttons["controlFeelDoneButton"].tap()

        // Relaunch (no reset) and start a session.
        app.terminate()
        app = XCUIApplication()
        app.provideFreedoom(keepingStore: true)
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "14"
        app.holdAutoquit()
        app.launchEnvironment["WADDLE_DEBUG_INPUT_COUNTS"] = "1"
        app.launchEnvironment["WADDLE_FORCE_TOUCH_OVERLAY"] = "1"
        app.launch()
        let play = app.buttons["playFreedoom1"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.tap()
        let fire = app.buttons["fireButton"]
        XCTAssertTrue(fire.waitForExistence(timeout: 20), "overlay never installed")
        let inGameFire = fire.frame
        let inGameUse = app.buttons["useButton"].frame
        // The session's scale is not always the editor's: on an iPad the
        // session hides the status bar the editor's window keeps, so its
        // safe area is taller and every control, resized or not, comes out
        // a few percent bigger (246.7 pt against 240.9 for FIRE on a 13"
        // iPad). A button nobody resized measures that difference, and the
        // resized ones must differ by exactly it. On a phone it is 1.
        let sessionScale = app.buttons["weaponNextButton"].frame.width / editorWeaponNext.width
        XCTAssertEqual(sessionScale, 1, accuracy: 0.06, "the session and the editor disagree about scale")
        XCTAssertEqual(inGameFire.width, fireAfter.width * sessionScale, accuracy: 1,
                       "in-game FIRE is not the size the editor showed: \(inGameFire) vs \(fireAfter)")
        XCTAssertEqual(inGameFire.height, inGameFire.width, accuracy: 0.5)
        XCTAssertEqual(inGameFire.midX, fireAfter.midX, accuracy: 24)
        XCTAssertEqual(inGameFire.midY, fireAfter.midY, accuracy: 24)
        XCTAssertEqual(inGameUse.width, max(useAfter.width * sessionScale, 44), accuracy: 1,
                       "in-game USE is not the size the editor showed: \(inGameUse) vs \(useAfter)")
        XCTAssertGreaterThan(inGameFire.width, fireBefore.width * 1.5, "in-game FIRE is not enlarged")
        XCTAssertLessThan(inGameUse.width, (useBefore.width - room / 2) * sessionScale,
                          "in-game USE is not shrunk: \(inGameUse) from \(useBefore)")
        attachScreenshot(named: "play-fire-enlarged-use-shrunk")

        // The hit area is the size shown. Two taps on FIRE, one press:
        // (0.5, 0.15) is 0.7 of the new radius from the centre, inside the
        // circle drawn now and outside the one FIRE had at its default
        // size (0.525 of the new radius); (0.08, 0.08) is the corner of the
        // square frame, outside the circle at any size.
        XCTAssertGreaterThan(inGameFire.width * 0.35, fireBefore.width / 2 + 4,
                             "the first tap would have pressed FIRE at its default size too")
        fire.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        fire.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.08)).tap()

        releaseAutoquit()
        let exit = app.staticTexts["engineExitLabel"]
        XCTAssertTrue(exit.waitForExistence(timeout: 90), "session did not end")
        let pressLabel = app.staticTexts["buttonPressCountLabel"]
        XCTAssertTrue(pressLabel.waitForExistence(timeout: 5), "no overlay-button press telemetry")
        let presses = Int(pressLabel.label.replacingOccurrences(of: "buttonPresses: ", with: "")) ?? -1
        XCTAssertEqual(presses, 1, "expected the tap inside the enlarged circle to press FIRE and the "
                       + "corner tap to miss, got \(presses) presses")

        // The editor still has the sizes, and Reset returns them, live.
        openLayoutEditor(app)
        XCTAssertEqual(editorFire.frame.width, fireAfter.width, accuracy: 1, "the editor forgot FIRE's size")
        XCTAssertEqual(editorUse.frame.width, useAfter.width, accuracy: 1, "the editor forgot USE's size")
        resetAll(in: app)
        XCTAssertEqual(editorFire.frame.width, fireBefore.width, accuracy: 0.5, "Reset did not restore FIRE's size")
        XCTAssertEqual(editorUse.frame.width, useBefore.width, accuracy: 0.5, "Reset did not restore USE's size")
        XCTAssertEqual(editorFire.frame.midX, fireBefore.midX, accuracy: 4, "Reset did not restore FIRE's place")
        app.buttons["layoutEditorDoneButton"].tap()
    }

    /// Issue #678: a tap on a button opens its card beside it, and the card
    /// is where it is changed. The card is off the button before its slider
    /// is touched and after it has been taken to the end, the size grows
    /// where the button stands, each touch of the slider is one step, the
    /// arrows go on to the next button, and Reset puts one button back.
    @MainActor
    func testTheCardChangesTheButtonItStandsBeside() throws {
        let app = launchClean()
        addTeardownBlock {
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }
        openLayoutEditor(app)
        let editorFire = app.buttons["layoutEditor.fireButton"]
        let name = app.staticTexts["layoutEditorCardName"]
        let slider = app.sliders["layoutEditorSizeSlider"]
        let undo = app.buttons["layoutEditorUndoButton"]
        let reset = app.buttons["layoutEditorCardReset"]
        let before = editorFire.frame
        attachScreenshot(named: "editor-1-at-rest")
        XCTAssertFalse(name.exists, "a card with nothing selected")

        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: before.midX, dy: before.midY)).tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5), "a tap on FIRE opened no card")
        XCTAssertEqual(name.label, "Fire")
        XCTAssertFalse(undo.isEnabled, "choosing a button is a step")
        XCTAssertFalse(reset.isEnabled, "Reset is offered for a button nothing has been done to")
        func cardIsClear(of frame: CGRect, _ when: String) {
            for part in [name.frame, slider.frame, reset.frame] {
                XCTAssertFalse(part.intersects(frame), "the card is over FIRE \(when): \(part) on \(frame)")
            }
        }
        cardIsClear(of: before, "when it opens")
        attachScreenshot(named: "editor-2-selected")

        let touches = slide(slider, to: 1)
        let grown = editorFire.frame
        XCTAssertEqual(grown.width / before.width, 160.0 / 84, accuracy: 0.08, "FIRE is not at its largest")
        cardIsClear(of: grown, "once it has grown")
        XCTAssertTrue(app.staticTexts["layoutEditorCardWarning"].exists
                        || app.otherElements["layoutEditorCardWarning"].exists,
                      "FIRE at its largest covers its neighbours, and the card does not say so")
        attachScreenshot(named: "editor-4-resizing")

        var steps = 0
        while undo.isEnabled, steps < 20 {
            undo.tap()
            steps += 1
        }
        XCTAssertEqual(steps, touches, "\(touches) touches of the slider were \(steps) steps")
        XCTAssertEqual(editorFire.frame.width, before.width, accuracy: 0.5)

        app.buttons["layoutEditorCardNext"].tap()
        XCTAssertEqual(name.label, "Use", "the arrow did not go on to the next button")
        app.buttons["layoutEditorCardPrevious"].tap()
        XCTAssertEqual(name.label, "Fire")
        slide(slider, to: 0)
        XCTAssertLessThan(editorFire.frame.width, before.width - 4)
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        XCTAssertEqual(editorFire.frame.width, before.width, accuracy: 0.5, "Reset did not restore FIRE's size")
        XCTAssertFalse(reset.isEnabled)

        // The layouts menu, for the picture and to see that it fits.
        inLayoutsMenu(app) {
            XCTAssertFalse(slider.exists, "the card is up under the layouts menu")
            attachScreenshot(named: "editor-5-layouts")
        }
        // Nothing differs from how it opened, so the X just leaves.
        app.buttons["layoutEditorCancelButton"].tap()
        XCTAssertTrue(app.buttons["editLayoutButton"].waitForExistence(timeout: 5), "the X asked with nothing changed")
    }

    /// Issue #676: Undo, Redo and Reset All, end to end. FIRE is
    /// dragged; Undo shows it back and Redo shows it moved; one touch of
    /// the size slider is one step; Reset All is a step,
    /// and Undo brings back what it removed; Done saves the moved
    /// place, which a relaunch still has.
    ///
    /// The drag is in FIRE's own widths, as everywhere here
    /// (docs/learnings/ui-test-geometry-must-come-from-the-device.md).
    @MainActor
    func testUndoRedoAndResetAreStepsAndDoneSavesWhatIsOnScreen() throws {
        var app = launchClean()
        addTeardownBlock {
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }

        openLayoutEditor(app)
        let editorFire = app.buttons["layoutEditor.fireButton"]
        let undo = app.buttons["layoutEditorUndoButton"]
        let redo = app.buttons["layoutEditorRedoButton"]
        XCTAssertTrue(undo.exists && redo.exists, "the toolbar has no Undo or no Redo")
        XCTAssertEqual(undo.label, "Undo")
        XCTAssertEqual(redo.label, "Redo")
        XCTAssertFalse(undo.isEnabled, "Undo is offered in an editor nothing has been done in")
        XCTAssertFalse(redo.isEnabled, "Redo is offered in an editor nothing has been done in")
        let before = editorFire.frame

        // With nothing moved there is nothing to reset.
        inLayoutsMenu(app) {
            XCTAssertFalse(app.buttons["layoutEditorResetAllButton"].isEnabled, "Reset All is offered with nothing changed")
        }
        XCTAssertFalse(undo.isEnabled, "opening the layouts menu is a step")

        let from = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: before.midX, dy: before.midY))
        let move = CGVector(dx: -1.5 * before.width, dy: -2.8 * before.width)
        from.press(forDuration: 0.3, thenDragTo: from.withOffset(move))
        let moved = editorFire.frame
        XCTAssertEqual(moved.midX, before.midX + move.dx, accuracy: 24, "FIRE did not follow the drag horizontally")
        XCTAssertEqual(moved.midY, before.midY + move.dy, accuracy: 24, "FIRE did not follow the drag vertically")
        XCTAssertTrue(undo.isEnabled, "nothing to undo after a drag")
        XCTAssertFalse(redo.isEnabled)

        // One Undo for the whole drag, and exactly back.
        undo.tap()
        XCTAssertEqual(editorFire.frame.midX, before.midX, accuracy: 0.5, "Undo did not put FIRE back")
        XCTAssertEqual(editorFire.frame.midY, before.midY, accuracy: 0.5, "Undo did not put FIRE back")
        XCTAssertFalse(undo.isEnabled, "the drag was more than one step")
        XCTAssertTrue(redo.isEnabled, "nothing to redo after an Undo")
        redo.tap()
        XCTAssertEqual(editorFire.frame.midX, moved.midX, accuracy: 0.5, "Redo did not move FIRE again")
        XCTAssertEqual(editorFire.frame.midY, moved.midY, accuracy: 0.5, "Redo did not move FIRE again")
        XCTAssertFalse(redo.isEnabled)

        // The drag selected FIRE, and Undo and Redo left that alone: its
        // slider is still up. One touch of it is one step, however many
        // sizes the thumb passed, so as many Undos as touches is enough to
        // have FIRE its first size again, with the drag still in place.
        let slider = app.sliders["layoutEditorSizeSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "FIRE is no longer selected after Undo and Redo")
        let touches = slide(slider, to: 1)
        XCTAssertGreaterThan(editorFire.frame.width, moved.width + 8, "FIRE did not grow")
        var undos = 0
        while undos < touches, editorFire.frame.width > moved.width + 0.5 {
            undo.tap()
            undos += 1
        }
        XCTAssertEqual(editorFire.frame.width, moved.width, accuracy: 0.5,
                       "\(touches) Undos did not take back \(touches) touches of the slider")
        XCTAssertEqual(editorFire.frame.midX, moved.midX, accuracy: 0.5, "undoing the size undid the drag")
        XCTAssertEqual(editorFire.frame.midY, moved.midY, accuracy: 0.5, "undoing the size undid the drag")
        XCTAssertTrue(undo.isEnabled, "the drag is no longer there to undo")

        // Reset All is one step: one Undo and FIRE is moved again.
        resetAll(in: app)
        XCTAssertEqual(editorFire.frame.midX, before.midX, accuracy: 0.5, "Reset All did not restore FIRE")
        XCTAssertEqual(editorFire.frame.midY, before.midY, accuracy: 0.5, "Reset All did not restore FIRE")
        XCTAssertFalse(redo.isEnabled, "a reset after an Undo left something to redo")
        undo.tap()
        XCTAssertEqual(editorFire.frame.midX, moved.midX, accuracy: 0.5,
                       "Undo did not bring back what Reset All cleared")
        XCTAssertEqual(editorFire.frame.midY, moved.midY, accuracy: 0.5,
                       "Undo did not bring back what Reset All cleared")

        attachScreenshot(named: "editor-after-undo-of-reset")

        // Done saves what is on screen: FIRE moved, at its first size.
        app.buttons["layoutEditorDoneButton"].tap()
        XCTAssertTrue(app.buttons["controlFeelDoneButton"].waitForExistence(timeout: 5))
        app.buttons["controlFeelDoneButton"].tap()

        app.terminate()
        app = XCUIApplication()
        app.provideFreedoom(keepingStore: true)
        app.launch()
        openLayoutEditor(app)
        let reopened = editorFire.frame
        XCTAssertEqual(reopened.midX, moved.midX, accuracy: 1, "the saved place is not the one on screen at Done")
        XCTAssertEqual(reopened.midY, moved.midY, accuracy: 1, "the saved place is not the one on screen at Done")
        XCTAssertEqual(reopened.width, moved.width, accuracy: 0.5, "the saved size is not the one on screen at Done")
        XCTAssertFalse(undo.isEnabled, "the steps outlived the editor being closed")
        XCTAssertFalse(redo.isEnabled, "the steps outlived the editor being closed")
        app.buttons["layoutEditorCancelButton"].tap()
    }

    /// At the largest accessibility text size everything is still there and
    /// does what it does at any other (issues #676 and #678): the pill is
    /// one row, the card opens beside FIRE with a slider that works, and
    /// the layouts menu fits.
    @MainActor
    func testTheEditorWorksAtTheLargestTextSize() throws {
        let app = launchClean(arguments: ["-UIPreferredContentSizeCategoryName",
                                          "UICTContentSizeCategoryAccessibilityXXXL"])
        addTeardownBlock {
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }
        openLayoutEditor(app)
        let editorFire = app.buttons["layoutEditor.fireButton"]
        let window = app.windows.firstMatch.frame
        let pill = ["layoutEditorCancelButton", "layoutEditorUndoButton", "layoutEditorRedoButton",
                    "layoutEditorLayoutsButton", "layoutEditorDoneButton"].map { app.buttons[$0] }
        for button in pill {
            XCTAssertTrue(button.exists, "\(button) is missing")
            XCTAssertEqual(button.frame.midY, pill[0].frame.midY, accuracy: 1, "the pill is not one row")
        }

        let before = editorFire.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: before.midX, dy: before.midY)).tap()
        let slider = app.sliders["layoutEditorSizeSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "a tap on FIRE opened no card")
        let reset = app.buttons["layoutEditorCardReset"]
        for part in [slider, reset, app.staticTexts["layoutEditorCardName"]] {
            XCTAssertTrue(window.contains(part.frame), "\(part) is cut off at \(part.frame)")
            XCTAssertFalse(part.frame.intersects(before), "\(part) is over FIRE")
        }
        attachScreenshot(named: "editor-largest-text-card")
        slide(slider, to: 1)
        XCTAssertGreaterThan(editorFire.frame.width, before.width + 8, "FIRE did not grow")
        XCTAssertFalse(slider.frame.intersects(editorFire.frame), "the slider is over FIRE once it has grown")
        reset.tap()
        XCTAssertEqual(editorFire.frame.width, before.width, accuracy: 0.5)
        pill[1].tap()
        XCTAssertGreaterThan(editorFire.frame.width, before.width + 8, "Undo did not bring the size back")

        inLayoutsMenu(app) {
            let resetAll = app.buttons["layoutEditorResetAllButton"]
            XCTAssertTrue(window.contains(resetAll.frame))
            XCTAssertTrue(window.contains(app.switches["layoutEditorSameToggle"].frame))
            attachScreenshot(named: "editor-largest-text-layouts")
            resetAll.tap()
        }
        XCTAssertEqual(editorFire.frame.width, before.width, accuracy: 0.5, "Reset All did not reset FIRE")
        discardIfAsked(in: app)
    }

    /// Issue #677: with Same in Every Shape off there is a layout for each
    /// shape of window, the editor says which it is showing, and a copy
    /// from the layouts menu replaces another one as a step Undo takes
    /// back.
    ///
    /// FIRE is moved upright. Sideways it has not moved, until Copy to
    /// Landscape; Undo while sideways takes the copy back and leaves the
    /// upright move, and Done saves that. The session then draws the moved
    /// FIRE upright and the default one once it is turned, without
    /// restarting.
    @MainActor
    func testEachWindowShapeHasItsOwnLayoutAndACopyReplacesAnother() throws {
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        var app = launchClean()
        addTeardownBlock {
            EngineSessionControl.endIfRunning()
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }

        openLayoutEditor(app)
        let editorFire = app.buttons["layoutEditor.fireButton"]
        let shape = app.buttons["layoutEditorLayoutsButton"]
        let undo = app.buttons["layoutEditorUndoButton"]
        XCTAssertTrue(shape.waitForExistence(timeout: 5), "the editor does not say which layout it shows")
        XCTAssertTrue(uprightNames.contains(shape.label), shape.label)
        let uprightDefault = editorFire.frame

        // The sideways layout untouched, and what its label offers.
        XCUIDevice.shared.orientation = .landscapeLeft
        try requireTurn(toLandscape: true, in: app)
        XCTAssertTrue(editorFire.waitForExistence(timeout: 5), "the editor did not survive the turn")
        XCTAssertTrue(sidewaysNames.contains(shape.label), shape.label)
        let sidewaysDefault = editorFire.frame
        XCUIDevice.shared.orientation = .portrait
        try requireTurn(toLandscape: false, in: app)
        XCTAssertTrue(editorFire.waitForExistence(timeout: 5), "the editor did not survive the turn back")
        XCTAssertFalse(undo.isEnabled, "turning the device is a step to undo")
        keepLayoutsApart(in: app)

        // FIRE moved upright, in its own widths.
        let move = CGVector(dx: -1.5 * uprightDefault.width, dy: -2.8 * uprightDefault.width)
        let from = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: uprightDefault.midX, dy: uprightDefault.midY))
        from.press(forDuration: 0.3, thenDragTo: from.withOffset(move))
        let moved = editorFire.frame
        XCTAssertEqual(moved.midX, uprightDefault.midX + move.dx, accuracy: 24, "FIRE did not follow the drag")
        XCTAssertEqual(moved.midY, uprightDefault.midY + move.dy, accuracy: 24, "FIRE did not follow the drag")

        // The menu offers a copy to what is not on screen.
        inLayoutsMenu(app) {
            let toSideways = app.buttons["layoutEditorCopyTo.sideways"]
            XCTAssertTrue(toSideways.waitForExistence(timeout: 5), "the menu does not offer a copy to Landscape")
            XCTAssertEqual(toSideways.label, "Copy to Landscape")
            XCTAssertFalse(app.buttons["layoutEditorCopyTo.upright"].exists,
                           "the menu offers a copy of the layout on screen to itself")
            toSideways.tap()
            XCTAssertTrue(toSideways.waitForNonExistence(timeout: 5), "a copy that has been made is still offered")
        }
        XCTAssertEqual(editorFire.frame.midX, moved.midX, accuracy: 2, "the copy moved FIRE in the layout it was made from")

        // Sideways now has the move, and Undo there takes the copy back
        // and nothing else.
        XCUIDevice.shared.orientation = .landscapeLeft
        try requireTurn(toLandscape: true, in: app)
        XCTAssertTrue(editorFire.waitForExistence(timeout: 5))
        attachScreenshot(named: "sideways-after-copy")
        let copied = editorFire.frame
        XCTAssertGreaterThan(hypot(copied.midX - sidewaysDefault.midX, copied.midY - sidewaysDefault.midY),
                             uprightDefault.width / 2,
                             "Copy to Sideways left FIRE at its default there: \(copied) vs \(sidewaysDefault)")
        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        let undone = editorFire.frame
        XCTAssertEqual(undone.midX, sidewaysDefault.midX, accuracy: 2,
                       "Undo did not put back what Sideways held: \(undone) vs \(sidewaysDefault)")
        XCTAssertEqual(undone.midY, sidewaysDefault.midY, accuracy: 2,
                       "Undo did not put back what Sideways held: \(undone) vs \(sidewaysDefault)")
        // The upright copy is offered from here, and the sideways one is not.
        inLayoutsMenu(app) {
            XCTAssertTrue(app.buttons["layoutEditorCopyTo.upright"].exists, "sideways, no copy to Portrait is offered")
            XCTAssertFalse(app.buttons["layoutEditorCopyTo.sideways"].exists)
            attachScreenshot(named: "layouts-kept-apart-sideways")
        }

        XCUIDevice.shared.orientation = .portrait
        try requireTurn(toLandscape: false, in: app)
        XCTAssertTrue(editorFire.waitForExistence(timeout: 5))
        XCTAssertTrue(uprightNames.contains(shape.label), shape.label)
        let kept = editorFire.frame
        XCTAssertEqual(kept.midX, moved.midX, accuracy: 24, "the upright move was lost: \(kept) vs \(moved)")
        XCTAssertEqual(kept.midY, moved.midY, accuracy: 24, "the upright move was lost: \(kept) vs \(moved)")
        app.buttons["layoutEditorDoneButton"].tap()
        XCTAssertTrue(app.buttons["controlFeelDoneButton"].waitForExistence(timeout: 5))
        app.buttons["controlFeelDoneButton"].tap()

        // In play: the moved FIRE upright, and the default one sideways,
        // in one session.
        app.terminate()
        app = XCUIApplication()
        app.provideFreedoom(keepingStore: true)
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "12"
        app.holdAutoquit()
        app.launchEnvironment["WADDLE_FORCE_TOUCH_OVERLAY"] = "1"
        app.launch()
        let play = app.buttons["playFreedoom1"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.tap()
        let fire = app.buttons["fireButton"]
        XCTAssertTrue(fire.waitForExistence(timeout: 20), "overlay never installed")
        let inGame = fire.frame
        XCTAssertEqual(inGame.midX, kept.midX, accuracy: 24,
                       "in-game FIRE upright is not where the editor left it: \(inGame) vs \(kept)")
        XCTAssertEqual(inGame.midY, kept.midY, accuracy: 24,
                       "in-game FIRE upright is not where the editor left it: \(inGame) vs \(kept)")
        XCUIDevice.shared.orientation = .landscapeLeft
        try requireTurn(toLandscape: true, in: app)
        attachScreenshot(named: "session-turned-sideways")
        let turned = fire.frame
        XCTAssertEqual(turned.midX, sidewaysDefault.midX, accuracy: 24,
                       "in-game FIRE sideways is not at its default: \(turned) vs \(sidewaysDefault)")
        XCTAssertEqual(turned.midY, sidewaysDefault.midY, accuracy: 24,
                       "in-game FIRE sideways is not at its default: \(turned) vs \(sidewaysDefault)")
        XCUIDevice.shared.orientation = .portrait
        try requireTurn(toLandscape: false, in: app)
        let turnedBack = fire.frame
        XCTAssertEqual(turnedBack.midX, inGame.midX, accuracy: 4, "the session lost the upright layout on a turn")
        XCTAssertEqual(turnedBack.midY, inGame.midY, accuracy: 4, "the session lost the upright layout on a turn")
        releaseAutoquit()
        XCTAssertTrue(app.staticTexts["engineExitLabel"].waitForExistence(timeout: 90), "session did not end")
    }

    /// Issue #649: turning the device with the editor open keeps what has
    /// been changed and not yet saved, a place and a size. It used to put
    /// every button back as the saved layout has it, without a word, and
    /// Done then saved that. Cancel after a turn still discards, and Done
    /// after one saves.
    ///
    /// The drag is in FIRE's own widths, not points, so that it is a real
    /// move on an iPad too and leaves FIRE room to grow
    /// (docs/learnings/ui-test-geometry-must-come-from-the-device.md).
    @MainActor
    func testUnsavedChangesSurviveTurningTheDevice() throws {
        // Before any turn, so that a failure sideways cannot leave the
        // simulator there for the next test (issue #382).
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let app = launchClean()
        addTeardownBlock {
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }

        openLayoutEditor(app)
        let editorFire = app.buttons["layoutEditor.fireButton"]
        let before = editorFire.frame
        let move = CGVector(dx: -1.5 * before.width, dy: -2.8 * before.width)

        // Where the sideways layout has FIRE with nothing changed in it,
        // which is where it must still be once the upright one is changed
        // (issue #677): the two are different layouts.
        let shape = app.buttons["layoutEditorLayoutsButton"]
        XCTAssertTrue(shape.waitForExistence(timeout: 5), "the editor does not say which layout it shows")
        XCTAssertTrue(uprightNames.contains(shape.label), shape.label)
        XCUIDevice.shared.orientation = .landscapeLeft
        try requireTurn(toLandscape: true, in: app)
        XCTAssertTrue(editorFire.waitForExistence(timeout: 5), "the editor did not survive the turn to landscape")
        XCTAssertTrue(sidewaysNames.contains(shape.label), shape.label)
        let sidewaysDefault = editorFire.frame
        XCUIDevice.shared.orientation = .portrait
        try requireTurn(toLandscape: false, in: app)
        XCTAssertTrue(editorFire.waitForExistence(timeout: 5), "the editor did not survive the turn back")
        XCTAssertTrue(uprightNames.contains(shape.label), shape.label)
        XCTAssertEqual(editorFire.frame.midX, before.midX, accuracy: 4, "a turn there and back moved FIRE")
        XCTAssertEqual(editorFire.frame.midY, before.midY, accuracy: 4, "a turn there and back moved FIRE")

        // Moved and resized, turned and turned back, then abandoned.
        let abandoned = try changeFireAndTurnThereAndBack(by: move, sidewaysDefault: sidewaysDefault, in: app)
        discard(in: app)
        XCTAssertTrue(app.buttons["editLayoutButton"].waitForExistence(timeout: 5))
        app.buttons["editLayoutButton"].tap()
        XCTAssertTrue(editorFire.waitForExistence(timeout: 10))
        XCTAssertEqual(editorFire.frame.midX, before.midX, accuracy: 4, "Cancel after a turn kept the drag")
        XCTAssertEqual(editorFire.frame.midY, before.midY, accuracy: 4, "Cancel after a turn kept the drag")
        XCTAssertEqual(editorFire.frame.width, before.width, accuracy: 0.5, "Cancel after a turn kept the size")
        XCTAssertFalse(app.sliders["layoutEditorSizeSlider"].exists,
                       "an editor opened again still has the last one's button selected")

        // The same again, and saved.
        let saved = try changeFireAndTurnThereAndBack(by: move, sidewaysDefault: sidewaysDefault, in: app)
        XCTAssertEqual(saved.midX, abandoned.midX, accuracy: 24)
        app.buttons["layoutEditorDoneButton"].tap()
        XCTAssertTrue(app.buttons["editLayoutButton"].waitForExistence(timeout: 5))
        app.buttons["editLayoutButton"].tap()
        XCTAssertTrue(editorFire.waitForExistence(timeout: 10))
        let reopened = editorFire.frame
        XCTAssertEqual(reopened.midX, saved.midX, accuracy: 24,
                       "Done after a turn did not save the drag: \(reopened) vs \(saved)")
        XCTAssertEqual(reopened.midY, saved.midY, accuracy: 24,
                       "Done after a turn did not save the drag: \(reopened) vs \(saved)")
        XCTAssertEqual(reopened.width, saved.width, accuracy: 1,
                       "Done after a turn did not save the size: \(reopened) vs \(saved)")
        app.buttons["layoutEditorCancelButton"].tap()
    }

    /// Drags FIRE by `move` in the open editor and makes it as big as the
    /// slider goes, turns the device to landscape and back to portrait, and
    /// checks FIRE is where and as big as that left it and not back as the
    /// saved layout has it. Returns FIRE's frame.
    ///
    /// While sideways the editor shows the sideways layout (issue #677),
    /// which this changes nothing in: FIRE is at `sidewaysDefault`, where
    /// it was before the upright one was touched, and is still the button
    /// selected.
    @MainActor
    private func changeFireAndTurnThereAndBack(by move: CGVector, sidewaysDefault: CGRect,
                                               in app: XCUIApplication) throws -> CGRect {
        keepLayoutsApart(in: app)
        let editorFire = app.buttons["layoutEditor.fireButton"]
        let before = editorFire.frame
        let from = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: before.midX, dy: before.midY))
        from.press(forDuration: 0.3, thenDragTo: from.withOffset(move))
        XCTAssertEqual(editorFire.frame.midX, before.midX + move.dx, accuracy: 24,
                       "FIRE did not follow the drag horizontally")
        XCTAssertEqual(editorFire.frame.midY, before.midY + move.dy, accuracy: 24,
                       "FIRE did not follow the drag vertically")
        // The drag selected FIRE, which is what offers its size.
        let slider = app.sliders["layoutEditorSizeSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "dragging FIRE did not offer its size")
        slide(slider, to: 1)
        let after = editorFire.frame
        XCTAssertGreaterThan(after.width, before.width * 1.5, "FIRE did not grow: \(after) from \(before)")

        XCUIDevice.shared.orientation = .landscapeLeft
        try requireTurn(toLandscape: true, in: app)
        XCTAssertTrue(editorFire.exists, "the editor did not survive the turn to landscape")
        attachScreenshot(named: "editor-turned-to-landscape")
        let shape = app.buttons["layoutEditorLayoutsButton"]
        XCTAssertTrue(sidewaysNames.contains(shape.label), shape.label)
        let sideways = editorFire.frame
        XCTAssertEqual(sideways.midX, sidewaysDefault.midX, accuracy: 2,
                       "the upright change shows in the sideways layout: \(sideways) vs \(sidewaysDefault)")
        XCTAssertEqual(sideways.midY, sidewaysDefault.midY, accuracy: 2,
                       "the upright change shows in the sideways layout: \(sideways) vs \(sidewaysDefault)")
        XCTAssertEqual(sideways.width, sidewaysDefault.width, accuracy: 0.5,
                       "the upright size shows in the sideways layout: \(sideways) vs \(sidewaysDefault)")
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "FIRE is no longer the button selected after the turn")
        XCUIDevice.shared.orientation = .portrait
        try requireTurn(toLandscape: false, in: app)
        XCTAssertTrue(uprightNames.contains(shape.label), shape.label)

        XCTAssertTrue(editorFire.waitForExistence(timeout: 5), "the editor did not survive the turn back")
        let back = editorFire.frame
        XCTAssertEqual(back.midX, after.midX, accuracy: 24,
                       "turning the device moved FIRE from where it was dragged: \(back) vs \(after), from \(before)")
        XCTAssertEqual(back.midY, after.midY, accuracy: 24,
                       "turning the device moved FIRE from where it was dragged: \(back) vs \(after), from \(before)")
        XCTAssertEqual(back.width, after.width, accuracy: 1,
                       "turning the device changed FIRE's size: \(back) vs \(after), from \(before)")
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "FIRE is no longer the button selected after the turns")
        return back
    }

    /// Waits until the interface has turned, and a moment more for the
    /// editor to settle in the new shape. A simulator whose interface never
    /// turns (docs/learnings/simulator-test-hazards.md) cannot run this.
    @MainActor
    private func requireTurn(toLandscape landscape: Bool, in app: XCUIApplication) throws {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let window = app.windows.firstMatch.frame
            if landscape == (window.width > window.height) {
                Thread.sleep(forTimeInterval: 2)
                return
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        throw XCTSkip("the interface never turned; this simulator cannot test a turn")
    }

    @MainActor
    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
