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
        var layouts = TouchOverlayLayoutSet.none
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
        var layouts = TouchOverlayLayoutSet.none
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
        var layouts = TouchOverlayLayoutSet.none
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
        var layouts = TouchOverlayLayoutSet.none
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
}
