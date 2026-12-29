import CoreGraphics
import UIKit
import XCTest
@testable import Waddle

/// The marks the layout editor draws round its controls (issue #746): four
/// white corners and one handle on the selected one, red corners on any it
/// lies over, two dashed squares and one thin line; no ring, yellow or
/// white, on any button. Numbered as the issue's definition of done
/// numbers its rules. The canvas is driven through the entry points its
/// touch handlers call, with no `UITouch`.
@MainActor
final class TouchLayoutEditorMarksTests: XCTestCase {
    private typealias Marks = TouchLayoutEditorMarks

    /// The layout's reference device on its side (the scale is exactly 1)
    /// and upright.
    private static let sideways = CGRect(x: 0, y: 0, width: 874, height: 402)
    private static let upright = CGRect(x: 0, y: 0, width: 402, height: 874)

    private func canvas(overrides: TouchOverlayLayoutOverrides = .none,
                        in window: CGRect = sideways) -> TouchLayoutEditorCanvas {
        let view = TouchLayoutEditorCanvas(overrides: overrides)
        view.frame = window
        view.layoutIfNeeded()
        return view
    }

    private func layout(_ overrides: TouchOverlayLayoutOverrides = .none,
                        in window: CGRect = sideways) -> TouchOverlayLayout {
        TouchOverlayLayout(bounds: window, safeAreaInsets: .zero, hudReserve: 0, overrides: overrides,
                           pictureRect: TouchOverlayLayout.predictedPictureRect(in: window))
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    /// FIRE out in the open, clear of every other button and of the edges.
    private static var fireInTheOpen: TouchOverlayLayoutOverrides {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -380, y: -130)
        return overrides
    }

    private func button(_ control: TouchOverlayControl, in view: TouchLayoutEditorCanvas) -> UIView? {
        view.subviews.first { $0.accessibilityIdentifier == TouchLayoutEditorCanvas.identifier(for: control) }
    }

