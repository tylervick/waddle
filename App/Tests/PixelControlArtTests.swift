import UIKit
import XCTest
@testable import Waddle

/// The pixels of one of the art's images, read back.
struct ArtPixels {
    let side: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) throws {
        side = image.width
        XCTAssertEqual(image.height, image.width)
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        XCTAssertEqual(image.bytesPerRow, side * 4)
        bytes = [UInt8](data)
    }

    @MainActor init(of layer: CALayer) throws {
        let contents = try XCTUnwrap(layer.contents, "the layer shows nothing")
        try self.init(contents as! CGImage)
    }

    /// Red, green, blue, alpha, premultiplied.
    func color(_ x: Int, _ y: Int) -> [UInt8] {
        let at = (y * side + x) * 4
        return Array(bytes[at..<at + 4])
    }

    func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * side + x) * 4 + 3] }

    /// How many pixels are not empty.
    var drawn: Int { stride(from: 3, to: bytes.count, by: 4).count { bytes[$0] > 0 } }

    func count(of color: [UInt8]) -> Int {
        (0..<side * side).count { Array(bytes[$0 * 4..<$0 * 4 + 4]) == color }
    }
}

/// The in-game buttons' art (issue #712), numbered as its definition of done.
@MainActor
final class PixelControlArtTests: XCTestCase {
    /// A button is sized to a fraction of a point on nearly every device:
    /// FIRE on an iPhone 18 Pro on its side, and on a 13" iPad.
    private static let sizes: [(diameter: CGFloat, pixel: CGFloat)] = [(72.08, 2), (129.5, 3)]

    private static let pieces: [PixelControlArt.Piece] =
        [.shadow(opaque: false), .shadow(opaque: true), .heldDisc, .icon(lit: false), .icon(lit: true)]
        + (0..<PixelControlArt.ringPhases).map { .ring(phase: $0) }
        + (0..<PixelControlArt.burstSteps).map { .burst(step: $0) }

    private func button(_ title: String = "FIRE", diameter: CGFloat = 84, pixel: CGFloat = 2,
                        accommodations: @escaping @MainActor () -> PixelControlLayers.Accommodations = { .init() })
        -> OverlayButton {
        let button = OverlayButton(title: title, size: 48, accommodations: accommodations) { _ in }
        button.pixelSize = pixel
        button.frame = CGRect(x: 10, y: 10, width: diameter, height: diameter)
        return button
    }

    private func press(_ button: OverlayButton) { button.touchesBegan([], with: nil) }

    private func image(_ layer: CALayer) -> AnyObject? { layer.contents as AnyObject? }

    private func marchImages(_ button: OverlayButton) -> [AnyObject] {
        let march = button.art.ring.animation(forKey: PixelControlLayers.marchKey) as? CAKeyframeAnimation
        return (march?.values ?? []).map { $0 as AnyObject }
    }

    // MARK: 1. Drawn once

    func testASecondControlOfTheSameSizeAndStateReusesTheImages() throws {
        for size in Self.sizes {
            let first = button(diameter: size.diameter, pixel: size.pixel)
            let second = button(diameter: size.diameter, pixel: size.pixel)
            press(first)
            press(second)
            for part in [\PixelControlLayers.shadow, \.heldDisc, \.burst, \.ring, \.idleIcon, \.litIcon] {
                let one = try XCTUnwrap(image(first.art[keyPath: part]))
                XCTAssertTrue(one === image(second.art[keyPath: part]), "\(part) was drawn twice")
            }
            XCTAssertEqual(marchImages(first).count, 4)
            XCTAssertTrue(zip(marchImages(first), marchImages(second)).allSatisfy { $0 === $1 })
        }
    }

    /// The march and the burst show images, one after another, and nothing
    /// in between.
    func testTheMarchAndTheBurstAreDiscreteImageKeyframes() throws {
        let fire = button()
        press(fire)
        let march = try XCTUnwrap(fire.art.ring.animation(forKey: PixelControlLayers.marchKey) as? CAKeyframeAnimation)
        XCTAssertEqual(march.keyPath, "contents")
        XCTAssertEqual(march.calculationMode, .discrete)
        XCTAssertEqual(march.duration, 4.0 / 12, accuracy: 0.0001, "12 frames a second")
        XCTAssertEqual(march.repeatCount, .infinity)
        let group = try XCTUnwrap(fire.art.burst.animation(forKey: PixelControlLayers.burstKey) as? CAAnimationGroup)
        XCTAssertEqual(group.duration, 0.25)
        let burst = try XCTUnwrap(group.animations?.first as? CAKeyframeAnimation)
        XCTAssertEqual(burst.keyPath, "contents")
        XCTAssertEqual(burst.calculationMode, .discrete)
        XCTAssertEqual(burst.values?.count, 4)
    }

    // MARK: 2. Whole pixels

