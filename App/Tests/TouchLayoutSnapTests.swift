import CoreGraphics
import UIKit
import XCTest
@testable import Waddle

/// Issue #679's rules for pulling a dragged button into line, numbered as
/// the issue numbers them, on the pure function and then on the canvas.
@MainActor
final class TouchLayoutSnapTests: XCTestCase {
    private let usable = CGRect(x: 0, y: 0, width: 874, height: 402)
    private let bar = CGRect(x: 0, y: 340, width: 874, height: 62)
    /// USE centred at (600, 200), 80 across.
    private let use = CGRect(x: 560, y: 160, width: 80, height: 80)
    private var others: [TouchOverlayControl: CGRect] { [.use: use] }

    private func snap(_ x: CGFloat, _ y: CGFloat, diameter: CGFloat = 60,
                      others: [TouchOverlayControl: CGRect]? = nil) -> TouchLayoutSnap.Result {
        TouchLayoutSnap.snap(wanted: CGPoint(x: x, y: y), diameter: diameter, others: others ?? self.others,
                             usable: usable, statusBar: bar)
    }

    // Rule 2.
    func testACentreNearAnotherButtonsCentreTakesItOnEachAxis() {
        let across = snap(605, 100)
        XCTAssertEqual(across.center, CGPoint(x: 600, y: 100))
        XCTAssertEqual(across.guides, [.init(axis: .vertical, position: 600, lines: [.control(.use)])])
        let down = snap(300, 194)
        XCTAssertEqual(down.center, CGPoint(x: 300, y: 200))
        XCTAssertEqual(down.guides, [.init(axis: .horizontal, position: 200, lines: [.control(.use)])])
    }

    // Rule 3.
    func testACentreNearTheMiddleTakesIt() {
        let result = snap(431, 100)
        XCTAssertEqual(result.center, CGPoint(x: 437, y: 100))
        XCTAssertEqual(result.guides, [.init(axis: .vertical, position: 437, lines: [.middle])])
    }

    // Rule 4: a 60 pt button whose bottom is 5 pt above the bar.
    func testAButtonNearTheStatusBarStandsOnIt() {
        let result = snap(200, 340 - 30 - 5)
        XCTAssertEqual(result.center, CGPoint(x: 200, y: 310))
        XCTAssertEqual(result.guides, [.init(axis: .horizontal, position: 310, lines: [.statusBar])])
        XCTAssertEqual(snap(200, 340 - 30 + 6).center.y, 310, "a bottom 6 pt into the bar is pulled up")
    }

    // Rule 5.
    func testTheAxesSnapByThemselves() {
        XCTAssertEqual(snap(603, 197).guides.count, 2, "both")
        XCTAssertEqual(snap(603, 197).center, CGPoint(x: 600, y: 200))
        XCTAssertEqual(snap(300, 100).guides, [], "neither")
        XCTAssertEqual(snap(300, 100).center, CGPoint(x: 300, y: 100))
    }

    // Rule 6: 6 pt is in, a hair past it is out.
    func testOutsideTheReachAnAxisIsTheFingers() {
        XCTAssertEqual(snap(606, 100).center.x, 600)
        XCTAssertEqual(snap(606.01, 100).center.x, 606.01)
        XCTAssertEqual(snap(606.01, 100).guides, [])
    }

    /// The nearest line wins: USE's centre at 600 against the middle at 437
    /// is no contest, but two buttons 4 pt apart are.
    func testTheNearestLineWins() {
        let other = CGRect(x: 564, y: 0, width: 80, height: 80) // centre x 604
        let result = snap(603, 100, others: [.use: use, .fire: other])
        XCTAssertEqual(result.center.x, 604)
        XCTAssertEqual(result.guides.first?.lines, [.control(.fire)])
    }

    // Rule 7: the middle of a usable rect too narrow for the button at the
    // left edge would put it off screen; the clamp keeps it on, and the
    // line it did not reach is not shown.
    func testTheClampWinsOverTheSnap() {
        let narrow = CGRect(x: 0, y: 0, width: 50, height: 402)
        let result = TouchLayoutSnap.snap(wanted: CGPoint(x: 24, y: 100), diameter: 60, others: [:],
                                          usable: narrow, statusBar: nil)
        XCTAssertEqual(result.center.x, 25, "centred, the clamp's answer for a rect too narrow")
        // A button near the right edge, wanting a centre a neighbour has
        // that would put its edge off screen.
        let edge = CGRect(x: 830, y: 0, width: 40, height: 40) // centre x 850
        let pulled = snap(846, 100, diameter: 80, others: [.menu: edge])
        XCTAssertEqual(pulled.center.x, 834, "inside the window: 874 less the radius")
        XCTAssertEqual(pulled.guides, [], "a line the button is not on")
        // The case that tells the order apart (review of pull request 703):
        // the neighbour's centre is within reach both of where the finger
        // is and of where the clamp puts the button. Snapping first and
        // clamping after gives 834 and no guide; clamping first and
        // snapping after would give 838, 4 pt off screen.
        let neighbour = CGRect(x: 818, y: 0, width: 40, height: 40) // centre x 838
        let held = snap(838, 100, diameter: 80, others: [.menu: neighbour])
        XCTAssertEqual(held.center.x, 834, "the clamp has the last word")
        XCTAssertEqual(held.guides, [], "and the line it moved the button off is not shown")
    }

