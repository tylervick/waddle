import SwiftUI
import UIKit
import XCTest
@testable import Waddle

/// The chip does not travel (issue #758). The editor is put up in a window
/// and touched through its own canvas, and the chip's opacity slider, the one
/// part of it UIKit draws, is read as it is being drawn for half a second
/// after the finger lifts.
@MainActor
final class TouchLayoutEditorChipMotionTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var window: UIWindow?

    override func setUp() async throws {
        suite = "TouchLayoutEditorChipMotionTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        defaults.removePersistentDomain(forName: suite)
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func descendants<T: UIView>(of view: UIView, as type: T.Type) -> [T] {
        view.subviews.flatMap { [$0 as? T].compactMap { $0 } + descendants(of: $0, as: type) }
    }

    /// Where the chip's slider is being drawn now, in the window, to the
    /// half point; nil while there is none.
    private func sliderOrigin(in window: UIWindow) -> CGPoint? {
        guard let slider = descendants(of: window, as: UISlider.self).first else { return nil }
        let drawn = slider.layer.presentation() ?? slider.layer
        let origin = drawn.convert(CGPoint.zero, to: window.layer.presentation() ?? window.layer)
        return CGPoint(x: (origin.x * 2).rounded() / 2, y: (origin.y * 2).rounded() / 2)
    }

    private func editor() throws -> (TouchLayoutEditorDraft, UIWindow, TouchLayoutEditorCanvas) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let draft = TouchLayoutEditorDraft()
        draft.begin(defaults: defaults)
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.rootViewController = UIHostingController(rootView: TouchLayoutEditorView(draft: draft))
        window.makeKeyAndVisible()
        wait(0.5)
        let canvas = try XCTUnwrap(descendants(of: window, as: TouchLayoutEditorCanvas.self).first,
                                   "the editor put up no canvas")
        return (draft, window, canvas)
    }

    private func middle(of control: TouchOverlayControl, in canvas: TouchLayoutEditorCanvas) -> CGPoint {
        let frame = canvas.frame(for: control)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Every place the slider is drawn at in the next 0.6 s, in order.
    private func places(in window: UIWindow) -> [CGPoint] {
        var seen: [CGPoint] = []
        let end = Date().addingTimeInterval(0.6)
        while Date() < end {
            if let origin = sliderOrigin(in: window), seen.last != origin { seen.append(origin) }
            wait(0.004)
        }
        return seen
    }

    /// FIRE selected and its chip up, and where that is.
    private func chipBesideFire(_ canvas: TouchLayoutEditorCanvas, in window: UIWindow) throws -> CGPoint {
        canvas.beginDrag(at: middle(of: .fire, in: canvas))
        wait(0.05)
        canvas.endDrag()
        wait(0.6)
        return try XCTUnwrap(sliderOrigin(in: window), "a touch on FIRE brought up no chip")
    }

    /// A touch on another control takes the chip away and gives it a new
    /// place in one update. Lifted before the chip has faded, as a tap is,
    /// it was the same chip coming back, and it slid from FIRE to USE as
    /// it did.
    func testTheChipIsOnlyEverDrawnBesideTheControlItIsFor() throws {
        let (draft, window, canvas) = try editor()
        let besideFire = try chipBesideFire(canvas, in: window)

        canvas.beginDrag(at: middle(of: .use, in: canvas))
        wait(0.05)
        canvas.endDrag()
        let seen = places(in: window)
        let besideUse = try XCTUnwrap(seen.last, "a touch on USE left no chip")
        XCTAssertEqual(draft.selection, .use)
        XCTAssertNotEqual(besideUse, besideFire, "the chip has one place for FIRE and USE here, so this shows nothing")
        let between = seen.filter { $0 != besideFire && $0 != besideUse }
        XCTAssertTrue(between.isEmpty, "the chip was drawn on its way from \(besideFire) to \(besideUse): \(between)")
    }

    /// The same for a control flicked to another place: the chip comes
    /// back where the control now is.
    func testTheChipOfAControlLetGoInsideTheFadeIsNotDrawnOnItsWay() throws {
        let (_, window, canvas) = try editor()
        let before = try chipBesideFire(canvas, in: window)

        let fire = middle(of: .fire, in: canvas)
        canvas.beginDrag(at: fire)
        canvas.continueDrag(to: CGPoint(x: fire.x - 90, y: fire.y - 120))
        wait(0.05)
        canvas.endDrag()
        let seen = places(in: window)
        let after = try XCTUnwrap(seen.last, "FIRE let go left no chip")
        XCTAssertNotEqual(after, before, "the chip did not follow FIRE, so this shows nothing")
        let between = seen.filter { $0 != before && $0 != after }
        XCTAssertTrue(between.isEmpty, "the chip was drawn on its way from \(before) to \(after): \(between)")
    }
}
