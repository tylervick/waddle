import CoreGraphics
import UIKit
import XCTest
@testable import Waddle

/// The session overlay draws the layout for the shape of its window (issue
/// #677). The real `TouchOverlayView` is built with three different
/// layouts and given a window's bounds, and each button is looked up as a
/// UI test would find it, by its identifier.
///
/// One layout used to serve every window: an offset made upright was
/// applied sideways too, from a default that stands somewhere else there.
@MainActor
final class TouchOverlayLayoutShapeSessionTests: XCTestCase {
    private static let upright = CGRect(x: 0, y: 0, width: 402, height: 874)
    private static let sideways = CGRect(x: 0, y: 0, width: 874, height: 402)

    private func overlay(_ layouts: TouchOverlayLayoutSet) -> TouchOverlayView {
        TouchOverlayView(gamepad: TouchGamepad(), scheme: .modern, tuning: .default,
                         debugHUDEnabled: false, layouts: layouts)
    }

    private func button(_ control: TouchOverlayControl, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == control.rawValue { return view }
        for subview in view.subviews {
            if let found = button(control, in: subview) { return found }
        }
        return nil
    }

    /// Where `control` is drawn once `view` has `bounds`.
    private func frame(of control: TouchOverlayControl, in view: TouchOverlayView, bounds: CGRect,
                       file: StaticString = #filePath, line: UInt = #line) throws -> CGRect {
        view.frame = bounds
        view.setNeedsLayout()
        view.layoutIfNeeded()
        return try XCTUnwrap(button(control, in: view), "the overlay has no \(control.rawValue)",
                             file: file, line: line).frame
    }

    /// The layout a window of `bounds` computes for one layout's table,
    /// with no fold: the view is in no window, so it has no safe area.
    private func layout(_ bounds: CGRect, _ overrides: TouchOverlayLayoutOverrides = .none) -> TouchOverlayLayout {
        TouchOverlayLayout(bounds: bounds, safeAreaInsets: .zero, hudReserve: 0, overrides: overrides,
                           pictureRect: TouchOverlayLayout.predictedPictureRect(in: bounds))
    }

