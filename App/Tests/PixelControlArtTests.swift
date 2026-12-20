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

    // MARK: The same in the layout editor and in play

    /// The layout editor keeps the status bar and a session hides it, so the
    /// two have different safe areas in one window and scales a few percent
    /// apart.
    private static let editorInsets = UIEdgeInsets(top: 32, left: 0, bottom: 20, right: 0)
    private static let sessionInsets = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)

    private static let iPads: [(name: String, size: CGSize, pixel: CGFloat)] = [
        ("iPad mini", CGSize(width: 744, height: 1133), 3),
        ("9.7-inch, and the mini before", CGSize(width: 768, height: 1024), 2),
        ("10.2-inch", CGSize(width: 810, height: 1080), 3),
        ("10.5-inch", CGSize(width: 834, height: 1112), 3),
        ("10.9-inch and 11-inch Air", CGSize(width: 820, height: 1180), 3),
        ("11-inch Pro", CGSize(width: 834, height: 1194), 3),
        ("11-inch Pro (M4)", CGSize(width: 834, height: 1210), 3),
        ("12.9-inch", CGSize(width: 1024, height: 1366), 3),
        ("13-inch Pro (M4)", CGSize(width: 1032, height: 1376), 3),
    ]

    private static let iPadWindows: [(name: String, size: CGSize, pixel: CGFloat)] = [
        ("half of a 13-inch iPad on its side", CGSize(width: 683, height: 1032), 2),
        ("half of a 12.9-inch iPad on its side", CGSize(width: 678, height: 1024), 2),
        ("two thirds of an upright 11-inch iPad", CGSize(width: 504, height: 1194), 3),
        ("half of an 11-inch iPad on its side", CGSize(width: 600, height: 834), 2),
        ("a phone-wide strip of a 13-inch iPad", CGSize(width: 375, height: 1032), 2),
        ("a small window", CGSize(width: 320, height: 320), 2),
    ]

    private func layout(_ size: CGSize, insets: UIEdgeInsets = .zero, hudReserve: CGFloat = 0,
                        overrides: TouchOverlayLayoutOverrides = .none) -> TouchOverlayLayout {
        let bounds = CGRect(origin: .zero, size: size)
        return TouchOverlayLayout(bounds: bounds, safeAreaInsets: insets, hudReserve: hudReserve, overrides: overrides,
                                  pictureRect: TouchOverlayLayout.predictedPictureRect(in: bounds))
    }

    private func pixel(_ size: CGSize, insets: UIEdgeInsets = .zero, hudReserve: CGFloat = 0) -> CGFloat {
        layout(size, insets: insets, hudReserve: hudReserve).pixelSize
    }

    private func turned(_ size: CGSize) -> CGSize { CGSize(width: size.height, height: size.width) }

    private func icon(of control: TouchOverlayControl) throws -> PixelControlArt.Icon {
        try XCTUnwrap(TouchLayoutEditorCanvas.titles[control].flatMap(PixelControlArt.Icon.init(title:)))
    }

    /// Upright, an iPad mini's scale is 1.237 in the editor and 1.273 in
    /// play, which once rounded to 2 pt in one and 3 pt in the other.
    func testAFullScreenIPadHasOnePixelSizeWithAndWithoutTheStatusBar() {
        for (name, size, expected) in Self.iPads {
            for (pose, size) in [("upright", size), ("sideways", turned(size))] {
                XCTAssertEqual(pixel(size, insets: Self.editorInsets), expected,
                               "\(name) \(pose), status bar shown (the editor)")
                XCTAssertEqual(pixel(size, insets: Self.sessionInsets), expected,
                               "\(name) \(pose), status bar hidden (play)")
            }
        }
    }

    /// The icon comes in sizes, each twice the one before, and the few
    /// percent between the editor and play must not fall across the step:
    /// on an upright iPad mini, FIRE at 139 to 143 had the plain icon in the
    /// editor and the doubled one in play.
    func testEverySliderSizeHasTheSameIconInTheEditorAndInPlay() throws {
        let range = TouchOverlayLayoutOverrides.diameterRange
        for (name, size, _) in Self.iPads + Self.iPadWindows {
            for size in [size, turned(size)] {
                for control in TouchOverlayControl.allCases {
                    let icon = try icon(of: control)
                    let sizes = stride(from: range.lowerBound, through: range.upperBound, by: 1)
                    let different = sizes.filter { diameter in
                        var overrides = TouchOverlayLayoutOverrides.none
                        overrides.setDiameter(diameter, for: control)
                        let widths = [Self.editorInsets, Self.sessionInsets].map { insets in
                            let layout = layout(size, insets: insets, overrides: overrides)
                            let radius = PixelControlArt.radiusCells(diameter: layout.iconDiameter(for: control),
                                                                     pixel: layout.pixelSize)
                            return PixelControlArt.mask(for: icon, radius: radius).width
                        }
                        return widths[0] != widths[1]
                    }
                    XCTAssertEqual(different, [], "\(name) \(size), \(control.rawValue)")
                }
            }
        }
    }

    /// Choosing the icon by a diameter of its own changes none that nobody
    /// resized: each is still the one its drawn disc asks for, and whole.
    func testAControlAtItsDefaultSizeHasTheIconItsDiscAsksFor() throws {
        let cutout = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        let turnedCutout = UIEdgeInsets(top: 0, left: 62, bottom: 20, right: 62)
        let column = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84)
        var windows: [(size: CGSize, insets: UIEdgeInsets)] = [
            (CGSize(width: 375, height: 667), UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)),
            (CGSize(width: 402, height: 874), cutout), (CGSize(width: 874, height: 402), turnedCutout),
            (CGSize(width: 440, height: 956), cutout), (CGSize(width: 956, height: 440), turnedCutout),
            (CGSize(width: 466, height: 678), column), (CGSize(width: 678, height: 466), column),
            (CGSize(width: 669, height: 951), Self.editorInsets), (CGSize(width: 951, height: 669), column),
        ]
        for (_, size, _) in Self.iPads {
            for insets in [Self.editorInsets, Self.sessionInsets] {
                windows += [(size, insets), (turned(size), insets)]
            }
        }
        for (size, insets) in windows {
            let layout = layout(size, insets: insets)
            for control in TouchOverlayControl.allCases {
                let icon = try icon(of: control)
                let widths = [layout.iconDiameter(for: control), layout.frame(for: control).width].map {
                    PixelControlArt.mask(for: icon, radius: PixelControlArt.radiusCells(diameter: $0,
                                                                                        pixel: layout.pixelSize)).width
                }
                XCTAssertEqual(widths[0], widths[1], "\(size) \(insets), \(control.rawValue)")
            }
        }
    }

    /// The button takes the icon from `iconDiameter` and the rest from its frame.
    func testOnlyTheIconIsDrawnForTheIconDiameter() {
        let plain = button(diameter: 84), fire = button(diameter: 84)
        fire.iconDiameter = 160
        XCTAssertEqual(fire.art.shadow.bounds, plain.art.shadow.bounds)
        XCTAssertGreaterThan(fire.art.idleIcon.bounds.width, plain.art.idleIcon.bounds.width * 1.5)
        press(fire)
        press(plain)
        XCTAssertEqual(fire.art.litIcon.bounds, fire.art.idleIcon.bounds)
        XCTAssertEqual(fire.art.ring.bounds, plain.art.ring.bounds)
        fire.iconDiameter = nil
        XCTAssertEqual(fire.art.idleIcon.bounds, plain.art.idleIcon.bounds)
    }

    /// The points round `frame`'s centre that a piece of `control`'s art
    /// covers.
    private func points(_ piece: PixelControlArt.Piece, of control: TouchOverlayControl, diameter: CGFloat,
                        in layout: TouchOverlayLayout) throws -> Set<[Int]> {
        let sprite = PixelControlArt.sprite(piece, of: try icon(of: control), diameter: diameter,
                                            pixel: layout.pixelSize)
        let pixels = try ArtPixels(sprite.image), frame = layout.frame(for: control)
        let left = Int((frame.midX - sprite.size / 2).rounded()), top = Int((frame.midY - sprite.size / 2).rounded())
        var points = Set<[Int]>()
        for y in 0..<pixels.side {
            for x in 0..<pixels.side where pixels.alpha(x, y) > 0 { points.insert([left + x, top + y]) }
        }
        return points
    }

    /// A held control is drawn over its neighbours, and its ring stands a
    /// fixed number of pixels out: where the buttons are close together, a
    /// 3 pt pixel put it over more than a quarter of the other weapon
    /// button's arrow (a 768 by 1024 iPad, half of a 13-inch one).
    func testAHeldControlsRingLeavesItsNeighboursIconsToBeSeen() throws {
        for (name, size, _) in Self.iPads + Self.iPadWindows.prefix(3) {
            let layout = layout(size, insets: Self.sessionInsets)
            let cluster: [TouchOverlayControl] = [.fire, .use, .weaponPrev, .weaponNext]
            for held in cluster {
                let rings = try (0..<PixelControlArt.ringPhases).map {
                    try points(.ring(phase: $0), of: held, diameter: layout.diameter(for: held), in: layout)
                }
                for other in cluster where other != held {
                    let icon = try points(.icon(lit: false), of: other, diameter: layout.iconDiameter(for: other),
                                          in: layout)
                    let covered = rings.map { Double($0.intersection(icon).count) / Double(icon.count) }.max() ?? 0
                    XCTAssertLessThan(covered, 0.15, "\(name): \(held.rawValue)'s ring over \(other.rawValue)")
                }
            }
        }
    }

    func testEveryPhoneAndTheDuoHaveTwoPointPixels() {
        let phones: [(name: String, size: CGSize)] = [
            ("iPhone SE", CGSize(width: 375, height: 667)),
            ("iPhone 18 Pro", CGSize(width: 402, height: 874)),
            ("iPhone Pro Max", CGSize(width: 440, height: 956)),
            ("closed iPhone Duo", CGSize(width: 466, height: 678)),
            ("open iPhone Duo", CGSize(width: 669, height: 951)),
        ]
        for (name, size) in phones {
            for size in [size, turned(size)] {
                XCTAssertEqual(pixel(size), 2, "\(name) \(size)")
                XCTAssertEqual(pixel(size, insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)), 2,
                               "\(name) \(size)")
            }
        }
    }

    /// A window smaller than the screen goes by its own size, as the
    /// controls in it do, and by nothing inside it: not its safe area, not
    /// the debug strip.
    func testAnIPadWindowGoesByItsOwnSize() {
        for window in Self.iPadWindows {
            for insets in [UIEdgeInsets.zero, Self.editorInsets] {
                XCTAssertEqual(pixel(window.size, insets: insets), window.pixel, window.name)
                XCTAssertEqual(pixel(window.size, insets: insets, hudReserve: 60), window.pixel, window.name)
            }
        }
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
