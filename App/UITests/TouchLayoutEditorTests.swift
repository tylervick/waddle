import XCTest

/// End to end for issue #115: a button dragged in the layout editor is where
/// the player left it in the next engine session, after the app has been
/// relaunched; Reset puts it back. The editor and the session overlay share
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
    private func launchClean() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func openLayoutEditor(_ app: XCUIApplication) {
        let gear = app.buttons["touchSchemeMenu"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10), "gear missing from the shelf")
        gear.tap()
        let controlFeel = app.buttons["controlFeelButton"]
        XCTAssertTrue(controlFeel.waitForExistence(timeout: 10), "Control Feel row missing")
        controlFeel.tap()
        let edit = app.buttons["editLayoutButton"]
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
    @MainActor
    private func slide(_ slider: XCUIElement, to position: CGFloat,
                       file: StaticString = #filePath, line: UInt = #line) {
        let app = XCUIApplication()
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let atAnEnd = position <= 0 || position >= 1
        let tolerance: CGFloat = atAnEnd ? 0.001 : 0.1
        var readings: [CGFloat] = []
        for _ in 0..<8 {
            let now = settledPosition(of: slider)
            readings.append(now)
            if abs(now - position) <= tolerance { return }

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
        if abs(last - position) <= tolerance { return }
        XCTFail("the slider never reached \(position): it read \(readings + [last]) after each of eight drags",
                file: file, line: line)
    }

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

        // Reset in the editor restores the default position, live.
        openLayoutEditor(app)
        let movedStill = editorFire.frame
        XCTAssertEqual(movedStill.midX, after.midX, accuracy: 24, "the editor forgot the saved layout")
        app.buttons["layoutEditorResetButton"].tap()
        let restored = editorFire.frame
        XCTAssertEqual(restored.midX, before.midX, accuracy: 24, "Reset did not restore FIRE horizontally")
        XCTAssertEqual(restored.midY, before.midY, accuracy: 24, "Reset did not restore FIRE vertically")
        app.buttons["layoutEditorDoneButton"].tap()
    }

    /// Cancel discards the drag: the next editor opening shows the saved
    /// layout, not the abandoned one.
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
        XCTAssertLessThan(editorUse.frame.midY, before.midY - 60, "USE did not move in the editor")
        app.buttons["layoutEditorCancelButton"].tap()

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
            let menu = app.buttons["layoutEditorSizeMenu"]
            XCTAssertTrue(menu.label.contains("100%"), "the label does not say what is drawn: \(menu.label)")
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
        app.buttons["layoutEditorResetButton"].tap()
        XCTAssertEqual(editorFire.frame.width, fireBefore.width, accuracy: 0.5, "Reset did not restore FIRE's size")
        XCTAssertEqual(editorUse.frame.width, useBefore.width, accuracy: 0.5, "Reset did not restore USE's size")
        XCTAssertEqual(editorFire.frame.midX, fireBefore.midX, accuracy: 4, "Reset did not restore FIRE's place")
        app.buttons["layoutEditorDoneButton"].tap()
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

        // Moved and resized, turned and turned back, then abandoned.
        let abandoned = try changeFireAndTurnThereAndBack(by: move, in: app)
        app.buttons["layoutEditorCancelButton"].tap()
        XCTAssertTrue(app.buttons["editLayoutButton"].waitForExistence(timeout: 5))
        app.buttons["editLayoutButton"].tap()
        XCTAssertTrue(editorFire.waitForExistence(timeout: 10))
        XCTAssertEqual(editorFire.frame.midX, before.midX, accuracy: 4, "Cancel after a turn kept the drag")
        XCTAssertEqual(editorFire.frame.midY, before.midY, accuracy: 4, "Cancel after a turn kept the drag")
        XCTAssertEqual(editorFire.frame.width, before.width, accuracy: 0.5, "Cancel after a turn kept the size")
        XCTAssertFalse(app.sliders["layoutEditorSizeSlider"].exists,
                       "an editor opened again still has the last one's button selected")

        // The same again, and saved.
        let saved = try changeFireAndTurnThereAndBack(by: move, in: app)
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
    @MainActor
    private func changeFireAndTurnThereAndBack(by move: CGVector, in app: XCUIApplication) throws -> CGRect {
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
        XCUIDevice.shared.orientation = .portrait
        try requireTurn(toLandscape: false, in: app)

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