    private func assertEqual(_ a: CGRect, _ b: CGRect, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.midX, b.midX, accuracy: 0.01, message, file: file, line: line)
        XCTAssertEqual(a.midY, b.midY, accuracy: 0.01, message, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 0.01, message, file: file, line: line)
    }

    /// Rule 6. FIRE moved and USE resized in Upright only: both are so in
    /// an upright window, and at their defaults in a sideways one. The one
    /// view is turned there and back, which is a session that is turned
    /// drawing the other layout without restarting.
    func testALayoutMadeUprightIsDrawnUprightOnly() throws {
        var moved = TouchOverlayLayoutOverrides.none
        moved[.fire] = CGPoint(x: -90, y: -160)
        moved.setDiameter(100, for: .use)
        var layouts = TouchOverlayLayoutSet.apart
        layouts[.upright] = moved
        let view = overlay(layouts)

        for turn in 1...2 {
            let uprightFire = try frame(of: .fire, in: view, bounds: Self.upright)
            XCTAssertEqual(view.layoutShape, .upright)
            assertEqual(uprightFire, layout(Self.upright, moved).frame(for: .fire),
                        "turn \(turn): FIRE is not where the upright layout has it")
            XCTAssertNotEqual(uprightFire.midY, layout(Self.upright).defaultFrame(for: .fire).midY, accuracy: 20,
                              "the premise: the upright layout moves FIRE a long way")
            assertEqual(try frame(of: .use, in: view, bounds: Self.upright),
                        layout(Self.upright, moved).frame(for: .use), "turn \(turn): USE upright")

            let sidewaysFire = try frame(of: .fire, in: view, bounds: Self.sideways)
            XCTAssertEqual(view.layoutShape, .sideways)
            assertEqual(sidewaysFire, layout(Self.sideways).defaultFrame(for: .fire),
                        "turn \(turn): FIRE sideways is not at its default: the upright layout was drawn")
            assertEqual(try frame(of: .use, in: view, bounds: Self.sideways),
                        layout(Self.sideways).defaultFrame(for: .use),
                        "turn \(turn): USE sideways is not its default size")
        }
    }

    /// The other way about: a layout made sideways is not drawn upright.
    func testALayoutMadeSidewaysIsDrawnSidewaysOnly() throws {
        var moved = TouchOverlayLayoutOverrides.none
        moved[.fire] = CGPoint(x: -200, y: -60)
        var layouts = TouchOverlayLayoutSet.apart
        layouts[.sideways] = moved
        let view = overlay(layouts)

        assertEqual(try frame(of: .fire, in: view, bounds: Self.sideways),
                    layout(Self.sideways, moved).frame(for: .fire), "FIRE sideways")
        assertEqual(try frame(of: .fire, in: view, bounds: Self.upright),
                    layout(Self.upright).defaultFrame(for: .fire), "FIRE upright")
    }

    /// Every button of each layout, three different ones: nothing of one
    /// shows in the other's window.
    func testEachWindowDrawsItsOwnLayoutForEveryButton() throws {
        var layouts = TouchOverlayLayoutSet.apart
        var upright = TouchOverlayLayoutOverrides.none, sideways = TouchOverlayLayoutOverrides.none
        for (index, control) in TouchOverlayControl.allCases.enumerated() {
            upright[control] = CGPoint(x: control == .automap ? 20 : -20, y: 30 + CGFloat(index) * 4)
            sideways[control] = CGPoint(x: control == .automap ? 60 : -60, y: 10)
        }
        layouts[.upright] = upright
        layouts[.sideways] = sideways
        let view = overlay(layouts)
        for control in TouchOverlayControl.allCases {
            assertEqual(try frame(of: control, in: view, bounds: Self.upright),
                        layout(Self.upright, upright).frame(for: control), "\(control.rawValue) upright")
            assertEqual(try frame(of: control, in: view, bounds: Self.sideways),
                        layout(Self.sideways, sideways).frame(for: control), "\(control.rawValue) sideways")
        }
    }

    /// Standing half open the session draws Tabletop, and neither of the
    /// other two, whatever the window measures. The half-open pose is the
    /// test seam `HalfOpenLayoutTests` uses, read when the view is built.
    func testAHalfOpenSessionDrawsTheTabletopLayout() throws {
        setenv("WADDLE_TEST_HALF_OPEN", "1", 1)
        defer { unsetenv("WADDLE_TEST_HALF_OPEN") }
        var tabletop = TouchOverlayLayoutOverrides.none
        tabletop[.fire] = CGPoint(x: -150, y: -40)
        var upright = TouchOverlayLayoutOverrides.none
        upright[.fire] = CGPoint(x: -20, y: -200)
        var layouts = TouchOverlayLayoutSet.apart
        layouts[.tabletop] = tabletop
        layouts[.upright] = upright
        let view = overlay(layouts)

        let duo = CGRect(x: 0, y: 0, width: 669, height: 951)
        let fire = try frame(of: .fire, in: view, bounds: duo)
        XCTAssertEqual(view.layoutShape, .tabletop)
        let split = try XCTUnwrap(HalfOpenSplit(bounds: duo, hingePartiallyOpen: true, divisions: [
            FoldDivision(frame: CGRect(x: 0, y: duo.midY - 20, width: duo.width, height: 40), isActive: true),
        ]))
        func expected(_ overrides: TouchOverlayLayoutOverrides) -> CGRect {
            TouchOverlayLayout(bounds: duo, safeAreaInsets: .zero, hudReserve: 0, overrides: overrides,
                               pictureRect: TouchOverlayLayout.predictedPictureRect(in: split.pictureArea),
                               controlsArea: split.controlsArea).frame(for: .fire)
        }
        assertEqual(fire, expected(tabletop), "FIRE is not where the tabletop layout has it")
        XCTAssertNotEqual(expected(tabletop).midX, expected(upright).midX, accuracy: 20,
                          "the premise: the two layouts put FIRE in different places here")
    }

    // MARK: The editor and the session agree (review of pull request 685)

    /// `view` as the whole of a window of `size` whose safe area is
    /// `insets` in from its edges, laid out. Returns the window, which has
    /// to outlive the reading.
    private func host(_ view: UIView, in size: CGSize, insets: UIEdgeInsets) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "no scene to put a window in")
        let controller = UIViewController()
        controller.view = view
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = controller
        window.isHidden = false
        // Whatever the device's own safe area is, make the view's exactly
        // `insets`.
        window.layoutIfNeeded()
        let own = view.safeAreaInsets
        controller.additionalSafeAreaInsets = UIEdgeInsets(
            top: insets.top - own.top, left: insets.left - own.left,
            bottom: insets.bottom - own.bottom, right: insets.right - own.right)
        window.setNeedsLayout()
        window.layoutIfNeeded()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        return window
    }

    /// Sizes whose icon was one step smaller in the editor than in play,
    /// where it was chosen by the diameter each of them draws (review of
    /// pull request 722). `PixelControlArtTests` has every size and iPad;
    /// this has the two real views.
    func testAResizedControlHasTheSameIconInTheEditorAndInPlay() throws {
        let cases: [(size: CGSize, control: TouchOverlayControl, diameters: [CGFloat])] = [
            (CGSize(width: 744, height: 1133), .fire, [139, 141, 143]),
            (CGSize(width: 744, height: 1133), .use, [108]),
            (CGSize(width: 744, height: 1133), .weaponNext, [79, 159]),
            (CGSize(width: 1032, height: 1376), .fire, [115, 116]),
            (CGSize(width: 1032, height: 1376), .menu, [64, 131]),
        ]
        for (size, control, diameters) in cases {
            for diameter in diameters {
                var resized = TouchOverlayLayoutOverrides.none
                resized.setDiameter(diameter, for: control)
                var layouts = TouchOverlayLayoutSet.apart
                layouts[.upright] = resized
                let canvas = TouchLayoutEditorCanvas(layouts: layouts), overlay = overlay(layouts)
                let windows = [
                    try host(canvas, in: size, insets: UIEdgeInsets(top: 32, left: 0, bottom: 20, right: 0)),
                    try host(overlay, in: size, insets: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)),
                ]
                defer { windows.forEach { $0.isHidden = true } }
                let edited = try XCTUnwrap(canvas.subviews.compactMap { $0 as? OverlayButton }.first {
                    $0.accessibilityIdentifier == TouchLayoutEditorCanvas.identifier(for: control)
                })
                let played = try XCTUnwrap(button(control, in: overlay) as? OverlayButton)
                XCTAssertLessThan(edited.frame.width, played.frame.width, "the premise: the two scales differ")
                XCTAssertEqual(edited.art.idleIcon.bounds, played.art.idleIcon.bounds,
                               "\(size), \(control.rawValue) at \(diameter)")
            }
        }
    }

    /// In one window the editor's canvas and the session's overlay name the
    /// same layout, though their safe areas differ: the editor keeps the
    /// status bar and the session hides it. With the shape taken from the
    /// safe area, as it first was, a nearly square iPad window was sideways
    /// in the editor and upright in play, so the layout the player edited
    /// was not the one drawn.
    func testTheEditorAndTheSessionNameTheSameLayoutInANearlySquareWindow() throws {
        // An iPad's: the status bar and the home indicator in the editor,
        // the home indicator alone in play.
        let editorInsets = UIEdgeInsets(top: 32, left: 0, bottom: 28, right: 0)
        let sessionInsets = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)
        let sizes = [CGSize(width: 1000, height: 1040), CGSize(width: 1000, height: 1021),
                     CGSize(width: 1000, height: 1059), CGSize(width: 1000, height: 1000),
                     CGSize(width: 1000, height: 999), CGSize(width: 1040, height: 1000),
                     CGSize(width: 1000, height: 1100)]
        var disagreedBefore = 0
        for size in sizes {
            let canvas = TouchLayoutEditorCanvas(layouts: .none)
            let overlay = overlay(.none)
            let editorWindow = try host(canvas, in: size, insets: editorInsets)
            let sessionWindow = try host(overlay, in: size, insets: sessionInsets)
            defer { editorWindow.isHidden = true; sessionWindow.isHidden = true }

            // The premise: each view has its bounds and its own safe area.
            XCTAssertEqual(canvas.bounds.size, size)
            XCTAssertEqual(overlay.bounds.size, size)
            XCTAssertEqual(canvas.safeAreaInsets, editorInsets, "\(size)")
            XCTAssertEqual(overlay.safeAreaInsets, sessionInsets, "\(size)")

            XCTAssertEqual(canvas.shape, overlay.layoutShape,
                           "\(size): the editor shows one layout and the session draws another")
            XCTAssertEqual(canvas.shape, size.height >= size.width ? .upright : .sideways, "\(size)")

            func bySafeArea(_ insets: UIEdgeInsets) -> TouchLayoutShape {
                let safe = CGRect(origin: .zero, size: size).inset(by: insets).size
                return safe.height >= safe.width ? .upright : .sideways
            }
            if bySafeArea(editorInsets) != bySafeArea(sessionInsets) { disagreedBefore += 1 }
        }
        XCTAssertGreaterThanOrEqual(disagreedBefore, 3,
                                    "none of these windows is one the safe-area rule split, so this proves nothing")
    }
}
