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
    /// A 360 pt phone (scale 0.89, where the small buttons are drawn under
    /// 44 pt) and the reference phone (1), each upright and on its side,
    /// and a 13" iPad (1.57) both ways.
    private static let windows = [
        CGRect(x: 0, y: 0, width: 360, height: 780),
        CGRect(x: 0, y: 0, width: 780, height: 360),
        CGRect(x: 0, y: 0, width: 402, height: 874),
        phoneLandscape,
        CGRect(x: 0, y: 0, width: 1032, height: 1376),
        CGRect(x: 0, y: 0, width: 1376, height: 1032),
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

    /// Two frames that are the same to a thousandth of a point: at a scale
    /// that is not a whole number, a frame moved and one worked out differ
    /// in the last bit.
    private func assertEqual(_ a: CGRect, _ b: CGRect, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] {
            XCTAssertEqual(x, y, accuracy: 0.001, "\(message): \(a) is not \(b)", file: file, line: line)
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func handleView(in view: TouchLayoutEditorCanvas) -> UIView? {
        let handles = view.subviews.filter {
            $0.accessibilityIdentifier == TouchLayoutEditorCanvas.handleIdentifier
        }
        XCTAssertEqual(handles.count, 1, "the canvas has one handle view, shown or hidden")
        return handles.first
    }

    /// One whole handle drag: finger down on the middle of the selected
    /// button's handle, then to each of `distances` from the centre the
    /// button had when the finger landed, along `direction`, then up. The
    /// finger lands on the ring and goes the dead band further than each
    /// distance, so at each one the button comes out twice that across.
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
        let ring = view.frame(for: control).width / 2
        for distance in distances {
            let band = TouchLayoutEditorCanvas.handleDeadBand
            let reach = max(distance + (distance > ring ? band : distance < ring ? -band : 0), 0)
            view.continueDrag(to: CGPoint(x: middle.x + direction.dx / length * reach,
                                          y: middle.y + direction.dy / length * reach))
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

    // MARK: Rule 1: one handle, on the ring, towards the middle where that is free

    private static let dot = TouchLayoutEditorCanvas.handleDiameter / 2

    /// Whether a handle dot centred on `point` touches none of `others`
    /// and is wholly inside `usable`.
    private func isClear(_ point: CGPoint, of others: [CGRect], in usable: CGRect) -> Bool {
        usable.insetBy(dx: Self.dot - 0.001, dy: Self.dot - 0.001).contains(point)
            && others.allSatisfy { distance(point, center($0)) >= $0.width / 2 + Self.dot - 0.001 }
    }

    /// The angle between the directions from `from` to `a` and to `b`.
    private func angle(from: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let u = CGVector(dx: a.x - from.x, dy: a.y - from.y), v = CGVector(dx: b.x - from.x, dy: b.y - from.y)
        return abs(atan2(u.dx * v.dy - u.dy * v.dx, u.dx * v.dx + u.dy * v.dy))
    }

    /// Every button at its default place, in every window: one handle, on
    /// the ring, clear of every neighbour and on the screen. It faces the
    /// middle of the usable rect where the dot is clear there, and where
    /// it is not, nowhere nearer the middle's side would have been clear.
    func testTheSelectedButtonCarriesOneHandleOnItsRingTowardsTheMiddleWhereThatIsFree() throws {
        var turned: [String] = []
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
                let others = TouchOverlayControl.allCases.filter { $0 != control }.map { view.frame(for: $0) }
                let at = try XCTUnwrap(view.handleCenter, control.rawValue)
                let name = "\(control.rawValue) in \(window.size)"

                XCTAssertEqual(distance(at, center(frame)), frame.width / 2, accuracy: 0.001,
                               "\(name): the handle's centre is not on the circle")
                XCTAssertTrue(isClear(at, of: others, in: usable),
                              "\(name): the dot at \(at) lies on a neighbour or off the screen")

                let facing = TouchLayoutEditorCanvas.handleCenter(on: frame, towards: middle)
                XCTAssertEqual(angle(from: center(frame), facing, middle), 0, accuracy: 0.0001,
                               "\(name): the premise, what facing the middle means")
                if isClear(facing, of: others, in: usable) {
                    XCTAssertEqual(at.x, facing.x, accuracy: 0.001, "\(name): turned away from a free middle")
                    XCTAssertEqual(at.y, facing.y, accuracy: 0.001, "\(name): turned away from a free middle")
                } else {
                    turned.append(name)
                    // Nothing nearer the middle's side is clear: every
                    // place up to one step short of where it went, either
                    // way round, a quarter of a step apart.
                    let turn = angle(from: center(frame), at, middle)
                    let base = atan2(middle.y - frame.midY, middle.x - frame.midX)
                    let step = TouchLayoutEditorCanvas.handleAngleStep
                    XCTAssertGreaterThan(turn, step / 2, name)
                    var nearer = step / 4
                    while nearer < turn - step {
                        for side in [CGFloat(1), -1] {
                            let point = CGPoint(x: frame.midX + cos(base + side * nearer) * frame.width / 2,
                                                y: frame.midY + sin(base + side * nearer) * frame.width / 2)
                            XCTAssertFalse(isClear(point, of: others, in: usable),
                                           "\(name): turned \(turn) when \(side * nearer) was clear")
                        }
                        nearer += step / 4
                    }
                }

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
        // The premise of the second half: on its side a phone's next-weapon
        // button faces the previous-weapon button, 8 pt away.
        XCTAssertTrue(turned.contains("weaponNextButton in \(Self.phoneLandscape.size)"),
                      "no handle had to turn: \(turned)")
    }

    /// The handle against the neighbours, by touch (review of pull request
    /// 686). With any button selected at the default places, a touch on the
    /// middle of any other button takes that button, and so does a touch
    /// anywhere in another button that is within 22 pt of the handle but
    /// not on the dot.
    func testTheHandleTakesNoTouchInsideANeighbour() throws {
        for window in Self.windows {
            for selected in TouchOverlayControl.allCases {
                for other in TouchOverlayControl.allCases where other != selected {
                    let name = "\(selected.rawValue) selected, \(other.rawValue) touched, in \(window.size)"
                    let view = canvas(in: window)
                    view.selection = selected
                    view.layoutIfNeeded()
                    let handle = try XCTUnwrap(view.handleCenter)
                    let frame = view.frame(for: other)

                    // The point of the other button nearest the handle,
                    // 1 pt inside it, and its middle.
                    let gap = distance(handle, center(frame))
                    let nearest = CGPoint(
                        x: frame.midX + (handle.x - frame.midX) / gap * (frame.width / 2 - 1),
                        y: frame.midY + (handle.y - frame.midY) / gap * (frame.width / 2 - 1))
                    XCTAssertGreaterThan(distance(nearest, handle), Self.dot, "\(name): the dot is on it")
                    for point in [center(frame), nearest] {
                        let probe = canvas(in: window)
                        probe.selection = selected
                        probe.layoutIfNeeded()
                        let before = probe.overrides
                        XCTAssertTrue(probe.beginDrag(at: point), name)
                        probe.continueDrag(to: CGPoint(x: point.x + 3, y: point.y + 3))
                        probe.endDrag()
                        XCTAssertEqual(probe.selection, topmost(at: point, in: probe), "\(name) at \(point)")
                        XCTAssertNil(probe.overrides.diameter(for: selected),
                                     "\(name): a touch at \(point) resized the selected button")
                        XCTAssertNotEqual(probe.overrides, before, "\(name): the touch moved nothing")
                    }
                }
            }
        }
    }

    /// The button drawn on top at `point`: the last in the session's
    /// drawing order whose circle holds it.
    private func topmost(at point: CGPoint, in view: TouchLayoutEditorCanvas) -> TouchOverlayControl? {
        TouchOverlayControl.drawOrder.last { control in
            let frame = view.frame(for: control)
            return distance(point, center(frame)) <= frame.width / 2
        }
    }

    /// On a phone the small buttons are drawn under 44 pt, and a zone of
    /// 22 pt round a point on the ring took in the button's own middle:
    /// dragging a selected MAP by its middle resized it to the largest
    /// size (review of pull request 686). Every selected button moves when
    /// it is dragged from its middle, at every scale.
    func testEverySelectedButtonMovesWhenDraggedFromItsMiddle() {
        var underFortyFour = 0
        for window in Self.windows {
            for control in TouchOverlayControl.allCases {
                let name = "\(control.rawValue) in \(window.size)"
                // Alone on the screen's middle line, so that nothing is
                // drawn over its middle and it has room to move.
                var overrides = TouchOverlayLayoutOverrides.none
                overrides[control] = layout(.none, in: window).clampedOverrideOffset(
                    placing: control, at: CGPoint(x: window.midX, y: window.height * 0.4))
                let view = canvas(overrides: overrides, in: window)
                view.selection = control
                view.layoutIfNeeded()
                let before = view.frame(for: control)
                if before.width < 44 { underFortyFour += 1 }

                XCTAssertTrue(view.beginDrag(at: center(before)), name)
                view.continueDrag(to: CGPoint(x: before.midX - 30, y: before.midY + 20))
                view.endDrag()
                view.layoutIfNeeded()
                XCTAssertNil(view.overrides.diameter(for: control), "\(name): a drag from the middle resized it")
                assertEqual(view.frame(for: control), before.offsetBy(dx: -30, dy: 20),
                            "\(name): a drag from the middle did not move it")
                XCTAssertEqual(view.selection, control)

                // And anywhere else inside its circle that is not the dot:
                // 2 pt inside the ring, a quarter turn from the handle.
                let moved = view.frame(for: control)
                guard let handle = view.handleCenter else { XCTFail(name); continue }
                let radius = moved.width / 2
                let side = CGPoint(x: moved.midX - (handle.y - moved.midY) / radius * (radius - 2),
                                   y: moved.midY + (handle.x - moved.midX) / radius * (radius - 2))
                XCTAssertGreaterThan(distance(side, handle), Self.dot, "\(name): the premise")
                XCTAssertTrue(view.beginDrag(at: side), name)
                view.continueDrag(to: CGPoint(x: side.x + 10, y: side.y))
                view.endDrag()
                view.layoutIfNeeded()
                XCTAssertNil(view.overrides.diameter(for: control), "\(name): a drag from inside the ring resized it")
                assertEqual(view.frame(for: control), moved.offsetBy(dx: 10, dy: 0), name)
            }
        }
        XCTAssertGreaterThanOrEqual(underFortyFour, 8, "the premise: the small buttons on a 360 pt phone")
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
        let out = CGVector(dx: (handle.x - middle.x) / 42, dy: (handle.y - middle.y) / 42)

        // Not dead on the handle: 10 pt outside the ring, 52 pt from the
        // centre of a button 42 pt in radius.
        XCTAssertTrue(view.beginDrag(at: CGPoint(x: handle.x + out.dx * 10, y: handle.y + out.dy * 10)))
        XCTAssertEqual(view.frame(for: .fire), before, "the touch alone changed something")
        XCTAssertTrue(reported.isEmpty)

        // To 74 pt from the centre, in a direction that is not the
        // handle's: 22 pt further out, which less the 4 pt dead band is
        // 18 pt more radius.
        view.continueDrag(to: CGPoint(x: middle.x + 44.4, y: middle.y - 59.2))
        view.layoutIfNeeded()
        var now = view.frame(for: .fire)
        XCTAssertEqual(now.width, 120, accuracy: 0.001)
        XCTAssertEqual(now.height, 120, accuracy: 0.001)
        XCTAssertEqual(now.midX, middle.x, accuracy: 0.001, "the handle moved the button")
        XCTAssertEqual(now.midY, middle.y, accuracy: 0.001, "the handle moved the button")
        XCTAssertEqual(view.overrides.diameter(for: .fire), 120)
        XCTAssertEqual(view.overrides[.fire], Self.fireInTheOpen[.fire], "the stored place changed")

        // Towards the centre makes it smaller, and the size is a whole
        // number of reference points: 36.4 pt from the centre is 15.6 pt
        // further in than it landed, 11.6 pt past the dead band, and
        // 84 - 23.2 is 60.8, stored as 61.
        view.continueDrag(to: CGPoint(x: middle.x - 36.4, y: middle.y))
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

    /// The size follows how far the finger has gone since it landed, not
    /// where it is, and not until it has gone `handleDeadBand`. A finger
    /// that landed anywhere on the handle used to make the size jump by up
    /// to 40 points on half a point of wobble, and after that was put
    /// right 0.3 pt along the radius still took FIRE from 84 to 85 and
    /// left a step (both reviews of pull request 686). A touch that stays
    /// within 4 pt of where it landed, whichever way it goes, changes
    /// nothing and leaves no step to undo.
    func testATouchOnTheHandleThatStaysInTheDeadBandChangesNothingAndLeavesNoStep() throws {
        XCTAssertEqual(TouchLayoutEditorCanvas.handleDeadBand, 4)
        let (draft, view) = wired()
        view.selection = .fire
        view.layoutIfNeeded()
        let opened = draft.overrides
        let before = view.frame(for: .fire)
        let handle = try XCTUnwrap(view.handleCenter)
        let out = CGVector(dx: (handle.x - before.midX) / 42, dy: (handle.y - before.midY) / 42)
        let across = CGVector(dx: -out.dy, dy: out.dx)

        // Everywhere the handle takes a touch: on the dot, inside the ring
        // and out, and at the far edge of its zone.
        for reach in [CGFloat(-12), 0, 12, 21.5] {
            let landed = CGPoint(x: handle.x + out.dx * reach, y: handle.y + out.dy * reach)
            XCTAssertTrue(view.beginDrag(at: landed), "\(reach)")
            view.endDrag()
            XCTAssertEqual(draft.overrides, opened, "landing \(reach) pt along the handle changed the size")

            // A tap that wanders: out, in, sideways and at a slant, each
            // 3.9 pt from where it landed at most.
            XCTAssertTrue(view.beginDrag(at: landed))
            let wanders: [(CGFloat, CGFloat)] = [(0.3, 0), (3.9, 0), (-3.9, 0), (0, 3.9), (0, -3.9),
                                                 (2.7, 2.7), (-2.7, -2.7)]
            for (along, sideways) in wanders {
                view.continueDrag(to: CGPoint(x: landed.x + out.dx * along + across.dx * sideways,
                                              y: landed.y + out.dy * along + across.dy * sideways))
                view.layoutIfNeeded()
                XCTAssertEqual(draft.overrides, opened,
                               "\(along) pt out and \(sideways) pt across, \(reach) pt along the handle")
                XCTAssertEqual(view.frame(for: .fire), before)
            }
            view.endDrag()
            XCTAssertEqual(draft.overrides, opened)
            XCTAssertFalse(draft.canUndo, "a touch that stayed in the dead band left a step")
        }
    }

    /// Past the dead band the size changes, and from where it was: the
    /// band is taken off the change and not jumped over. The first point
    /// of radius comes at 5 pt out, not five at once, and the same going
    /// in. Coming back inside the band puts the size back, and that drag
    /// is no step.
    func testAHandleDragPastTheDeadBandSizesFromWhereTheButtonWas() throws {
        let (draft, view) = wired()
        view.selection = .fire
        view.layoutIfNeeded()
        let opened = draft.overrides
        let before = view.frame(for: .fire)
        let handle = try XCTUnwrap(view.handleCenter)
        let out = CGVector(dx: (handle.x - before.midX) / 42, dy: (handle.y - before.midY) / 42)
        func point(_ along: CGFloat) -> CGPoint {
            CGPoint(x: handle.x + out.dx * (6 + along), y: handle.y + out.dy * (6 + along))
        }

        // The finger lands 6 pt outside the ring. (pt moved along the
        // radius, the diameter that gives)
        XCTAssertTrue(view.beginDrag(at: point(0)))
        let moves: [(CGFloat, CGFloat)] = [(4.2, 84), (4.6, 85), (5, 86), (6.5, 89), (14, 104), (4.6, 85),
                                           (3, 84), (-4.2, 84), (-4.6, 83), (-5, 82), (-14, 64), (-3, 84),
                                           (9, 94)]
        for (along, diameter) in moves {
            view.continueDrag(to: point(along))
            view.layoutIfNeeded()
            XCTAssertEqual(draft.overrides.diameter(for: .fire) ?? 84, diameter, "\(along) pt along the radius")
            XCTAssertEqual(view.frame(for: .fire).midX, before.midX, accuracy: 0.001)
            XCTAssertEqual(view.frame(for: .fire).midY, before.midY, accuracy: 0.001)
        }
        view.endDrag()
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 94)
        draft.undo()
        XCTAssertEqual(draft.overrides, opened, "one handle drag was more than one step")
        XCTAssertFalse(draft.canUndo)

        // Out past the band and back inside it: the size it had, and no step.
        view.overrides = draft.overrides // as `updateUIView` does after an Undo
        view.layoutIfNeeded()
        XCTAssertTrue(view.beginDrag(at: point(0)))
        view.continueDrag(to: point(20))
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 116)
        view.continueDrag(to: point(1))
        view.endDrag()
        XCTAssertEqual(draft.overrides, opened)
        XCTAssertFalse(draft.canUndo, "a handle drag that ended where it began left a step")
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
    /// takes nothing; one inside the button's own circle and off the dot
    /// moves the button, as before.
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
        view.continueDrag(to: CGPoint(x: handle.x + out.dx * 34, y: handle.y + out.dy * 34))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.overrides.diameter(for: .fire), 84 + 17,
                       "12.5 pt further out, 8.5 pt past the dead band, is 17 pt across")

        // Inside the ring the handle is only its dot: 12 pt in from the
        // ring is the dot, and resizes; 14 pt in is the button, and moves.
        var sized = view.frame(for: .fire)
        var grip = try XCTUnwrap(view.handleCenter)
        XCTAssertTrue(view.beginDrag(at: CGPoint(x: grip.x - out.dx * 12, y: grip.y - out.dy * 12)))
        view.continueDrag(to: CGPoint(x: grip.x + out.dx * 2, y: grip.y + out.dy * 2))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.overrides.diameter(for: .fire), 84 + 17 + 20)
        XCTAssertEqual(center(view.frame(for: .fire)).x, sized.midX, accuracy: 0.001)

        sized = view.frame(for: .fire)
        grip = try XCTUnwrap(view.handleCenter)
        let inside = CGPoint(x: grip.x - out.dx * 14, y: grip.y - out.dy * 14)
        XCTAssertTrue(view.beginDrag(at: inside))
        view.continueDrag(to: CGPoint(x: inside.x + 40, y: inside.y + 10))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.frame(for: .fire), sized.offsetBy(dx: 40, dy: 10))
    }

    // MARK: Rule 3: the dot wins over a button underneath it

    /// The dot is kept off the other buttons wherever the ring has a clear
    /// place. A button can have none: one hemmed in by enlarged neighbours
    /// (the next-weapon button beside a previous-weapon button made 140 pt
    /// or more), or one buried under another, which is the case here: FIRE
    /// with USE at its largest set on top of it. Then the dot faces the middle
    /// and lies on USE, and a touch on the dot takes the handle, because
    /// the dot is what is drawn on top there. Round the dot, inside USE,
    /// the touch is USE's.
    func testATouchOnTheDotWinsOverTheButtonUnderItAndTheZoneRoundItDoesNot() throws {
        var overrides = Self.fireInTheOpen
        let fire = layout(overrides).frame(for: .fire)
        overrides.setDiameter(160, for: .use)
        overrides[.use] = layout(overrides).clampedOverrideOffset(placing: .use, at: center(fire))

        func selected() -> TouchLayoutEditorCanvas {
            let view = canvas(overrides: overrides)
            view.selection = .fire
            view.layoutIfNeeded()
            return view
        }
        var view = selected()
        let use = view.frame(for: .use)
        XCTAssertEqual(center(use).x, fire.midX, accuracy: 0.001, "the premise: USE is centred on FIRE")
        XCTAssertEqual(use.width, 160, accuracy: 0.001)
        let handle = try XCTUnwrap(view.handleCenter)
        let usable = layout(overrides).usableRect
        let facing = TouchLayoutEditorCanvas.handleCenter(on: fire, towards: CGPoint(x: usable.midX, y: usable.midY))
        XCTAssertEqual(handle.x, facing.x, accuracy: 0.001, "with nowhere clear the dot faces the middle")
        XCTAssertEqual(handle.y, facing.y, accuracy: 0.001)

        // On the dot, 10 pt from its middle and outside FIRE's ring.
        let out = CGVector(dx: (handle.x - fire.midX) / 42, dy: (handle.y - fire.midY) / 42)
        let onDot = CGPoint(x: handle.x + out.dx * 10, y: handle.y + out.dy * 10)

        // The premise: with FIRE not selected a touch there takes USE.
        let unselected = canvas(overrides: overrides)
        XCTAssertTrue(unselected.beginDrag(at: onDot))
        XCTAssertEqual(unselected.selection, .use)
        unselected.endDrag()

        // With FIRE selected it takes the handle.
        XCTAssertTrue(view.beginDrag(at: onDot))
        XCTAssertEqual(view.selection, .fire, "the button under the dot took the touch")
        view.continueDrag(to: CGPoint(x: onDot.x + out.dx * 19, y: onDot.y + out.dy * 19))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.selection, .fire)
        XCTAssertEqual(view.frame(for: .use), use, "USE moved under a touch on FIRE's dot")
        XCTAssertEqual(view.overrides.diameter(for: .fire), 84 + 30)
        XCTAssertEqual(center(view.frame(for: .fire)).x, fire.midX, accuracy: 0.001)

        // 18 pt from the dot's middle, outside FIRE's ring and inside
        // USE: within the 22 pt, and USE's.
        view = selected()
        let roundDot = CGPoint(x: handle.x + out.dx * 18, y: handle.y + out.dy * 18)
        XCTAssertTrue(view.beginDrag(at: roundDot))
        XCTAssertEqual(view.selection, .use, "the handle's zone took a touch inside another button")
        view.continueDrag(to: CGPoint(x: roundDot.x + 20, y: roundDot.y))
        view.endDrag()
        XCTAssertNil(view.overrides.diameter(for: .fire))
        XCTAssertEqual(view.overrides.diameter(for: .use), 160)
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
        let finger = CGPoint(x: middle.x - 54, y: middle.y)
        view.continueDrag(to: finger)
        XCTAssertEqual(view.overrides.diameter(for: .fire), 100, "12 pt out, 8 pt past the dead band")

        XCTAssertTrue(view.beginPinch(finger, CGPoint(x: finger.x, y: finger.y - 100)))
        XCTAssertEqual(ended, 1)
        view.continueDrag(to: CGPoint(x: middle.x - 70, y: middle.y))
        XCTAssertEqual(view.overrides.diameter(for: .fire), 100, "the handle went on resizing in a pinch")
        view.continuePinch(finger, CGPoint(x: finger.x, y: finger.y - 120))
        XCTAssertEqual(view.overrides.diameter(for: .fire), 120)
        view.endPinch()
        XCTAssertEqual(ended, 2)
    }

    // MARK: Two fingers landing at once (review of pull request 686)

    /// Which finger UIKit lists first means nothing, so what two fingers
    /// landing together pinch is worked out from where both are, and is
    /// the same either way round.
    func testTwoFingersLandingTogetherPinchTheSameButtonWhicheverIsFirst() {
        let empty = CGPoint(x: 300, y: 100), elsewhere = CGPoint(x: 220, y: 160)
        let probe = canvas(overrides: Self.fireInTheOpen)
        let fire = probe.frame(for: .fire), use = probe.frame(for: .use), menu = probe.frame(for: .menu)
        XCTAssertFalse(probe.beginDrag(at: empty), "the premise: nothing is there")
        XCTAssertFalse(probe.beginDrag(at: elsewhere), "the premise: nothing is there")
        let onFire = CGPoint(x: fire.midX + 20, y: fire.midY), onUse = CGPoint(x: use.midX + 5, y: use.midY)
        let onMenu = CGPoint(x: menu.midX, y: menu.midY + 10)

        // (selected before, the two fingers, what is pinched)
        let cases: [(TouchOverlayControl?, CGPoint, CGPoint, TouchOverlayControl?, String)] = [
            (.fire, empty, elsewhere, .fire, "both on empty space: the selected button"),
            (.fire, onFire, onUse, .fire, "one on the selected button: the selected button"),
            (.fire, onFire, empty, .fire, "one on the selected button, one on nothing"),
            (.fire, onUse, empty, .use, "one on another button and none on the selected one: that button"),
            (.fire, onUse, onMenu, .use, "on two other buttons: the one whose finger is nearer its centre"),
            (nil, onUse, onMenu, .use, "nothing selected, on two buttons: the nearer its centre"),
            (nil, onMenu, empty, .menu, "nothing selected, one on a button: that button"),
            (nil, empty, elsewhere, nil, "nothing selected, both on empty space: nothing"),
        ]
        for (selected, a, b, expected, why) in cases {
            for (first, second) in [(a, b), (b, a)] {
                let view = canvas(overrides: Self.fireInTheOpen)
                var ended = 0
                view.onEnd = { ended += 1 }
                view.selection = selected
                view.layoutIfNeeded()
                let before = view.overrides
                XCTAssertEqual(view.beginPinch(landingTogether: first, second), expected != nil, why)
                XCTAssertEqual(view.selection, expected, why)
                let apart = distance(first, second)
                view.continuePinch(first, CGPoint(x: first.x + (second.x - first.x) * 1.5,
                                                  y: first.y + (second.y - first.y) * 1.5))
                view.endPinch()
                view.endDrag()
                XCTAssertGreaterThan(apart, 10)
                if let expected {
                    XCTAssertEqual(view.overrides.diameter(for: expected),
                                   (expected.baseDiameter * 1.5).rounded(), why)
                    XCTAssertEqual(ended, 1, why)
                } else {
                    XCTAssertEqual(view.overrides, before, why)
                    XCTAssertEqual(ended, 0, why)
                }
                XCTAssertEqual(view.selection, expected, "\(why): the selection did not outlive the pinch")
                for control in TouchOverlayControl.allCases {
                    XCTAssertEqual(view.overrides[control], before[control], "\(why): \(control.rawValue) moved")
                }
            }
        }
    }

    // MARK: Through the touch handlers (review of pull request 686)

    /// A touch that is where the test says it is.
    private final class Finger: UITouch {
        var at: CGPoint
        init(at: CGPoint) {
            self.at = at
            super.init()
        }
        override func location(in view: UIView?) -> CGPoint { at }
    }

    func testTouchesAMoveThenASecondFingerThenOneLifting() {
        let view = canvas(overrides: Self.fireInTheOpen)
        var ended = 0
        view.onEnd = { ended += 1 }
        let start = center(view.frame(for: .fire))
        let first = Finger(at: start)
        view.touchesBegan([first], with: nil)
        XCTAssertEqual(view.selection, .fire)
        first.at = CGPoint(x: start.x - 60, y: start.y + 20)
        view.touchesMoved([first], with: nil)
        view.layoutIfNeeded()
        let moved = view.frame(for: .fire)
        XCTAssertEqual(moved.midX, start.x - 60, accuracy: 0.001)
        XCTAssertEqual(ended, 0)

        // A second finger, 100 pt from the first: the move is over.
        let second = Finger(at: CGPoint(x: first.at.x, y: first.at.y - 100))
        view.touchesBegan([second], with: nil)
        XCTAssertEqual(ended, 1)
        first.at.y += 50
        view.touchesMoved([first], with: nil)
        view.layoutIfNeeded()
        XCTAssertEqual(view.overrides.diameter(for: .fire), 126, "150 pt apart from 100")
        XCTAssertEqual(center(view.frame(for: .fire)).x, moved.midX, accuracy: 0.001, "the move went on")
        XCTAssertEqual(center(view.frame(for: .fire)).y, moved.midY, accuracy: 0.001, "the move went on")

        // The first finger lifts: the pinch is over, and the second, still
        // down, moves nothing.
        view.touchesEnded([first], with: nil)
        XCTAssertEqual(ended, 2)
        let pinched = view.frame(for: .fire)
        second.at = CGPoint(x: 120, y: 90)
        view.touchesMoved([second], with: nil)
        view.layoutIfNeeded()
        XCTAssertEqual(view.frame(for: .fire), pinched, "the finger left down started a move")
        view.touchesEnded([second], with: nil)
        XCTAssertEqual(ended, 2)
        XCTAssertEqual(view.selection, .fire)

        // And the canvas is ready for the next finger.
        let next = Finger(at: center(view.frame(for: .use)))
        view.touchesBegan([next], with: nil)
        XCTAssertEqual(view.selection, .use)
        view.touchesEnded([next], with: nil)
    }

    func testTouchesAThirdFingerIsNotFollowed() {
        let view = canvas()
        var ended = 0
        view.onEnd = { ended += 1 }
        view.selection = .use
        let first = Finger(at: CGPoint(x: 300, y: 100)), second = Finger(at: CGPoint(x: 400, y: 100))
        view.touchesBegan([first], with: nil)
        view.touchesBegan([second], with: nil)
        let third = Finger(at: center(view.frame(for: .menu)))
        view.touchesBegan([third], with: nil)
        XCTAssertEqual(view.selection, .use, "a third finger selected what it landed on")

        // The third moving and lifting changes nothing and ends nothing.
        third.at = CGPoint(x: 600, y: 300)
        view.touchesMoved([third], with: nil)
        XCTAssertTrue(view.overrides.isEmpty)
        view.touchesEnded([third], with: nil)
        XCTAssertEqual(ended, 0)

        // The two that were followed are still a pinch.
        second.at.x = 450
        view.touchesMoved([second], with: nil)
        XCTAssertEqual(view.overrides.diameter(for: .use), 96)
        view.touchesEnded([first, second], with: nil)
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(view.selection, .use)
    }

    func testTouchesTwoFingersLandingInOneEvent() {
        // On empty space, with a button selected: that button, and the
        // selection is not dropped when they lift.
        let view = canvas()
        var selections: [TouchOverlayControl?] = []
        view.onSelect = { selections.append($0) }
        view.selection = .use
        let first = Finger(at: CGPoint(x: 300, y: 100)), second = Finger(at: CGPoint(x: 400, y: 100))
        view.touchesBegan([first, second], with: nil)
        second.at.x = 450
        view.touchesMoved([second], with: nil)
        XCTAssertEqual(view.overrides.diameter(for: .use), 96)
        view.touchesEnded([first, second], with: nil)
        XCTAssertEqual(view.selection, .use)
        XCTAssertEqual(selections, [])

        // One on a button and one on nothing, with nothing selected: that
        // button, selected and pinched and not moved.
        let other = canvas()
        let menu = other.frame(for: .menu)
        let on = Finger(at: center(menu)), off = Finger(at: CGPoint(x: menu.midX - 100, y: menu.midY + 100))
        other.touchesBegan([off, on], with: nil)
        XCTAssertEqual(other.selection, .menu)
        on.at.x += 40
        off.at.x -= 40
        other.touchesMoved([on, off], with: nil)
        other.touchesEnded([on, off], with: nil)
        XCTAssertNotNil(other.overrides.diameter(for: .menu))
        XCTAssertNil(other.overrides[.menu], "two fingers landing together moved the button")
        XCTAssertEqual(other.selection, .menu)
    }

    func testTouchesACancelEndsWhatTheFingersWereDoing() {
        // A move cancelled is a move ended, where it was.
        let view = canvas(overrides: Self.fireInTheOpen)
        var ended = 0
        view.onEnd = { ended += 1 }
        let start = center(view.frame(for: .fire))
        let finger = Finger(at: start)
        view.touchesBegan([finger], with: nil)
        finger.at = CGPoint(x: start.x + 30, y: start.y)
        view.touchesMoved([finger], with: nil)
        view.touchesCancelled([finger], with: nil)
        XCTAssertEqual(ended, 1)
        view.layoutIfNeeded()
        let moved = view.frame(for: .fire)
        XCTAssertEqual(moved.midX, start.x + 30, accuracy: 0.001)
        finger.at = CGPoint(x: 100, y: 100)
        view.touchesMoved([finger], with: nil)
        view.layoutIfNeeded()
        XCTAssertEqual(view.frame(for: .fire), moved, "a cancelled finger went on moving the button")

        // A pinch cancelled, both fingers at once, is a pinch ended, and
        // the canvas takes the next touch as a first finger.
        let first = Finger(at: CGPoint(x: 300, y: 100)), second = Finger(at: CGPoint(x: 400, y: 100))
        view.touchesBegan([first], with: nil)
        view.touchesBegan([second], with: nil)
        second.at.x = 450
        view.touchesMoved([second], with: nil)
        XCTAssertEqual(view.overrides.diameter(for: .fire), 126)
        view.touchesCancelled([first, second], with: nil)
        XCTAssertEqual(ended, 2)
        XCTAssertEqual(view.selection, .fire)

        let next = Finger(at: center(view.frame(for: .fire)))
        view.touchesBegan([next], with: nil)
        next.at.x -= 25
        view.touchesMoved([next], with: nil)
        view.touchesEnded([next], with: nil)
        view.layoutIfNeeded()
        XCTAssertEqual(ended, 3)
        XCTAssertEqual(view.frame(for: .fire).midX, moved.midX - 25, accuracy: 0.001)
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
        TouchOverlayLayoutSet(all: Self.fireInTheOpen).save(to: defaults)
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
        view.continueDrag(to: CGPoint(x: fire.midX - 67, y: fire.midY))
        XCTAssertEqual(shown(draft).slider, 126)
        XCTAssertEqual(shown(draft).title, "Fire size: 150%")
        view.continueDrag(to: CGPoint(x: fire.midX, y: fire.midY + 15))
        XCTAssertEqual(shown(draft).slider, 44, "27 pt in, 23 pt past the dead band, is 38, under the range")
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

    // MARK: A change of the window's shape with a gesture under way (#677 with #678)

    /// A handle drag and a pinch each belong to the layout they began in.
    /// When the window changes shape under them they end there, as one
    /// step, and the fingers still down change nothing in the other
    /// shape's layout.
    func testAHandleDragOrAPinchUnderWayEndsInItsOwnLayoutWhenTheShapeChanges() throws {
        let upright = CGRect(x: 0, y: 0, width: 402, height: 874)
        for pinching in [false, true] {
            let (draft, view) = wired()
            XCTAssertEqual(draft.shape, .sideways)
            var ended = 0
            let end = view.onEnd
            view.onEnd = { ended += 1; end?() }
            view.selection = .fire
            view.layoutIfNeeded()
            let opened = draft.layouts
            let fire = view.frame(for: .fire)

            if pinching {
                XCTAssertTrue(view.beginPinch(CGPoint(x: 300, y: 100), CGPoint(x: 400, y: 100)))
                view.continuePinch(CGPoint(x: 300, y: 100), CGPoint(x: 450, y: 100))
            } else {
                let handle = try XCTUnwrap(view.handleCenter)
                XCTAssertTrue(view.beginDrag(at: handle))
                view.continueDrag(to: CGPoint(x: fire.midX - 67, y: fire.midY))
            }
            XCTAssertEqual(draft.layouts[.sideways].diameter(for: .fire), 126)
            let resized = draft.layouts
            XCTAssertEqual(ended, 0)

            // The window turns with the fingers still down.
            view.frame = upright
            view.layoutIfNeeded()
            XCTAssertEqual(draft.shape, .upright)
            XCTAssertEqual(ended, 1, "the gesture did not end when the shape changed")
            XCTAssertEqual(draft.layouts, resized, "the turn itself changed a layout")
            XCTAssertEqual(draft.layouts[.upright], opened[.upright])

            // The fingers go on moving, and lift: nothing more happens.
            view.continuePinch(CGPoint(x: 100, y: 300), CGPoint(x: 350, y: 700))
            view.continueDrag(to: CGPoint(x: 50, y: 50))
            view.endPinch()
            view.endDrag()
            XCTAssertEqual(draft.layouts, resized, "a gesture begun sideways wrote to the upright layout")
            XCTAssertEqual(ended, 1)
            XCTAssertEqual(view.selection, .fire, "the turn dropped the selection")

            // One step, in the layout it was made in.
            draft.undo()
            XCTAssertEqual(draft.layouts, opened)
            XCTAssertFalse(draft.canUndo)
        }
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
