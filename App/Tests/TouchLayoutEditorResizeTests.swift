import CoreGraphics
import UIKit
import XCTest
@testable import Waddle

/// Resizing on the layout editor's canvas (issue #678): the handle on the
/// selected button's ring and the two-finger pinch, one test or more for
/// each of the issue's rules. The canvas is driven through the entry points
/// its touch handlers call (`beginDrag`/`continueDrag`/`endDrag` for one
/// finger, `beginPinch`/`continuePinch`/`endPinch` for two), with no
/// `UITouch`. Where a rule is about the slider or about Undo, the canvas is
/// wired to a draft as `TouchLayoutEditorCanvasRepresentable` wires it.
@MainActor
final class TouchLayoutEditorResizeTests: XCTestCase {
    /// The layout's reference device on its side: the scale is exactly 1,
    /// so a point on screen is a reference point.
    private static let phoneLandscape = CGRect(x: 0, y: 0, width: 874, height: 402)
    /// Windows at other scales: a 360 pt phone upright (0.89), the
    /// reference phone upright (1), and a 13" iPad (1.57).
    private static let windows = [
        phoneLandscape,
        CGRect(x: 0, y: 0, width: 402, height: 874),
        CGRect(x: 0, y: 0, width: 360, height: 780),
        CGRect(x: 0, y: 0, width: 1032, height: 1376),
    ]

    private func canvas(overrides: TouchOverlayLayoutOverrides = .none,
                        in window: CGRect = phoneLandscape) -> TouchLayoutEditorCanvas {
        let view = TouchLayoutEditorCanvas(overrides: overrides)
        view.frame = window
        view.layoutIfNeeded()
        return view
    }

