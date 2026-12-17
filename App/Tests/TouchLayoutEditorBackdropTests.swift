import UIKit
import XCTest
@testable import Waddle

/// What the layout editor's controls are arranged over (issue #701): the
/// still is where the session will draw the picture, its status bar where
/// the layout says the bar is, and the two touch areas are where
/// `TouchTrackRouter` sends a touch, none of it touchable or read aloud.
@MainActor
final class TouchLayoutEditorBackdropTests: XCTestCase {
    private static let windows: [CGRect] = [
        CGRect(x: 0, y: 0, width: 402, height: 874),   // iPhone 18 Pro upright
        CGRect(x: 0, y: 0, width: 874, height: 402),   // and sideways
        CGRect(x: 0, y: 0, width: 466, height: 678),   // iPhone Duo closed
        CGRect(x: 0, y: 0, width: 951, height: 669),   // and open
        CGRect(x: 0, y: 0, width: 1032, height: 1376), // iPad
        CGRect(x: 0, y: 0, width: 1376, height: 400),  // a window wider than the still
    ]

    private func canvas(_ bounds: CGRect, scheme: TouchControlScheme = .modern) -> TouchLayoutEditorCanvas {
        let view = TouchLayoutEditorCanvas(layouts: .none, scheme: scheme)
        view.frame = bounds
        view.layoutIfNeeded()
        return view
    }

    func testTheStillIsBundled() {
        XCTAssertNotNil(UIImage(named: TouchLayoutEditorBackdrop.imageName), "the backdrop's still is not in the app")
    }

    /// Definition of done 1: in every window the still fills the predicted
    /// picture and no more, and its bottom 16 percent, the game's status
    /// bar, is the layout's status bar band.
    func testTheStillIsWhereThePictureWillBeAndItsBarWhereTheBarIs() {
        for bounds in Self.windows {
            let view = canvas(bounds)
            let picture = TouchOverlayLayout.predictedPictureRect(in: bounds)
            XCTAssertEqual(view.backdrop.picture.frame, picture, "\(bounds.size)")
            XCTAssertTrue(view.backdrop.picture.clipsToBounds, "the still is drawn outside the picture")
            let still = view.backdrop.still.frame
            XCTAssertEqual(still.minY, 0, accuracy: 0.001, "\(bounds.size)")
            XCTAssertEqual(still.height, picture.height, accuracy: 0.001, "\(bounds.size)")
            XCTAssertEqual(still.midX, picture.width / 2, accuracy: 0.001, "\(bounds.size)")
            let layout = TouchOverlayLayout(bounds: bounds, safeAreaInsets: .zero, hudReserve: 0,
                                            pictureRect: picture)
            let stillBarTop = picture.minY + still.maxY * (1 - TouchOverlayLayout.statusBarFraction)
            XCTAssertEqual(stillBarTop, layout.statusBarBand.minY, accuracy: 0.5, "\(bounds.size)")
        }
    }

    /// The still keeps its own proportions: as tall as the picture, cut at
    /// its sides when the picture is narrower and black beside it when wider.
    func testTheStillKeepsItsProportions() {
        let image = CGSize(width: 2, height: 1)
        XCTAssertEqual(TouchLayoutEditorBackdrop.stillFrame(imageSize: image, in: CGSize(width: 400, height: 300)),
                       CGRect(x: -100, y: 0, width: 600, height: 300))
        XCTAssertEqual(TouchLayoutEditorBackdrop.stillFrame(imageSize: image, in: CGSize(width: 900, height: 300)),
                       CGRect(x: 150, y: 0, width: 600, height: 300))
    }

    /// Definition of done 4: the areas are the router's own split, so a
    /// touch anywhere in the one outlined Move is a stick and anywhere in
    /// the one outlined Look turns.
    func testTheAreasAreWhereTheRouterSendsATouch() {
        for bounds in Self.windows {
            let view = canvas(bounds)
            let router = TouchTrackRouter(overlayWidth: bounds.width, scheme: .modern, buttons: [])
            let stick = view.backdrop.stickArea.frame, look = view.backdrop.lookArea.frame
            XCTAssertFalse(stick.isEmpty, "\(bounds.size)")
            XCTAssertFalse(look.isEmpty, "\(bounds.size)")
            for corner in [CGPoint(x: stick.minX, y: stick.minY), CGPoint(x: stick.maxX - 0.01, y: stick.maxY - 0.01)] {
                XCTAssertEqual(router.route(corner, stickTracking: false, turnTracking: false), .stick, "\(bounds.size)")
            }
            for corner in [CGPoint(x: look.minX, y: look.minY), CGPoint(x: look.maxX - 0.01, y: look.maxY - 0.01)] {
                XCTAssertEqual(router.route(corner, stickTracking: false, turnTracking: false), .turn, "\(bounds.size)")
            }
            XCTAssertLessThanOrEqual(stick.maxX, router.stickColumnLimit)
            XCTAssertGreaterThanOrEqual(look.minX, router.stickColumnLimit)
        }
    }

