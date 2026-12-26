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


/// The in-game buttons' art: a system symbol on a plain dark disc (issues
/// #712 and #745), and the same button pushed in while it is held.
@MainActor
final class PixelControlArtTests: XCTestCase {
    /// A button is sized to a fraction of a point on nearly every device:
    /// FIRE on an iPhone 18 Pro on its side, and on a 13" iPad.
    private static let sizes: [(diameter: CGFloat, pixel: CGFloat)] = [(72.08, 2), (129.5, 3)]

    private static let discs: [PixelControlArt.Piece] = [.disc(opaque: false), .disc(opaque: true), .pressedDisc]
    private static let scale: CGFloat = 3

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

    private func glyph(_ icon: PixelControlArt.Icon, shadowed: Bool, diameter: CGFloat = 84, pixel: CGFloat = 2,
                       scale: CGFloat = PixelControlArtTests.scale) throws -> ArtPixels {
        try ArtPixels(PixelControlArt.sprite(.icon(shadowed: shadowed), of: icon, diameter: diameter, pixel: pixel,
                                             scale: scale).image)
    }

    /// The pixels of a glyph that are the glyph itself and not its shadow's
    /// soft edge: left, top, right and bottom, in pixels.
    private func ink(_ pixels: ArtPixels) throws -> (left: Int, top: Int, right: Int, bottom: Int) {
        var left = pixels.side, top = pixels.side, right = -1, bottom = -1
        for y in 0..<pixels.side {
            for x in 0..<pixels.side where pixels.color(x, y)[0] > 110 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
        XCTAssertGreaterThanOrEqual(right, left, "nothing is drawn")
        return (left, top, right, bottom)
    }

    // MARK: Drawn once

    func testASecondControlOfTheSameSizeAndStateReusesTheImages() throws {
        for size in Self.sizes {
            let first = button(diameter: size.diameter, pixel: size.pixel)
            let second = button(diameter: size.diameter, pixel: size.pixel)
            for held in [false, true] {
                if held { [first, second].forEach(press) }
                for part in [\PixelControlLayers.disc, \.glyph] + (held ? [\.pressedDisc] : []) {
                    let one = try XCTUnwrap(image(first.art[keyPath: part]))
                    XCTAssertTrue(one === image(second.art[keyPath: part]), "\(part) was drawn twice, held: \(held)")
                }
            }
        }
    }

    /// A disc is the same on every control, so one image serves them all.
    func testEveryControlOfOneSizeSharesItsDiscs() {
        for piece in Self.discs {
            let images = PixelControlArt.Icon.allCases.map {
                PixelControlArt.sprite(piece, of: $0, diameter: 48, pixel: 2, scale: Self.scale).image
            }
            XCTAssertTrue(images.allSatisfy { $0 === images[0] }, "\(piece)")
        }
    }

    /// What a control is held with is not drawn until it is first held.
    func testAnUntouchedControlHasNoPressedDisc() {
        let fire = button()
        XCTAssertNil(fire.art.pressedDisc.contents)
        press(fire)
        XCTAssertNotNil(fire.art.pressedDisc.contents)
    }

    // MARK: Whole pixels

    func testEveryEdgeOfADiscIsAWholeNumberOfPixelsFromTheCentre() throws {
        for size in Self.sizes {
            let cell = Int(size.pixel)
            for piece in Self.discs {
                let sprite = PixelControlArt.sprite(piece, of: .fire, diameter: size.diameter, pixel: size.pixel,
                                                    scale: Self.scale)
                let pixels = try ArtPixels(sprite.image)
                XCTAssertEqual(CGFloat(pixels.side), sprite.size, "one image pixel to the point")
                XCTAssertEqual(pixels.side % (2 * cell), 0, "\(piece): the centre is not on the grid")
                XCTAssertGreaterThan(pixels.drawn, 0, "\(piece) is empty")
                // With the centre on the grid, so is every multiple of
                // a cell from the corner: each cell must be one colour.
                let uneven = (0..<pixels.side * pixels.side).first { at in
                    let x = at % pixels.side, y = at / pixels.side
                    return pixels.color(x, y) != pixels.color(x - x % cell, y - y % cell)
                }
                XCTAssertNil(uneven, "\(piece) has an edge inside a \(cell) pt pixel")
            }
        }
    }

    /// The glyph is not cells: it is drawn at the screen's own scale, one
    /// image pixel to the screen's, over the same square as its disc.
    func testTheGlyphIsDrawnAtTheScreensScale() throws {
        for size in Self.sizes {
            for scale in [CGFloat(2), 3] {
                for shadowed in [true, false] {
                    let sprite = PixelControlArt.sprite(.icon(shadowed: shadowed), of: .map, diameter: size.diameter,
                                                        pixel: size.pixel, scale: scale)
                    let disc = PixelControlArt.sprite(.disc(opaque: false), of: .map, diameter: size.diameter,
                                                      pixel: size.pixel, scale: scale)
                    XCTAssertEqual(sprite.size, disc.size)
                    XCTAssertEqual(CGFloat(sprite.image.width), sprite.size * scale)
                    XCTAssertEqual(CGFloat(sprite.image.height), sprite.size * scale)
                }
            }
        }
        let fire = button()
        XCTAssertEqual(CGFloat(try ArtPixels(of: fire.art.glyph).side),
                       fire.art.glyph.bounds.width * fire.traitCollection.displayScale)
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

    /// The few percent between the editor and play must not show in the
    /// glyph: it is the same size in both, whatever size a control is given.
    func testEverySliderSizeHasTheSameGlyphInTheEditorAndInPlay() throws {
        let range = TouchOverlayLayoutOverrides.diameterRange
        for (name, size, _) in Self.iPads + Self.iPadWindows {
            for size in [size, turned(size)] {
                for control in TouchOverlayControl.allCases {
                    let sizes = stride(from: range.lowerBound, through: range.upperBound, by: 1)
                    let different = sizes.filter { diameter in
                        var overrides = TouchOverlayLayoutOverrides.none
                        overrides.setDiameter(diameter, for: control)
                        let radii = [Self.editorInsets, Self.sessionInsets].map { insets in
                            let layout = layout(size, insets: insets, overrides: overrides)
                            return PixelControlArt.radiusCells(diameter: layout.iconDiameter(for: control),
                                                               pixel: layout.pixelSize)
                        }
                        return radii[0] != radii[1]
                    }
                    XCTAssertEqual(different, [], "\(name) \(size), \(control.rawValue)")
                }
            }
        }
    }

    /// Sizing the glyph by a diameter of its own changes none that nobody
    /// resized by more than the editor's status bar does: it is the one its
    /// drawn disc asks for, to within a cell.
    func testAControlAtItsDefaultSizeHasTheGlyphItsDiscAsksFor() throws {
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
                let radii = [layout.iconDiameter(for: control), layout.frame(for: control).width].map {
                    PixelControlArt.radiusCells(diameter: $0, pixel: layout.pixelSize)
                }
                XCTAssertLessThanOrEqual(abs(radii[0] - radii[1]), 1, "\(size) \(insets), \(control.rawValue)")
                if insets.top == 0 || insets.top > 40 {
                    XCTAssertEqual(radii[0], radii[1], "\(size) \(insets), \(control.rawValue): no status bar")
                }
            }
        }
    }

