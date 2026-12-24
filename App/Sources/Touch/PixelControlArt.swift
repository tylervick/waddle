import UIKit

/// The in-game buttons' art (issues #712 and #745): a white system symbol
/// on a plain dark disc, and the same button pushed in while it is held.
///
/// The disc is drawn in *cells* on a grid whose origin is the control's
/// centre: the cell (0, 0) is the one just right of and below it. A cell is
/// `pixel` points on screen (`TouchOverlayLayout.pixelSize`), one size for
/// every disc on a device. The symbol is an SF Symbol, drawn at the screen's
/// own scale. Each image is drawn once per size and state, kept, and handed
/// to a layer as its contents; nothing here runs per frame.
@MainActor
enum PixelControlArt {
    /// What a control shows.
    enum Icon: CaseIterable {
        case fire, use, previous, next, map, menu, yes, no

        /// By the control's title, which VoiceOver reads and nothing draws.
        init?(title: String) {
            switch title {
            case "FIRE": self = .fire
            case "USE": self = .use
            case "◀": self = .previous
            case "▶": self = .next
            case "MAP": self = .map
            case "≡": self = .menu
            case "Yes": self = .yes
            case "No": self = .no
            default: return nil
            }
        }

        /// The six controls are SF Symbols. The prompt's two answers have
        /// no symbol that says them better than the words do.
        var glyph: Glyph {
            switch self {
            case .fire: return .symbol("scope", .medium)
            case .use: return .symbol("hand.raised.fill", .medium)
            case .previous: return .symbol("chevron.left", .bold)
            case .next: return .symbol("chevron.right", .bold)
            case .map: return .symbol("map", .medium)
            case .menu: return .symbol("line.3.horizontal", .semibold)
            case .yes: return .word("Yes")
            case .no: return .word("No")
            }
        }

        /// How much of the disc's diameter the glyph's drawn shape takes,
        /// along whichever of its width and height is the greater.
        var share: CGFloat {
            switch self {
            case .fire: return 0.58
            case .use: return 0.50
            case .previous, .next: return 0.44
            case .map: return 0.57
            case .menu: return 0.47
            case .yes: return 0.56
            case .no: return 0.42
            }
        }
    }

    enum Glyph: Equatable {
        case symbol(String, UIImage.SymbolWeight)
        case word(String)
    }

    enum Piece: Hashable {
        /// The disc: black, a little stronger at its edge. It only says
        /// where the button is.
        case disc(opaque: Bool)
        /// What a held control lays over its disc to darken it.
        case pressedDisc
        /// The glyph, with the shadow it stands on at rest or, held, without.
        case icon(shadowed: Bool)
    }

    /// An image centred on its control, `size` points square.
    struct Sprite {
        let image: CGImage
        let size: CGFloat
    }

    static let discStrength = 0.3
    static let discEdgeStrength = 0.5
    /// Over the disc these leave it black at 73%, and at 90% at its edge.
    static let pressedDiscStrength = 0.62
    static let pressedDiscEdgeStrength = 0.8
    static let glyphStrength: CGFloat = 0.86
    /// The glyph's shadow at rest: straight down, soft, black.
    static let shadowDrop: CGFloat = 1
    static let shadowBlur: CGFloat = 1.5
    static let shadowStrength: CGFloat = 0.7

    /// The disc's radius in whole cells, for a control `diameter` points
    /// across: the hit circle, rounded.
    static func radiusCells(diameter: CGFloat, pixel: CGFloat) -> Int {
        max(1, Int((diameter / 2 / pixel).rounded()))
    }

    // MARK: The cache