    func testEveryEdgeIsAWholeNumberOfPixelsFromTheCentre() throws {
        for size in Self.sizes {
            let cell = Int(size.pixel)
            for icon in PixelControlArt.Icon.allCases {
                for piece in Self.pieces {
                    let sprite = PixelControlArt.sprite(piece, of: icon, diameter: size.diameter, pixel: size.pixel)
                    let pixels = try ArtPixels(sprite.image)
                    XCTAssertEqual(CGFloat(pixels.side), sprite.size, "one image pixel to the point")
                    XCTAssertEqual(pixels.side % (2 * cell), 0, "\(icon) \(piece): the centre is not on the grid")
                    XCTAssertGreaterThan(pixels.drawn, 0, "\(icon) \(piece) is empty")
                    // With the centre on the grid, so is every multiple of
                    // a cell from the corner: each cell must be one colour.
                    let uneven = (0..<pixels.side * pixels.side).first { at in
                        let x = at % pixels.side, y = at / pixels.side
                        return pixels.color(x, y) != pixels.color(x - x % cell, y - y % cell)
                    }
                    XCTAssertNil(uneven, "\(icon) \(piece) has an edge inside a \(cell) pt pixel")
                }
            }
        }
    }

    /// The grid is put on the screen's own pixels, wherever the layout
    /// leaves the button.
    func testTheArtsCentreIsOnAScreenPixel() {
        let fire = button()
        fire.frame = CGRect(x: 10.21, y: 33.47, width: 72.08, height: 72.08)
        let scale = fire.traitCollection.displayScale
        for (origin, centre) in [(fire.frame.minX, fire.art.root.position.x),
                                 (fire.frame.minY, fire.art.root.position.y)] {
            let onScreen = (origin + centre) * scale
            XCTAssertEqual(onScreen, onScreen.rounded(), accuracy: 0.001)
            XCTAssertEqual(centre, 36.04, accuracy: 0.5 / scale + 0.001)
        }
    }

    func testThePixelIsTwoPointsOnAPhoneAndThreeOnAnIPad() {
        func pixel(_ width: CGFloat, _ height: CGFloat) -> CGFloat {
            TouchOverlayLayout(bounds: CGRect(x: 0, y: 0, width: width, height: height),
                               safeAreaInsets: .zero, hudReserve: 0).pixelSize
        }
        XCTAssertEqual(pixel(874, 402), 2)
        XCTAssertEqual(pixel(402, 874), 2)
        XCTAssertEqual(pixel(951, 669), 2, "an open iPhone Duo")
        XCTAssertEqual(pixel(1376, 1032), 3)
        XCTAssertEqual(pixel(834, 1194), 3, "an 11-inch iPad")
        XCTAssertEqual(pixel(320, 320), 2, "never under 2")
    }

    // MARK: What is drawn

    func testTheIdleDiscIsEveryOtherPixelBlackAtSixtyPercent() throws {
        for (opaque, alpha) in [(false, UInt8(153)), (true, 255)] {
            let pixels = try ArtPixels(PixelControlArt.sprite(.shadow(opaque: opaque), of: .use,
                                                              diameter: 64, pixel: 2).image)
            let middle = pixels.side / 2
            XCTAssertEqual(pixels.color(middle, middle), [0, 0, 0, alpha])
            XCTAssertEqual(pixels.alpha(middle + 2, middle), 0)
            XCTAssertEqual(pixels.color(middle + 2, middle + 2), [0, 0, 0, alpha])
        }
    }

    /// Eighteen blocks, or twelve round MAP and the menu, every fourth of
    /// them missing, and another set of them in each phase.
    func testTheRingHasEveryFourthBlockMissing() throws {
        let yellow: [UInt8] = [0xFF, 0xCF, 0x4A, 0xFF], white: [UInt8] = [255, 255, 255, 255]
        // Which blocks are missing depends on the phase: of 18, four or five.
        let cases: [(PixelControlArt.Icon, [UInt8], [Int])] =
            [(.fire, yellow, [14, 14, 13, 13]), (.use, white, [14, 14, 13, 13]),
             (.map, white, [9, 9, 9, 9]), (.menu, white, [9, 9, 9, 9])]
        for (icon, color, blocks) in cases {
            let diameter = CGFloat(icon.naturalCells) * 2
            let images = (0..<4).map {
                PixelControlArt.sprite(.ring(phase: $0), of: icon, diameter: diameter, pixel: 2).image
            }
            // A block's middle is 3 by 3 pixels of 2 pt.
            XCTAssertEqual(try images.map { try ArtPixels($0).count(of: color) / 36 }, blocks, "\(icon)")
        }
    }

    func testEveryControlAndAnswerHasAnIcon() {
        let titles = Array(TouchLayoutEditorCanvas.titles.values) + ["Yes", "No"]
        XCTAssertEqual(Set(titles.compactMap(PixelControlArt.Icon.init(title:))).count,
                       PixelControlArt.Icon.allCases.count)
    }

    // MARK: 5. Reduce Motion and Reduce Transparency

