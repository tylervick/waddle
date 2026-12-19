import UIKit
import XCTest
@testable import Waddle

/// `OverlayButton` draws itself as a circle (`PixelControlArt`'s disc) but is a plain square `UIView`, so UIKit's default rectangular hit-testing
/// used to accept every point in the frame -- including the four corners,
/// which are visually off the control. These pin the hit area to the drawn
/// circle: a corner touch is not delivered to the button at all
/// (`hitTest` returns nil, so `touchesBegan`/`touchesEnded` never fire), the
/// same way it would not be for a genuinely circular control.
///
/// The UITest counterpart (`TouchControlsTests.testCornerTapMissesCircularButton`)
/// proves the same thing end to end with a real synthesized tap; this one pins
/// the geometry directly and runs in the unit suite CI executes.
@MainActor
final class OverlayButtonHitAreaTests: XCTestCase {
    private let size: CGFloat = 84

    private func makeButton(onPress: @escaping (Bool) -> Void = { _ in }) -> OverlayButton {
        OverlayButton(title: "FIRE", size: size, onPress: onPress)
    }

    func testCornerInsideFrameButOutsideCircleIsNotHit() {
        let button = makeButton()
        // Well inside the square frame (6.7pt from each edge) and well
        // outside the circle: 49.9pt from centre against a 42pt radius.
        let corner = CGPoint(x: size * 0.08, y: size * 0.08)
        XCTAssertTrue(button.frame.contains(corner), "test point left the square frame")
        XCTAssertNil(button.hitTest(corner, with: nil),
                     "corner touch was still delivered to the button")
    }

    func testEveryCornerOfTheFrameMisses() {
        let button = makeButton()
        for offset in [CGPoint(x: 0.08, y: 0.08), CGPoint(x: 0.92, y: 0.08),
                       CGPoint(x: 0.08, y: 0.92), CGPoint(x: 0.92, y: 0.92)] {
            let point = CGPoint(x: size * offset.x, y: size * offset.y)
            XCTAssertNil(button.hitTest(point, with: nil),
                         "corner \(offset) was still delivered to the button")
        }
    }

    func testCentreIsHit() {
        let button = makeButton()
        XCTAssertTrue(button.hitTest(CGPoint(x: size / 2, y: size / 2), with: nil) === button,
                      "centre touch no longer reaches the button")
    }

    /// The full circle stays live, not just the middle: a point just inside
    /// the rim must still hit, so the fix cannot be satisfied by shrinking
    /// the control instead of rounding it.
    func testJustInsideTheRimIsHit() {
        let radius = size / 2
        let button = makeButton()
        for angle in stride(from: 0.0, to: 2 * Double.pi, by: Double.pi / 4) {
            let point = CGPoint(x: radius + CGFloat(cos(angle)) * (radius - 1),
                                y: radius + CGFloat(sin(angle)) * (radius - 1))
            XCTAssertTrue(button.hitTest(point, with: nil) === button,
                          "point just inside the rim at \(angle) rad no longer hits")
        }
    }

    func testJustOutsideTheRimMisses() {
        let radius = size / 2
        let button = makeButton()
        // 45 degrees: the only direction where a point beyond the rim is
        // still inside the square frame, i.e. exactly the corner gap.
        let point = CGPoint(x: radius + CGFloat(cos(Double.pi / 4)) * (radius + 1),
                            y: radius + CGFloat(sin(Double.pi / 4)) * (radius + 1))
        XCTAssertTrue(button.frame.contains(point), "test point left the square frame")
        XCTAssertNil(button.hitTest(point, with: nil),
                     "point just outside the rim was still delivered to the button")
    }

    /// The visual and the hit area are derived from the same `size`, so a
    /// differently-sized button must round to its own radius rather than a
    /// hardcoded one.
    func testSmallerButtonRoundsToItsOwnRadius() {
        let small = OverlayButton(title: "MAP", size: 48) { _ in }
        XCTAssertNil(small.hitTest(CGPoint(x: 4, y: 4), with: nil))
        XCTAssertTrue(small.hitTest(CGPoint(x: 24, y: 24), with: nil) === small)
    }
}

/// `TouchOverlayLayout` sizes the buttons per device, so a button is no
/// longer the size it was constructed at — on a 13" iPad it is resized to
/// roughly 1.57x. Everything derived from `size` at init has to follow the
/// frame instead, or the iPad gets phone-sized discs and icons in bigger frames.
@MainActor
final class OverlayButtonResizeTests: XCTestCase {
    private func resized(to diameter: CGFloat) -> OverlayButton {
        let button = OverlayButton(title: "FIRE", size: 84) { _ in }
        button.frame = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        button.layoutIfNeeded()
        return button
    }

    /// The drawn disc is the hit circle, rounded to the art's pixels: it
    /// reaches the middle of each side and leaves the corners empty.
    private func assertDisc(of button: OverlayButton, isAcross diameter: CGFloat,
                            file: StaticString = #filePath, line: UInt = #line) throws {
        let disc = button.art.shadow
        XCTAssertEqual(disc.bounds.size, CGSize(width: diameter, height: diameter), file: file, line: line)
        let pixels = try ArtPixels(of: disc)
        let last = pixels.side - 1, middle = pixels.side / 2
        for (x, y) in [(0, 0), (last, 0), (0, last), (last, last)] {
            XCTAssertEqual(pixels.alpha(x, y), 0, "corner \(x), \(y) is drawn", file: file, line: line)
        }
        // Either of two neighbouring cells: every other one is empty.
        let cell = Int(button.pixelSize)
        for (x, y, dx, dy) in [(0, middle, 0, cell), (last, middle, 0, cell),
                               (middle, 0, cell, 0), (middle, last, cell, 0)] {
            XCTAssertGreaterThan(max(pixels.alpha(x, y), pixels.alpha(x + dx, y + dy)), 0,
                                 "the disc stops short of \(x), \(y)", file: file, line: line)
        }
    }

    func testGrownButtonStaysCircular() throws {
        try assertDisc(of: resized(to: 132), isAcross: 132)
    }

    func testShrunkButtonStaysCircular() throws {
        // 27.5 cells of 2 pt, rounded on the radius: 14 each way.
        try assertDisc(of: resized(to: 55), isAcross: 56)
    }

    func testGrownButtonHitAreaFollowsTheNewRadius() {
        let button = resized(to: 132)
        XCTAssertTrue(button.hitTest(CGPoint(x: 66, y: 66), with: nil) === button,
                      "centre of the grown button no longer hits")
        // Inside the grown square, outside the grown circle.
        XCTAssertNil(button.hitTest(CGPoint(x: 10, y: 10), with: nil),
                     "corner of the grown button was still delivered")
    }

    /// The art's pixel stays one size, so a bigger button has an icon of
    /// more pixels.
    func testTheIconsPixelCountFollowsTheDiameter() throws {
        let small = try ArtPixels(of: resized(to: 44).art.idleIcon).drawn
        let usual = try ArtPixels(of: resized(to: 84).art.idleIcon).drawn
        let large = try ArtPixels(of: resized(to: 132).art.idleIcon).drawn
        XCTAssertGreaterThan(small, 0)
        XCTAssertGreaterThanOrEqual(usual, small)
        XCTAssertGreaterThan(large, usual, "the grown button kept a phone-sized icon")
    }
}