    private final class Key: NSObject {
        let icon: Icon?, piece: Piece, radius: Int, pixel: Int, scale: Int
        init(icon: Icon?, piece: Piece, radius: Int, pixel: Int, scale: Int) {
            (self.icon, self.piece, self.radius, self.pixel, self.scale) = (icon, piece, radius, pixel, scale)
        }
        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(icon); hasher.combine(piece); hasher.combine(radius); hasher.combine(pixel)
            hasher.combine(scale)
            return hasher.finalize()
        }
        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? Key else { return false }
            return icon == other.icon && piece == other.piece
                && radius == other.radius && pixel == other.pixel && scale == other.scale
        }
    }

    private final class Entry {
        let sprite: Sprite
        init(_ sprite: Sprite) { self.sprite = sprite }
    }

    /// Bounded, because dragging the layout editor's Size slider asks for
    /// every diameter on the way.
    private static let cache: NSCache<Key, Entry> = {
        let cache = NSCache<Key, Entry>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    /// `scale` is the screen's, in pixels to the point. Only the glyph is
    /// drawn at it: a disc is the same image on every screen.
    static func sprite(_ piece: Piece, of icon: Icon, diameter: CGFloat, pixel: CGFloat,
                       scale: CGFloat) -> Sprite {
        let radius = radiusCells(diameter: diameter, pixel: pixel)
        let side = CGFloat(2 * radius) * pixel
        let scale = max(1, Int(scale.rounded()))
        var isIcon = false
        if case .icon = piece { isIcon = true }
        let key = Key(icon: isIcon ? icon : nil, piece: piece, radius: radius, pixel: Int(pixel),
                      scale: isIcon ? scale : 1)
        if let entry = cache.object(forKey: key) { return entry.sprite }
        let image: CGImage
        switch piece {
        case .disc(let opaque):
            image = disc(radius: radius, inside: opaque ? 1 : discStrength,
                         edge: opaque ? 1 : discEdgeStrength).image(pixel: Int(pixel))
        case .pressedDisc:
            image = disc(radius: radius, inside: pressedDiscStrength,
                         edge: pressedDiscEdgeStrength).image(pixel: Int(pixel))
        case .icon(let shadowed):
            image = drawGlyph(of: icon, shadowed: shadowed, side: side, scale: scale)
        }
        let sprite = Sprite(image: image, size: side)
        cache.setObject(Entry(sprite), forKey: key, cost: image.bytesPerRow * image.height)
        return sprite
    }

    // MARK: The disc

    private static func disc(radius: Int, inside: Double, edge: Double) -> Canvas {
        var canvas = Canvas(half: radius)
        let inside = Color(0x000000, alpha: inside), edge = Color(0x000000, alpha: edge)
        canvas.fillDisc(radius: radius) { _, _, onEdge in onEdge ? edge : inside }
        return canvas
    }

    // MARK: The glyph

    /// A glyph at one point size: how big its image is and how to draw it.
    private struct Stamp {
        let size: CGSize
        let draw: (_ origin: CGPoint, _ alpha: CGFloat) -> Void
    }

    private static func stamp(_ glyph: Glyph, pointSize: CGFloat) -> Stamp {
        switch glyph {
        case .symbol(let name, let weight):
            let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            guard let image = UIImage(systemName: name, withConfiguration: configuration)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) else {
                preconditionFailure("no system symbol named \(name)")
            }
            return Stamp(size: image.size) { image.draw(at: $0, blendMode: .normal, alpha: $1) }
        case .word(let word):
            let font = UIFont.systemFont(ofSize: pointSize, weight: .semibold)
            let size = NSAttributedString(string: word, attributes: [.font: font]).size()
            return Stamp(size: CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))) {
                NSAttributedString(string: word, attributes: [
                    .font: font, .foregroundColor: UIColor(white: 1, alpha: $1),
                ]).draw(at: $0)
            }
        }
    }

    /// A bitmap `size` points across at `scale` pixels to the point, drawn
    /// into as UIKit draws: the origin at the top left, in points. Red
    /// first and premultiplied, as the discs are.
    private static func bitmap(_ size: CGSize, scale: CGFloat, _ draw: (CGContext) -> Void) -> CGContext {
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            preconditionFailure("no bitmap \(width) by \(height)")
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(context)
        draw(context)
        UIGraphicsPopContext()
        return context
    }

    private static let measuredAt: CGFloat = 100
    private static var inks: [Icon: CGRect] = [:]

    /// Where the glyph's drawn shape is within its image at `measuredAt`
    /// points: a symbol's image has room round it that is not the same on
    /// every side, and the art is centred and sized by what is seen.
    static func ink(of icon: Icon) -> CGRect {
        if let known = inks[icon] { return known }
        let stamp = stamp(icon.glyph, pointSize: measuredAt)
        let context = bitmap(stamp.size, scale: 1) { _ in stamp.draw(.zero, 1) }
        let width = context.width, height = context.height
        guard let data = context.data else { preconditionFailure("a bitmap with no pixels") }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] > 127 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
        precondition(right >= left, "an empty glyph")
        let ink = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        inks[icon] = ink
        return ink
    }

    private static func drawGlyph(of icon: Icon, shadowed: Bool, side: CGFloat, scale: Int) -> CGImage {
        let ink = ink(of: icon), scale = CGFloat(scale)
        let ratio = icon.share * side / max(ink.width, ink.height)
        let stamp = stamp(icon.glyph, pointSize: measuredAt * ratio)
        let size = CGSize(width: side, height: side)
        let plain = bitmap(size, scale: scale) { _ in
            // To the nearest pixel of the screen, so that a straight edge
            // of the glyph is not smeared over two.
            func placed(_ middle: CGFloat) -> CGFloat {
                ((side / 2 - middle * ratio) * scale).rounded() / scale
            }
            stamp.draw(CGPoint(x: placed(ink.midX), y: placed(ink.midY)), 1)
        }
        // Only how much of each pixel the glyph covers is taken from what
        // the system drew: on an iPad a symbol's soft edge is not quite
        // white. The colour is the art's own.
        if let data = plain.data {
            let bytes = data.bindMemory(to: UInt8.self, capacity: plain.bytesPerRow * plain.height)
            for y in 0..<plain.height {
                for x in 0..<plain.width {
                    let at = y * plain.bytesPerRow + x * 4
                    let strength = UInt8((CGFloat(bytes[at + 3]) * glyphStrength).rounded())
                    (bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]) = (strength, strength, strength, strength)
                }
            }
        }
        guard let glyph = plain.makeImage() else { preconditionFailure("a glyph with no image") }
        guard shadowed else { return glyph }
        let withShadow = bitmap(size, scale: scale) { context in
            // A shadow is set in the bitmap's own pixels, counted up from
            // its bottom, whatever the context is drawn into as.
            context.setShadow(offset: CGSize(width: 0, height: -shadowDrop * scale), blur: shadowBlur * scale,
                              color: UIColor(white: 0, alpha: shadowStrength).cgColor)
            // An image is drawn the other way up from UIKit's drawing.
            context.translateBy(x: 0, y: side)
            context.scaleBy(x: 1, y: -1)
            context.draw(glyph, in: CGRect(origin: .zero, size: size))
        }
        guard let image = withShadow.makeImage() else { preconditionFailure("a glyph with no image") }
        return image
    }

    struct Color {
        /// Premultiplied, red first.
        let bytes: (UInt8, UInt8, UInt8, UInt8)
        init(_ rgb: UInt32, alpha: Double = 1) {
            func part(_ shift: UInt32) -> UInt8 {
                UInt8((Double((rgb >> shift) & 0xFF) * alpha).rounded())
            }
            bytes = (part(16), part(8), part(0), UInt8((255 * alpha).rounded()))
        }
    }

    // MARK: Cells

    /// A square of cells centred on the control, `half` each way.
    private struct Canvas {
        let half: Int
        private var cells: [Color?]

        init(half: Int) {
            self.half = half
            cells = Array(repeating: nil, count: 4 * half * half)
        }

        mutating func set(x: Int, y: Int, _ color: Color) {
            guard (-half..<half).contains(x), (-half..<half).contains(y) else { return }
            cells[(y + half) * 2 * half + x + half] = color
        }

        /// A disc with a stepped edge, the same on all four sides.
        /// `onEdge` is its outermost ring of cells: the first and last
        /// cell of every row, and the top and bottom rows.
        mutating func fillDisc(radius: Int, _ color: (_ x: Int, _ y: Int, _ onEdge: Bool) -> Color) {
            for y in -radius..<radius {
                let off = Double(y) + 0.5
                let reach = Int((Double(radius * radius) - off * off).squareRoot().rounded())
                for x in -reach..<reach {
                    let onEdge = x == -reach || x == reach - 1 || y == -radius || y == radius - 1
                    set(x: x, y: y, color(x, y, onEdge))
                }
            }
        }

        /// One image pixel to the point: a cell is `pixel` of them square,
        /// and the layer scales by whole numbers, nearest neighbour.
        func image(pixel: Int) -> CGImage {
            let side = 2 * half * pixel
            var bytes = [UInt8](repeating: 0, count: side * side * 4)
            for y in 0..<side {
                for x in 0..<side {
                    guard let color = cells[(y / pixel) * 2 * half + x / pixel] else { continue }
                    let at = (y * side + x) * 4
                    (bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]) = color.bytes
                }
            }
            return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: CGDataProvider(data: Data(bytes) as CFData)!,
                           decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
    }
}