    /// FIRE out in the open, clear of every other button and of the edges,
    /// so that a touch near it is a touch on it or on nothing.
    private static var fireInTheOpen: TouchOverlayLayoutOverrides {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -380, y: -130)
        return overrides
    }

    private func layout(_ overrides: TouchOverlayLayoutOverrides,
                        in window: CGRect = phoneLandscape) -> TouchOverlayLayout {
        TouchOverlayLayout(bounds: window, safeAreaInsets: .zero, hudReserve: 0, overrides: overrides,
                           pictureRect: TouchOverlayLayout.predictedPictureRect(in: window))
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func handleView(in view: TouchLayoutEditorCanvas) -> UIView? {
        let handles = view.subviews.filter {
            $0.accessibilityIdentifier == TouchLayoutEditorCanvas.handleIdentifier
        }
        XCTAssertEqual(handles.count, 1, "the canvas has one handle view, shown or hidden")
        return handles.first
    }

    /// One whole handle drag: finger down on the selected button's handle,
    /// then to each of `distances` from the centre the button had when the
    /// finger landed, along `direction`, then up.
    private func dragHandle(of control: TouchOverlayControl, on view: TouchLayoutEditorCanvas,
                            to distances: [CGFloat], direction: CGVector = CGVector(dx: -1, dy: 0),
                            file: StaticString = #filePath, line: UInt = #line) {
        view.selection = control
        view.layoutIfNeeded()
        let middle = center(view.frame(for: control))
        guard let handle = view.handleCenter else {
            return XCTFail("no handle on \(control.rawValue)", file: file, line: line)
        }
        XCTAssertTrue(view.beginDrag(at: handle), "the handle did not take the touch", file: file, line: line)
        let length = hypot(direction.dx, direction.dy)
        for distance in distances {
            view.continueDrag(to: CGPoint(x: middle.x + direction.dx / length * distance,
                                          y: middle.y + direction.dy / length * distance))
            view.layoutIfNeeded()
        }
        view.endDrag()
    }

    /// One whole pinch with the fingers on a line through (300, 100), far
    /// from any button: down `start` apart, through each of `spreads`, up.
    private func pinch(on view: TouchLayoutEditorCanvas, from start: CGFloat, to spreads: [CGFloat]) {
        let first = CGPoint(x: 300, y: 100)
        view.beginPinch(first, CGPoint(x: first.x + start, y: first.y))
        for spread in spreads {
            view.continuePinch(first, CGPoint(x: first.x + spread, y: first.y))
            view.layoutIfNeeded()
        }
        view.endPinch()
    }

    // MARK: Rule 1: one handle, on the ring, towards the middle

    func testTheSelectedButtonCarriesOneHandleOnItsRingTowardsTheMiddle() throws {
        for window in Self.windows {
            let view = canvas(in: window)
            let handle = try XCTUnwrap(handleView(in: view))
            XCTAssertNil(view.handleCenter, "a handle with nothing selected")
            XCTAssertTrue(handle.isHidden, "a handle is drawn with nothing selected")

            let usable = layout(.none, in: window).usableRect
            let middle = CGPoint(x: usable.midX, y: usable.midY)
            for control in TouchOverlayControl.allCases {
                view.selection = control
                view.layoutIfNeeded()
                let frame = view.frame(for: control)
                let at = try XCTUnwrap(view.handleCenter, control.rawValue)
                let name = "\(control.rawValue) in \(window.size)"

                XCTAssertEqual(distance(at, center(frame)), frame.width / 2, accuracy: 0.001,
                               "\(name): the handle's centre is not on the circle")
                // On the line towards the middle, and on the middle's side
                // of the centre: no sideways part, and a forward part of
                // one whole radius.
                let toMiddle = CGVector(dx: middle.x - frame.midX, dy: middle.y - frame.midY)
                let toHandle = CGVector(dx: at.x - frame.midX, dy: at.y - frame.midY)
                let length = hypot(toMiddle.dx, toMiddle.dy)
                XCTAssertGreaterThan(length, 1, "\(name): the premise, the button is not on the middle")
                XCTAssertEqual((toMiddle.dx * toHandle.dy - toMiddle.dy * toHandle.dx) / length, 0,
                               accuracy: 0.001, "\(name): the handle is off the line to the middle")
                XCTAssertEqual((toMiddle.dx * toHandle.dx + toMiddle.dy * toHandle.dy) / length,
                               frame.width / 2, accuracy: 0.001,
                               "\(name): the handle is on the side away from the middle")

                XCTAssertFalse(handle.isHidden, name)
                XCTAssertEqual(handle.center.x, at.x, accuracy: 0.001, name)
                XCTAssertEqual(handle.center.y, at.y, accuracy: 0.001, name)
                XCTAssertEqual(handle.bounds.size,
                               CGSize(width: TouchLayoutEditorCanvas.handleDiameter,
                                      height: TouchLayoutEditorCanvas.handleDiameter), name)
                XCTAssertTrue(view.subviews.last === handle, "\(name): a button is drawn over the handle")
            }

            view.selection = nil
            XCTAssertNil(view.handleCenter)
            XCTAssertTrue(handle.isHidden, "the handle outlived the selection")
        }
    }

    /// The handle goes where the button goes, and with its size.
    func testTheHandleFollowsTheButtonAsItMovesAndGrows() throws {
        let view = canvas()
        let handle = try XCTUnwrap(handleView(in: view))
        XCTAssertTrue(view.beginDrag(at: center(view.frame(for: .use))))
        view.continueDrag(to: CGPoint(x: 200, y: 120))
        view.endDrag()
        view.layoutIfNeeded()
        let moved = view.frame(for: .use)
        XCTAssertEqual(distance(handle.center, center(moved)), moved.width / 2, accuracy: 0.001)

        var bigger = view.overrides
        bigger.setDiameter(150, for: .use)
        view.overrides = bigger
        view.layoutIfNeeded()
        XCTAssertEqual(distance(handle.center, center(view.frame(for: .use))), 75, accuracy: 0.001)
    }

    /// Facing the middle is what keeps it on the screen: a button parked in
    /// any corner has its whole handle inside the window.
    func testTheHandleIsNeverOffAnEdge() throws {
        for window in Self.windows {
            for corner in [CGPoint(x: -5000, y: -5000), CGPoint(x: 5000, y: -5000),
                           CGPoint(x: -5000, y: 5000), CGPoint(x: 5000, y: 5000)] {
                for control in TouchOverlayControl.allCases {
                    var overrides = TouchOverlayLayoutOverrides.none
                    overrides[control] = layout(.none, in: window).clampedOverrideOffset(placing: control, at: corner)
                    let view = canvas(overrides: overrides, in: window)
                    view.selection = control
                    view.layoutIfNeeded()
                    let handle = try XCTUnwrap(handleView(in: view))
                    XCTAssertTrue(window.contains(handle.frame),
                                  "\(control.rawValue) at \(corner) in \(window.size): handle at \(handle.frame)")
                }
            }
        }
    }

    /// A button standing on the middle itself has no line towards it. It
    /// still gets a handle, on its ring.
    func testAButtonOnTheMiddleStillHasAHandleOnItsRing() {
        let frame = CGRect(x: 100, y: 100, width: 80, height: 80)
        let at = TouchLayoutEditorCanvas.handleCenter(on: frame, towards: CGPoint(x: 140, y: 140))
        XCTAssertEqual(distance(at, CGPoint(x: 140, y: 140)), 40, accuracy: 0.001)
    }

    // MARK: Rule 2: a handle drag resizes and does not move

    func testADragFromTheHandleResizesAndDoesNotMove() throws {
        let view = canvas(overrides: Self.fireInTheOpen)
        var reported: [TouchOverlayLayoutOverrides] = []
        view.onChange = { reported.append($0) }
        var selections = 0
        view.onSelect = { _ in selections += 1 }
        view.selection = .fire
        view.layoutIfNeeded()
        let before = view.frame(for: .fire)
        let middle = center(before)
        let handle = try XCTUnwrap(view.handleCenter)

        // Not dead on the handle: anywhere within 22 pt of its centre.
        XCTAssertTrue(view.beginDrag(at: CGPoint(x: handle.x + 13, y: handle.y - 17)))
        XCTAssertEqual(view.frame(for: .fire), before, "the touch alone changed something")
        XCTAssertTrue(reported.isEmpty)

        // 60 pt from the centre, in a direction that is not the handle's.
        view.continueDrag(to: CGPoint(x: middle.x + 36, y: middle.y - 48))
        view.layoutIfNeeded()
        var now = view.frame(for: .fire)
        XCTAssertEqual(now.width, 120, accuracy: 0.001)
        XCTAssertEqual(now.height, 120, accuracy: 0.001)
        XCTAssertEqual(now.midX, middle.x, accuracy: 0.001, "the handle moved the button")
        XCTAssertEqual(now.midY, middle.y, accuracy: 0.001, "the handle moved the button")
        XCTAssertEqual(view.overrides.diameter(for: .fire), 120)
        XCTAssertEqual(view.overrides[.fire], Self.fireInTheOpen[.fire], "the stored place changed")

        // Towards the centre makes it smaller, and the size is a whole
        // number of reference points: 2 x 30.4 is 60.8, stored as 61.
        view.continueDrag(to: CGPoint(x: middle.x - 30.4, y: middle.y))
        view.layoutIfNeeded()
        now = view.frame(for: .fire)
        XCTAssertEqual(view.overrides.diameter(for: .fire), 61)
        XCTAssertEqual(now.width, 61, accuracy: 0.001)
        XCTAssertEqual(now.midX, middle.x, accuracy: 0.001)
        XCTAssertEqual(now.midY, middle.y, accuracy: 0.001)
        view.endDrag()

        XCTAssertEqual(reported.count, 2, "one report for each movement")
        XCTAssertEqual(reported.last, view.overrides)
        XCTAssertEqual(view.selection, .fire)
        XCTAssertEqual(selections, 0, "taking the handle is not a new selection")
        XCTAssertEqual(view.overrides[.fire], Self.fireInTheOpen[.fire])
        for control in TouchOverlayControl.allCases where control != .fire {
            XCTAssertNil(view.overrides.diameter(for: control), control.rawValue)
            XCTAssertNil(view.overrides[control], control.rawValue)
        }
    }

    /// The diameter is in reference points whatever the window's scale:
    /// what is drawn is twice the finger's distance, to the nearest whole
    /// reference point.
    func testAHandleDragStoresWholeReferencePointsAtEveryScale() {
        for window in Self.windows {
            var overrides = TouchOverlayLayoutOverrides.none
            let base = layout(.none, in: window)
            overrides[.use] = base.clampedOverrideOffset(placing: .use,
                                                         at: CGPoint(x: window.midX, y: window.midY))
            let view = canvas(overrides: overrides, in: window)
            let before = center(view.frame(for: .use))
            dragHandle(of: .use, on: view, to: [53.3], direction: CGVector(dx: 1, dy: 1))
            let stored = view.overrides.diameter(for: .use) ?? .nan
            XCTAssertEqual(stored, (106.6 / base.scale).rounded(), "in \(window.size)")
            XCTAssertEqual(view.frame(for: .use).width, stored * base.scale, accuracy: 0.001)
            XCTAssertEqual(view.frame(for: .use).width, 106.6, accuracy: base.scale / 2 + 0.001)
            XCTAssertEqual(center(view.frame(for: .use)).x, before.x, accuracy: 0.001)
            XCTAssertEqual(center(view.frame(for: .use)).y, before.y, accuracy: 0.001)
        }
    }

    /// 22 pt is where the handle stops. A touch further out, on nothing,
    /// takes nothing; one on the button itself moves it, as before.
    func testOnlyATouchWithin22PointsOfTheHandleTakesIt() throws {
        let view = canvas(overrides: Self.fireInTheOpen)
        view.selection = .fire
        view.layoutIfNeeded()
        let before = view.frame(for: .fire)
        let handle = try XCTUnwrap(view.handleCenter)
        // Straight out from the button through the handle.
        let out = CGVector(dx: (handle.x - before.midX) / (before.width / 2),
                           dy: (handle.y - before.midY) / (before.width / 2))

        XCTAssertFalse(view.beginDrag(at: CGPoint(x: handle.x + out.dx * 22.5, y: handle.y + out.dy * 22.5)),
                       "22.5 pt outside the ring is past the handle")
        view.continueDrag(to: CGPoint(x: handle.x + out.dx * 80, y: handle.y + out.dy * 80))
        view.endDrag()
        XCTAssertNil(view.overrides.diameter(for: .fire))

        view.selection = .fire
        XCTAssertTrue(view.beginDrag(at: CGPoint(x: handle.x + out.dx * 21.5, y: handle.y + out.dy * 21.5)),
                      "21.5 pt outside the ring is still the handle")
        view.continueDrag(to: CGPoint(x: handle.x + out.dx * 30, y: handle.y + out.dy * 30))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.overrides.diameter(for: .fire), 84 + 60)

        // The far side of the button from the handle is the button.
        let far = CGPoint(x: before.midX - out.dx * 20, y: before.midY - out.dy * 20)
        let sized = view.frame(for: .fire)
        XCTAssertTrue(view.beginDrag(at: far))
        view.continueDrag(to: CGPoint(x: far.x + 40, y: far.y + 10))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.frame(for: .fire), sized.offsetBy(dx: 40, dy: 10))
    }

    // MARK: Rule 3: the handle wins over a button underneath

    func testATouchOnTheHandleWinsOverTheButtonUnderIt() throws {
        // USE is put with its centre where FIRE's handle is.
        var overrides = Self.fireInTheOpen
        let probe = canvas(overrides: overrides)
        probe.selection = .fire
        let handle = try XCTUnwrap(probe.handleCenter)
        overrides[.use] = layout(overrides).clampedOverrideOffset(placing: .use, at: handle)

        // The premise: without FIRE selected a touch there takes USE.
        let unselected = canvas(overrides: overrides)
        XCTAssertEqual(center(unselected.frame(for: .use)).x, handle.x, accuracy: 0.001)
        XCTAssertEqual(center(unselected.frame(for: .use)).y, handle.y, accuracy: 0.001)
        XCTAssertTrue(unselected.beginDrag(at: handle))
        XCTAssertEqual(unselected.selection, .use)
        unselected.endDrag()

        let view = canvas(overrides: overrides)
        view.selection = .fire
        view.layoutIfNeeded()
        let use = view.frame(for: .use), fire = view.frame(for: .fire)
        XCTAssertTrue(view.beginDrag(at: handle))
        XCTAssertEqual(view.selection, .fire, "the button under the handle took the touch")
        view.continueDrag(to: CGPoint(x: fire.midX - 70, y: fire.midY))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.selection, .fire)
        XCTAssertEqual(view.frame(for: .use), use, "USE moved under a touch on FIRE's handle")
        XCTAssertEqual(view.overrides.diameter(for: .fire), 140)
        XCTAssertEqual(center(view.frame(for: .fire)).x, fire.midX, accuracy: 0.001)
    }

    // MARK: Rule 4: two touches anywhere scale the selected button

    func testAPinchAnywhereScalesTheSelectedButton() {
        let view = canvas()
        var reported: [TouchOverlayLayoutOverrides] = []
        view.onChange = { reported.append($0) }
        var ended = 0
        view.onEnd = { ended += 1 }
        view.selection = .use
        let before = view.frame(for: .use)
        XCTAssertEqual(before.width, 64, accuracy: 0.001, "the premise: USE at its default, at scale 1")

        // Neither finger is anywhere near USE.
        let first = CGPoint(x: 250, y: 90), second = CGPoint(x: 330, y: 150) // 100 pt apart
        XCTAssertFalse(before.insetBy(dx: -100, dy: -100).contains(first))
        XCTAssertFalse(before.insetBy(dx: -100, dy: -100).contains(second))
        XCTAssertTrue(view.beginPinch(first, second))
        XCTAssertEqual(view.frame(for: .use), before, "the second finger landing changed something")

        // 150 pt apart: half as big again.
        view.continuePinch(CGPoint(x: 220, y: 90), CGPoint(x: 340, y: 180))
        view.layoutIfNeeded()
        XCTAssertEqual(view.overrides.diameter(for: .use), 96)
        XCTAssertEqual(view.frame(for: .use).width, 96, accuracy: 0.001)
        XCTAssertEqual(center(view.frame(for: .use)).x, before.midX, accuracy: 0.001, "a pinch moved the button")
        XCTAssertEqual(center(view.frame(for: .use)).y, before.midY, accuracy: 0.001, "a pinch moved the button")

        // The ratio is to the distance when the second finger went down,
        // not to the last one: 80 pt apart is 0.8 of 64, 51.2, stored as 51.
        view.continuePinch(CGPoint(x: 250, y: 90), CGPoint(x: 250, y: 170))
        view.layoutIfNeeded()
        XCTAssertEqual(view.overrides.diameter(for: .use), 51)

        // Both fingers going the same way, the same distance apart, is no
        // change of size and no move.
        view.continuePinch(CGPoint(x: 450, y: 190), CGPoint(x: 450, y: 270))
        view.layoutIfNeeded()
        XCTAssertEqual(view.overrides.diameter(for: .use), 51)
        XCTAssertNil(view.overrides[.use])

        view.endPinch()
        XCTAssertEqual(reported.count, 3)
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(view.selection, .use)
        for control in TouchOverlayControl.allCases where control != .use {
            XCTAssertNil(view.overrides.diameter(for: control), control.rawValue)
        }
    }

    /// The first finger of a pinch lands on empty space, which on its own
    /// selects nothing. It must not take the selection away before the
    /// second lands: there would be nothing left to pinch.
    func testAPinchWhoseFirstFingerIsOnEmptySpaceKeepsTheSelection() {
        let view = canvas()
        var selections: [TouchOverlayControl?] = []
        view.onSelect = { selections.append($0) }
        view.selection = .fire

        XCTAssertFalse(view.beginDrag(at: CGPoint(x: 300, y: 100)), "the premise: nothing is there")
        XCTAssertTrue(view.beginPinch(CGPoint(x: 300, y: 100), CGPoint(x: 400, y: 100)))
        view.continuePinch(CGPoint(x: 300, y: 100), CGPoint(x: 425, y: 100))
        view.endPinch()
        view.endDrag() // the last finger lifts
        XCTAssertEqual(view.selection, .fire)
        XCTAssertEqual(selections, [], "the selection was dropped and put back")
        XCTAssertEqual(view.overrides.diameter(for: .fire), 105)

        // One finger down and up on empty space still selects nothing.
        view.beginDrag(at: CGPoint(x: 300, y: 100))
        view.endDrag()
        XCTAssertNil(view.selection)
        XCTAssertEqual(selections, [nil])
    }

    /// Two fingers landing on one spot are no distance to take a ratio of.
    func testAPinchThatBeginsWithNoDistanceIsHeldToTheRange() {
        let view = canvas()
        view.selection = .use
        let spot = CGPoint(x: 300, y: 100)
        XCTAssertTrue(view.beginPinch(spot, spot))
        view.continuePinch(spot, CGPoint(x: 500, y: 100))
        view.endPinch()
        XCTAssertEqual(view.overrides.diameter(for: .use), 160)
    }

    // MARK: Rule 5: a second finger ends a move and starts a pinch

    func testASecondFingerEndsTheMoveWhereItIsAndStartsAPinch() {
        let view = canvas(overrides: Self.fireInTheOpen)
        var ended = 0
        view.onEnd = { ended += 1 }
        let start = center(view.frame(for: .fire))
        XCTAssertTrue(view.beginDrag(at: start))
        let finger = CGPoint(x: start.x - 60, y: start.y + 20)
        view.continueDrag(to: finger)
        view.layoutIfNeeded()
        let moved = view.frame(for: .fire)
        XCTAssertEqual(moved.midX, start.x - 60, accuracy: 0.001)
        XCTAssertEqual(ended, 0)

        // The second finger lands 100 pt from the first.
        let second = CGPoint(x: finger.x, y: finger.y - 100)
        XCTAssertTrue(view.beginPinch(finger, second))
        XCTAssertEqual(ended, 1, "the move did not end when the second finger landed")
        XCTAssertEqual(view.frame(for: .fire), moved, "the move did not end where it was")

        // The first finger goes on moving: that is now half of a pinch
        // (150 pt apart) and no longer a move.
        let further = CGPoint(x: finger.x, y: finger.y + 50)
        view.continueDrag(to: further)
        view.continuePinch(further, second)
        view.layoutIfNeeded()
        let pinched = view.frame(for: .fire)
        XCTAssertEqual(view.overrides.diameter(for: .fire), 126)
        XCTAssertEqual(pinched.midX, moved.midX, accuracy: 0.001, "the button went on moving in a pinch")
        XCTAssertEqual(pinched.midY, moved.midY, accuracy: 0.001, "the button went on moving in a pinch")

        // The second finger lifts. The first is still down, and holds nothing.
        view.endPinch()
        XCTAssertEqual(ended, 2, "the pinch did not end when one finger lifted")
        view.continueDrag(to: CGPoint(x: 120, y: 90))
        view.continuePinch(CGPoint(x: 120, y: 90), CGPoint(x: 700, y: 300))
        view.layoutIfNeeded()
        XCTAssertEqual(view.frame(for: .fire), pinched, "the finger left down started a move")
        view.endDrag()
        XCTAssertEqual(ended, 2, "a finger that held nothing ended a gesture")
        XCTAssertEqual(view.selection, .fire)
    }

    /// The same for a finger on the handle: the handle drag ends where it
    /// is and the pinch starts from the size it reached.
    func testASecondFingerEndsAHandleDragAndStartsAPinch() throws {
        let view = canvas(overrides: Self.fireInTheOpen)
        var ended = 0
        view.onEnd = { ended += 1 }
        view.selection = .fire
        view.layoutIfNeeded()
        let middle = center(view.frame(for: .fire))
        XCTAssertTrue(view.beginDrag(at: try XCTUnwrap(view.handleCenter)))
        let finger = CGPoint(x: middle.x - 50, y: middle.y)
        view.continueDrag(to: finger)
        XCTAssertEqual(view.overrides.diameter(for: .fire), 100)

        XCTAssertTrue(view.beginPinch(finger, CGPoint(x: finger.x, y: finger.y - 100)))
        XCTAssertEqual(ended, 1)
        view.continueDrag(to: CGPoint(x: middle.x - 70, y: middle.y))
        XCTAssertEqual(view.overrides.diameter(for: .fire), 100, "the handle went on resizing in a pinch")
        view.continuePinch(finger, CGPoint(x: finger.x, y: finger.y - 120))
        XCTAssertEqual(view.overrides.diameter(for: .fire), 120)
        view.endPinch()
        XCTAssertEqual(ended, 2)
    }

    // MARK: Rule 6: two fingers with nothing selected change nothing

    func testTwoFingersWithNothingSelectedChangeNothing() {
        let view = canvas()
        var reported = 0, ended = 0, selected = 0
        view.onChange = { _ in reported += 1 }
        view.onEnd = { ended += 1 }
        view.onSelect = { _ in selected += 1 }
        let before = TouchOverlayControl.allCases.map { view.frame(for: $0) }

        XCTAssertFalse(view.beginDrag(at: CGPoint(x: 300, y: 100)))
        XCTAssertFalse(view.beginPinch(CGPoint(x: 300, y: 100), CGPoint(x: 400, y: 100)))
        view.continuePinch(CGPoint(x: 200, y: 100), CGPoint(x: 600, y: 150))
        view.endPinch()
        view.continueDrag(to: CGPoint(x: 500, y: 200))
        view.endDrag()
        view.layoutIfNeeded()

        XCTAssertEqual(TouchOverlayControl.allCases.map { view.frame(for: $0) }, before)
        XCTAssertTrue(view.overrides.isEmpty)
        XCTAssertNil(view.selection)
        XCTAssertEqual([reported, ended, selected], [0, 0, 0])
    }

    // MARK: Rule 7: the slider's range, and on the screen

    /// However far either gesture goes, the size is one the slider offers
    /// for that button in that window, a whole number, and the button is
    /// wholly inside the window: also FIRE, MAP and MENU, which start
    /// against its edges.
    func testEverySizeEitherGestureProducesIsInTheSlidersRangeAndOnScreen() {
        for window in Self.windows {
            for control in TouchOverlayControl.allCases {
                let range = layout(.none, in: window).diameterRange(for: control)
                let name = "\(control.rawValue) in \(window.size)"
                func check(_ view: TouchLayoutEditorCanvas, _ what: String, expecting: CGFloat? = nil) {
                    view.layoutIfNeeded()
                    let shown = layout(view.overrides, in: window).shownDiameter(for: control)
                    let stored = view.overrides.diameter(for: control) ?? control.baseDiameter
                    XCTAssertEqual(stored, shown, "\(name), \(what): the stored size is not the one drawn")
                    XCTAssertTrue(range.contains(stored), "\(name), \(what): \(stored) is outside \(range)")
                    XCTAssertEqual(stored, stored.rounded(), "\(name), \(what)")
                    if let expecting { XCTAssertEqual(stored, expecting, "\(name), \(what)") }
                    XCTAssertTrue(window.insetBy(dx: -0.001, dy: -0.001).contains(view.frame(for: control)),
                                  "\(name), \(what): off the screen at \(view.frame(for: control))")
                    XCTAssertNil(view.overrides[control], "\(name), \(what): the stored place changed")
                }

                let handled = canvas(in: window)
                dragHandle(of: control, on: handled, to: [4000])
                check(handled, "handle out", expecting: range.upperBound)
                dragHandle(of: control, on: handled, to: [0])
                check(handled, "handle in", expecting: range.lowerBound)
                dragHandle(of: control, on: handled, to: [31.7, 77.2, 12.1, 55.5])
                check(handled, "handle between")

                let pinched = canvas(in: window)
                pinched.selection = control
                pinch(on: pinched, from: 10, to: [2000])
                check(pinched, "pinch out", expecting: range.upperBound)
                pinch(on: pinched, from: 400, to: [1])
                check(pinched, "pinch in", expecting: range.lowerBound)
                pinch(on: pinched, from: 100, to: [137.3, 61.9, 118.4])
                check(pinched, "pinch between")
            }
        }
    }

    /// The layout's clamp is what keeps a button grown next to an edge on
    /// the screen, and it still does: FIRE grown where it stands, in the
    /// corner, is pushed off the edges, and comes back as it shrinks.
    func testAButtonGrownByItsHandleNextToAnEdgeIsPushedOnToTheScreen() {
        let view = canvas()
        let before = view.frame(for: .fire)
        dragHandle(of: .fire, on: view, to: [80])
        let grown = view.frame(for: .fire)
        XCTAssertEqual(grown.width, 160, accuracy: 0.001)
        XCTAssertTrue(Self.phoneLandscape.contains(grown), "\(grown)")
        XCTAssertNotEqual(center(grown), center(before), "the premise: at 160 pt FIRE does not fit where it stood")
        XCTAssertNil(view.overrides[.fire], "the clamp is the layout's, not a stored move")
        XCTAssertEqual(grown, layout(view.overrides).frame(for: .fire))

        dragHandle(of: .fire, on: view, to: [42])
        XCTAssertEqual(view.frame(for: .fire), before)
        XCTAssertTrue(view.overrides.isEmpty, "back at its default size is the same as never resized")
    }

    // MARK: Rule 8: the slider and the menu follow

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "TouchLayoutEditorResizeTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// A draft opened on FIRE out in the open, and a canvas wired to it as
    /// the editor wires its own.
    private func wired() -> (TouchLayoutEditorDraft, TouchLayoutEditorCanvas) {
        Self.fireInTheOpen.save(to: defaults)
        let draft = TouchLayoutEditorDraft()
        draft.begin(defaults: defaults)
        let view = canvas(overrides: draft.overrides)
        TouchLayoutEditorCanvasRepresentable.connect(view, to: draft)
        return (draft, view)
    }

    /// What the size control shows for the draft as it stands: where its
    /// slider is, and what its menu says. The chrome builds the control
    /// from the draft's table in just this way.
    private func shown(_ draft: TouchLayoutEditorDraft) -> (slider: CGFloat, title: String) {
        let layout = TouchLayoutEditorChrome.layout(in: Self.phoneLandscape.size, overrides: draft.overrides)
        guard let control = draft.selection else { return (.nan, "") }
        return (TouchLayoutEditorSizeControl.diameter(of: control, in: layout),
                TouchLayoutEditorSizeControl.title(for: draft.selection, in: layout))
    }

    func testTheSliderAndTheMenuFollowAHandleDragAsItHappens() throws {
        let (draft, view) = wired()
        let fire = view.frame(for: .fire)
        XCTAssertTrue(view.beginDrag(at: center(fire)))
        view.endDrag()
        XCTAssertEqual(draft.selection, .fire)
        XCTAssertEqual(shown(draft).slider, 84)
        XCTAssertEqual(shown(draft).title, "Fire size: 100%")

        XCTAssertTrue(view.beginDrag(at: try XCTUnwrap(view.handleCenter)))
        // With the finger still down, after each movement.
        view.continueDrag(to: CGPoint(x: fire.midX - 63, y: fire.midY))
        XCTAssertEqual(shown(draft).slider, 126)
        XCTAssertEqual(shown(draft).title, "Fire size: 150%")
        view.continueDrag(to: CGPoint(x: fire.midX, y: fire.midY + 21))
        XCTAssertEqual(shown(draft).slider, 44, "2 x 21 is 42, under the range")
        XCTAssertEqual(shown(draft).title, "Fire size: 52%")
        view.endDrag()
        XCTAssertEqual(shown(draft).slider, 44)
    }

    func testTheSliderAndTheMenuFollowAPinchAsItHappens() {
        let (draft, view) = wired()
        XCTAssertTrue(view.beginDrag(at: center(view.frame(for: .fire))))
        view.endDrag()

        let first = CGPoint(x: 300, y: 100)
        XCTAssertTrue(view.beginPinch(first, CGPoint(x: 400, y: 100)))
        view.continuePinch(first, CGPoint(x: 450, y: 100))
        XCTAssertEqual(shown(draft).slider, 126)
        XCTAssertEqual(shown(draft).title, "Fire size: 150%")
        view.continuePinch(first, CGPoint(x: 375, y: 100))
        XCTAssertEqual(shown(draft).slider, 63)
        XCTAssertEqual(shown(draft).title, "Fire size: 75%")
        view.endPinch()
    }

    // MARK: Rule 9: one handle drag is one step, and one pinch is one step

    func testAHandleDragInManyMovementsIsOneStepToUndo() {
        let (draft, view) = wired()
        let opened = draft.overrides
        XCTAssertFalse(draft.canUndo)

        dragHandle(of: .fire, on: view, to: stride(from: 43, through: 70, by: 1).map { CGFloat($0) })
        let resized = draft.overrides
        XCTAssertEqual(resized.diameter(for: .fire), 140)

        draft.undo()
        XCTAssertEqual(draft.overrides, opened, "one Undo did not take the whole handle drag back")
        XCTAssertFalse(draft.canUndo, "the handle drag was more than one step")
        draft.redo()
        XCTAssertEqual(draft.overrides, resized)
    }

    func testAPinchInManyMovementsIsOneStepToUndo() {
        let (draft, view) = wired()
        let opened = draft.overrides
        view.selection = .fire

        pinch(on: view, from: 100, to: stride(from: 101, through: 150, by: 1).map { CGFloat($0) })
        let resized = draft.overrides
        XCTAssertEqual(resized.diameter(for: .fire), 126)

        draft.undo()
        XCTAssertEqual(draft.overrides, opened, "one Undo did not take the whole pinch back")
        XCTAssertFalse(draft.canUndo, "the pinch was more than one step")
        draft.redo()
        XCTAssertEqual(draft.overrides, resized)
    }

    /// A move that a second finger turns into a pinch is two gestures, and
    /// two steps: the pinch is taken back first, then the move.
    func testAMoveThatBecomesAPinchIsTwoSteps() {
        let (draft, view) = wired()
        let opened = draft.overrides
        let start = center(view.frame(for: .fire))
        XCTAssertTrue(view.beginDrag(at: start))
        let finger = CGPoint(x: start.x + 50, y: start.y + 30)
        view.continueDrag(to: finger)
        let moved = draft.overrides
        XCTAssertNotEqual(moved, opened)

        let second = CGPoint(x: finger.x + 100, y: finger.y)
        XCTAssertTrue(view.beginPinch(finger, second))
        view.continuePinch(finger, CGPoint(x: finger.x + 120, y: finger.y))
        view.continuePinch(finger, CGPoint(x: finger.x + 150, y: finger.y))
        view.endPinch()
        view.endDrag()
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 126)

        draft.undo()
        XCTAssertEqual(draft.overrides, moved, "the first Undo took back more than the pinch")
        draft.undo()
        XCTAssertEqual(draft.overrides, opened)
        XCTAssertFalse(draft.canUndo)
    }

    /// A handle touched and let go, and a pinch that ends at the size it
    /// began, are no step: there is nothing for Undo to take back.
    func testAGestureThatChangesNothingIsNoStep() throws {
        let (draft, view) = wired()
        view.selection = .fire
        view.layoutIfNeeded()
        XCTAssertTrue(view.beginDrag(at: try XCTUnwrap(view.handleCenter)))
        view.endDrag()
        pinch(on: view, from: 100, to: [130, 100])
        XCTAssertFalse(draft.canUndo)
    }

    // MARK: Rule 10: the handle is not an accessibility element

    /// VoiceOver and Switch Control keep the menu and the slider. The
    /// handle is drawn for a finger: it is not an element, shown or
    /// hidden, and takes no touch of its own (the canvas owns them all).
    func testTheHandleIsNotAnAccessibilityElement() throws {
        let view = canvas()
        let handle = try XCTUnwrap(handleView(in: view))
        for selection in [nil, TouchOverlayControl.fire, .menu] {
            view.selection = selection
            view.layoutIfNeeded()
            XCTAssertFalse(handle.isAccessibilityElement)
            XCTAssertNil(handle.accessibilityLabel)
            XCTAssertFalse(handle.isUserInteractionEnabled)
        }
        XCTAssertFalse(view.isAccessibilityElement)
        XCTAssertNil(view.accessibilityElements)
    }

    /// The canvas follows two fingers: with one, there is no pinch.
    func testTheCanvasTakesMoreThanOneTouch() {
        XCTAssertTrue(canvas().isMultipleTouchEnabled)
    }
}