    /// The areas begin under the hint, so that their outline does not run
    /// through its words, and each area's name is whole, however narrow
    /// the area: Move's took three lines on a phone held upright and was
    /// cut short at two.
    func testTheAreasClearTheHintAndTheirNamesAreWhole() {
        let hint = TouchLayoutEditorWindows.fitted(TouchLayoutEditorView.hintView, .large,
                                                   offered: CGSize(width: 402, height: 2000))
        let hintBottom = TouchLayoutEditorToolbar.topPadding + TouchLayoutEditorToolbar.height
            + TouchLayoutEditorView.hintSpacing + hint.height
        for bounds in Self.windows {
            let view = canvas(bounds)
            for area in [view.backdrop.stickArea, view.backdrop.lookArea] {
                XCTAssertGreaterThan(area.frame.minY, hintBottom, "\(bounds.size): \(area.frame)")
                area.layoutIfNeeded()
                let label = area.label
                // The text's own height, which a line limit does not cut.
                let needs = ((label.text ?? "") as NSString).boundingRect(
                    with: CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude),
                    options: .usesLineFragmentOrigin, attributes: [.font: label.font as Any], context: nil)
                XCTAssertLessThanOrEqual(needs.height, label.bounds.height + 0.5,
                                         "\(bounds.size): \(label.text ?? "") is cut short")
                XCTAssertTrue(area.bounds.contains(label.frame), "\(bounds.size): \(label.frame)")
            }
        }
    }

    /// Under Classic a touch on the right turns nothing, so nothing there
    /// says it does.
    func testThereIsNoLookAreaWithoutDragToTurn() {
        let view = canvas(Self.windows[1], scheme: .classic)
        XCTAssertTrue(view.backdrop.lookArea.isHidden)
        XCTAssertFalse(view.backdrop.stickArea.isHidden)
    }

    /// Definition of done 5.
    func testTheBackdropTakesNoTouchAndIsNotRead() {
        let view = canvas(Self.windows[1])
        XCTAssertFalse(view.backdrop.isUserInteractionEnabled)
        XCTAssertTrue(view.backdrop.accessibilityElementsHidden)
        let elements = (view.accessibilityElements ?? []).compactMap { $0 as? UIView }
        XCTAssertFalse(elements.contains { $0.isDescendant(of: view.backdrop) })
        // A touch on the Move area with nothing there is still the canvas's
        // own, and selects nothing.
        let stick = view.backdrop.stickArea.frame
        XCTAssertFalse(view.beginDrag(at: CGPoint(x: stick.midX, y: stick.midY)))
        view.endDrag()
        XCTAssertNil(view.selection)
    }

    /// Shown with nothing chosen and while a button is dragged; out of the
    /// way while a chosen button's card is up.
    func testTheAreasShowWhileNothingIsChosenAndWhileADragMoves() {
        let view = canvas(Self.windows[1])
        XCTAssertFalse(view.backdrop.stickArea.isHidden, "nothing chosen")
        let fire = view.frame(for: .fire)
        view.beginDrag(at: CGPoint(x: fire.midX, y: fire.midY))
        XCTAssertTrue(view.backdrop.stickArea.isHidden, "chosen and not yet moving")
        view.continueDrag(to: CGPoint(x: fire.midX - 60, y: fire.midY - 40))
        XCTAssertFalse(view.backdrop.stickArea.isHidden, "moving")
        XCTAssertFalse(view.backdrop.lookArea.isHidden, "moving")
        view.endDrag()
        XCTAssertTrue(view.backdrop.stickArea.isHidden, "chosen, finger lifted")
        view.selection = nil
        XCTAssertFalse(view.backdrop.stickArea.isHidden, "nothing chosen again")
    }
}
