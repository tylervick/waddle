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

/// The in-game buttons' art (issue #712), numbered as its definition of
/// done, and what issue #745 (K1) changed in what it draws.
@MainActor
final class PixelControlArtTests: XCTestCase {
    /// A button is sized to a fraction of a point on nearly every device:
    /// FIRE on an iPhone 18 Pro on its side, and on a 13" iPad.
    private static let sizes: [(diameter: CGFloat, pixel: CGFloat)] = [(72.08, 2), (129.5, 3)]

    private static let pieces: [PixelControlArt.Piece] =
        [.shadow(opaque: false), .shadow(opaque: true), .heldDisc, .icon(lit: false), .icon(lit: true),
         .ring(leftOut: 0), .ring(leftOut: 0b100)]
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

    /// What moves the ring's contents: nothing may (issue #745, rule 4).
    private func contentsAnimations(_ layer: CALayer) -> [String] {
        (layer.animationKeys() ?? []).filter { (layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath == "contents" }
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
        }
    }

    /// The blocks round a held control stand still: one image, and nothing
    /// that changes it. The burst shows images, one after another, and
    /// nothing in between.
    func testTheRingStandsStillAndTheBurstIsDiscreteImageKeyframes() throws {
        let fire = button()
        press(fire)
        XCTAssertNotNil(fire.art.ring.contents)
        XCTAssertEqual(contentsAnimations(fire.art.ring), [], "the ring's blocks move")
        XCTAssertEqual(fire.art.ring.animationKeys(), [PixelControlLayers.stepsKey], "only the press's own steps")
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

    /// The windows a phone and an iPhone Duo play in, with their safe areas.
    private static let phoneWindows: [(name: String, size: CGSize, insets: UIEdgeInsets)] = {
        let cutout = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        let turnedCutout = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
        // The Duo's status column, down one side in every pose.
        let column = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84)
        return [
            ("iPhone SE", CGSize(width: 375, height: 667), UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)),
            ("iPhone SE on its side", CGSize(width: 667, height: 375), .zero),
            ("iPhone 18 Pro", CGSize(width: 402, height: 874), cutout),
            ("iPhone 18 Pro on its side", CGSize(width: 874, height: 402), turnedCutout),
            ("iPhone Pro Max", CGSize(width: 440, height: 956), cutout),
            ("iPhone Pro Max on its side", CGSize(width: 956, height: 440), turnedCutout),
            ("closed iPhone Duo", CGSize(width: 466, height: 678), column),
            ("closed iPhone Duo on its side", CGSize(width: 678, height: 466), column),
            ("open iPhone Duo", CGSize(width: 951, height: 669), column),
            ("open iPhone Duo turned", CGSize(width: 669, height: 951), column),
        ]
    }()

    /// The blocks the overlay leaves out of `held`'s ring in this layout,
    /// worked out as `OverlayButton.spareIcons(of:)` does.
    private func leftOut(of held: TouchOverlayControl, in layout: TouchOverlayLayout) throws -> UInt16 {
        let neighbours = try TouchOverlayControl.allCases.filter { $0 != held }.map { other in
            let frame = layout.frame(for: other)
            return PixelControlArt.Neighbour(icon: try icon(of: other), centre: CGPoint(x: frame.midX, y: frame.midY),
                                             iconDiameter: layout.iconDiameter(for: other))
        }
        let frame = layout.frame(for: held)
        return PixelControlArt.ringBlocksLeftOut(of: try icon(of: held), at: CGPoint(x: frame.midX, y: frame.midY),
                                                 diameter: layout.diameter(for: held), pixel: layout.pixelSize,
                                                 near: neighbours)
    }

    /// A held control is drawn over its neighbours, and its ring stands a
    /// fixed number of pixels out: where the buttons are close together, a
    /// 3 pt pixel put it over more than a quarter of the other weapon
    /// button's arrow (a 768 by 1024 iPad, half of a 13-inch one). Issue
    /// #745's blocks stand further out, at least 46 pt from the centre, which
    /// on a phone is where the other weapon button is: the ring gives way
    /// there (`ringBlocksLeftOut`), and the limit here is as it was.
    func testAHeldControlsRingLeavesItsNeighboursIconsToBeSeen() throws {
        let windows = (Self.iPads + Self.iPadWindows.prefix(3)).map { ($0.name, $0.size, Self.sessionInsets) }
            + Self.phoneWindows.map { ($0.name, $0.size, $0.insets) }
        for (name, size, insets) in windows {
            let layout = layout(size, insets: insets)
            let cluster: [TouchOverlayControl] = [.fire, .use, .weaponPrev, .weaponNext]
            for held in cluster {
                let ring = try points(.ring(leftOut: try leftOut(of: held, in: layout)), of: held,
                                      diameter: layout.diameter(for: held), in: layout)
                for other in cluster where other != held {
                    let icon = try points(.icon(lit: false), of: other, diameter: layout.iconDiameter(for: other),
                                          in: layout)
                    let covered = Double(ring.intersection(icon).count) / Double(icon.count)
                    XCTAssertLessThan(covered, 0.15, "\(name): \(held.rawValue)'s ring over \(other.rawValue)")
                }
            }
        }
    }

    /// The ring gives way only where it must: on the reference phone the
    /// two weapon buttons lose the block that points at each other and the
    /// one that would stand on FIRE's bullet, and FIRE and USE lose none.
    /// No ring loses more than a third of its blocks, so it still shows all
    /// round a thumb: the most is 4 of FIRE's 12, on a closed iPhone Duo on
    /// its side.
    func testOnlyTheBlocksOverANeighboursIconAreLeftOut() throws {
        let phone = layout(CGSize(width: 874, height: 402),
                           insets: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62))
        // Clockwise from the top: block 2 of 8 points right, 6 left, 3 down and right.
        XCTAssertEqual(try leftOut(of: .weaponPrev, in: phone), 0b0000_1100)
        XCTAssertEqual(try leftOut(of: .weaponNext, in: phone), 0b0100_0000)
        XCTAssertEqual(try leftOut(of: .fire, in: phone), 0)
        XCTAssertEqual(try leftOut(of: .use, in: phone), 0)

        let windows = Self.iPads.map { ($0.name, $0.size, Self.sessionInsets) }
            + Self.phoneWindows.map { ($0.name, $0.size, $0.insets) }
        for (name, size, insets) in windows {
            let layout = layout(size, insets: insets)
            for control in TouchOverlayControl.allCases {
                let gone = try leftOut(of: control, in: layout).nonzeroBitCount
                XCTAssertLessThanOrEqual(gone, control == .fire ? 4 : 2,
                                         "\(name): \(control.rawValue) lost \(gone) blocks")
            }
        }
    }

    /// The session's own overlay does it: laid out, each button's ring has
    /// the blocks its layout says left out, and the image it shows held is
    /// the one without them.
    func testTheOverlayLeavesTheBlocksOut() throws {
        let overlay = TouchOverlayView(gamepad: TouchGamepad(), scheme: .modern, tuning: .default,
                                       debugHUDEnabled: false, layouts: .none)
        // An iPhone SE on its side: small enough for the weapon buttons' rings to reach each other.
        overlay.frame = CGRect(x: 0, y: 0, width: 667, height: 375)
        overlay.layoutIfNeeded()
        let layout = layout(overlay.bounds.size)
        let buttons = overlay.subviews.compactMap { $0 as? OverlayButton }
        for control in TouchOverlayControl.allCases {
            let button = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == control.rawValue })
            XCTAssertEqual(button.art.ringLeftOut, try leftOut(of: control, in: layout), control.rawValue)
        }
        let previous = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == TouchOverlayControl.weaponPrev.rawValue })
        XCTAssertNotEqual(previous.art.ringLeftOut, 0)
        press(previous)
        let whole = PixelControlArt.sprite(.ring(leftOut: 0), of: .previous, diameter: previous.bounds.width, pixel: 2)
        XCTAssertLessThan(try ArtPixels(of: previous.art.ring).drawn, try ArtPixels(whole.image).drawn)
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

    /// Premultiplied, as the images hold it.
    private func bytes(_ rgb: UInt32, alpha: Double = 1) -> [UInt8] {
        [16, 8, 0].map { UInt8((Double((rgb >> $0) & 0xFF) * alpha).rounded()) } + [UInt8((255 * alpha).rounded())]
    }

    /// One row of an image as its cells' colours, through the middle of each.
    private func cells(_ pixels: ArtPixels, pixel: Int) -> [[[UInt8]]] {
        stride(from: pixel / 2, to: pixels.side, by: pixel).map { y in
            stride(from: pixel / 2, to: pixels.side, by: pixel).map { x in pixels.color(x, y) }
        }
    }

    /// #745, rule 1: the grids, cell for cell. `#` the icon's material, `+`
    /// its second, `-` a groove or the map's sheet, `*` the map's arrow.
    func testTheFullIconsAreTheIssuesGrids() {
        let previous = [
            ".......##",
            "......###",
            ".....####",
            "....####.",
            "...####..",
            "..####...",
            ".####....",
            "####.....",
            ".####....",
            "..####...",
            "...####..",
            "....####.",
            ".....####",
            "......###",
            ".......##",
        ]
        let grids: [PixelControlArt.Icon: [String]] = [
            .fire: [
                "......++......",
                ".....++++.....",
                ".....++++.....",
                "....++++++....",
                "....++++++....",
                "...++++++++...",
                "...++++++++...",
                "...++++++++...",
                "...++++++++...",
                "...--------...",
                "...########...",
                "...########...",
                "...########...",
                "...########...",
                "...########...",
                "...########...",
                "...########...",
                "...########...",
                "...########...",
                "...########...",
                "...########...",
                "...########...",
                "...--------...",
                "..##########..",
                "..##########..",
                "..##########..",
            ],
            .use: [
                "........###........",
                "....###.###.###....",
                "....###.###.###....",
                "....###.###.###.###",
                "....###.###.###.###",
                "....###.###.###.###",
                "....###.###.###.###",
                "....###.###.###.###",
                "....###.###.###.###",
                "###.###############",
                "####.##############",
                ".##################",
                "..#################",
                "...################",
                "....###############",
                ".....#############.",
                "......###########..",
                ".......#########...",
            ],
            .previous: previous,
            .next: previous.map { String($0.reversed()) },
            .map: [
                "################",
                "#--------------#",
                "#-+++++++------#",
                "#-+-----+------#",
                "#-+-----+++++--#",
                "#-+---------+--#",
                "#-+++---*---+--#",
                "#---+--***--+--#",
                "#---+-*-*-*-+--#",
                "#---+---*---+--#",
                "#---+---*---+--#",
                "#---+++++++++--#",
                "#--------------#",
                "################",
            ],
            .menu: [
                "##############",
                "##############",
                "##############",
                "..............",
                "..............",
                "##############",
                "##############",
                "##############",
                "..............",
                "..............",
                "##############",
                "##############",
                "##############",
            ],
        ]
        let sizes: [PixelControlArt.Icon: [Int]] = [.fire: [14, 26], .use: [19, 18], .previous: [9, 15],
                                                    .next: [9, 15], .map: [16, 14], .menu: [14, 13]]
        for (icon, grid) in grids {
            XCTAssertEqual(PixelControlIcons.full(icon), grid, "\(icon)")
            XCTAssertEqual([grid[0].count, grid.count], sizes[icon], "\(icon)")
        }
        XCTAssertEqual(PixelControlIcons.full(.next)[0], "##.......")
    }

    /// The palette entries of the issue's table, with their numbers in
    /// Freedoom 0.13's `PLAYPAL`. Spelled out, not read from the code.
    private static let palette: [UInt32] = [
        0x000000,  // 0
        0x1B1B1B,  // 5
        0xFFB383,  // 56
        0xC7C7C7,  // 86
        0x777777,  // 98
        0xFFFF73,  // 160
        0xD7BB43,  // 162
        0xAF7B1F,  // 164
        0x874307,  // 166
        0xBF0000,  // 181
        0xCB5707,  // 220
        0xFFFFFF,  // 224
        0x932F00,  // 234
        0xFFE74B,  // 249
    ]

    /// #745, rule 2: every opaque colour is a palette entry, and every one
    /// that is not opaque is an entry at one of the art's strengths.
    func testEveryColourIsAnEntryOfDoomsPalette() throws {
        XCTAssertEqual(Set(PixelControlArt.Palette.all), Set(Self.palette))
        let opaque = Set(Self.palette.map { bytes($0) })
        // The disc and its edge, an icon's shadow, a held disc, the burst fading.
        let faint = Set([0.3, 0.5, 0.55].map { bytes(0x000000, alpha: $0) }
            + [0xBF0000, 0x874307].map { bytes($0, alpha: 0.92) }
            + [0.75, 0.5, 0.25].map { bytes(0xFFE74B, alpha: $0) })
        // Twice and four times the cells as well: a resized control's icon.
        for (diameter, pixel) in Self.sizes + [(36, 2), (150, 2), (250, 2)] {
            for icon in PixelControlArt.Icon.allCases {
                for piece in Self.pieces {
                    let pixels = try ArtPixels(PixelControlArt.sprite(piece, of: icon, diameter: diameter,
                                                                      pixel: pixel).image)
                    var strange = Set<[UInt8]>()
                    for y in 0..<pixels.side {
                        for x in 0..<pixels.side {
                            let color = pixels.color(x, y)
                            guard color[3] > 0, !(color[3] == 255 ? opaque : faint).contains(color) else { continue }
                            strange.insert(color)
                        }
                    }
                    XCTAssertEqual(strange, [], "\(icon) \(piece) at \(diameter) pt")
                }
            }
        }
    }

    /// What each part of an icon is made of, at rest and lit.
    func testTheIconsMaterials() throws {
        func colours(_ icon: PixelControlArt.Icon, lit: Bool) throws -> Set<[UInt8]> {
            let pixels = try ArtPixels(PixelControlArt.sprite(.icon(lit: lit), of: icon,
                                                              diameter: CGFloat(icon.naturalCells) * 2, pixel: 2).image)
            return Set(cells(pixels, pixel: 2).joined().filter { $0[3] == 255 })
        }
        func set(_ entries: UInt32...) -> Set<[UInt8]> { Set(entries.map { bytes($0) }) }
        let pale = set(0x000000, 0xFFFFFF, 0xC7C7C7, 0x777777)
        // Brass and copper, with black for the grooves and the outline.
        XCTAssertEqual(try colours(.fire, lit: false),
                       set(0x000000, 0xFFFF73, 0xD7BB43, 0xAF7B1F, 0xFFB383, 0xCB5707, 0x932F00))
        // Pale grey: USE's hand is not yellow.
        for icon in [PixelControlArt.Icon.use, .previous, .next, .menu, .yes, .no] {
            XCTAssertEqual(try colours(icon, lit: false), pale, "\(icon)")
        }
        // A pale frame (which has no body: it is one cell thick), a dark
        // sheet, red walls and the player's arrow in yellow.
        XCTAssertEqual(try colours(.map, lit: false),
                       set(0x000000, 0xFFFFFF, 0xC7C7C7, 0x777777, 0x1B1B1B, 0xBF0000, 0xFFFF73))
        let lit = set(0x000000, 0xFFFFFF, 0xFFFF73, 0xD7BB43)
        for icon in PixelControlArt.Icon.allCases where icon != .map {
            XCTAssertEqual(try colours(icon, lit: true), lit, "\(icon), lit")
        }
        // Lit, the map keeps its parts apart: an amber sheet, gold walls, a white arrow.
        XCTAssertEqual(try colours(.map, lit: true), set(0x000000, 0xFFFFFF, 0xFFFF73, 0xD7BB43, 0x874307))

        // The simple icons of a small control are #712's shapes in the pale tones.
        for icon in PixelControlArt.Icon.allCases where icon != .fire {
            let pixels = try ArtPixels(PixelControlArt.sprite(.icon(lit: false), of: icon, diameter: 20, pixel: 2).image)
            XCTAssertTrue(Set(cells(pixels, pixel: 2).joined().filter { $0[3] == 255 }).isSubset(of: pale), "\(icon)")
        }
    }

    /// Where the map's parts are: the arrow's tip, a wall and the sheet.
    func testTheMapIsTheAutomap() throws {
        for (lit, sheet, wall, arrow) in [(false, UInt32(0x1B1B1B), UInt32(0xBF0000), UInt32(0xFFFF73)),
                                          (true, 0x874307, 0xD7BB43, 0xFFFFFF)] {
            let pixels = try ArtPixels(PixelControlArt.sprite(.icon(lit: lit), of: .map, diameter: 48, pixel: 2).image)
            let grid = cells(pixels, pixel: 2)
            // The grid's top left cell is 8 left of and 7 above the middle.
            let left = grid.count / 2 - 8, top = grid.count / 2 - 7
            XCTAssertEqual(grid[top + 6][left + 8], bytes(arrow), "the arrow's tip")
            XCTAssertEqual(grid[top + 2][left + 2], bytes(wall), "a wall")
            XCTAssertEqual(grid[top + 1][left + 1], bytes(sheet), "the sheet")
        }
    }

    /// #745, rule 3: no dither. Every cell of the idle disc is black at 30%,
    /// or 50% on its outermost ring of cells; under Reduce Transparency all
    /// of it is solid.
    func testTheIdleDiscIsPlainBlackWithAStrongerEdge() throws {
        for (diameter, pixel) in Self.sizes + [(36, 2), (64, 2)] {
            for (opaque, inside, edge) in [(false, 0.3, 0.5), (true, 1, 1)] {
                let pixels = try ArtPixels(PixelControlArt.sprite(.shadow(opaque: opaque), of: .use,
                                                                  diameter: diameter, pixel: pixel).image)
                let grid = cells(pixels, pixel: Int(pixel))
                for (y, row) in grid.enumerated() {
                    let drawn = row.indices.filter { row[$0][3] > 0 }
                    let first = try XCTUnwrap(drawn.first), last = try XCTUnwrap(drawn.last)
                    XCTAssertEqual(drawn, Array(first...last), "row \(y) has a hole in it")
                    for x in drawn {
                        let onEdge = x == first || x == last || y == 0 || y == grid.count - 1
                        XCTAssertEqual(row[x], bytes(0x000000, alpha: onEdge ? edge : inside),
                                       "\(diameter) pt, cell \(x), \(y)")
                    }
                }
            }
        }
    }

    /// Held, the disc floods: red under FIRE and dark amber under the rest,
    /// at 92%, with its outermost ring of cells yellow.
    func testTheHeldDiscFloodsWithAYellowEdge() throws {
        let cases: [(PixelControlArt.Icon, UInt32, UInt32)] =
            [(.fire, 0xBF0000, 0xFFE74B), (.use, 0x874307, 0xFFFF73), (.map, 0x874307, 0xFFFF73),
             (.yes, 0x874307, 0xFFFF73)]
        for (icon, flood, edge) in cases {
            let pixels = try ArtPixels(PixelControlArt.sprite(.heldDisc, of: icon, diameter: 64, pixel: 2).image)
            let grid = cells(pixels, pixel: 2)
            for (y, row) in grid.enumerated() {
                let drawn = row.indices.filter { row[$0][3] > 0 }
                for x in drawn {
                    let onEdge = x == drawn.first || x == drawn.last || y == 0 || y == grid.count - 1
                    XCTAssertEqual(row[x], onEdge ? bytes(edge) : bytes(flood, alpha: 0.92), "\(icon), cell \(x), \(y)")
                }
            }
        }
    }

    /// #745, rule 5: 12 blocks round FIRE and 8 round any other control,
    /// each 4 by 4 cells of yellow on a black block 6 by 6, the first
    /// straight above the centre and the rest evenly spaced, their middles
    /// `max(radius + 5 cells, 46 pt)` out, the 46 pt rounded up to whole
    /// cells so that it is a floor. At 2 pt and at 3 pt.
    func testTheRingsBlocksAreSolidStillAndPastAThumb() throws {
        let yellow = bytes(0xFFE74B), black = bytes(0x000000)
        // Diameter, pixel, and how far out in cells: FIRE's 5 past its edge,
        // and a weapon button's 46 pt, which at 3 pt is 16 cells (48 pt):
        // 15 would be 45 pt, a point short.
        let cases: [(PixelControlArt.Icon, CGFloat, CGFloat, Int)] =
            [(.fire, 72.08, 2, 23), (.fire, 84, 2, 26), (.previous, 41.2, 2, 23), (.use, 64, 2, 23),
             (.fire, 129.5, 3, 27), (.map, 48, 3, 16), (.map, 61, 3, 16), (.menu, 75.5, 3, 18), (.yes, 100, 3, 22)]
        for (icon, diameter, pixel, distance) in cases {
            let radius = PixelControlArt.radiusCells(diameter: diameter, pixel: pixel)
            XCTAssertEqual(PixelControlArt.ringDistance(radius: radius, pixel: pixel), distance, "\(icon) \(diameter)")
            XCTAssertEqual(distance, max(radius + 5, Int((46 / pixel).rounded(.up))))
            XCTAssertGreaterThanOrEqual(CGFloat(distance) * pixel, 46, "\(icon): the blocks stand nearer than 46 pt")
            let count = icon == .fire ? 12 : 8
            XCTAssertEqual(icon.ringBlocks, count)

            let pixels = try ArtPixels(PixelControlArt.sprite(.ring(leftOut: 0), of: icon, diameter: diameter,
                                                              pixel: pixel).image)
            let grid = cells(pixels, pixel: Int(pixel)), middle = grid.count / 2
            let all = grid.joined()
            XCTAssertEqual(all.count { $0 == yellow }, count * 16, "\(icon): 4 by 4 cells each")
            XCTAssertEqual(all.count { $0 == black }, count * 20, "\(icon): a black block 6 by 6 round each")
            XCTAssertEqual(all.count { $0[3] > 0 }, count * 36, "\(icon): and nothing else")
            for block in 0..<count {
                // The first straight above the centre, the rest clockwise.
                let angle = Double(block) * 2 * .pi / Double(count) - .pi / 2
                let x = cos(angle) * Double(distance), y = sin(angle) * Double(distance)
                XCTAssertEqual(grid[middle + Int(y.rounded(.down))][middle + Int(x.rounded(.down))], yellow,
                               "\(icon) at \(pixel) pt: block \(block) is not \(distance) cells out")
            }
            // The first block: columns -2 to 1, rows from 2 above its middle.
            for (dx, dy) in [(-2, -2), (1, -2), (-2, 1), (1, 1)] {
                XCTAssertEqual(grid[middle - distance + dy][middle + dx], yellow, "\(icon): the top block")
            }
            XCTAssertEqual(grid[middle - distance - 3][middle - 3], black)
            XCTAssertEqual(grid[middle - distance + 2][middle + 2], black)

            // Left out, a block is gone whole and the others have not moved.
            let fewer = try ArtPixels(PixelControlArt.sprite(.ring(leftOut: 0b101), of: icon, diameter: diameter,
                                                             pixel: pixel).image)
            let rest = cells(fewer, pixel: Int(pixel))
            XCTAssertEqual(rest.joined().count { $0[3] > 0 }, (count - 2) * 36)
            XCTAssertEqual(rest[middle - distance][middle][3], 0)
            XCTAssertTrue(zip(rest.joined(), all).allSatisfy { $0[3] == 0 || $0 == $1 })
        }
    }

    /// From the centre to the furthest corner of any cell of an icon, in
    /// cells, worked out here from where the icon is drawn.
    private func reach(of mask: PixelControlArt.Mask) -> Double {
        var furthest = 0.0
        for y in 0..<mask.height {
            for x in 0..<mask.width where mask[x, y] != .empty {
                let left = Double(x - mask.width / 2), top = Double(y - mask.height / 2)
                furthest = max(furthest, hypot(max(abs(left), abs(left + 1)), max(abs(top), abs(top + 1))))
            }
        }
        return furthest
    }

    /// #745, rule 7: every control has the full icon at its default size,
    /// but MAP and the menu on a closed iPhone Duo on its side. Their discs
    /// are 8 cells in radius there, and the full map's corners would stand
    /// 2.6 cells (5 pt) past the edge of the circle a touch has to land in.
    /// No icon anywhere stands further out than MAP does on a closed Duo
    /// held upright, 1.6 cells, which the issue's own rule allowed.
    func testEveryControlHasItsFullIconAtItsDefaultSizeButOnAClosedDuoOnItsSide() throws {
        let windows = Self.phoneWindows
            + [("13-inch iPad, 3 pt", CGSize(width: 1376, height: 1032), Self.sessionInsets),
               ("13-inch iPad upright, 3 pt", CGSize(width: 1032, height: 1376), Self.sessionInsets),
               ("iPad mini, 3 pt", CGSize(width: 744, height: 1133), Self.sessionInsets),
               ("768 by 1024 iPad, 2 pt", CGSize(width: 1024, height: 768), Self.sessionInsets),
               ("768 by 1024 iPad upright, 2 pt", CGSize(width: 768, height: 1024), Self.sessionInsets)]
        var furthestPast = 0.0
        for (name, size, insets) in windows {
            let layout = layout(size, insets: insets)
            for control in TouchOverlayControl.allCases {
                let icon = try icon(of: control)
                let radius = PixelControlArt.radiusCells(diameter: layout.iconDiameter(for: control),
                                                         pixel: layout.pixelSize)
                let mask = PixelControlArt.mask(for: icon, radius: radius)
                let simple = name == "closed iPhone Duo on its side" && [.automap, .menu].contains(control)
                let rows = simple ? PixelControlIcons.small(icon) : PixelControlIcons.full(icon)
                XCTAssertEqual([mask.width, mask.height], [rows[0].count, rows.count],
                               "\(name): \(control.rawValue) at \(radius) cells")
                let past = reach(of: mask) - Double(radius)
                XCTAssertLessThanOrEqual(past, 1.75, "\(name): \(control.rawValue) stands \(past) cells past its disc")
                furthestPast = max(furthestPast, past)
            }
        }
        XCTAssertEqual(furthestPast, 1.63, accuracy: 0.01, "MAP at 9 cells")
        // The closed Duo is where it is tightest.
        let closed = layout(CGSize(width: 466, height: 678), insets: Self.phoneWindows[6].insets)
        XCTAssertEqual(closed.scale, 0.776, accuracy: 0.001)
        XCTAssertEqual(PixelControlArt.radiusCells(diameter: closed.iconDiameter(for: .automap), pixel: 2), 9)
        let sideways = layout(CGSize(width: 678, height: 466), insets: Self.phoneWindows[7].insets)
        XCTAssertEqual(PixelControlArt.radiusCells(diameter: sideways.iconDiameter(for: .automap), pixel: 2), 8)
        // The full map there is what the rule is for: bigger than its disc.
        XCTAssertGreaterThan(reach(of: PixelControlArt.Mask(PixelControlIcons.full(.map))), 8 + 2.5)
    }

    /// The rule itself, at its edge: the smallest disc, in cells of radius,
    /// that has each full icon, and the simple one a cell under that.
    func testAControlTooSmallForTheFullIconHasTheSimpleOne() {
        let smallest: [PixelControlArt.Icon: Int] = [.fire: 13, .use: 10, .previous: 8, .next: 8, .map: 9, .menu: 9,
                                                     .yes: 9, .no: 7]
        for icon in PixelControlArt.Icon.allCases {
            let full = PixelControlIcons.full(icon), small = PixelControlIcons.small(icon)
            let fits = smallest[icon]!
            XCTAssertEqual(PixelControlArt.mask(for: icon, radius: fits).width, full[0].count, "\(icon)")
            XCTAssertEqual(PixelControlArt.mask(for: icon, radius: fits - 1).width, small[0].count, "\(icon)")
            XCTAssertLessThan(small[0].count, full[0].count)
        }
    }

    /// The burst's dots go out from midway between the blocks, as many as
    /// there are blocks, and none of them is ever under one: the ring is
    /// drawn over the burst, and with eight dots round FIRE's twelve blocks
    /// 96 of the first frame's 128 pixels were hidden.
    func testNoneOfTheBurstIsHiddenUnderABlock() throws {
        let cases: [(PixelControlArt.Icon, CGFloat, CGFloat)] =
            [(.fire, 72.08, 2), (.fire, 84, 2), (.fire, 57, 2), (.use, 64, 2), (.previous, 41.2, 2), (.map, 33, 2),
             (.fire, 129.5, 3), (.map, 61, 3), (.yes, 100, 3)]
        for (icon, diameter, pixel) in cases {
            let ring = PixelControlArt.sprite(.ring(leftOut: 0), of: icon, diameter: diameter, pixel: pixel)
            let blocks = try ArtPixels(ring.image)
            for step in 0..<PixelControlArt.burstSteps {
                let burst = PixelControlArt.sprite(.burst(step: step), of: icon, diameter: diameter, pixel: pixel)
                let dots = try ArtPixels(burst.image)
                XCTAssertEqual(dots.drawn, icon.ringBlocks * 4 * Int(pixel * pixel), "\(icon), step \(step)")
                // Both are centred on the control.
                let shift = (dots.side - blocks.side) / 2
                var hidden = 0
                for y in 0..<blocks.side {
                    for x in 0..<blocks.side where blocks.alpha(x, y) > 0 {
                        let (bx, by) = (x + shift, y + shift)
                        if (0..<dots.side).contains(bx), (0..<dots.side).contains(by), dots.alpha(bx, by) > 0 { hidden += 1 }
                    }
                }
                XCTAssertEqual(hidden, 0, "\(icon) at \(diameter) pt, step \(step)")
            }
        }
    }

    /// #745, rule 9: a resized control still gets an icon of twice or four
    /// times the cells.
    func testAResizedControlsIconHasTwiceOrFourTimesTheCells() {
        for icon in PixelControlArt.Icon.allCases {
            let full = PixelControlIcons.full(icon)[0].count, natural = icon.naturalCells / 2
            XCTAssertEqual(PixelControlArt.mask(for: icon, radius: natural).width, full, "\(icon)")
            XCTAssertEqual(PixelControlArt.mask(for: icon, radius: natural * 2).width, full * 2, "\(icon)")
            XCTAssertEqual(PixelControlArt.mask(for: icon, radius: natural * 4).width, full * 4, "\(icon)")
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
        XCTAssertEqual(contentsAnimations(fire.art.ring), [], "the ring moves")
        XCTAssertNil(fire.art.burst.animation(forKey: PixelControlLayers.burstKey), "there is a burst")
        XCTAssertNotNil(fire.art.ring.contents)
        XCTAssertEqual(fire.art.ring.opacity, 1)
        XCTAssertEqual(fire.art.heldDisc.opacity, 1)
        XCTAssertEqual(fire.art.litIcon.opacity, 1)
    }

    func testUnderReduceTransparencyTheDiscIsSolid() throws {
        let fire = button(accommodations: { .init(reduceTransparency: true) })
        let pixels = try ArtPixels(of: fire.art.shadow)
        XCTAssertEqual(pixels.alpha(pixels.side / 2, pixels.side / 2), 255)
        XCTAssertEqual(pixels.alpha(pixels.side / 2 + 2, pixels.side / 2), 255)
    }

    func testBothSettingsAreReadAgainWhenTheyChange() throws {
        var now = PixelControlLayers.Accommodations()
        let fire = button(accommodations: { now })
        press(fire)
        XCTAssertNotNil(fire.art.burst.animation(forKey: PixelControlLayers.burstKey))

        now.reduceMotion = true
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        XCTAssertNil(fire.art.burst.animation(forKey: PixelControlLayers.burstKey), "a burst runs on")
        XCTAssertEqual(fire.art.ring.opacity, 1)
        fire.touchesEnded([], with: nil)
        press(fire)
        XCTAssertNil(fire.art.burst.animation(forKey: PixelControlLayers.burstKey))

        now.reduceMotion = false
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        fire.touchesEnded([], with: nil)
        press(fire)
        XCTAssertNotNil(fire.art.burst.animation(forKey: PixelControlLayers.burstKey))

        func strength() throws -> UInt8 {
            let pixels = try ArtPixels(of: fire.art.shadow)
            return pixels.alpha(pixels.side / 2, pixels.side / 2)
        }
        XCTAssertEqual(try strength(), 77)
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
            XCTAssertEqual(contentsAnimations(fire.art.ring), [], "an idle ring moves")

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