    func testUnderReduceMotionAHeldControlStandsStill() {
        let fire = button(accommodations: { .init(reduceMotion: true) })
        press(fire)
        XCTAssertNil(fire.art.ring.animation(forKey: PixelControlLayers.marchKey), "the ring marches")
        XCTAssertNil(fire.art.burst.animation(forKey: PixelControlLayers.burstKey), "there is a burst")
        XCTAssertNotNil(fire.art.ring.contents)
        XCTAssertEqual(fire.art.ring.opacity, 1)
        XCTAssertEqual(fire.art.heldDisc.opacity, 1)
        XCTAssertEqual(fire.art.litIcon.opacity, 1)
    }

    func testUnderReduceTransparencyTheDitherIsFullStrength() throws {
        let fire = button(accommodations: { .init(reduceTransparency: true) })
        let pixels = try ArtPixels(of: fire.art.shadow)
        XCTAssertEqual(pixels.alpha(pixels.side / 2, pixels.side / 2), 255)
    }

    func testBothSettingsAreReadAgainWhenTheyChange() throws {
        var now = PixelControlLayers.Accommodations()
        let fire = button(accommodations: { now })
        press(fire)
        XCTAssertNotNil(fire.art.ring.animation(forKey: PixelControlLayers.marchKey))

        now.reduceMotion = true
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        XCTAssertNil(fire.art.ring.animation(forKey: PixelControlLayers.marchKey), "a held ring marches on")
        XCTAssertNil(fire.art.burst.animation(forKey: PixelControlLayers.burstKey))
        XCTAssertEqual(fire.art.ring.opacity, 1)

        now.reduceMotion = false
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        XCTAssertNotNil(fire.art.ring.animation(forKey: PixelControlLayers.marchKey))

        func strength() throws -> UInt8 {
            let pixels = try ArtPixels(of: fire.art.shadow)
            return pixels.alpha(pixels.side / 2, pixels.side / 2)
        }
        XCTAssertEqual(try strength(), 153)
        now.reduceTransparency = true
        NotificationCenter.default.post(
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        XCTAssertEqual(try strength(), 255)
    }

    // MARK: 6 and 7. The press

    private func looks(_ button: OverlayButton) -> [Float] {
        let art = button.art
        return [art.shadow, art.heldDisc, art.ring, art.idleIcon, art.litIcon].map(\.opacity)
    }

    func testTheArtFollowsThePressAtAnyOpacity() {
        for alpha in [1, 0.4] {
            let fire = button()
            fire.alpha = alpha
            XCTAssertEqual(looks(fire), [1, 0, 0, 1, 0])
            press(fire)
            XCTAssertEqual(looks(fire), [0, 1, 1, 0, 1])
            XCTAssertEqual(fire.art.litIcon.position.y - fire.art.idleIcon.position.y, 2, "one pixel down")
            XCTAssertEqual(fire.alpha, alpha, accuracy: 0.001)
            fire.touchesEnded([], with: nil)
            XCTAssertEqual(looks(fire), [1, 0, 0, 1, 0])
            XCTAssertNil(fire.art.ring.animation(forKey: PixelControlLayers.marchKey), "an idle ring still runs")

            press(fire)
            fire.forceRelease()
            XCTAssertEqual(looks(fire), [1, 0, 0, 1, 0], "let go early, under a finger that stays")
        }
    }

    /// FIRE is at the back, and its ring reaches the weapon buttons: held, it
    /// is drawn over them, and a touch there is still theirs.
    func testAHeldControlIsDrawnOverItsNeighboursButDoesNotTakeTheirTouches() {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let fire = button(diameter: 160), next = button("▶")
        next.frame = CGRect(x: 100, y: 100, width: 48, height: 48)
        [fire, next].forEach(host.addSubview)
        press(fire)
        XCTAssertGreaterThan(fire.layer.zPosition, next.layer.zPosition)
        XCTAssertTrue(host.hitTest(CGPoint(x: 124, y: 124), with: nil) === next)
        fire.touchesEnded([], with: nil)
        XCTAssertEqual(fire.layer.zPosition, next.layer.zPosition)
    }

    func testAPressPassesThroughFourFixedSteps() throws {
        let fire = button()
        press(fire)
        let steps = try XCTUnwrap(fire.art.ring.animation(forKey: PixelControlLayers.stepsKey) as? CAKeyframeAnimation)
        XCTAssertEqual(steps.calculationMode, .discrete)
        XCTAssertEqual(steps.values as? [Float], [0.25, 0.5, 0.75, 1])

        var press = PixelPressSteps()
        XCTAssertEqual(press.turn(held: true, at: 10), [1, 2, 3, 4])
        XCTAssertEqual(press.level(at: 10.001), 1, "seen the moment the finger lands")
        XCTAssertEqual(press.level(at: 11), 4)
        XCTAssertEqual(press.turn(held: false, at: 11), [3, 2, 1, 0])
        XCTAssertEqual(press.level(at: 11.04), 2)
        // Pressed again on the way up: it goes back down from where it was.
        XCTAssertEqual(press.turn(held: true, at: 11.04), [3, 4])
        // A lift before the first frame.
        var tap = PixelPressSteps()
        _ = tap.turn(held: true, at: 1)
        XCTAssertEqual(tap.turn(held: false, at: 1.001), [0])
    }
}
