import UIKit
import XCTest
@testable import Waddle

/// The drag-and-drop editor's canvas (issue #115), driven through the same
/// begin/continue/end entry points its touch handlers call, with no UITouch:
/// a drag that starts on a button moves that button and reports the new
/// offsets; a drag that starts on empty space moves nothing; the frames it
/// shows are exactly `TouchOverlayLayout`'s for the same bounds and
/// overrides, so the editor cannot show one arrangement and the session
/// install another.
@MainActor
final class TouchLayoutEditorCanvasTests: XCTestCase {
    private static let phoneLandscape = CGRect(x: 0, y: 0, width: 874, height: 402)

    private func canvas(overrides: TouchOverlayLayoutOverrides = .none) -> TouchLayoutEditorCanvas {
        let view = TouchLayoutEditorCanvas(overrides: overrides)
        view.frame = Self.phoneLandscape
        view.layoutIfNeeded()
        return view
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    /// The editor shows the session's geometry, not its own.
    func testButtonsSitWhereTheLayoutPutsThem() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.use] = CGPoint(x: -80, y: -40)
        let view = canvas(overrides: overrides)
        let expected = TouchOverlayLayout(bounds: Self.phoneLandscape, safeAreaInsets: .zero,
                                          hudReserve: 0, overrides: overrides)
        for control in TouchOverlayControl.allCases {
            XCTAssertEqual(view.frame(for: control), expected.frame(for: control), control.rawValue)
        }
    }

    /// Grab FIRE off-center, drag it, and the button follows the finger with
    /// the grab point kept (no jump to the finger on the first move); the
    /// stored offset is the clamped one for where it ended up; the change is
    /// reported once per move so a host can keep its copy current.
    func testDraggingAButtonMovesItAndReportsTheOffsets() {
        let view = canvas()
        var reported: [TouchOverlayLayoutOverrides] = []
        view.onChange = { reported.append($0) }

        let start = view.frame(for: .fire)
        let grab = CGPoint(x: start.midX + 10, y: start.midY - 8) // inside the circle, off-center
        XCTAssertTrue(view.beginDrag(at: grab), "a touch inside FIRE should start a drag")

        view.continueDrag(to: CGPoint(x: grab.x - 200, y: grab.y - 100))
        view.layoutIfNeeded()
        let moved = view.frame(for: .fire)
        XCTAssertEqual(moved.midX, start.midX - 200, accuracy: 0.001)
        XCTAssertEqual(moved.midY, start.midY - 100, accuracy: 0.001)
        XCTAssertEqual(moved.size, start.size)
        view.endDrag()

        XCTAssertEqual(reported.count, 1)
        XCTAssertEqual(view.overrides[.fire]?.x ?? .nan, -200, accuracy: 0.001)
        XCTAssertEqual(view.overrides[.fire]?.y ?? .nan, -100, accuracy: 0.001)
        for control in TouchOverlayControl.allCases where control != .fire {
            XCTAssertNil(view.overrides[control], "\(control.rawValue) moved without being dragged")
        }
    }

    /// Dragging past the edge parks the button at the edge and stores that,
    /// so the persisted layout is the one the player saw, not the finger's
    /// off-screen position.
    func testDraggingPastTheEdgeStoresTheClampedPosition() {
        let view = canvas()
        let start = view.frame(for: .menu)
        XCTAssertTrue(view.beginDrag(at: center(start)))
        view.continueDrag(to: CGPoint(x: 5000, y: -5000))
        view.layoutIfNeeded()
        view.endDrag()
        let parked = view.frame(for: .menu)
        XCTAssertTrue(Self.phoneLandscape.contains(parked), "\(parked)")
        XCTAssertEqual(parked.maxX, Self.phoneLandscape.maxX, accuracy: 0.001)
        XCTAssertEqual(parked.minY, 0, accuracy: 0.001)
        // And the stored offset reproduces exactly that frame on a fresh layout.
        let fresh = TouchOverlayLayout(bounds: Self.phoneLandscape, safeAreaInsets: .zero,
                                       hudReserve: 0, overrides: view.overrides)
        XCTAssertEqual(fresh.frame(for: .menu), parked)
    }

    /// Empty space starts nothing: the canvas has no stick to draw and no
    /// turn to track, so a miss is a miss.
    func testDragFromEmptySpaceMovesNothing() {
        let view = canvas()
        var reported = 0
        view.onChange = { _ in reported += 1 }
        let before = TouchOverlayControl.allCases.map { view.frame(for: $0) }
        XCTAssertFalse(view.beginDrag(at: CGPoint(x: 437, y: 150)), "the middle of the screen is not a button")
        view.continueDrag(to: CGPoint(x: 100, y: 100))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(TouchOverlayControl.allCases.map { view.frame(for: $0) }, before)
        XCTAssertEqual(reported, 0)
        XCTAssertTrue(view.overrides.isEmpty)
    }

    /// A touch in the square corner outside the drawn circle is a miss, the
    /// same inscribed-circle rule `OverlayButton.point(inside:)` applies in
    /// the session.
    func testCornerOfTheSquareFrameIsNotTheButton() {
        let view = canvas()
        let fire = view.frame(for: .fire)
        XCTAssertFalse(view.beginDrag(at: CGPoint(x: fire.minX + 1, y: fire.minY + 1)))
    }

    /// Setting the overrides from outside (Reset) relays out immediately,
    /// so the editor shows the defaults the moment Reset is tapped.
    func testSettingOverridesRelaysOut() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -300, y: -100)
        let view = canvas(overrides: overrides)
        let moved = view.frame(for: .fire)
        view.overrides = .none
        view.layoutIfNeeded()
        let reset = view.frame(for: .fire)
        XCTAssertNotEqual(moved, reset)
        XCTAssertEqual(reset, TouchOverlayLayout(bounds: Self.phoneLandscape, safeAreaInsets: .zero,
                                                 hudReserve: 0).frame(for: .fire))
    }

    /// The editor's buttons are addressable by UI tests under their own
    /// identifiers, distinct from the in-session overlay's, so a test can
    /// never confuse the two.
    func testEditorButtonsCarryEditorIdentifiers() {
        let view = canvas()
        let ids = Set(view.subviews.compactMap(\.accessibilityIdentifier))
        for control in TouchOverlayControl.allCases {
            XCTAssertTrue(ids.contains(TouchLayoutEditorCanvas.identifier(for: control)),
                          "missing editor button for \(control.rawValue)")
            XCTAssertFalse(ids.contains(control.rawValue),
                           "the editor must not reuse the session overlay's identifier \(control.rawValue)")
        }
    }

    // MARK: Selection and sizes (issue #647)

    /// The editor draws the size the table holds, as the session will.
    func testButtonsAreDrawnAtTheSizeTheLayoutGivesThem() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides.setDiameter(130, for: .fire)
        overrides.setDiameter(44, for: .use)
        let view = canvas(overrides: overrides)
        let expected = TouchOverlayLayout(bounds: Self.phoneLandscape, safeAreaInsets: .zero,
                                          hudReserve: 0, overrides: overrides)
        for control in TouchOverlayControl.allCases {
            XCTAssertEqual(view.frame(for: control), expected.frame(for: control), control.rawValue)
        }
        XCTAssertEqual(view.frame(for: .fire).width, 130, accuracy: 0.001)
        XCTAssertEqual(view.frame(for: .use).width, 44, accuracy: 0.001)
    }

    /// A size set from outside (the host's slider) is on screen at once,
    /// and is not reported back as a change the canvas made.
    func testSettingASizeRelaysOut() {
        let view = canvas()
        var reported = 0
        view.onChange = { _ in reported += 1 }
        var overrides = TouchOverlayLayoutOverrides.none
        overrides.setDiameter(150, for: .use)
        view.overrides = overrides
        view.layoutIfNeeded()
        XCTAssertEqual(view.frame(for: .use).width, 150, accuracy: 0.001)
        XCTAssertEqual(reported, 0)
    }

    /// Touching a button selects it and says so once; it stays selected
    /// after the finger lifts, with the four corners round it and round no
    /// other, and a drag keeps the size.
    func testTouchingAButtonSelectsIt() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.use] = CGPoint(x: -300, y: -100) // clear of FIRE, which it would reach at this size
        overrides.setDiameter(120, for: .use)
        let view = canvas(overrides: overrides)
        var selections: [TouchOverlayControl?] = []
        view.onSelect = { selections.append($0) }
        XCTAssertNil(view.selection)

        let use = view.frame(for: .use)
        XCTAssertTrue(view.beginDrag(at: CGPoint(x: use.midX + 50, y: use.midY)),
                      "50 pt out is inside USE at 120 pt, where a drag must start")
        view.continueDrag(to: CGPoint(x: use.midX - 150, y: use.midY - 100))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.selection, .use)
        XCTAssertEqual(selections, [.use])
        XCTAssertEqual(view.frame(for: .use).width, 120, accuracy: 0.001)
        XCTAssertEqual(view.overrides.diameter(for: .use), 120)
        XCTAssertEqual(marked(in: view), .use)

        // Touching it again is not a new selection.
        XCTAssertTrue(view.beginDrag(at: center(view.frame(for: .use))))
        view.endDrag()
        XCTAssertEqual(selections, [.use])
    }

    /// Touching empty space selects nothing, and another button takes the
    /// corners from the first.
    func testTouchingElsewhereMovesOrClearsTheSelection() {
        let view = canvas()
        var selections: [TouchOverlayControl?] = []
        view.onSelect = { selections.append($0) }
        view.beginDrag(at: center(view.frame(for: .fire)))
        view.endDrag()
        view.beginDrag(at: center(view.frame(for: .menu)))
        view.endDrag()
        XCTAssertEqual(marked(in: view), .menu)
        view.beginDrag(at: CGPoint(x: 437, y: 150))
        view.endDrag()
        XCTAssertNil(view.selection)
        XCTAssertEqual(selections, [.fire, .menu, nil])
        XCTAssertNil(marked(in: view))
    }

    /// The host choosing a control (the chip's actions) marks it here
    /// without the canvas reporting the choice back to the host.
    func testTheHostsSelectionIsShownAndNotEchoed() {
        let view = canvas()
        var echoed = 0
        view.onSelect = { _ in echoed += 1 }
        view.selection = .weaponPrev
        XCTAssertEqual(marked(in: view), .weaponPrev)
        view.selection = nil
        XCTAssertNil(marked(in: view))
        XCTAssertEqual(echoed, 0)
    }

    /// The control the four white corners are drawn round, if they are
    /// drawn: the one whose square, 5 pt outside its frame, is the box of
    /// the corners' path. No button wears a ring to say so (issue #746).
    private func marked(in view: TouchLayoutEditorCanvas) -> TouchOverlayControl? {
        view.layoutIfNeeded()
        for control in TouchOverlayControl.allCases {
            let button = view.subviews.first {
                $0.accessibilityIdentifier == TouchLayoutEditorCanvas.identifier(for: control)
            }
            XCTAssertEqual(button?.layer.borderWidth, 0, "\(control.rawValue) wears a ring")
        }
        guard let box = view.marks.cornerLayer.path?.boundingBox else { return nil }
        XCTAssertEqual(view.marks.cornerLayer.fillColor, UIColor.white.cgColor)
        return TouchOverlayControl.allCases.first { control in
            let square = view.frame(for: control).insetBy(dx: -5, dy: -5)
            return abs(square.minX - box.minX) < 0.01 && abs(square.minY - box.minY) < 0.01
                && abs(square.width - box.width) < 0.01
        }
    }

    // MARK: Overlapping buttons (review of #648)

    /// FIRE at its largest where it stands reaches past the centre of the
    /// previous-weapon button, which is drawn on top of it, here and in
    /// play. A touch on that button takes that button, not FIRE under it.
    func testTheButtonDrawnOnTopTakesTheTouch() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides.setDiameter(160, for: .fire)
        let view = canvas(overrides: overrides)
        let fire = view.frame(for: .fire)
        let prev = center(view.frame(for: .weaponPrev))
        XCTAssertLessThan(hypot(prev.x - fire.midX, prev.y - fire.midY), fire.width / 2 - 1,
                          "the premise: the weapon button's centre is inside FIRE")

        XCTAssertTrue(view.beginDrag(at: prev))
        view.continueDrag(to: CGPoint(x: prev.x - 200, y: prev.y - 100))
        view.endDrag()
        view.layoutIfNeeded()
        XCTAssertEqual(view.selection, .weaponPrev)
        XCTAssertEqual(view.frame(for: .fire), fire, "FIRE moved under a touch on the button over it")
        XCTAssertNotNil(view.overrides[.weaponPrev])
        XCTAssertNil(view.overrides[.fire])

        // Where only FIRE is, FIRE is still what is touched.
        XCTAssertTrue(view.beginDrag(at: CGPoint(x: fire.midX - 40, y: fire.midY + 30)))
        view.endDrag()
        XCTAssertEqual(view.selection, .fire)
    }

    /// The editor stacks its buttons as the session does and leaves them
    /// that way: a dragged button is not brought to the front, because in
    /// play it will not be, and what the editor shows on top must be what
    /// takes the touch there.
    func testButtonsAreStackedInTheSessionsOrderAndStayThatWay() {
        XCTAssertEqual(Set(TouchOverlayControl.drawOrder), Set(TouchOverlayControl.allCases))
        XCTAssertEqual(TouchOverlayControl.drawOrder.count, TouchOverlayControl.allCases.count)
        let view = canvas()
        func stacked() -> [String] {
            view.subviews.compactMap { ($0 as? OverlayButton)?.accessibilityIdentifier }
        }
        let expected = TouchOverlayControl.drawOrder.map(TouchLayoutEditorCanvas.identifier(for:))
        XCTAssertEqual(stacked(), expected)
        view.beginDrag(at: center(view.frame(for: .fire)))
        view.continueDrag(to: CGPoint(x: 300, y: 200))
        view.endDrag()
        XCTAssertEqual(stacked(), expected)
    }
}