    /// The rects a filled layer's path is made of, in the order drawn.
    private func rects(in layer: CAShapeLayer) -> [CGRect] {
        guard let path = layer.path else { return [] }
        var found: [CGRect] = [], points: [CGPoint] = []
        path.applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint:
                points = [element.pointee.points[0]]
            case .addLineToPoint:
                points.append(element.pointee.points[0])
            case .closeSubpath:
                if let first = points.first {
                    found.append(points.dropFirst().reduce(CGRect(origin: first, size: .zero)) {
                        $0.union(CGRect(origin: $1, size: .zero))
                    })
                }
                points = []
            default:
                break
            }
        }
        return found
    }

    private func assertEqual(_ a: [CGRect], _ b: [CGRect], _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, message, file: file, line: line)
        for (x, y) in zip(a, b) {
            for (p, q) in [(x.minX, y.minX), (x.minY, y.minY), (x.width, y.width), (x.height, y.height)] {
                XCTAssertEqual(p, q, accuracy: 0.001, "\(message): \(x) is not \(y)", file: file, line: line)
            }
        }
    }

    // MARK: Rule 1: four corners, and no ring

    /// A small control (48 pt) and a large one (FIRE at its largest): the
    /// corners are those of a square 5 pt outside the frame, each of two
    /// bars 3 pt thick and `max(12, 22%)` of the side long, white with a
    /// 1 pt edge of black at 70%. No button has a border, selected or not.
    func testTheSelectedControlHasFourCornersAtTheStatedPlaceLengthAndThickness() {
        var large = Self.fireInTheOpen
        large.setDiameter(160, for: .fire)
        for (control, overrides, side, length) in [
            (TouchOverlayControl.menu, TouchOverlayLayoutOverrides.none, CGFloat(58), CGFloat(12.76)),
            (.weaponPrev, .none, 58, 12.76),
            (.fire, large, 170, 37.4),
        ] {
            let view = canvas(overrides: overrides)
            XCTAssertEqual(rects(in: view.marks.cornerLayer), [], "corners with nothing selected")
            view.selection = control
            view.layoutIfNeeded()
            let frame = view.frame(for: control)
            XCTAssertEqual(frame.width, side - 10, accuracy: 0.001, "the premise: \(control.rawValue)'s size")
            let square = frame.insetBy(dx: -5, dy: -5)
            XCTAssertEqual(view.marks.selected, square, control.rawValue)

            let bars = rects(in: view.marks.cornerLayer)
            XCTAssertEqual(bars.count, 8, "four corners of two bars each, \(control.rawValue)")
            var expected: [CGRect] = []
            for x in [square.minX, square.maxX] {
                for y in [square.minY, square.maxY] {
                    let right = x == square.maxX, bottom = y == square.maxY
                    expected.append(CGRect(x: right ? x - length : x, y: bottom ? y - 3 : y, width: length, height: 3))
                    expected.append(CGRect(x: right ? x - 3 : x, y: bottom ? y - length : y, width: 3, height: length))
                }
            }
            assertEqual(bars, expected, control.rawValue)
            assertEqual(rects(in: view.marks.cornerEdgeLayer), expected.map { $0.insetBy(dx: -1, dy: -1) },
                        "the black edge, \(control.rawValue)")
            XCTAssertEqual(view.marks.cornerLayer.fillColor, UIColor.white.cgColor)
            XCTAssertEqual(view.marks.cornerEdgeLayer.fillColor, UIColor.black.withAlphaComponent(0.7).cgColor)
            XCTAssertNil(view.marks.cornerLayer.strokeColor)

            for other in TouchOverlayControl.allCases {
                XCTAssertEqual(button(other, in: view)?.layer.borderWidth, 0,
                               "\(other.rawValue) wears a ring with \(control.rawValue) selected")
            }

            view.selection = nil
            XCTAssertEqual(rects(in: view.marks.cornerLayer), [], "the corners outlived the selection")
            XCTAssertEqual(rects(in: view.marks.cornerEdgeLayer), [])
            XCTAssertTrue(view.handle.isHidden, "the handle outlived the selection")
        }
    }

    /// The corners are the pure function's, which is what an editor over
    /// the game will draw too.
    func testTheShortestBarIsTwelvePoints() {
        XCTAssertEqual(Marks.barLength(for: CGRect(x: 0, y: 0, width: 54, height: 54)), 12)
        XCTAssertEqual(Marks.barLength(for: CGRect(x: 0, y: 0, width: 100, height: 100)), 22, accuracy: 0.001)
        // A frame that is not square is marked round the circle drawn in it.
        XCTAssertEqual(Marks.square(round: CGRect(x: 10, y: 20, width: 60, height: 40)),
                       CGRect(x: 15, y: 15, width: 50, height: 50))
    }

    // MARK: Rule 2: where the handle is

    /// For each control at its default place, upright and sideways, the
    /// handle is on the corner of the square nearest the window's middle.
    func testTheHandleIsOnTheCornerNearestTheMiddleAtTheDefaultPlaces() {
        for window in [Self.upright, Self.sideways] {
            for control in TouchOverlayControl.allCases {
                let view = canvas(in: window)
                view.selection = control
                view.layoutIfNeeded()
                let square = view.frame(for: control).insetBy(dx: -5, dy: -5)
                let corners = [square.minX, square.maxX].flatMap { x in
                    [square.minY, square.maxY].map { CGPoint(x: x, y: $0) }
                }
                let nearest = corners.min {
                    hypot($0.x - window.midX, $0.y - window.midY) < hypot($1.x - window.midX, $1.y - window.midY)
                }
                let name = "\(control.rawValue) in \(window.size)"
                XCTAssertFalse(view.handle.isHidden, name)
                XCTAssertEqual(view.handle.center, nearest, name)
                XCTAssertEqual(view.handle.bounds.size, CGSize(width: 26, height: 26), name)
                XCTAssertTrue(window.contains(view.handle.frame), "\(name): the handle is off the screen")
            }
        }
        // The left corner for a control right of the middle, the upper one
        // for a control below it: FIRE, at the lower right.
        let view = canvas()
        view.selection = .fire
        let fire = view.frame(for: .fire)
        XCTAssertEqual(view.handle.center, CGPoint(x: fire.minX - 5, y: fire.minY - 5))
    }

    /// A control clamped against an edge, or into a corner, at its
    /// smallest and its largest: the handle's disc is inside the window.
    func testTheHandleIsInsideTheWindowForAControlAgainstAnEdge() {
        for window in [Self.upright, Self.sideways, CGRect(x: 0, y: 0, width: 360, height: 780),
                       CGRect(x: 0, y: 0, width: 1376, height: 1032)] {
            for control in [TouchOverlayControl.fire, .menu] {
                for diameter in [nil, CGFloat(44), 160] {
                    for x in [CGFloat(0), 0.5, 1] {
                        for y in [CGFloat(0), 0.5, 1] {
                            var overrides = TouchOverlayLayoutOverrides.none
                            overrides.setDiameter(diameter, for: control)
                            overrides[control] = layout(overrides, in: window).clampedOverrideOffset(
                                placing: control, at: CGPoint(x: window.width * x, y: window.height * y))
                            let view = canvas(overrides: overrides, in: window)
                            view.selection = control
                            view.layoutIfNeeded()
                            XCTAssertTrue(window.contains(view.handle.frame),
                                          "\(control.rawValue) at \(view.frame(for: control)) in \(window.size): "
                                          + "the handle is at \(view.handle.frame)")
                        }
                    }
                }
            }
        }
    }

    // MARK: Rule 3: the handle wins a touch in its circle

    /// The handle's circle reaches into the circle of a 48 pt button. A
    /// touch in both pulls the handle; a touch on the button outside the
    /// handle's circle drags the button.
    func testATouchInTheHandlesCircleIsTheHandlesAndOutsideItTheControls() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.weaponPrev] = CGPoint(x: -250, y: -60) // clear of every neighbour
        let view = canvas(overrides: overrides)
        view.selection = .weaponPrev
        view.layoutIfNeeded()
        let before = view.frame(for: .weaponPrev)
        let handle = view.handle.center
        let toward = CGVector(dx: (before.midX - handle.x) / hypot(before.midX - handle.x, before.midY - handle.y),
                              dy: (before.midY - handle.y) / hypot(before.midX - handle.x, before.midY - handle.y))

        // 21 pt from the handle's centre toward the button's: inside the
        // handle's 22 pt and inside the button's circle.
        let both = CGPoint(x: handle.x + toward.dx * 21, y: handle.y + toward.dy * 21)
        XCTAssertLessThan(hypot(both.x - before.midX, both.y - before.midY), before.width / 2,
                          "the premise: the touch is inside the button's circle too")
        XCTAssertTrue(view.beginDrag(at: both))
        XCTAssertTrue(view.isPulling, "a touch in the handle's circle took the button under it")
        view.continueDrag(to: CGPoint(x: both.x - toward.dx * 30, y: both.y - toward.dy * 30))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.overrides[.weaponPrev], overrides[.weaponPrev], "pulling the handle moved the button")
        XCTAssertGreaterThan(view.frame(for: .weaponPrev).width, before.width + 8, "the pull did not resize")

        // 23 pt out the same way: outside the handle's circle, on the button.
        view.overrides = overrides
        view.layoutIfNeeded()
        let outside = CGPoint(x: handle.x + toward.dx * 23, y: handle.y + toward.dy * 23)
        XCTAssertTrue(view.beginDrag(at: outside))
        XCTAssertFalse(view.isPulling, "a touch outside the handle's circle pulled the handle")
        view.continueDrag(to: CGPoint(x: outside.x - 40, y: outside.y))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertNil(view.overrides.diameter(for: .weaponPrev), "dragging the button resized it")
        XCTAssertEqual(view.frame(for: .weaponPrev).midX, before.midX - 40, accuracy: 0.001)
    }

    /// The handle wins over a neighbour too, and takes nothing while it is
    /// not shown: with nothing selected the same touch is the neighbour's.
    func testTheHandleWinsOverANeighbourAndOnlyWhileItIsShown() {
        // USE moved so that its middle is under FIRE's handle.
        let probe = canvas()
        probe.selection = .fire
        probe.layoutIfNeeded()
        let spot = probe.handle.center
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.use] = layout().clampedOverrideOffset(placing: .use, at: spot)

        let view = canvas(overrides: overrides)
        XCTAssertTrue(view.beginDrag(at: spot))
        XCTAssertEqual(view.selection, .use, "the premise: USE is under that spot")
        XCTAssertFalse(view.isPulling)
        view.endDrag()

        view.selection = .fire
        view.layoutIfNeeded()
        XCTAssertTrue(view.beginDrag(at: view.handle.center))
        XCTAssertTrue(view.isPulling, "the neighbour under the handle took its touch")
        XCTAssertEqual(view.selection, .fire)
        view.endDrag()
    }

    /// A touch that begins on the body of another control selects that
    /// control, unless it is within the handle's disc and 4 pt round it.
    /// The issue gave the handle its whole 44 pt circle over any
    /// neighbour; at the default places that made up to half of the
    /// previous-weapon button FIRE's handle (review of #751), so this is
    /// a departure from it. Where no other control is under the touch the
    /// handle keeps the whole circle.
    func testATouchOnAnotherControlsBodyIsThatControlsOutsideTheHandlesGrip() {
        XCTAssertEqual(Marks.handleGrip, 17)
        // FIRE in the open, and USE moved so that its body covers half of
        // the circle round FIRE's handle.
        let probe = canvas(overrides: Self.fireInTheOpen)
        probe.selection = .fire
        probe.layoutIfNeeded()
        let handle = probe.handle.center
        let radius = probe.frame(for: .use).width / 2
        var overrides = Self.fireInTheOpen
        overrides[.use] = layout(overrides).clampedOverrideOffset(
            placing: .use, at: CGPoint(x: handle.x - radius, y: handle.y))
        let view = canvas(overrides: overrides)
        let use = view.frame(for: .use), fire = view.frame(for: .fire)
        var pulledOnUse = 0, pulledOffUse = 0, selected = 0
        for dx in stride(from: CGFloat(-24), through: 24, by: 2) {
            for dy in stride(from: CGFloat(-24), through: 24, by: 2) {
                view.selection = .fire
                view.layoutIfNeeded()
                XCTAssertEqual(view.handle.center, handle, "the premise: the handle is where it was")
                let point = CGPoint(x: handle.x + dx, y: handle.y + dy), far = hypot(dx, dy)
                let onUse = TouchLayoutEditorCanvas.circle(use, contains: point)
                let onFire = TouchLayoutEditorCanvas.circle(fire, contains: point)
                // Not the edges of either rule: a touch is not that exact.
                guard abs(far - 17) > 0.5, abs(far - 22) > 0.5 else { continue }
                let name = "\(dx), \(dy) from the handle, \(far) pt out"
                view.beginDrag(at: point)
                if far < 17 || (far < 22 && !onUse) {
                    XCTAssertTrue(view.isPulling, "the handle did not take it. \(name)")
                    XCTAssertEqual(view.selection, .fire, name)
                    if onUse { pulledOnUse += 1 } else { pulledOffUse += 1 }
                    view.endDrag()
                } else {
                    XCTAssertFalse(view.isPulling, "the handle took a touch that was not its own. \(name)")
                    view.endDrag()
                    // USE is drawn over FIRE; a touch on neither selects nothing.
                    XCTAssertEqual(view.selection, onUse ? .use : onFire ? .fire : nil, name)
                    if onUse { selected += 1 }
                }
                view.layoutIfNeeded()
            }
        }
        XCTAssertGreaterThan(pulledOnUse, 50, "the handle's grip was hardly tried on USE")
        XCTAssertGreaterThan(pulledOffUse, 50, "the handle lost its circle where nothing is under it")
        XCTAssertGreaterThan(selected, 30, "USE was hardly tried outside the grip")
    }

    /// At the default places, whichever control is selected: a touch on
    /// the middle of any other control selects it, and so does a touch
    /// anywhere on it that is more than 17 pt from the handle. In the
    /// windows the review measured, and on a closed Duo on its side where
    /// the previous-weapon button's middle is 20.5 pt from FIRE's handle.
    func testAtTheDefaultPlacesEveryOtherControlCanBeSelectedAtItsMiddle() {
        let windows = TouchLayoutEditorWindows.all.map { CGRect(origin: .zero, size: $0.size) }
        var nearMisses = 0
        for window in windows {
            let view = canvas(in: window)
            for selected in TouchOverlayControl.allCases {
                for other in TouchOverlayControl.allCases where other != selected {
                    let frame = view.frame(for: other)
                    for (dx, dy) in [(0, 0), (0.5, 0), (-0.5, 0), (0, 0.5), (0, -0.5), (0.6, 0.6), (-0.6, -0.6),
                                     (0.6, -0.6), (-0.6, 0.6)] as [(CGFloat, CGFloat)] {
                        view.selection = selected
                        view.layoutIfNeeded()
                        let point = CGPoint(x: frame.midX + dx * frame.width / 2,
                                            y: frame.midY + dy * frame.height / 2)
                        let handle = view.handle.center
                        let far = hypot(point.x - handle.x, point.y - handle.y)
                        let name = "\(other.rawValue) at \(dx), \(dy) with \(selected.rawValue) selected "
                            + "in \(window.size), \(far) pt from the handle"
                        if dx == 0, dy == 0 {
                            XCTAssertGreaterThan(far, 17, "its middle is in the handle's grip. \(name)")
                        }
                        guard abs(far - 17) > 0.5 else { continue }
                        // The top one there, as in play.
                        let top = TouchOverlayControl.drawOrder.last {
                            TouchLayoutEditorCanvas.circle(view.frame(for: $0), contains: point)
                        }
                        view.beginDrag(at: point)
                        if far < 17 || (far < 21.5 && top == selected) {
                            XCTAssertTrue(view.isPulling, name)
                        } else if far < 22.5, top == selected {
                            // On the edge of the handle's circle: either.
                        } else {
                            if far < 22 { nearMisses += 1 }
                            XCTAssertFalse(view.isPulling, "the handle took a touch on a control. \(name)")
                            XCTAssertEqual(view.selection, top, name)
                        }
                        view.endDrag()
                        view.layoutIfNeeded()
                    }
                }
            }
        }
        XCTAssertGreaterThan(nearMisses, 0, "no touch tried was between the grip and the reach: this proved nothing")
    }

    // MARK: The corners stay on the screen

    /// A control against an edge has its corners on the screen: the bars
    /// are the corners of as much of the square as is inside the window,
    /// 1 pt in so that their black is too, and as long as the whole
    /// square's. A square that is inside already is not changed.
    func testTheCornersOfAControlAgainstAnEdgeAreOnTheScreen() {
        let limits = CGRect(x: 0, y: 0, width: 466, height: 678)
        let inside = CGRect(x: 100, y: 100, width: 70, height: 70)
        assertEqual(Marks.corners(of: inside, in: limits), Marks.corners(of: inside), "a square inside")

        let over = CGRect(x: 380, y: -5, width: 70, height: 70)
        let bars = Marks.corners(of: over, in: limits)
        XCTAssertEqual(bars.count, 8)
        let shown = CGRect(x: 380, y: 1, width: 70, height: 64)
        assertEqual(bars, Marks.corners(of: shown), "a square past the top")
        for bar in bars {
            XCTAssertTrue(limits.insetBy(dx: 1, dy: 1).contains(bar), "\(bar) is off the screen")
        }
        XCTAssertEqual(Marks.corners(of: CGRect(x: -200, y: 0, width: 70, height: 70), in: limits), [])

        // Every control at its largest in every corner of every window:
        // each bar the canvas draws, and its black, is on the screen.
        for window in TouchLayoutEditorWindows.all.map({ CGRect(origin: .zero, size: $0.size) }) {
            let base = layout(in: window)
            for control in TouchOverlayControl.allCases {
                for corner in [CGPoint(x: 0, y: 0), CGPoint(x: window.maxX, y: 0), CGPoint(x: 0, y: window.maxY),
                               CGPoint(x: window.maxX, y: window.maxY)] {
                    var overrides = TouchOverlayLayoutOverrides.none
                    overrides.setDiameter(base.diameterRange(for: control).upperBound, for: control)
                    overrides[control] = layout(overrides, in: window)
                        .clampedOverrideOffset(placing: control, at: corner)
                    let view = canvas(overrides: overrides, in: window)
                    view.selection = control
                    view.layoutIfNeeded()
                    let name = "\(control.rawValue) at \(view.frame(for: control)) in \(window.size)"
                    let drawn = rects(in: view.marks.cornerLayer), edged = rects(in: view.marks.cornerEdgeLayer)
                    XCTAssertEqual(drawn.count, 8, name)
                    for bar in drawn + edged {
                        XCTAssertTrue(window.insetBy(dx: -0.001, dy: -0.001).contains(bar),
                                      "\(bar) is off the screen. \(name)")
                    }
                    XCTAssertTrue(window.contains(view.handle.frame), "the handle is off the screen. \(name)")
                }
            }
        }
    }

    // MARK: Rule 4: pulling the handle

    /// A draft opened on FIRE out in the open, and a canvas wired to it as
    /// the editor wires its own.
    private func wired() -> (TouchLayoutEditorDraft, TouchLayoutEditorCanvas) {
        let suite = "TouchLayoutEditorMarksTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        TouchOverlayLayoutSet(all: Self.fireInTheOpen).save(to: defaults)
        let draft = TouchLayoutEditorDraft()
        draft.begin(defaults: defaults)
        let view = canvas(overrides: draft.overrides)
        TouchLayoutEditorCanvasRepresentable.connect(view, to: draft)
        return (draft, view)
    }

    /// The point `ratio` times as far from `center` as `point` is.
    /// Selects FIRE as a player does, by a tap, so that the draft has it
    /// selected too.
    private func tapFire(on view: TouchLayoutEditorCanvas) {
        XCTAssertTrue(view.beginDrag(at: center(view.frame(for: .fire))))
        view.endDrag()
        view.layoutIfNeeded()
    }

    private func scaled(_ point: CGPoint, from center: CGPoint, by ratio: CGFloat) -> CGPoint {
        CGPoint(x: center.x + (point.x - center.x) * ratio, y: center.y + (point.y - center.y) * ratio)
    }

    /// Twice the distance from the centre is twice the diameter, held to
    /// the layout's range; the centre does not move; the ratio is to where
    /// the finger landed, not to where it last was.
    func testPullingTheHandleToTwiceTheDistanceDoublesTheDiameterAboutTheCentre() {
        var small = Self.fireInTheOpen
        small.setDiameter(60, for: .fire)
        let view = canvas(overrides: small)
        var reported = 0, ended = 0
        view.onChange = { _ in reported += 1 }
        view.onEnd = { ended += 1 }
        view.selection = .fire
        view.layoutIfNeeded()
        let before = view.frame(for: .fire), middle = center(before)
        // Not on the handle's centre: wherever in its circle the finger
        // lands, the ratio is of its own distances.
        let grab = CGPoint(x: view.handle.center.x + 6, y: view.handle.center.y - 4)
        XCTAssertTrue(view.beginDrag(at: grab))
        XCTAssertEqual(view.frame(for: .fire), before, "taking hold of the handle changed something")

        view.continueDrag(to: scaled(grab, from: middle, by: 2))
        view.layoutIfNeeded()
        XCTAssertEqual(view.overrides.diameter(for: .fire), 120)
        XCTAssertEqual(view.frame(for: .fire).width, 120, accuracy: 0.001)
        XCTAssertEqual(center(view.frame(for: .fire)).x, middle.x, accuracy: 0.001, "the pull moved the button")
        XCTAssertEqual(center(view.frame(for: .fire)).y, middle.y, accuracy: 0.001, "the pull moved the button")
        XCTAssertEqual(view.overrides[.fire], small[.fire], "the stored place changed")

        view.continueDrag(to: scaled(grab, from: middle, by: 1.5))
        XCTAssertEqual(view.overrides.diameter(for: .fire), 90, "the ratio is not to where the pull began")

        // Held to the range at both ends.
        let range = layout(small).diameterRange(for: .fire)
        view.continueDrag(to: scaled(grab, from: middle, by: 9))
        XCTAssertEqual(view.overrides.diameter(for: .fire), range.upperBound)
        view.continueDrag(to: scaled(grab, from: middle, by: 0.05))
        XCTAssertEqual(view.overrides.diameter(for: .fire), range.lowerBound)
        view.layoutIfNeeded()
        XCTAssertEqual(center(view.frame(for: .fire)).x, middle.x, accuracy: 0.001)

        view.endDrag()
        XCTAssertEqual(reported, 4)
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(view.selection, .fire)
        for control in TouchOverlayControl.allCases where control != .fire {
            XCTAssertNil(view.overrides.diameter(for: control), control.rawValue)
        }
    }

    /// Every size a pull produces is one the layout offers for that button
    /// in that window, a whole number, and the button is wholly on screen:
    /// the range the pinch keeps to.
    func testEverySizeAPullProducesIsInTheLayoutsRangeAndOnScreen() {
        for window in [Self.upright, Self.sideways, CGRect(x: 0, y: 0, width: 360, height: 780),
                       CGRect(x: 0, y: 0, width: 1376, height: 1032)] {
            for control in TouchOverlayControl.allCases {
                let range = layout(in: window).diameterRange(for: control)
                let view = canvas(in: window)
                view.selection = control
                view.layoutIfNeeded()
                for (ratio, expected) in [(CGFloat(40), range.upperBound), (0.01, range.lowerBound), (1.37, nil)] {
                    let middle = center(view.frame(for: control)), grab = view.handle.center
                    XCTAssertTrue(view.beginDrag(at: grab))
                    view.continueDrag(to: scaled(grab, from: middle, by: ratio))
                    view.endDrag()
                    view.layoutIfNeeded()
                    let name = "\(control.rawValue) in \(window.size), pulled to \(ratio)"
                    let stored = view.overrides.diameter(for: control) ?? control.baseDiameter
                    XCTAssertEqual(stored, layout(view.overrides, in: window).shownDiameter(for: control), name)
                    XCTAssertTrue(range.contains(stored), "\(name): \(stored) is outside \(range)")
                    XCTAssertEqual(stored, stored.rounded(), name)
                    if let expected { XCTAssertEqual(stored, expected, name) }
                    XCTAssertTrue(window.insetBy(dx: -0.001, dy: -0.001).contains(view.frame(for: control)),
                                  "\(name): off the screen at \(view.frame(for: control))")
                    XCTAssertNil(view.overrides[control], "\(name): the stored place changed")
                }
            }
        }
    }

    func testAPullInManyMovementsIsOneStepToUndo() {
        let (draft, view) = wired()
        let opened = draft.overrides
        tapFire(on: view)
        let middle = center(view.frame(for: .fire)), grab = view.handle.center
        XCTAssertTrue(view.beginDrag(at: grab))
        for step in 1...50 {
            view.continueDrag(to: scaled(grab, from: middle, by: 1 + CGFloat(step) / 100))
            view.layoutIfNeeded()
        }
        view.endDrag()
        let resized = draft.overrides
        XCTAssertEqual(resized.diameter(for: .fire), 126)

        draft.undo()
        XCTAssertEqual(draft.overrides, opened, "one Undo did not take the whole pull back")
        XCTAssertFalse(draft.canUndo, "the pull was more than one step")
        draft.redo()
        XCTAssertEqual(draft.overrides, resized)
    }

    /// A pull that ends at the size it began is no step, and neither is a
    /// tap on the handle, however the finger wanders under `moveSlop`.
    func testAPullThatChangesNothingIsNoStep() {
        let (draft, view) = wired()
        tapFire(on: view)
        let opened = draft.layouts
        let middle = center(view.frame(for: .fire)), grab = view.handle.center
        XCTAssertTrue(view.beginDrag(at: grab))
        view.continueDrag(to: scaled(grab, from: middle, by: 1.3))
        XCTAssertNotEqual(draft.layouts, opened, "the premise: the pull changed FIRE on the way")
        view.continueDrag(to: grab)
        view.endDrag()
        XCTAssertEqual(draft.layouts, opened)
        XCTAssertFalse(draft.canUndo)

        XCTAssertTrue(view.beginDrag(at: grab))
        for wander in [CGPoint(x: 4.9, y: 0), CGPoint(x: -3, y: 3), CGPoint(x: 0, y: -4.9)] {
            view.continueDrag(to: CGPoint(x: grab.x + wander.x, y: grab.y + wander.y))
            XCTAssertEqual(draft.layouts, opened, "a finger \(wander) from where it landed resized FIRE")
        }
        view.endDrag()
        XCTAssertFalse(draft.canUndo)
        XCTAssertEqual(draft.selection, .fire)
    }

    // MARK: Rule 5: what is up while a finger is down

    /// While a control is dragged the handle is away and the host is told
    /// its chip is in the way; while the handle is pulled it has no arrow
    /// and the host is told its chip is the number alone. Both come back
    /// when the finger lifts.
    func testTheHandleAndChipAreAwayWhileDraggedAndShrunkWhilePulled() {
        let (draft, view) = wired()
        let fire = center(view.frame(for: .fire))
        view.beginDrag(at: fire)
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertFalse(view.handle.isHidden)
        XCTAssertFalse(draft.isHolding)
        XCTAssertFalse(draft.isResizing)

        view.beginDrag(at: fire)
        XCTAssertFalse(view.handle.isHidden, "a touch on the selected button hid its handle")
        view.continueDrag(to: CGPoint(x: fire.x + 30, y: fire.y))
        view.layoutIfNeeded()
        XCTAssertTrue(view.handle.isHidden, "the handle is up while its button is dragged")
        XCTAssertTrue(draft.isHolding)
        XCTAssertFalse(draft.isResizing)
        // The corners travel with it.
        XCTAssertEqual(view.marks.selected, view.frame(for: .fire).insetBy(dx: -5, dy: -5))
        XCTAssertEqual(rects(in: view.marks.cornerLayer).count, 8)
        view.endDrag()
        XCTAssertFalse(view.handle.isHidden, "the handle did not come back")
        XCTAssertFalse(draft.isHolding)

        view.layoutIfNeeded()
        let middle = center(view.frame(for: .fire)), grab = view.handle.center
        view.beginDrag(at: grab)
        XCTAssertTrue(draft.isResizing, "the chip is whole under a pull")
        XCTAssertFalse(draft.isHolding, "the chip is away under a pull")
        XCTAssertFalse(view.handle.isHidden)
        XCTAssertTrue(view.handle.isPulled)
        XCTAssertTrue(view.handle.subviews.allSatisfy(\.isHidden), "a pulled handle kept its arrow")
        view.continueDrag(to: scaled(grab, from: middle, by: 1.4))
        XCTAssertTrue(draft.isResizing)
        view.endDrag()
        XCTAssertFalse(draft.isResizing, "the chip stayed shrunk")
        XCTAssertFalse(view.handle.isPulled)
        XCTAssertFalse(view.handle.subviews.contains(where: \.isHidden), "the arrow did not come back")
    }

    /// A second finger ends a pull where it is and starts a pinch, as it
    /// ends a move.
    func testASecondFingerEndsAPullAndStartsAPinch() {
        let (draft, view) = wired()
        tapFire(on: view)
        let middle = center(view.frame(for: .fire)), grab = view.handle.center
        view.beginDrag(at: grab)
        let pulled = scaled(grab, from: middle, by: 1.25)
        view.continueDrag(to: pulled)
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 105)
        XCTAssertTrue(view.beginPinch(pulled, CGPoint(x: pulled.x + 100, y: pulled.y)))
        XCTAssertFalse(view.isPulling)
        XCTAssertFalse(draft.isResizing)
        view.continuePinch(pulled, CGPoint(x: pulled.x + 120, y: pulled.y))
        view.endPinch()
        view.endDrag()
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 126)
        draft.undo()
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 105, "the pull and the pinch were one step")
    }

    // MARK: The dashed squares

    private func dashed(_ layer: CAShapeLayer, width: CGFloat, alpha: CGFloat,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(layer.lineWidth, width, file: file, line: line)
        XCTAssertNotNil(layer.lineDashPattern, file: file, line: line)
        XCTAssertEqual(layer.strokeColor, UIColor.white.withAlphaComponent(alpha).cgColor, file: file, line: line)
        XCTAssertNil(layer.fillColor, file: file, line: line)
    }

    /// A dashed square, not a ring, shows the default size whenever the
    /// selected control is another size, round the same centre.
    func testADashedSquareMarksTheDefaultSizeWhileTheControlIsAnother() throws {
        let view = canvas(overrides: Self.fireInTheOpen)
        dashed(view.marks.defaultSizeLayer, width: 1.5, alpha: 0.55)
        view.selection = .fire
        view.layoutIfNeeded()
        XCTAssertNil(view.marks.defaultSizeLayer.path, "a dashed square at the default size")

        view.overrides.setDiameter(120, for: .fire)
        view.layoutIfNeeded()
        let fire = view.frame(for: .fire)
        let square = CGRect(x: fire.midX - 42, y: fire.midY - 42, width: 84, height: 84)
        XCTAssertEqual(view.marks.defaultSize, square)
        let path = try XCTUnwrap(view.marks.defaultSizeLayer.path)
        XCTAssertEqual(path.boundingBox, square)
        XCTAssertTrue(path.isRect(nil), "the default size is marked by something other than a square")

        view.selection = nil
        XCTAssertNil(view.marks.defaultSizeLayer.path)
    }

    /// And one marks where a dragged control was when the drag began, at
    /// its size, from the first movement until the finger lifts.
    func testADashedSquareMarksWhereADragBegan() throws {
        let view = canvas()
        dashed(view.marks.startLayer, width: 1.5, alpha: 0.5)
        let fire = view.frame(for: .fire)
        view.beginDrag(at: center(fire))
        XCTAssertNil(view.startSquare, "a touch that has not moved")
        view.continueDrag(to: CGPoint(x: fire.midX - 150, y: fire.midY - 120))
        XCTAssertEqual(view.startSquare, fire)
        let path = try XCTUnwrap(view.marks.startLayer.path)
        XCTAssertEqual(path.boundingBox, fire)
        XCTAssertTrue(path.isRect(nil), "where the drag began is marked by something other than a square")
        view.endDrag()
        XCTAssertNil(view.startSquare)
        XCTAssertNil(view.marks.startLayer.path)
    }

    // MARK: Rule 7: the guide

    /// The line is drawn only while a snap is in force: not before the
    /// drag, not while the control is off every line, and not after.
    func testTheGuideIsDrawnOnlyWhileASnapIsInForce() throws {
        let view = canvas()
        view.onTick = {}
        XCTAssertNil(view.marks.guideLayer.path)
        XCTAssertNil(view.marks.guideEdgeLayer.path)
        let fire = view.frame(for: .fire), use = view.frame(for: .use)
        let start = center(fire)
        view.beginDrag(at: start)
        XCTAssertNil(view.marks.guideLayer.path, "a guide for a touch that has not moved")

        view.continueDrag(to: CGPoint(x: start.x - 220, y: use.midY + 40))
        XCTAssertEqual(view.guides, [], "the premise: FIRE is on no line there")
        XCTAssertNil(view.marks.guideLayer.path, "a guide with no snap in force")
        XCTAssertNil(view.marks.guideEdgeLayer.path)

        view.continueDrag(to: CGPoint(x: start.x - 220, y: use.midY + 2))
        XCTAssertEqual(view.guides.map(\.axis), [.horizontal])
        let line = try XCTUnwrap(view.marks.guideLayer.path).boundingBox
        XCTAssertEqual(line.minY, use.midY, accuracy: 0.001)
        XCTAssertEqual(line.height, 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(view.marks.guideEdgeLayer.path).boundingBox, line)

        view.continueDrag(to: CGPoint(x: start.x - 220, y: use.midY + 40))
        XCTAssertNil(view.marks.guideLayer.path, "the guide outlived its snap")
        view.continueDrag(to: CGPoint(x: start.x - 220, y: use.midY + 2))
        XCTAssertNotNil(view.marks.guideLayer.path)
        view.endDrag()
        XCTAssertNil(view.marks.guideLayer.path, "the guide outlived the drag")
        XCTAssertNil(view.marks.guideEdgeLayer.path)
    }

    /// One thin line in Doom's yellow, `FFFF73`, with a hair of black at
    /// 60% each side.
    func testTheGuideIsOnePointOfDoomsYellowWithAHairOfBlackEachSide() throws {
        let marks = canvas().marks
        XCTAssertEqual(marks.guideLayer.lineWidth, 1)
        XCTAssertEqual(marks.guideLayer.strokeColor,
                       UIColor(red: 1, green: 1, blue: CGFloat(0x73) / 255, alpha: 1).cgColor)
        XCTAssertEqual(marks.guideEdgeLayer.lineWidth, 2, "half a point of black each side of a 1 pt line")
        XCTAssertEqual(marks.guideEdgeLayer.strokeColor, UIColor.black.withAlphaComponent(0.6).cgColor)
        let layers = marks.layer.sublayers ?? []
        XCTAssertLessThan(try XCTUnwrap(layers.firstIndex(of: marks.guideEdgeLayer)),
                          try XCTUnwrap(layers.firstIndex(of: marks.guideLayer)), "the black is over the yellow")
        XCTAssertNotEqual(marks.guideLayer.strokeColor, UIColor.systemYellow.cgColor)
    }

    /// From 8 pt inside one edge of the safe area to 8 pt inside the
    /// other, across for a line across and down for a line down: in a
    /// window that has a safe area, which a canvas on its own does not.
    func testTheGuideRunsInsideTheSafeArea() throws {
        let safe = CGRect(x: 62, y: 0, width: 750, height: 381)
        let across = Marks.ends(of: .init(axis: .horizontal, position: 200, lines: [.middle]), in: safe)
        XCTAssertEqual(across.from, CGPoint(x: 70, y: 200))
        XCTAssertEqual(across.to, CGPoint(x: 804, y: 200))
        let down = Marks.ends(of: .init(axis: .vertical, position: 437, lines: [.middle]), in: safe)
        XCTAssertEqual(down.from, CGPoint(x: 437, y: 8))
        XCTAssertEqual(down.to, CGPoint(x: 437, y: 373))

        // And on the canvas, in a window with insets of its own.
        let host = UIViewController()
        host.additionalSafeAreaInsets = UIEdgeInsets(top: 10, left: 40, bottom: 20, right: 30)
        let window = UIWindow(frame: Self.sideways)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let view = TouchLayoutEditorCanvas(overrides: .none)
        view.onTick = {}
        view.frame = host.view.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.addSubview(view)
        window.layoutIfNeeded()
        let insets = view.safeAreaInsets
        XCTAssertGreaterThanOrEqual(insets.left, 40, "the premise: the canvas has a safe area")
        let inside = view.bounds.inset(by: insets)

        let fire = view.frame(for: .fire), use = view.frame(for: .use)
        view.beginDrag(at: center(fire))
        view.continueDrag(to: CGPoint(x: fire.midX - 220, y: use.midY + 2))
        XCTAssertEqual(view.guides.map(\.axis), [.horizontal], "the premise: FIRE is level with USE")
        let line = try XCTUnwrap(view.marks.guideLayer.path).boundingBox
        XCTAssertEqual(line.minX, inside.minX + 8, accuracy: 0.001)
        XCTAssertEqual(line.maxX, inside.maxX - 8, accuracy: 0.001)
        XCTAssertGreaterThan(line.minX, view.bounds.minX + 8, "the line runs the whole window")
        view.endDrag()
    }

    /// Nothing names what a dragged control lines up with: the canvas has
    /// no label at all, and no words. The buttons' own are symbols now
    /// (issue #712).
    func testNoLabelNamesWhatADraggedControlLinesUpWith() {
        let view = canvas()
        view.onTick = {}
        let fire = view.frame(for: .fire), use = view.frame(for: .use)
        view.beginDrag(at: center(fire))
        view.continueDrag(to: CGPoint(x: fire.midX - 200, y: use.midY + 4))
        XCTAssertEqual(view.guides.count, 1, "the premise: a snap is in force")
        func labels(in view: UIView) -> [UILabel] {
            view.subviews.flatMap { ($0 as? UILabel).map { [$0] } ?? labels(in: $0) }
        }
        let texts = Set(labels(in: view).compactMap(\.text))
        XCTAssertEqual(labels(in: view), [], "the canvas has a label")
        XCTAssertEqual(texts, [], "the canvas says something")
        view.endDrag()
    }

    // MARK: Rule 8: nothing yellow means selected

    private func colors(in layer: CALayer) -> [CGColor] {
        var found = [layer.borderWidth > 0 ? layer.borderColor : nil, layer.backgroundColor].compactMap { $0 }
        if let shape = layer as? CAShapeLayer {
            if shape.path != nil { found += [shape.strokeColor, shape.fillColor].compactMap { $0 } }
        }
        return found + (layer.sublayers ?? []).flatMap(colors(in:))
    }

    /// With a control selected, another lying under it, at another size
    /// than its default, dragged onto a line: nothing drawn on the canvas
    /// is the system's yellow. The one yellow thing is the guide, and it
    /// is Doom's.
    func testNothingOnTheCanvasIsSystemYellow() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides.setDiameter(70, for: .use)
        let view = canvas(overrides: overrides)
        view.onTick = {}
        let fire = view.frame(for: .fire), use = view.frame(for: .use)
        XCTAssertTrue(view.beginDrag(at: center(use)))
        XCTAssertEqual(view.selection, .use, "the premise: the touch is USE's")
        // Level with FIRE and half on it.
        view.continueDrag(to: CGPoint(x: fire.midX - 60, y: fire.midY + 3))
        view.layoutIfNeeded()
        XCTAssertFalse(view.guides.isEmpty, "the premise: USE is on a line")
        XCTAssertFalse(view.marks.overlapped.isEmpty, "the premise: USE lies over something")
        XCTAssertNotNil(view.marks.defaultSize)

        let drawn = colors(in: view.layer)
        XCTAssertGreaterThan(drawn.count, 10, "the premise: the canvas's colours were found")
        let yellow = UIColor.systemYellow.resolvedColor(with: view.traitCollection).cgColor
        for color in drawn {
            XCTAssertNotEqual(color, yellow)
            XCTAssertNotEqual(color, UIColor.systemYellow.cgColor)
        }
        XCTAssertTrue(drawn.contains(TouchLayoutEditorStyle.guide.cgColor), "the guide is not drawn")
        view.endDrag()
    }

    // MARK: Rule 9: what the selected control lies over

    /// Every control the selected one lies over has the same four corners
    /// in red, and no handle: there is one handle, on the selected one.
    func testAControlTheSelectedOneLiesOverHasRedCorners() {
        let view = canvas()
        view.selection = .fire
        view.layoutIfNeeded()
        XCTAssertEqual(view.marks.overlapped, [], "the default arrangement overlaps")
        XCTAssertEqual(rects(in: view.marks.overlappedLayer), [])

        view.overrides.setDiameter(120, for: .fire)
        view.layoutIfNeeded()
        let covered = TouchLayoutEditorChip.overlapped(by: .fire, in: layout(view.overrides))
        XCTAssertFalse(covered.isEmpty, "the premise: FIRE at 120 reaches a neighbour")
        let squares = covered.map { view.frame(for: $0).insetBy(dx: -5, dy: -5) }
        XCTAssertEqual(view.marks.overlapped, squares)
        assertEqual(rects(in: view.marks.overlappedLayer), squares.flatMap { Marks.corners(of: $0) }, "the red corners")
        XCTAssertEqual(view.marks.overlappedLayer.fillColor, TouchLayoutEditorStyle.overlappedRing.cgColor)
        XCTAssertEqual(view.marks.overlappedLayer.fillColor, UIColor.systemRed.cgColor)
        XCTAssertEqual(rects(in: view.marks.cornerLayer).count, 8, "the selected control's own corners")
        XCTAssertEqual(view.subviews.filter { $0 is TouchLayoutEditorHandle }.count, 1)
        XCTAssertEqual(view.handle.center, Marks.handleCenter(for: view.frame(for: .fire).insetBy(dx: -5, dy: -5),
                                                              in: view.bounds))

        view.selection = nil
        XCTAssertEqual(rects(in: view.marks.overlappedLayer), [])
    }

    // MARK: Rule 10: to VoiceOver

    /// The handle is the size: adjustable, named, with the size as its
    /// value, and a step up or down is a twentieth of the default size, as
    /// the slider's was, within the layout's range.
    func testTheHandleIsAnAdjustableSizeToVoiceOver() {
        let (draft, view) = wired()
        tapFire(on: view)
        XCTAssertEqual(draft.selection, .fire)
        let handle = view.handle
        XCTAssertTrue(handle.isAccessibilityElement)
        XCTAssertEqual(handle.accessibilityIdentifier, "layoutEditorSizeHandle")
        XCTAssertEqual(handle.accessibilityLabel, "Size")
        XCTAssertEqual(handle.accessibilityTraits, .adjustable)
        XCTAssertEqual(handle.accessibilityValue, "100 percent")
        XCTAssertFalse(handle.isUserInteractionEnabled, "the canvas owns every touch")

        handle.accessibilityIncrement()
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 88, "one step is a twentieth of 84")
        TouchLayoutEditorCanvasRepresentable.update(view, from: draft)
        view.layoutIfNeeded()
        XCTAssertEqual(handle.accessibilityValue, "105 percent")
        handle.accessibilityDecrement()
        handle.accessibilityDecrement()
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 80)

        let range = layout(draft.overrides).diameterRange(for: .fire)
        for _ in 0..<60 { handle.accessibilityIncrement() }
        XCTAssertEqual(draft.overrides.diameter(for: .fire), range.upperBound)
        for _ in 0..<60 { handle.accessibilityDecrement() }
        XCTAssertEqual(draft.overrides.diameter(for: .fire), range.lowerBound)
        // No touch began any of it and none ended it: one open step, as
        // the card's slider left when VoiceOver stepped it.
        draft.undo()
        XCTAssertNil(draft.overrides.diameter(for: .fire))
        XCTAssertFalse(draft.canUndo)
    }

    /// The corners, the dashed squares and the line take no touches and
    /// are not read; the six buttons still are, under their identifiers.
    func testTheMarksTakeNoTouchAndAreNotRead() throws {
        let view = canvas()
        view.selection = .fire
        view.layoutIfNeeded()
        XCTAssertFalse(view.marks.isUserInteractionEnabled)
        XCTAssertFalse(view.marks.isAccessibilityElement)
        XCTAssertTrue(view.marks.accessibilityElementsHidden)
        XCTAssertEqual(view.marks.subviews, [], "the marks are layers: nothing in them is an element")
        XCTAssertEqual(view.marks.frame, view.bounds)
        for control in TouchOverlayControl.allCases {
            XCTAssertEqual(button(control, in: view)?.accessibilityTraits, .button, control.rawValue)
            XCTAssertEqual(button(control, in: view)?.accessibilityLabel, TouchLayoutEditorCanvas.names[control])
        }
        // Over the buttons, with the handle over everything.
        let order = view.subviews
        let top = TouchOverlayControl.allCases.compactMap { button($0, in: view) }.compactMap(order.firstIndex(of:)).max()
        XCTAssertLessThan(try XCTUnwrap(top), try XCTUnwrap(order.firstIndex(of: view.marks)))
        XCTAssertTrue(order.last === view.handle)
    }
}