    /// The button takes the glyph's size from `iconDiameter` and the discs'
    /// from its frame.
    func testOnlyTheGlyphIsDrawnForTheIconDiameter() {
        let plain = button(diameter: 84), fire = button(diameter: 84)
        fire.iconDiameter = 160
        XCTAssertEqual(fire.art.disc.bounds, plain.art.disc.bounds)
        XCTAssertGreaterThan(fire.art.glyph.bounds.width, plain.art.glyph.bounds.width * 1.5)
        press(fire)
        press(plain)
        XCTAssertEqual(fire.art.pressedDisc.bounds, plain.art.pressedDisc.bounds)
        XCTAssertGreaterThan(fire.art.glyph.bounds.width, plain.art.glyph.bounds.width * 1.5)
        fire.iconDiameter = nil
        XCTAssertEqual(fire.art.glyph.bounds, plain.art.glyph.bounds)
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


    /// The six controls are SF Symbols, by name and weight, and the
    /// prompt's two answers are their words.
    func testEachControlShowsItsSystemSymbol() throws {
        let expected: [(TouchOverlayControl, String, UIImage.SymbolWeight)] = [
            (.fire, "scope", .medium), (.use, "hand.raised.fill", .medium),
            (.weaponPrev, "chevron.left", .bold), (.weaponNext, "chevron.right", .bold),
            (.automap, "map", .medium), (.menu, "line.3.horizontal", .semibold),
        ]
        XCTAssertEqual(Set(expected.map(\.0)), Set(TouchOverlayControl.allCases), "a control is not pinned here")
        for (control, name, weight) in expected {
            XCTAssertEqual(try icon(of: control).glyph, .symbol(name, weight), control.rawValue)
            XCTAssertNotNil(UIImage(systemName: name), "\(name) is not a system symbol")
        }
        XCTAssertEqual(PixelControlArt.Icon.yes.glyph, .word("Yes"))
        XCTAssertEqual(PixelControlArt.Icon.no.glyph, .word("No"))
    }

    /// Held, the glyph is white at 86% and nothing else: every pixel of it
    /// is some share of that one colour, and its solid parts are all of it.
    func testTheGlyphIsOneWhite() throws {
        let white = 219   // 86% of 255
        for icon in PixelControlArt.Icon.allCases {
            let pixels = try glyph(icon, shadowed: false)
            var strongest = 0
            for y in 0..<pixels.side {
                for x in 0..<pixels.side {
                    let color = pixels.color(x, y).map(Int.init)
                    XCTAssertEqual(Set(color[0..<3]).count, 1, "\(icon) has a colour at \(x), \(y)")
                    // Premultiplied: white is as strong as its own alpha.
                    XCTAssertLessThanOrEqual(abs(color[0] - color[3]), 1, "\(icon) is not white at \(x), \(y)")
                    strongest = max(strongest, color[3])
                }
            }
            XCTAssertLessThanOrEqual(abs(strongest - white), 1, "\(icon)")
        }
    }

    /// The share of its disc each glyph takes, along the greater of its
    /// width and height, as the owner's mock has them; and it is centred on
    /// what is seen of it, not on its image.
    func testTheGlyphIsCentredAndTakesItsShareOfTheDisc() throws {
        let shares: [PixelControlArt.Icon: CGFloat] = [
            .fire: 0.58, .use: 0.50, .previous: 0.44, .next: 0.44, .map: 0.57, .menu: 0.47, .yes: 0.56, .no: 0.42,
        ]
        for icon in PixelControlArt.Icon.allCases {
            XCTAssertEqual(icon.share, try XCTUnwrap(shares[icon]), "\(icon)")
            for (diameter, pixel) in Self.sizes + [(36, 2), (64, 2)] {
                let pixels = try glyph(icon, shadowed: false, diameter: diameter, pixel: pixel)
                let ink = try ink(pixels), side = CGFloat(pixels.side) / Self.scale
                let width = CGFloat(ink.right - ink.left + 1) / Self.scale
                let height = CGFloat(ink.bottom - ink.top + 1) / Self.scale
                XCTAssertEqual(max(width, height), icon.share * side, accuracy: 1.5,
                               "\(icon) on \(diameter) pt is \(width) by \(height)")
                let midX = CGFloat(ink.left + ink.right + 1) / 2 / Self.scale
                let midY = CGFloat(ink.top + ink.bottom + 1) / 2 / Self.scale
                XCTAssertEqual(midX, side / 2, accuracy: 1, "\(icon) on \(diameter) pt, across")
                XCTAssertEqual(midY, side / 2, accuracy: 1, "\(icon) on \(diameter) pt, down")
            }
        }
    }

    /// At rest the glyph stands on a soft black shadow one point below it;
    /// held it has none. The glyph itself is the same in both.
    func testAtRestTheGlyphHasAShadowBelowItAndHeldItHasNone() throws {
        for icon in PixelControlArt.Icon.allCases {
            let rest = try glyph(icon, shadowed: true), held = try glyph(icon, shadowed: false)
            XCTAssertEqual(rest.side, held.side)
            let ink = try ink(held)
            XCTAssertEqual(try self.ink(rest).top, ink.top, "\(icon): the shadow moved the glyph")
            // Black where the held glyph draws nothing.
            var above = 0, below = 0, strongest = 0
            for y in 0..<rest.side {
                for x in 0..<rest.side where held.alpha(x, y) == 0 && rest.alpha(x, y) > 0 {
                    XCTAssertEqual(Array(rest.color(x, y)[0..<3]), [0, 0, 0], "\(icon): a shadow with a colour")
                    strongest = max(strongest, Int(rest.alpha(x, y)))
                    if y > ink.bottom { below += Int(rest.alpha(x, y)) }
                    if y < ink.top { above += Int(rest.alpha(x, y)) }
                }
            }
            XCTAssertGreaterThan(below, 0, "\(icon) has no shadow")
            XCTAssertGreaterThan(below, above * 2, "\(icon): the shadow is not below it")
            // 70% of an 86% glyph, and softer at its edge.
            XCTAssertLessThanOrEqual(strongest, 155, "\(icon)")
            // No further than the drop and the blur: 1 pt and 1.5 pt.
            for y in min(rest.side, ink.bottom + 1 + Int(4 * Self.scale))..<rest.side {
                for x in 0..<rest.side { XCTAssertEqual(rest.alpha(x, y), 0, "\(icon): shadow at \(x), \(y)") }
            }
        }
    }

    /// No dither. Every cell of the disc is black at 30%, or 50% on its
    /// outermost ring of cells; under Reduce Transparency all of it is
    /// solid. What a held control lays over it is black at 62% and 80%.
    func testTheDiscsArePlainBlackWithAStrongerEdge() throws {
        let discs: [(PixelControlArt.Piece, Double, Double)] = [
            (.disc(opaque: false), 0.3, 0.5), (.disc(opaque: true), 1, 1), (.pressedDisc, 0.62, 0.8),
        ]
        for (diameter, pixel) in Self.sizes + [(36, 2), (64, 2)] {
            for (piece, inside, edge) in discs {
                let pixels = try ArtPixels(PixelControlArt.sprite(piece, of: .use, diameter: diameter, pixel: pixel,
                                                                  scale: Self.scale).image)
                let grid = cells(pixels, pixel: Int(pixel))
                for (y, row) in grid.enumerated() {
                    let drawn = row.indices.filter { row[$0][3] > 0 }
                    let first = try XCTUnwrap(drawn.first), last = try XCTUnwrap(drawn.last)
                    XCTAssertEqual(drawn, Array(first...last), "row \(y) has a hole in it")
                    for x in drawn {
                        let onEdge = x == first || x == last || y == 0 || y == grid.count - 1
                        XCTAssertEqual(row[x], bytes(0x000000, alpha: onEdge ? edge : inside),
                                       "\(piece), \(diameter) pt, cell \(x), \(y)")
                    }
                }
            }
        }
    }

    /// A held control's disc is its own disc, darker: the same cells, and
    /// none round them.
    func testAHeldDiscCoversItsDiscAndNoMore() throws {
        for (diameter, pixel) in Self.sizes + [(36, 2), (64, 2)] {
            let pieces = try [PixelControlArt.Piece.disc(opaque: false), .pressedDisc].map {
                try ArtPixels(PixelControlArt.sprite($0, of: .fire, diameter: diameter, pixel: pixel,
                                                     scale: Self.scale).image)
            }
            XCTAssertEqual(pieces[0].side, pieces[1].side)
            for y in 0..<pieces[0].side {
                for x in 0..<pieces[0].side {
                    XCTAssertEqual(pieces[0].alpha(x, y) > 0, pieces[1].alpha(x, y) > 0, "\(diameter) pt, \(x), \(y)")
                }
            }
        }
    }

    /// No glyph reaches past the circle a touch has to land in, at rest or
    /// dropped under a thumb, on any window a control is laid out in: the
    /// closed iPhone Duo on its side has the smallest.
    func testEveryGlyphStaysInsideItsDiscOnEveryWindow() throws {
        var windows = Self.phoneWindows.map { ($0.name, $0.size, $0.insets) }
        for (name, size, _) in Self.iPads + Self.iPadWindows {
            windows += [(name, size, Self.sessionInsets), (name + " turned", turned(size), Self.sessionInsets)]
        }
        for (name, size, insets) in windows {
            let layout = layout(size, insets: insets)
            for control in TouchOverlayControl.allCases {
                let radius = layout.frame(for: control).width / 2
                let pixels = try glyph(try icon(of: control), shadowed: false,
                                       diameter: layout.iconDiameter(for: control), pixel: layout.pixelSize)
                let ink = try ink(pixels), middle = CGFloat(pixels.side) / 2
                var reach: CGFloat = 0
                for x in [ink.left, ink.right + 1] {
                    for y in [ink.top, ink.bottom + 1] {
                        let across = (CGFloat(x) - middle) / Self.scale
                        let down = (CGFloat(y) - middle) / Self.scale + PixelControlLayers.pressDrop
                        reach = max(reach, hypot(across, down))
                    }
                }
                XCTAssertLessThanOrEqual(reach, radius, "\(name), \(control.rawValue): \(reach) of \(radius) pt")
            }
        }
    }

    /// A control made bigger has a bigger glyph, in proportion.
    func testAResizedControlsGlyphGrowsWithIt() throws {
        for icon in PixelControlArt.Icon.allCases {
            let widths = try [48, 96, 144].map { diameter -> Int in
                let ink = try ink(try glyph(icon, shadowed: false, diameter: diameter))
                return max(ink.right - ink.left, ink.bottom - ink.top) + 1
            }
            XCTAssertEqual(Double(widths[1]) / Double(widths[0]), 2, accuracy: 0.1, "\(icon)")
            XCTAssertEqual(Double(widths[2]) / Double(widths[0]), 3, accuracy: 0.15, "\(icon)")
        }
    }

    func testEveryControlAndAnswerHasAnIcon() {
        let titles = Array(TouchLayoutEditorCanvas.titles.values) + ["Yes", "No"]
        XCTAssertEqual(Set(titles.compactMap(PixelControlArt.Icon.init(title:))).count,
                       PixelControlArt.Icon.allCases.count)
    }

    // MARK: Reduce Transparency

    func testUnderReduceTransparencyTheDiscIsSolid() throws {
        let fire = button(accommodations: { .init(reduceTransparency: true) })
        let pixels = try ArtPixels(of: fire.art.disc)
        XCTAssertEqual(pixels.alpha(pixels.side / 2, pixels.side / 2), 255)
        XCTAssertEqual(pixels.alpha(pixels.side / 2 + 2, pixels.side / 2), 255)
    }

    func testReduceTransparencyIsReadAgainWhenItChanges() throws {
        var now = PixelControlLayers.Accommodations()
        let fire = button(accommodations: { now })
        func strength() throws -> UInt8 {
            let pixels = try ArtPixels(of: fire.art.disc)
            return pixels.alpha(pixels.side / 2, pixels.side / 2)
        }
        XCTAssertEqual(try strength(), 77)
        now.reduceTransparency = true
        NotificationCenter.default.post(
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        XCTAssertEqual(try strength(), 255)
        now.reduceTransparency = false
        NotificationCenter.default.post(
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        XCTAssertEqual(try strength(), 77)
    }

    // MARK: The press

    /// Everything that says how a control looks: what each layer shows,
    /// how strongly and where.
    private struct Look: Equatable {
        let images: [ObjectIdentifier?]
        let opacities: [Float]
        let positions: [CGPoint]
    }

    private func look(_ button: OverlayButton) -> Look {
        let parts = [button.art.disc, button.art.pressedDisc, button.art.glyph]
        return Look(images: parts.map { image($0).map { ObjectIdentifier($0) } },
                    opacities: parts.map(\.opacity), positions: parts.map(\.position))
    }

    private func sprite(_ piece: PixelControlArt.Piece, of button: OverlayButton) -> AnyObject {
        PixelControlArt.sprite(piece, of: .fire, diameter: button.bounds.width, pixel: button.pixelSize,
                               scale: button.traitCollection.displayScale).image
    }

    /// Held, a control is the same control pushed in: no colour, its disc
    /// darker, its glyph 2 pt lower and without its shadow. Let go, it is
    /// as it was.
    func testAHeldControlIsPushedIn() throws {
        for alpha in [1, 0.4] {
            let fire = button()
            fire.alpha = alpha
            let rest = look(fire)
            XCTAssertTrue(image(fire.art.glyph) === sprite(.icon(shadowed: true), of: fire))
            XCTAssertEqual(fire.art.pressedDisc.opacity, 0)
            XCTAssertEqual(fire.art.glyph.position, .zero)

            press(fire)
            XCTAssertTrue(image(fire.art.glyph) === sprite(.icon(shadowed: false), of: fire), "the shadow stays")
            XCTAssertEqual(fire.art.glyph.position, CGPoint(x: 0, y: 2), "2 pt down")
            XCTAssertEqual(fire.art.glyph.opacity, 1)
            XCTAssertTrue(image(fire.art.pressedDisc) === sprite(.pressedDisc, of: fire))
            XCTAssertEqual(fire.art.pressedDisc.opacity, 1)
            XCTAssertEqual(fire.art.pressedDisc.frame, fire.art.disc.frame)
            // The disc under it is as it was.
            XCTAssertTrue(image(fire.art.disc) === sprite(.disc(opaque: false), of: fire))
            XCTAssertEqual(fire.art.disc.opacity, 1)
            XCTAssertEqual(fire.alpha, alpha, accuracy: 0.001)
            let held = look(fire)

            fire.touchesEnded([], with: nil)
            XCTAssertEqual(look(fire).opacities, rest.opacities)
            XCTAssertEqual(look(fire).positions, rest.positions)
            XCTAssertEqual(look(fire).images[2], rest.images[2])

            press(fire)
            XCTAssertEqual(look(fire), held, "a second press is not the first")
            fire.forceRelease()
            XCTAssertEqual(look(fire).opacities, rest.opacities, "let go early, under a finger that stays")
            XCTAssertEqual(look(fire).positions, rest.positions)
        }
    }

    /// The same glyph on every control drops the same 2 pt, whatever the
    /// size of the disc's pixel.
    func testEveryControlDropsTwoPointsAtAnyPixelSize() {
        for title in ["FIRE", "USE", "◀", "▶", "MAP", "≡", "Yes", "No"] {
            for pixel in [CGFloat(2), 3] {
                let control = button(title, diameter: 64, pixel: pixel)
                press(control)
                XCTAssertEqual(control.art.glyph.position.y, 2, "\(title) at \(pixel) pt")
                XCTAssertEqual(control.art.pressedDisc.opacity, 1, "\(title) at \(pixel) pt")
            }
        }
    }

    /// A press is one change as the finger lands and one as it lifts:
    /// nothing is animated on the way in, while held, or on the way out,
    /// with or without anyone turning animations off round it.
    func testNothingAnimatesWhenAControlIsPressedHeldOrLetGo() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "no scene to put a window in")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        let fire = button()
        window.addSubview(fire)
        window.isHidden = false
        defer { window.isHidden = true }
        let layers = [fire.layer, fire.art.root, fire.art.disc, fire.art.pressedDisc, fire.art.glyph]
        func assertStill(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
            for layer in layers {
                XCTAssertNil(layer.animationKeys(), "an animation \(when)", file: file, line: line)
            }
        }
        // A layer of its own animates any change of opacity, position or
        // contents unless told not to: the art must say so itself, inside
        // a transaction that lets them animate.
        func animatable(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(false)
            CATransaction.setAnimationDuration(1)
            change()
            CATransaction.commit()
        }
        CATransaction.flush()
        assertStill("at rest")
        animatable { press(fire) }
        assertStill("as it goes down")
        let held = look(fire)
        CATransaction.flush()
        // Shown at once: what is on screen is already where it ends up.
        for layer in [fire.art.pressedDisc, fire.art.glyph] {
            let shown = try XCTUnwrap(layer.presentation())
            XCTAssertEqual(shown.opacity, layer.opacity, "still on its way")
            XCTAssertEqual(shown.position, layer.position, "still on its way")
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        assertStill("while held")
        XCTAssertEqual(look(fire), held, "a held control changed")
        animatable { fire.touchesEnded([], with: nil) }
        assertStill("as it comes up")
        CATransaction.flush()
        let shown = try XCTUnwrap(fire.art.glyph.presentation())
        XCTAssertEqual(shown.position, .zero, "still on its way up")
        XCTAssertEqual(try XCTUnwrap(fire.art.pressedDisc.presentation()).opacity, 0, "still on its way out")
        animatable { fire.frame = CGRect(x: 40, y: 40, width: 96, height: 96) }
        assertStill("as it is moved and resized")
        XCTAssertEqual(fire.transform, .identity)
    }

    /// Reduce Motion has nothing to turn off, and the art does not ask for it.
    func testThePressIsTheSameWithReduceMotionChanging() {
        let fire = button()
        press(fire)
        let held = look(fire)
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        XCTAssertEqual(look(fire), held)
    }

    /// A held control draws nothing outside its own disc, so it has no need
    /// to be lifted over its neighbours.
    func testAHeldControlStaysInItsPlaceAmongItsNeighbours() {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let fire = button(diameter: 160), next = button("▶")
        next.frame = CGRect(x: 100, y: 100, width: 48, height: 48)
        [fire, next].forEach(host.addSubview)
        press(fire)
        XCTAssertEqual(fire.layer.zPosition, next.layer.zPosition)
        XCTAssertTrue(host.hitTest(CGPoint(x: 124, y: 124), with: nil) === next)
        // Round the art's own centre: the discs are the hit circle's square,
        // and the glyph's image is that square 2 pt lower.
        XCTAssertEqual(fire.art.disc.frame, CGRect(x: -80, y: -80, width: 160, height: 160))
        XCTAssertEqual(fire.art.pressedDisc.frame, fire.art.disc.frame)
        XCTAssertEqual(fire.art.glyph.frame, fire.art.disc.frame.offsetBy(dx: 0, dy: PixelControlLayers.pressDrop))
    }
}
