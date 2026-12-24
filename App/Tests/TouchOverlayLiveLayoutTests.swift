import CoreGraphics
import notify
import UIKit
import XCTest
@testable import Waddle

/// An installed overlay can be given other layouts while its session runs
/// (issue #747). The real `TouchOverlayView` is built with one set, laid
/// out, and given another; what it then draws and hits is held to an
/// overlay built with the second set from the start, which is what a new
/// session would be.
///
/// No test here asks for a layout pass after the change: the setter has to.
/// Each calls `layoutIfNeeded()`, which does nothing for a view that was
/// not told it needs one.
@MainActor
final class TouchOverlayLiveLayoutTests: XCTestCase {
    private static let upright = CGRect(x: 0, y: 0, width: 402, height: 874)
    private static let sideways = CGRect(x: 0, y: 0, width: 874, height: 402)
    /// An open iPhone Duo's window, held tall.
    private static let duo = CGRect(x: 0, y: 0, width: 669, height: 951)

    /// Every shape the overlay's window can have. Tabletop is the half-open
    /// test seam `HalfOpenLayoutTests` uses, which hands the overlay a split
    /// across the middle of its window; it is read when the view is built.
    private static let windows: [(shape: TouchLayoutShape, bounds: CGRect)] = [
        (.upright, upright), (.sideways, sideways), (.tabletop, duo),
    ]

    /// Runs `body` with an overlay built as a session in `shape` builds it.
    private func inWindow(_ shape: TouchLayoutShape, _ body: () throws -> Void) rethrows {
        if shape == .tabletop { setenv("WADDLE_TEST_HALF_OPEN", "1", 1) }
        defer { unsetenv("WADDLE_TEST_HALF_OPEN") }
        try body()
    }

    /// An overlay with `layouts`, laid out in `bounds`.
    private func overlay(_ layouts: TouchOverlayLayoutSet, bounds: CGRect,
                         gamepad: TouchGamepad = TouchGamepad()) -> TouchOverlayView {
        let view = TouchOverlayView(gamepad: gamepad, scheme: .modern, tuning: .default,
                                    debugHUDEnabled: false, layouts: layouts)
        view.frame = bounds
        view.layoutIfNeeded()
        return view
    }

    private func button(_ control: TouchOverlayControl, in view: UIView,
                        file: StaticString = #filePath, line: UInt = #line) throws -> OverlayButton {
        let found = view.subviews.first { $0.accessibilityIdentifier == control.rawValue } as? OverlayButton
        return try XCTUnwrap(found, "the overlay has no \(control.rawValue)", file: file, line: line)
    }

