import XCTest

/// The layout editor stays up while the app is away (issue #759): the same
/// editor, with what the player was doing in it, and not one taken down and
/// put up again a moment after the return.
///
/// What tells the two apart is the layouts menu. Whether it is open is the
/// editor view's own state, so an editor presented again comes back with it
/// closed, while the button moved, the selection and Undo are kept by
/// `TouchLayoutEditorDraft` and survive either way. The menu is opened
/// before leaving and must still be open after the return.
final class TouchLayoutEditorForegroundTests: XCTestCase {

    /// Settings as a sheet, Control Feel a sheet over it, the editor over
    /// that: a phone, a closed iPhone Duo, and an iPad's narrow window.
    @MainActor
    func testTheEditorStaysUpWhileTheAppIsAway() throws {
        try leaveAndReturnWithTheEditorOpen(environment: [:])
    }

    /// Settings in the lower half of a half-open iPhone Duo (the
    /// `WADDLE_TEST_HALF_OPEN` seam), where Control Feel is pushed.
    @MainActor
    func testTheEditorStaysUpWhileAHalfOpenAppIsAway() throws {
        try leaveAndReturnWithTheEditorOpen(environment: ["WADDLE_TEST_HALF_OPEN": "1"])
    }

    @MainActor
    private func leaveAndReturnWithTheEditorOpen(environment: [String: String]) throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment.merge(environment) { _, new in new }
        app.launch()
        addTeardownBlock {
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launch()
            cleanup.terminate()
        }

        openLayoutEditor(app)
        let fire = app.buttons["layoutEditor.fireButton"]
        let undo = app.buttons["layoutEditorUndoButton"]
        let before = fire.frame
        XCTAssertFalse(undo.isEnabled, "a new editor has something to undo")

        // An unsaved change, which also selects FIRE.
        let move = CGVector(dx: -1.5 * before.width, dy: -2.8 * before.width)
        let from = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: before.midX, dy: before.midY))
        from.press(forDuration: 0.3, thenDragTo: from.withOffset(move))
        let moved = fire.frame
        XCTAssertEqual(moved.midX, before.midX + move.dx, accuracy: 24, "FIRE did not follow the drag")
        XCTAssertEqual(moved.midY, before.midY + move.dy, accuracy: 24, "FIRE did not follow the drag")
        XCTAssertTrue(selectionIsShown(in: app), "dragging FIRE did not select it")
        XCTAssertTrue(undo.isEnabled, "the drag is not a step to undo")

        let menu = app.switches["layoutEditorSameToggle"]
        app.buttons["layoutEditorLayoutsButton"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "the layouts menu did not open")

        leave(app)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app did not return")

        // An editor presented again arrives up to a second after the
        // return, so the menu is watched for longer than that.
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            XCTAssertTrue(menu.exists, "the layouts menu closed on the return: the editor was presented again")
            XCTAssertTrue(fire.exists, "the editor went down on the return")
            Thread.sleep(forTimeInterval: 0.2)
        }

        app.buttons["layoutEditorLayoutsButton"].tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5), "the layouts menu stayed up")
        XCTAssertEqual(fire.frame.midX, moved.midX, accuracy: 2, "leaving the app moved FIRE")
        XCTAssertEqual(fire.frame.midY, moved.midY, accuracy: 2, "leaving the app moved FIRE")
        XCTAssertTrue(selectionIsShown(in: app), "FIRE is no longer selected after the return")
        XCTAssertTrue(undo.isEnabled, "the drag can no longer be undone after the return")
        undo.tap()
        XCTAssertEqual(fire.frame.midX, before.midX, accuracy: 2, "Undo after the return did not take the drag back")
        XCTAssertEqual(fire.frame.midY, before.midY, accuracy: 2, "Undo after the return did not take the drag back")

        app.buttons["layoutEditorCancelButton"].tap()
        XCTAssertTrue(app.buttons["editLayoutButton"].waitForExistence(timeout: 5),
                      "closing the editor did not show Control Feel under it")
    }

    // MARK: Steps

    @MainActor
    private func openLayoutEditor(_ app: XCUIApplication) {
        // The gear where it is in the bar, and through the bar's More where
        // the system has moved it there, as on a bent iPhone Duo (#541).
        let gear = app.buttons["touchSchemeMenu"]
        let more = app.buttons["BottomOverflowBarButtonItem"]
        let deadline = Date().addingTimeInterval(10)
        while !gear.exists, !more.exists, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if gear.exists {
            gear.tap()
        } else {
            XCTAssertTrue(more.exists, "the shelf's bar has neither Settings nor More")
            more.tap()
            let item = app.buttons.matching(NSPredicate(format: "identifier == 'touchSchemeMenu' OR label == 'Settings'"))
                .firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "the bar's More has no Settings")
            item.tap()
        }
        let controlFeel = app.buttons["controlFeelButton"]
        for _ in 0..<8 where !controlFeel.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(controlFeel.waitForExistence(timeout: 10), "Control Feel row missing")
        controlFeel.tap()
        let edit = app.buttons["editLayoutButton"]
        // Control Feel's form is lazy
        // (docs/learnings/lazy-form-hides-rows-from-uitests.md).
        for _ in 0..<8 where !edit.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "Edit Layout button missing from Control Feel")
        edit.tap()
        XCTAssertTrue(app.buttons["layoutEditor.fireButton"].waitForExistence(timeout: 10),
                      "the layout editor never showed FIRE")
    }

    /// What the editor shows for a selected button: its card's name, or
    /// the chip that takes the card's place (issue #746).
    @MainActor
    private func selectionIsShown(in app: XCUIApplication) -> Bool {
        let any = app.descendants(matching: .any)
        return any["layoutEditorCardName"].waitForExistence(timeout: 3) || any["layoutEditorChip"].exists
    }

    /// Home, and if the app is still in the foreground, another app over
    /// it: on the closed iPhone Duo simulator (iOS 27.1) the Home press
    /// left the app where it was.
    @MainActor
    private func leave(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        if isAway(app, timeout: 5) { return }
        XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").activate()
        XCTAssertTrue(isAway(app, timeout: 10), "the app did not leave the foreground; state = \(app.state.rawValue)")
    }

    @MainActor
    private func isAway(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        app.wait(for: .runningBackground, timeout: timeout)
            || app.wait(for: .runningBackgroundSuspended, timeout: 1)
    }
}
