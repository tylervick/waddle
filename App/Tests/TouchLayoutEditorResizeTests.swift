import CoreGraphics
import UIKit
import XCTest
@testable import Waddle

/// The layout editor's canvas under one finger and two (issue #678): a
/// finger on a button moves it and never resizes it, two pinch the selected
/// one from anywhere, and the marks say what is selected and what it covers.
/// What one finger does on the handle is `TouchLayoutEditorMarksTests`'.
/// The canvas is driven through the entry points its touch handlers call
/// (`beginDrag`/`continueDrag`/`endDrag` for one finger,
/// `beginPinch`/`continuePinch`/`endPinch` for two), and through the touch
/// handlers themselves with a `UITouch` subclass. Where a rule is about the
/// chip or about Undo, the canvas is wired to a draft as
/// `TouchLayoutEditorCanvasRepresentable` wires it.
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

    // MARK: One finger moves, and only moves

    /// Every selected button moves when it is dragged from its middle or
    /// from just inside its edge, at every scale, wherever that is outside
    /// the circle of the handle on its corner; inside that circle the
    /// touch is the handle's, and resizes (issue #746). On a phone the
    /// small buttons are drawn under 44 pt, and a handle there once took
    /// every touch on them (review of pull request 686): this one takes
    /// its own circle and no more, so the middle and at least seven of the
    /// eight directions tried here still move the button, and all eight
    /// where the button is big enough to keep the handle off its edge.
    func testEverySelectedButtonMovesWhereverItIsDraggedFromOutsideTheHandle() {
        var handledAnywhere = 0
        for window in Self.windows {
            for control in TouchOverlayControl.allCases {
                var overrides = TouchOverlayLayoutOverrides.none
                overrides[control] = layout(.none, in: window).clampedOverrideOffset(
                    placing: control, at: CGPoint(x: window.midX, y: window.height * 0.4))
                let view = canvas(overrides: overrides, in: window)
                view.selection = control
                view.layoutIfNeeded()
                var moved = 0, handled = 0
                for turn in stride(from: CGFloat(0), to: 2 * .pi, by: .pi / 4) {
                    for reach in [CGFloat(0), 0.95] {
                        let name = "\(control.rawValue) in \(window.size), \(reach) out at \(turn)"
                        let before = view.frame(for: control)
                        let grab = CGPoint(x: before.midX + cos(turn) * before.width / 2 * reach,
                                           y: before.midY + sin(turn) * before.width / 2 * reach)
                        let handle = view.handle.center
                        if hypot(grab.x - handle.x, grab.y - handle.y) <= 22 {
                            // The handle's: a pull, which moves nothing.
                            handled += 1
                            XCTAssertTrue(view.beginDrag(at: grab), name)
                            XCTAssertTrue(view.isPulling, name)
                            view.continueDrag(to: CGPoint(x: grab.x - 12, y: grab.y + 9))
                            view.continueDrag(to: grab)
                            view.endDrag()
                            view.layoutIfNeeded()
                            assertEqual(view.frame(for: control), before, name)
                            continue
                        }
                        moved += 1
                        XCTAssertTrue(view.beginDrag(at: grab), name)
                        XCTAssertFalse(view.isPulling, name)
                        view.continueDrag(to: CGPoint(x: grab.x - 12, y: grab.y + 9))
                        view.layoutIfNeeded()
                        assertEqual(view.frame(for: control), before.offsetBy(dx: -12, dy: 9), name)
                        view.continueDrag(to: grab)
                        view.endDrag()
                        view.layoutIfNeeded()
                        XCTAssertNil(view.overrides.diameter(for: control), name)
                    }
                }
                // The middle, and every direction but, at most, the handle's.
                XCTAssertLessThanOrEqual(handled, 1,
                                         "\(control.rawValue) in \(window.size): the handle took \(handled) of 16")
                XCTAssertEqual(moved + handled, 16, "\(control.rawValue) in \(window.size)")
                // The handle's circle reaches 0.95 of the way out on a
                // button whose radius is under 45 pt or so, and not on FIRE
                // on an iPad.
                let radius = view.frame(for: control).width / 2
                XCTAssertEqual(handled, (radius + 5) * 2.squareRoot() - radius * 0.95 <= 22 ? 1 : 0,
                               "\(control.rawValue) in \(window.size), \(radius) pt in radius")
                handledAnywhere += handled
            }
        }
        XCTAssertGreaterThan(handledAnywhere, 0, "the premise: the handle was ever in the way")
    }

    /// A tap chooses a button, and a finger that taps wanders: under
    /// `moveSlop` nothing moves and there is no step. Past it the button
    /// is under the finger as if there had been no slop.
    func testATapThatWandersMovesNothingAndLeavesNoStep() {
        let (draft, view) = wired()
        let opened = draft.layouts
        let fire = center(view.frame(for: .fire))
        XCTAssertTrue(view.beginDrag(at: fire))
        for wander in [CGPoint(x: 4.9, y: 0), CGPoint(x: -3, y: 3), CGPoint(x: 0, y: -4.9)] {
            view.continueDrag(to: CGPoint(x: fire.x + wander.x, y: fire.y + wander.y))
            XCTAssertEqual(draft.layouts, opened, "a finger \(wander) from where it landed moved FIRE")
        }
        view.endDrag()
        XCTAssertEqual(draft.selection, .fire)
        XCTAssertFalse(draft.canUndo)

        XCTAssertTrue(view.beginDrag(at: fire))
        view.continueDrag(to: CGPoint(x: fire.x + 6, y: fire.y))
        view.layoutIfNeeded()
        XCTAssertEqual(view.frame(for: .fire).midX, fire.x + 6, accuracy: 0.001)
        // Once it is moving, back where it landed is a place like any other.
        view.continueDrag(to: CGPoint(x: fire.x + 2, y: fire.y))
        view.layoutIfNeeded()
        XCTAssertEqual(view.frame(for: .fire).midX, fire.x + 2, accuracy: 0.001)
        view.endDrag()
        XCTAssertTrue(draft.canUndo)
    }

    /// The chip is out of the way while a finger has a button it was not
    /// on before, or moves one; a tap on the selected button leaves it up.
    /// (While the handle is pulled it is the number alone:
    /// `TouchLayoutEditorMarksTests`.)
    func testTheChipIsAwayWhileAButtonIsHeld() {
        let (draft, view) = wired()
        let fire = center(view.frame(for: .fire))
        view.beginDrag(at: fire)
        XCTAssertTrue(draft.isHolding, "the chip opens under a finger that may be about to drag")
        view.endDrag()
        XCTAssertFalse(draft.isHolding)

        view.beginDrag(at: fire)
        XCTAssertFalse(draft.isHolding, "touching the selected button hid its chip")
        view.continueDrag(to: CGPoint(x: fire.x + 30, y: fire.y))
        XCTAssertTrue(draft.isHolding)
        // A second finger makes it a pinch, which the chip shows the size of.
        view.beginPinch(CGPoint(x: fire.x + 30, y: fire.y), CGPoint(x: 300, y: 100))
        XCTAssertFalse(draft.isHolding)
        view.endPinch()
        view.beginDrag(at: CGPoint(x: 300, y: 100))
        XCTAssertFalse(draft.isHolding)
        view.endDrag()
    }

    // MARK: What the canvas draws round the buttons

    private func border(of control: TouchOverlayControl, in view: TouchLayoutEditorCanvas) -> CGFloat? {
        view.subviews.first {
            $0.accessibilityIdentifier == TouchLayoutEditorCanvas.identifier(for: control)
        }?.layer.borderWidth
    }

    /// The selected button carries four corners and nothing else at its
    /// default size; at another, a dashed square round the same centre
    /// shows the default. A button it lies over has corners in red, and no
    /// other has any. No button wears a ring, whatever it is: there is no
    /// `TouchLayoutEditorStyle.selectedRing` to compare one with (issue
    /// #746).
    func testTheMarksSayWhatIsSelectedWhatItCoversAndHowBigItWas() throws {
        let view = canvas()
        func noRings(_ when: String) {
            for control in TouchOverlayControl.allCases {
                XCTAssertEqual(border(of: control, in: view), 0, "\(control.rawValue) wears a ring, \(when)")
            }
        }
        XCTAssertNil(view.marks.selected)
        XCTAssertNil(view.marks.defaultSize)
        noRings("with nothing selected")
        view.selection = .fire
        view.layoutIfNeeded()
        XCTAssertEqual(view.marks.selected, view.frame(for: .fire).insetBy(dx: -5, dy: -5))
        XCTAssertNotNil(view.marks.cornerLayer.path)
        XCTAssertEqual(view.marks.cornerLayer.fillColor, UIColor.white.cgColor)
        XCTAssertNil(view.marks.defaultSize, "a dashed square at the default size")
        XCTAssertEqual(view.marks.overlapped, [])
        noRings("with FIRE selected")

        view.overrides.setDiameter(120, for: .fire)
        view.layoutIfNeeded()
        let box = try XCTUnwrap(view.marks.defaultSizeLayer.path).boundingBox
        XCTAssertEqual(box.width, 84, accuracy: 0.01)
        XCTAssertEqual(box.midX, view.frame(for: .fire).midX, accuracy: 0.01)
        XCTAssertEqual(box.midY, view.frame(for: .fire).midY, accuracy: 0.01)
        let covered = TouchLayoutEditorChip.overlapped(by: .fire, in: layout(view.overrides))
        XCTAssertFalse(covered.isEmpty, "the premise: FIRE at 120 reaches a neighbour")
        XCTAssertEqual(view.marks.overlapped, covered.map { view.frame(for: $0).insetBy(dx: -5, dy: -5) })
        XCTAssertEqual(view.marks.overlappedLayer.fillColor, TouchLayoutEditorStyle.overlappedRing.cgColor)
        XCTAssertNotNil(view.marks.overlappedLayer.path)
        noRings("with FIRE over its neighbours")

        view.selection = nil
        XCTAssertNil(view.marks.defaultSizeLayer.path)
        XCTAssertNil(view.marks.cornerLayer.path)
        XCTAssertNil(view.marks.overlappedLayer.path)
        noRings("with nothing selected again")
    }

    /// VoiceOver chooses a button here by a double tap, by its name. In
    /// play the same buttons take touches straight through.
    func testTheButtonsAreButtonsToVoiceOver() {
        let view = canvas()
        for control in TouchOverlayControl.allCases {
            let button = view.subviews.first {
                $0.accessibilityIdentifier == TouchLayoutEditorCanvas.identifier(for: control)
            }
            XCTAssertEqual(button?.accessibilityTraits, .button, control.rawValue)
            XCTAssertEqual(button?.accessibilityLabel, TouchLayoutEditorCanvas.names[control])
        }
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

    // MARK: Rule 7: the layout's range, and on the screen

    /// However far a pinch goes, the size is one the layout offers
    /// for that button in that window, a whole number, and the button is
    /// wholly inside the window: also FIRE, MAP and MENU, which start
    /// against its edges.
    func testEverySizeAPinchProducesIsInTheLayoutsRangeAndOnScreen() {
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

    // MARK: Rule 8: the chip follows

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
    private func wired(apart: Bool = false) -> (TouchLayoutEditorDraft, TouchLayoutEditorCanvas) {
        var layouts = TouchOverlayLayoutSet(all: Self.fireInTheOpen)
        if apart { layouts.keepApart() }
        layouts.save(to: defaults)
        let draft = TouchLayoutEditorDraft()
        draft.begin(defaults: defaults)
        let view = canvas(overrides: draft.overrides)
        TouchLayoutEditorCanvasRepresentable.connect(view, to: draft)
        return (draft, view)
    }

    /// What the chip shows for the draft as it stands: the size it is
    /// reading, and the number it says.
    private func shown(_ draft: TouchLayoutEditorDraft) -> (diameter: CGFloat, percent: Int) {
        let layout = TouchLayoutEditorSpace(size: Self.phoneLandscape.size).layout(draft.overrides)
        guard let control = draft.selection else { return (.nan, 0) }
        return (TouchLayoutEditorChip.diameter(of: control, in: layout),
                TouchLayoutEditorChip.percent(of: control, in: layout))
    }

    /// The chip's number follows a pinch as it happens, and the chip is
    /// whole the while: a pinch is not a pull of the handle.
    func testTheChipFollowsAPinchAsItHappens() {
        let (draft, view) = wired()
        XCTAssertTrue(view.beginDrag(at: center(view.frame(for: .fire))))
        view.endDrag()

        let first = CGPoint(x: 300, y: 100)
        XCTAssertTrue(view.beginPinch(first, CGPoint(x: 400, y: 100)))
        view.continuePinch(first, CGPoint(x: 450, y: 100))
        XCTAssertEqual(shown(draft).diameter, 126)
        XCTAssertEqual(shown(draft).percent, 150)
        XCTAssertFalse(draft.isHolding, "the chip is away under a pinch")
        XCTAssertFalse(draft.isResizing, "the chip is the number alone under a pinch")
        view.continuePinch(first, CGPoint(x: 375, y: 100))
        XCTAssertEqual(shown(draft).diameter, 63)
        XCTAssertEqual(shown(draft).percent, 75)
        view.endPinch()
    }

    // MARK: Rule 9: one pinch is one step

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

    /// A pinch that ends at the size it began is no step.
    func testAPinchThatChangesNothingIsNoStep() {
        let (draft, view) = wired()
        view.selection = .fire
        pinch(on: view, from: 100, to: [130, 100])
        XCTAssertFalse(draft.canUndo)
    }

    // MARK: A change of the window's shape with a gesture under way (#677 with #678)

    /// A move and a pinch each belong to the layout they began in.
    /// When the window changes shape under them they end there, as one
    /// step, and the fingers still down change nothing in the other
    /// shape's layout.
    func testAMoveOrAPinchUnderWayEndsInItsOwnLayoutWhenTheShapeChanges() {
        let upright = CGRect(x: 0, y: 0, width: 402, height: 874)
        for pinching in [false, true] {
            let (draft, view) = wired(apart: true)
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
                XCTAssertTrue(view.beginDrag(at: center(fire)))
                view.continueDrag(to: CGPoint(x: fire.midX - 67, y: fire.midY))
            }
            let resized = draft.layouts
            XCTAssertNotEqual(resized[.sideways], opened[.sideways], "the premise: the gesture changed FIRE")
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

    /// The canvas follows two fingers: with one, there is no pinch.
    func testTheCanvasTakesMoreThanOneTouch() {
        XCTAssertTrue(canvas().isMultipleTouchEnabled)
    }
}