    private func assertEqual(_ a: CGRect, _ b: CGRect, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.midX, b.midX, accuracy: 0.01, message, file: file, line: line)
        XCTAssertEqual(a.midY, b.midY, accuracy: 0.01, message, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 0.01, message, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 0.01, message, file: file, line: line)
    }

    private func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        hypot(a.midX - b.midX, a.midY - b.midY)
    }

    /// A different arrangement for each shape, so that drawing one shape's
    /// in another's window cannot pass. Each moves FIRE up and inward, far
    /// enough that its old circle and its new one share no point.
    private static var movedFire: TouchOverlayLayoutSet {
        var set = TouchOverlayLayoutSet()
        set.keepApart()
        for (shape, offset) in [(TouchLayoutShape.upright, CGPoint(x: -40, y: -260)),
                                (.sideways, CGPoint(x: -260, y: -40)),
                                (.tabletop, CGPoint(x: -200, y: -110))] {
            var layout = TouchOverlayLayoutOverrides.none
            layout[.fire] = offset
            set[shape] = layout
        }
        return set
    }

    /// The pixels `view` draws, at one pixel a point.
    private func picture(of view: UIView) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format)
            .image { view.layer.render(in: $0.cgContext) }
            .pngData()
    }

    /// A finger at one point of the view it is given to.
    private final class Finger: UITouch {
        var at: CGPoint
        init(at: CGPoint) {
            self.at = at
            super.init()
        }
        override func location(in view: UIView?) -> CGPoint { at }
    }

    /// Everything `gamepad` is told to press or let go from here on.
    private final class Writes {
        var all: [TouchGamepad.PressWrite] = []
    }

    private func record(_ gamepad: TouchGamepad) -> Writes {
        let writes = Writes()
        gamepad.onPressWriteForTesting = { writes.all.append($0) }
        return writes
    }

    /// Lets the main run loop turn for `seconds`, for a release that was
    /// held back (`OverlayPressTiming`, under 60 ms) to be sent if one is
    /// owed.
    private func wait(_ seconds: TimeInterval) {
        let done = expectation(description: "waited")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }

    // MARK: 1. A moved FIRE, in every shape of window

    func testAMovedFireIsDrawnWhereANewSessionWouldDrawItInEveryShape() throws {
        let set = Self.movedFire
        for (shape, bounds) in Self.windows {
            try inWindow(shape) {
                let view = overlay(.none, bounds: bounds)
                XCTAssertEqual(view.layoutShape, shape, "the premise: this window is \(shape)")
                let before = try TouchOverlayControl.allCases.map { try button($0, in: view).frame }

                view.layouts = set
                view.layoutIfNeeded()

                let fresh = overlay(set, bounds: bounds)
                let fire = try button(.fire, in: view).frame
                assertEqual(fire, try button(.fire, in: fresh).frame,
                            "\(shape): FIRE is not where a new session with this set draws it")
                XCTAssertGreaterThan(distance(fire, before[TouchOverlayControl.allCases.firstIndex(of: .fire) ?? 0]), 100,
                                     "\(shape), the premise: the set moves FIRE a long way from its default")
                for (index, control) in TouchOverlayControl.allCases.enumerated() where control != .fire {
                    assertEqual(try button(control, in: view).frame, before[index],
                                "\(shape): \(control.rawValue) moved, and the set does not move it")
                }
                XCTAssertEqual(view.layoutShape, shape, "\(shape): the change turned the window")
            }
        }
    }

    // MARK: 2. Size, opacity and what is drawn

    func testAResizedAndFadedControlIsDrawnAsANewSessionWouldDrawIt() throws {
        var layout = TouchOverlayLayoutOverrides.none
        layout.setDiameter(110, for: .use)
        layout.setOpacity(0.5, for: .fire)
        layout[.menu] = CGPoint(x: -120, y: 40)
        let set = TouchOverlayLayoutSet(all: layout)
        for (shape, bounds) in Self.windows {
            try inWindow(shape) {
                let view = overlay(.none, bounds: bounds)
                let pictureBefore = try XCTUnwrap(picture(of: view))
                let useBefore = try button(.use, in: view).frame

                view.layouts = set
                view.layoutIfNeeded()

                let fresh = overlay(set, bounds: bounds)
                for control in TouchOverlayControl.allCases {
                    let live = try button(control, in: view), new = try button(control, in: fresh)
                    assertEqual(live.frame, new.frame, "\(shape): \(control.rawValue)'s frame")
                    XCTAssertEqual(live.alpha, new.alpha, accuracy: 0.0001, "\(shape): \(control.rawValue)'s opacity")
                    XCTAssertEqual(live.layer.cornerRadius, new.layer.cornerRadius, accuracy: 0.01,
                                   "\(shape): \(control.rawValue) is not the round of its new size")
                }
                let use = try button(.use, in: view)
                XCTAssertGreaterThan(use.frame.width, useBefore.width + 20, "\(shape), the premise: USE grew")
                XCTAssertEqual(use.layer.cornerRadius, use.frame.width / 2, accuracy: 0.01)
                XCTAssertEqual(try button(.fire, in: view).alpha, 0.5, accuracy: 0.0001, "\(shape): FIRE's opacity")

                // The art: the same pixels a new session draws, and not the
                // ones this overlay drew before the change.
                let pictureAfter = try XCTUnwrap(picture(of: view))
                XCTAssertEqual(pictureAfter, try XCTUnwrap(picture(of: fresh)),
                               "\(shape): the overlay does not draw what a new session with this set draws")
                XCTAssertNotEqual(pictureAfter, pictureBefore, "\(shape), the premise: the set changes the picture")
            }
        }
    }

    // MARK: 3. Touches go by the new frames

    func testATouchIsHitTestedAgainstTheNewFrames() throws {
        for (shape, bounds) in Self.windows {
            try inWindow(shape) {
                let gamepad = TouchGamepad()
                let view = overlay(.none, bounds: bounds, gamepad: gamepad)
                let fire = try button(.fire, in: view)
                let old = fire.frame
                let oldCenter = CGPoint(x: old.midX, y: old.midY)
                XCTAssertTrue(view.hitTest(oldCenter, with: nil) === fire, "\(shape), the premise")

                view.layouts = Self.movedFire
                view.layoutIfNeeded()

                let new = fire.frame
                let newCenter = CGPoint(x: new.midX, y: new.midY)
                XCTAssertGreaterThan(distance(old, new), old.width / 2 + new.width / 2,
                                     "\(shape), the premise: the old circle and the new one share no point")
                let reference = overlay(.none, bounds: bounds)
                XCTAssertFalse(reference.hitTest(newCenter, with: nil) is OverlayButton,
                               "\(shape), the premise: nothing was at FIRE's new place before")

                let hit = view.hitTest(newCenter, with: nil)
                XCTAssertTrue(hit === fire, "\(shape): a touch inside FIRE's new circle went to \(String(describing: hit))")
                XCTAssertFalse(view.hitTest(oldCenter, with: nil) is OverlayButton,
                               "\(shape): a touch where FIRE used to be still lands on a button")

                // And the touch presses it.
                let writes = record(gamepad)
                let finger = Finger(at: newCenter)
                hit?.touchesBegan([finger], with: nil)
                XCTAssertEqual(writes.all, [.fireTrigger(down: true)], "\(shape)")
                hit?.touchesEnded([finger], with: nil)
                wait(0.15)
                XCTAssertEqual(writes.all, [.fireTrigger(down: true), .fireTrigger(down: false)], "\(shape)")
            }
        }
    }

    // MARK: 4. Nothing is left held

    func testAHeldFireIsReleasedBeforeItMovesAndNoPressIsOutstanding() throws {
        let gamepad = TouchGamepad()
        let view = overlay(.none, bounds: Self.sideways, gamepad: gamepad)
        let fire = try button(.fire, in: view), use = try button(.use, in: view)
        let old = fire.frame
        let writes = record(gamepad)

        let onFire = Finger(at: CGPoint(x: old.midX, y: old.midY))
        let onUse = Finger(at: CGPoint(x: use.frame.midX, y: use.frame.midY))
        fire.touchesBegan([onFire], with: nil)
        use.touchesBegan([onUse], with: nil)
        XCTAssertEqual(writes.all, [.fireTrigger(down: true), .button(.south, down: true)], "the premise: both are held")

        view.layouts = Self.movedFire
        // Before the layout pass: the releases are sent, each once, and FIRE
        // has not moved yet.
        XCTAssertEqual(writes.all, [.fireTrigger(down: true), .button(.south, down: true),
                                    .fireTrigger(down: false), .button(.south, down: false)],
                       "a held button was not let go when its layout changed")
        assertEqual(fire.frame, old, "FIRE moved before it was released")
        view.layoutIfNeeded()
        XCTAssertGreaterThan(distance(fire.frame, old), 100, "the premise: FIRE then moved from under the finger")

        // The fingers lift where the buttons were: nothing more is sent, at
        // once or after the time a held-back release would take.
        let released = writes.all
        fire.touchesEnded([onFire], with: nil)
        use.touchesCancelled([onUse], with: nil)
        XCTAssertEqual(writes.all, released, "a lift after the change sent a second release")
        wait(0.15)
        XCTAssertEqual(writes.all, released, "a release was still outstanding after the change")

        // The button is whole: its next press and release are one of each.
        let again = Finger(at: CGPoint(x: fire.frame.midX, y: fire.frame.midY))
        fire.touchesBegan([again], with: nil)
        fire.touchesEnded([again], with: nil)
        wait(0.15)
        XCTAssertEqual(Array(writes.all.dropFirst(released.count)),
                       [.fireTrigger(down: true), .fireTrigger(down: false)])
    }

    /// A tap that has already lifted still owes its release for a moment
    /// (`OverlayPressTiming`). The change sends it at once and it is not
    /// sent again.
    func testAReleaseStillOwedIsSentAtTheChangeAndOnlyOnce() throws {
        let gamepad = TouchGamepad()
        let view = overlay(.none, bounds: Self.sideways, gamepad: gamepad)
        let fire = try button(.fire, in: view)
        let writes = record(gamepad)

        let finger = Finger(at: CGPoint(x: fire.frame.midX, y: fire.frame.midY))
        fire.touchesBegan([finger], with: nil)
        fire.touchesEnded([finger], with: nil)
        XCTAssertEqual(writes.all, [.fireTrigger(down: true)], "the premise: the release is held back")

        view.layouts = Self.movedFire
        XCTAssertEqual(writes.all, [.fireTrigger(down: true), .fireTrigger(down: false)])
        wait(0.15)
        XCTAssertEqual(writes.all, [.fireTrigger(down: true), .fireTrigger(down: false)],
                       "the held-back release was sent a second time")
    }

    // MARK: 5. An equal set does nothing

    func testAnEqualSetAsksForNoLayoutPassAndReleasesNothing() throws {
        let gamepad = TouchGamepad()
        let view = overlay(Self.movedFire, bounds: Self.sideways, gamepad: gamepad)
        let fire = try button(.fire, in: view)
        let writes = record(gamepad)
        let finger = Finger(at: CGPoint(x: fire.frame.midX, y: fire.frame.midY))
        fire.touchesBegan([finger], with: nil)
        // What a layout pass would put right, and what does not ask for one.
        fire.alpha = 0.123

        view.layouts = Self.movedFire // built again, equal
        view.layoutIfNeeded()
        XCTAssertEqual(fire.alpha, 0.123, accuracy: 0.0001, "an equal set asked for a layout pass")
        XCTAssertEqual(writes.all, [.fireTrigger(down: true)], "an equal set let go of a held FIRE")

        // The premise: a set that differs, even in a layout this window is
        // not drawing, does both.
        var other = Self.movedFire
        var upright = other[.upright]
        upright.setDiameter(100, for: .use)
        other[.upright] = upright
        XCTAssertEqual(other[.sideways], Self.movedFire[.sideways])
        view.layouts = other
        view.layoutIfNeeded()
        XCTAssertEqual(fire.alpha, 1, accuracy: 0.0001, "the mark does not show a layout pass")
        XCTAssertEqual(writes.all, [.fireTrigger(down: true), .fireTrigger(down: false)])
        fire.touchesEnded([finger], with: nil)
    }

    // MARK: 6. The other shapes' layouts are the new set's too

    func testATurnAfterTheChangeDrawsTheNewSetsLayoutForThatShape() throws {
        var first = TouchOverlayLayoutSet()
        first.keepApart()
        var firstUpright = TouchOverlayLayoutOverrides.none
        firstUpright[.fire] = CGPoint(x: -150, y: -30)
        first[.upright] = firstUpright
        let second = Self.movedFire

        // Changed while sideways, then turned upright and back.
        let view = overlay(first, bounds: Self.sideways)
        view.layouts = second
        for turn in 1...2 {
            view.frame = Self.upright
            view.layoutIfNeeded()
            XCTAssertEqual(view.layoutShape, .upright)
            let upright = try button(.fire, in: view).frame
            assertEqual(upright, try button(.fire, in: overlay(second, bounds: Self.upright)).frame,
                        "turn \(turn): upright, FIRE is not where the new set has it")
            XCTAssertGreaterThan(distance(upright, try button(.fire, in: overlay(first, bounds: Self.upright)).frame), 100,
                                 "the premise: the two sets put FIRE in different places upright")

            view.frame = Self.sideways
            view.layoutIfNeeded()
            assertEqual(try button(.fire, in: view).frame,
                        try button(.fire, in: overlay(second, bounds: Self.sideways)).frame,
                        "turn \(turn): sideways, FIRE is not where the new set has it")
        }
    }

    /// The same for the layout drawn standing half open: a set given while
    /// the device is flat is the one drawn once it is stood up. The seam's
    /// fold comes and goes with a Darwin notification the overlay answers on
    /// the main queue, so the test waits for the shape to change.
    func testStandingHalfOpenAfterTheChangeDrawsTheNewSetsTabletopLayout() throws {
        setenv("WADDLE_TEST_HALF_OPEN", "0", 1)
        defer { unsetenv("WADDLE_TEST_HALF_OPEN") }
        let view = overlay(.none, bounds: Self.duo)
        XCTAssertEqual(view.layoutShape, .upright, "the premise: flat, a tall window is upright")
        view.layouts = Self.movedFire
        view.layoutIfNeeded()

        notify_post(TouchOverlayView.testHalfOpenToggleNotification)
        let folded = expectation(for: NSPredicate { _, _ in view.layoutShape == .tabletop }, evaluatedWith: nil)
        wait(for: [folded], timeout: 10)
        view.layoutIfNeeded()

        try inWindow(.tabletop) {
            assertEqual(try button(.fire, in: view).frame,
                        try button(.fire, in: overlay(Self.movedFire, bounds: Self.duo)).frame,
                        "FIRE is not where the new set's tabletop layout has it")
            XCTAssertGreaterThan(distance(try button(.fire, in: view).frame,
                                          try button(.fire, in: overlay(.none, bounds: Self.duo)).frame), 100,
                                 "the premise: the tabletop layout moves FIRE")
        }
    }

    // MARK: 8. The way through OverlayPresenter

    func testThePresenterReachesTheInstalledOverlaysLayouts() throws {
        let presenter = OverlayPresenter()
        XCTAssertNil(presenter.sessionLayouts, "no overlay, no layouts")
        XCTAssertFalse(presenter.setSessionLayouts(Self.movedFire), "there is no overlay to give them to")

        let view = overlay(.none, bounds: Self.sideways)
        let old = try button(.fire, in: view).frame
        presenter.installOverlayForTesting(view)
        XCTAssertEqual(presenter.sessionLayouts, TouchOverlayLayoutSet.none)

        XCTAssertTrue(presenter.setSessionLayouts(Self.movedFire))
        XCTAssertEqual(presenter.sessionLayouts, Self.movedFire)
        view.layoutIfNeeded()
        assertEqual(try button(.fire, in: view).frame,
                    try button(.fire, in: overlay(Self.movedFire, bounds: Self.sideways)).frame,
                    "the installed overlay did not take the presenter's set")
        XCTAssertGreaterThan(distance(try button(.fire, in: view).frame, old), 100)

        presenter.end()
        XCTAssertNil(presenter.sessionLayouts, "the session ended and its overlay with it")
        XCTAssertFalse(presenter.setSessionLayouts(.none))
    }
}
