import UIKit
import XCTest
@testable import Waddle

/// What the layout editor's controls are arranged over (issue #701): the
/// still is where the session will draw the picture, its status bar where
/// the layout says the bar is, and none of it is touchable or read aloud.
/// It drew the stick's and the view's touch areas too, outlined and named,
/// until issue #746 took them off: the tests of where they were and what
/// they said went with them, and one that nothing is drawn there now
/// stands in their place.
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

    private func canvas(_ bounds: CGRect) -> TouchLayoutEditorCanvas {
        let view = TouchLayoutEditorCanvas(layouts: .none)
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

    /// Issue #746: the backdrop is the picture and nothing else. No
    /// outline, dashed or not, and no caption, with nothing chosen, with a
    /// control chosen, and while one is dragged, which is when the areas
    /// used to show. In every window, under either scheme: the canvas no
    /// longer asks which.
    func testTheBackdropDrawsNoTouchAreaAndNoCaption() {
        func shapes(in layer: CALayer) -> [CAShapeLayer] {
            (layer.sublayers ?? []).flatMap { (($0 as? CAShapeLayer).map { [$0] } ?? []) + shapes(in: $0) }
        }
        func labels(in view: UIView) -> [UILabel] {
            view.subviews.flatMap { ($0 as? UILabel).map { [$0] } ?? labels(in: $0) }
        }
        for bounds in Self.windows {
            let view = canvas(bounds)
            func check(_ when: String) {
                view.layoutIfNeeded()
                XCTAssertEqual(view.backdrop.subviews, [view.backdrop.picture], "\(bounds.size), \(when)")
                XCTAssertEqual(view.backdrop.picture.subviews.count, 2, "the still and its dim, \(when)")
                XCTAssertEqual(shapes(in: view.backdrop.layer), [], "\(bounds.size), \(when): an outline")
                XCTAssertEqual(labels(in: view.backdrop), [], "\(bounds.size), \(when): a caption")
                // And nothing on the canvas is dashed but the two squares,
                // which are not up.
                for dashed in shapes(in: view.layer) where dashed.lineDashPattern != nil {
                    XCTAssertTrue(dashed === view.marks.defaultSizeLayer || dashed === view.marks.startLayer,
                                  "\(bounds.size), \(when)")
                }
            }
            check("nothing chosen")
            XCTAssertNil(view.marks.defaultSizeLayer.path)
            XCTAssertNil(view.marks.startLayer.path)
            let fire = view.frame(for: .fire)
            view.beginDrag(at: CGPoint(x: fire.midX, y: fire.midY))
            check("chosen")
            view.continueDrag(to: CGPoint(x: fire.midX - 60, y: fire.midY - 40))
            check("moving")
            view.endDrag()
            check("chosen, finger lifted")
        }
    }

    /// Definition of done 5.
    func testTheBackdropTakesNoTouchAndIsNotRead() {
        let view = canvas(Self.windows[1])
        XCTAssertFalse(view.backdrop.isUserInteractionEnabled)
        XCTAssertTrue(view.backdrop.accessibilityElementsHidden)
        let elements = (view.accessibilityElements ?? []).compactMap { $0 as? UIView }
        XCTAssertFalse(elements.contains { $0.isDescendant(of: view.backdrop) })
        // A touch on the picture with nothing there is still the canvas's
        // own, and selects nothing.
        let picture = view.backdrop.picture.frame
        XCTAssertFalse(view.beginDrag(at: CGPoint(x: picture.minX + picture.width * 0.25, y: picture.midY)))
        view.endDrag()
        XCTAssertNil(view.selection)
    }
}
