import XCTest

/// The panel when the window itself changes width class (issue #520): an
/// iPad's window narrowed to compact width, with no fold anywhere.
///
/// SwiftUI takes the inspector's column down as the window narrows and, on
/// an iPad, does not put the panel up again in its compact form. What the
/// page had presented goes with it, and its dismissal used to cancel what it
/// guarded: a save warning was gone, its change never made, and the panel
/// with it. `ShelfPanelModel.panelTakenDown` is the fix.
///
/// Only an iPad with windowed apps can do this: the test narrows the window
/// by dragging SpringBoard's resize grabber, and skips where there is none
/// (every phone, so the iPhone run in CI skips it). An extension of
/// `PlayTabTests` so it sits beside the fold's version of the same check.
extension PlayTabTests {

    @MainActor
    func testNarrowingTheWindowKeepsTheSaveWarningUpAndItsAnswerStillApplies() throws {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var grabber: XCUIElement?
        let app = launchWithASavedCopy { first in
            grabber = Self.resizeGrabber(in: springboard)
            if let grabber { self.restoreFullWidth(first, grabber: grabber, springboard: springboard) }
        }
        guard let grabber else {
            throw XCTSkip("this device has no window to resize (no SpringBoard resize grabber)")
        }
        // Whatever happens below, the next test gets a whole window back:
        // the size a window is left at is the size it launches at.
        addTeardownBlock { @MainActor in
            let app = XCUIApplication()
            app.provideFreedoom()
            if app.state != .runningForeground { app.launch() }
            self.restoreFullWidth(app, grabber: grabber, springboard: springboard)
        }

        // Regular width: the page opens as the column beside the shelf.
        let tile = app.buttons["game-\(Self.savedCopyName)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "the copy's tile is missing")
        tile.press(forDuration: 1.0)
        app.buttons["Details"].tap()
        XCTAssertTrue(app.buttons["panelDoneButton"].waitForExistence(timeout: 10),
                      "the copy's page did not open as the panel")
        let picker = app.buttons["basePicker"]
        let changeAnyway = raiseTheSaveWarning(in: app, picker: picker)

        // Narrow the window to a phone's width.
        let full = app.windows.firstMatch.frame.width
        drag(grabber, toWidth: 375, of: app)
        XCTAssertTrue(waitUntilTrue { app.windows.firstMatch.frame.width < full * 0.6 },
                      "the window did not narrow: \(app.windows.firstMatch.frame)")
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        XCTAssertTrue(waitUntilTrue(timeout: 12) { changeAnyway.exists && changeAnyway.isHittable },
                      "narrowed, the save warning was dropped")

        changeAnyway.tap()
        assertStoredBase(of: Self.savedCopyName, is: "Freedoom Phase 2", after: changeAnyway, in: app)
    }

    /// A large iPhone turned from landscape, where its window is regular
    /// width and the panel is a column, to portrait, where it is compact:
    /// the open panel stays, as the inspector's sheet, and turned back it is
    /// the column again. This is not new. With `panelTakenDown` switched
    /// off it passes too on an iPhone 18 Pro Max (2026-11-24), so SwiftUI
    /// carries the panel across a rotation by itself, as it does on an
    /// iPhone Duo folded shut, and only an iPad window narrowed by its
    /// grabber loses it. It is here so the narrowing fix, which also hears
    /// about this change of width class, is seen not to disturb it.
    /// Skips where landscape is compact too (an iPhone 18 Pro: Details then
    /// pushes the page) and on an iPad.
    @MainActor
    func testTurningAnOpenPanelToPortraitKeepsItAsASheet() throws {
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 30), "the shelf never appeared")
        guard XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .descendants(matching: .any).matching(identifier: "resize-grabber").firstMatch.exists == false else {
            throw XCTSkip("an iPad: its window is regular in both orientations")
        }
        openGamePage(app, tile: "playFreedoom1")
        let done = app.buttons["panelDoneButton"]
        guard done.waitForExistence(timeout: 3) else {
            throw XCTSkip("landscape is compact on this device: the page was pushed, there is no panel")
        }

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        XCTAssertTrue(waitUntilTrue(timeout: 8) { done.exists && done.isHittable },
                      "turned to portrait, the open panel was lost")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitForPanelSwap(in: app), "the swap of panel trees never settled")
        XCTAssertTrue(waitUntilTrue(timeout: 8) { done.exists && done.isHittable && app.buttons["importButton"].isHittable },
                      "turned back to landscape, the panel is not the column beside the shelf")
    }

    // MARK: helpers

    /// SpringBoard's resize grabber at the bottom-right corner of this
    /// app's window, or nil where windows cannot be resized.
    ///
    /// SpringBoard names both corners `resize-grabber` and tells them apart
    /// by value. A window against the screen's left edge has only the
    /// bottom-left one, so the query asks for the bottom-right one by value
    /// rather than taking whichever grabber comes first.
    @MainActor
    static func resizeGrabber(in springboard: XCUIApplication) -> XCUIElement? {
        let any = springboard.descendants(matching: .any).matching(identifier: "resize-grabber").firstMatch
        guard any.waitForExistence(timeout: 3) else { return nil }
        return springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'resize-grabber' AND value == 'Bottom Right'")).firstMatch
    }

    /// Drags the grabber (the window's bottom-right corner) so that the
    /// window is about `width` points wide.
    @MainActor
    func drag(_ grabber: XCUIElement, toWidth width: CGFloat, of app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: width - window.width, dy: 0))
        start.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    /// The window back to the whole screen, by the window's frame rather
    /// than by a count of tries (issue #628).
    ///
    /// Each round reads the frame and, while the window is not full width,
    /// taps Zoom in the window's controls, and if that does not fill the
    /// screen, drags the bottom-right grabber to the screen's right edge.
    /// It stops when the window is full width or after `deadline` seconds.
    ///
    /// It never moves the window by its top edge. Moved against the left
    /// edge, a 375 pt window has only a bottom-left grabber, and neither a
    /// grabber drag nor a move to the right widened it again
    /// (`a-narrowed-ipad-window-drops-the-inspector.md`).
    @MainActor
    func restoreFullWidth(_ app: XCUIApplication, grabber: XCUIElement, springboard: XCUIApplication,
                          deadline: TimeInterval = 60) {
        let screen = springboard.windows.firstMatch.frame
        func isFull(_ frame: CGRect) -> Bool { frame.minX <= 0.5 && frame.width >= screen.width - 0.5 }
        let controls = springboard.descendants(matching: .any)
            .matching(identifier: "window-controls:com.tylervick.waddle").firstMatch
        let zoom = springboard.buttons["Zoom-button"]
        let giveUp = Date().addingTimeInterval(deadline)
        var zooms = (tried: 0, took: 0)
        var drags = (tried: 0, took: 0)
        var window = app.windows.firstMatch.frame
        while !isFull(window), Date() < giveUp {
            print("restoreFullWidth: window \(window) on \(screen)")
            if controls.exists {
                controls.tap()
                if zoom.waitForExistence(timeout: 3) {
                    zoom.tap()
                    zooms.tried += 1
                    if waitUntilTrue(timeout: 3, { isFull(app.windows.firstMatch.frame) }) { zooms.took += 1 }
                }
                window = app.windows.firstMatch.frame
                print("restoreFullWidth: after zoom \(zooms.tried), window \(window)")
                if isFull(window) { break }
            }
            if grabber.exists {
                let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.6,
                            thenDragTo: start.withOffset(CGVector(dx: screen.maxX - 2 - grabber.frame.midX, dy: 0)),
                            withVelocity: .slow, thenHoldForDuration: 0.5)
                drags.tried += 1
                if waitUntilTrue(timeout: 3, { isFull(app.windows.firstMatch.frame) }) { drags.took += 1 }
                window = app.windows.firstMatch.frame
                print("restoreFullWidth: after drag \(drags.tried), window \(window)")
            } else {
                Thread.sleep(forTimeInterval: 1)
                window = app.windows.firstMatch.frame
            }
        }
        XCTAssertTrue(isFull(window),
                      "could not give the window the whole screen back in \(Int(deadline)) s: \(window) on \(screen); "
                      + "Zoom filled it \(zooms.took) of \(zooms.tried) times"
                      + (controls.exists ? "" : " (the window has no controls)")
                      + ", the grabber drag \(drags.took) of \(drags.tried) times"
                      + (grabber.exists ? "" : " (there is no bottom-right grabber)"))
    }

    func waitUntilTrue(timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return condition()
    }
}