    /// Rule 11's data: the guide knows everything on its line. Nothing
    /// names them on screen since issue #746: the one line runs through
    /// them, and that is all that says so.
    func testAGuideKnowsEveryButtonOnItsLine() {
        let prev = CGRect(x: 700, y: 170, width: 60, height: 60)  // centre y 200
        let result = snap(300, 198, others: [.use: use, .weaponPrev: prev])
        XCTAssertEqual(result.guides.first?.lines, [.control(.use), .control(.weaponPrev)])
        XCTAssertEqual(snap(200, 306).guides.first?.lines, [.statusBar])
        XCTAssertEqual(snap(436, 100).guides.first?.lines, [.middle])
    }

    // MARK: On the canvas

    private func canvas() -> TouchLayoutEditorCanvas {
        let view = TouchLayoutEditorCanvas(layouts: .none)
        view.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        view.layoutIfNeeded()
        return view
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    // Rule 8 and rule 9: the stored offset redraws the snapped place, and
    // the guides and the dashed square go when the finger lifts.
    func testADragSnapsStoresTheSnappedPlaceAndClearsTheGuidesOnLifting() {
        let view = canvas()
        var ticks = 0
        view.onTick = { ticks += 1 }
        let fire = view.frame(for: .fire), use = view.frame(for: .use)
        let start = center(fire)
        view.beginDrag(at: start)
        // FIRE's centre 4 pt below USE's, 100 pt to the left of where it was.
        view.continueDrag(to: CGPoint(x: start.x - 200, y: use.midY + 4))
        view.layoutIfNeeded()
        XCTAssertEqual(view.frame(for: .fire).midY, use.midY, accuracy: 0.001)
        XCTAssertEqual(view.guides.map(\.axis), [.horizontal])
        XCTAssertNotNil(view.marks.guideLayer.path)
        XCTAssertNotNil(view.startSquare)
        XCTAssertEqual(ticks, 1)
        view.endDrag()
        XCTAssertEqual(view.guides, [])
        XCTAssertNil(view.marks.guideLayer.path)
        XCTAssertNil(view.startSquare)

        let reloaded = TouchOverlayLayout(bounds: view.bounds, safeAreaInsets: .zero, hudReserve: 0,
                                          overrides: view.overrides,
                                          pictureRect: TouchOverlayLayout.predictedPictureRect(in: view.bounds))
        XCTAssertEqual(reloaded.frame(for: .fire).midY, use.midY, accuracy: 0.001, "saved and loaded, still level")
    }

    // Rule 10: one tick coming into line, none staying, one coming back.
    func testOneTickForEachTimeTheButtonComesIntoLine() {
        let view = canvas()
        var ticks = 0
        view.onTick = { ticks += 1 }
        let start = center(view.frame(for: .fire)), use = view.frame(for: .use)
        view.beginDrag(at: start)
        view.continueDrag(to: CGPoint(x: start.x - 200, y: use.midY + 3))
        view.continueDrag(to: CGPoint(x: start.x - 210, y: use.midY - 2))
        view.continueDrag(to: CGPoint(x: start.x - 220, y: use.midY + 1))
        XCTAssertEqual(ticks, 1, "staying in line")
        view.continueDrag(to: CGPoint(x: start.x - 220, y: use.midY + 40))
        XCTAssertEqual(view.guides, [], "dragged on past the pull")
        view.continueDrag(to: CGPoint(x: start.x - 220, y: use.midY + 2))
        XCTAssertEqual(ticks, 2, "back in line")
        view.endDrag()
    }

    // Rule 11, as issue #746 left it: no label, wherever the button is.
    // Along the top edge, level with MAP, was where the label had no room
    // above and went below; now the line is all there is, and it stays
    // inside the window.
    func testThereIsNoLabelWhereverTheButtonIsAndTheLineStaysOnScreen() throws {
        let view = canvas()
        view.onTick = {}
        let menu = view.frame(for: .menu), automap = view.frame(for: .automap)
        view.beginDrag(at: center(menu))
        view.continueDrag(to: CGPoint(x: center(menu).x - 40, y: automap.midY + 2))
        XCTAssertEqual(view.guides.map(\.axis), [.horizontal], "the premise: MENU is level with MAP")
        let line = try XCTUnwrap(view.marks.guideLayer.path).boundingBox
        XCTAssertTrue(view.bounds.contains(line), "\(line)")
        XCTAssertEqual(line.minX, 8, accuracy: 0.001)
        XCTAssertEqual(line.maxX, view.bounds.maxX - 8, accuracy: 0.001)
        XCTAssertFalse(view.subviews.contains { $0 is UILabel }, "something names the line")
        view.endDrag()
    }

    // Rule 12: a dashed square is where the button was, at its size.
    func testTheStartSquareIsWhereTheButtonWas() {
        let view = canvas()
        let fire = view.frame(for: .fire)
        view.beginDrag(at: center(fire))
        XCTAssertNil(view.startSquare, "a touch that has not moved")
        view.continueDrag(to: CGPoint(x: fire.midX - 150, y: fire.midY - 120))
        XCTAssertEqual(view.startSquare, fire)
        XCTAssertEqual(view.marks.startLayer.path?.isRect(nil), true, "a ring, not a square")
        view.endDrag()
        XCTAssertNil(view.startSquare)
    }

    // Rule 9: the guides and the squares take no touch and are not read.
    func testTheGuidesAndSquaresAreNotTouchedOrRead() {
        let view = canvas()
        XCTAssertFalse(view.marks.isUserInteractionEnabled)
        XCTAssertFalse(view.marks.isAccessibilityElement)
        XCTAssertTrue(view.marks.accessibilityElementsHidden)
    }
}
