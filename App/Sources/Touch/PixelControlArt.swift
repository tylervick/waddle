import CoreGraphics
import Foundation

/// The in-game buttons' art (issue #712): bevelled pixel icons on a dithered
/// shadow disc, and what a held control adds round the thumb.
///
/// Everything is drawn in *cells*, the art's own pixels, on a grid whose
/// origin is the control's centre: the cell (0, 0) is the one just right of
/// and below it. A cell is `pixel` points on screen
/// (`TouchOverlayLayout.pixelSize`), one size for all the art on a device.
/// Each image is drawn once per pixel size, diameter and state, kept, and
/// handed to a layer as its contents; nothing here runs per frame.
///
/// No UIKit: cells in, `CGImage`s out.
@MainActor
enum PixelControlArt {
    /// What a control shows, and with it the colour it is held in.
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

        /// The diameter, in cells, the full-size icon was drawn for: the
        /// control's at the reference scale.
        var naturalCells: Int {
            switch self {
            case .fire: return 42
            case .use, .yes, .no: return 32
            case .previous, .next, .map, .menu: return 24
            }
        }

        /// Blocks in the ring round it while it is held.
        var ringBlocks: Int { self == .map || self == .menu ? 12 : 18 }
    }

    enum Piece: Hashable {
        /// The idle shadow: every other cell black.
        case shadow(opaque: Bool)
        /// The disc while the control is held.
        case heldDisc
        case icon(lit: Bool)
        case ring(phase: Int)
        case burst(step: Int)
    }

    /// An image centred on its control, `size` points square.
    struct Sprite {
        let image: CGImage
        let size: CGFloat
    }

    static let ringPhases = 4
    static let burstSteps = 4
    static let shadowStrength = 0.6
    /// From the disc's edge to the middle of the ring's blocks: far enough
    /// to show round a thumb.
    static let ringGap = 7

    /// The disc's radius in whole cells, for a control `diameter` points
    /// across: the hit circle, rounded.
    static func radiusCells(diameter: CGFloat, pixel: CGFloat) -> Int {
        max(1, Int((diameter / 2 / pixel).rounded()))
    }

    // MARK: The cache

    private final class Key: NSObject {
        let icon: Icon, piece: Piece, radius: Int, pixel: Int
        init(icon: Icon, piece: Piece, radius: Int, pixel: Int) {
            (self.icon, self.piece, self.radius, self.pixel) = (icon, piece, radius, pixel)
        }
        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(icon); hasher.combine(piece); hasher.combine(radius); hasher.combine(pixel)
            return hasher.finalize()
        }
        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? Key else { return false }
            return icon == other.icon && piece == other.piece
                && radius == other.radius && pixel == other.pixel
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

    static func sprite(_ piece: Piece, of icon: Icon, diameter: CGFloat, pixel: CGFloat) -> Sprite {
        let radius = radiusCells(diameter: diameter, pixel: pixel)
        let key = Key(icon: icon, piece: piece, radius: radius, pixel: Int(pixel))
        if let entry = cache.object(forKey: key) { return entry.sprite }
        let canvas = draw(piece, of: icon, radius: radius)
        let sprite = Sprite(image: canvas.image(pixel: Int(pixel)),
                            size: CGFloat(canvas.half * 2) * pixel)
        cache.setObject(Entry(sprite), forKey: key, cost: sprite.image.bytesPerRow * sprite.image.height)
        return sprite
    }

    // MARK: Drawing

    private static func draw(_ piece: Piece, of icon: Icon, radius: Int) -> Canvas {
        switch piece {
        case .shadow(let opaque):
            var canvas = Canvas(half: radius)
            let black = Color(0x000000, alpha: opaque ? 1 : shadowStrength)
            canvas.fillDisc(radius: radius) { x, y in (x + y).isMultiple(of: 2) ? black : nil }
            return canvas
        case .heldDisc:
            var canvas = Canvas(half: radius)
            let tint = icon == .fire ? Color(0x781804, alpha: 0.85) : Color(0x3C2E06, alpha: 0.85)
            canvas.fillDisc(radius: radius) { _, _ in tint }
            return canvas
        case .icon(let lit):
            return drawIcon(icon, lit: lit, radius: radius)
        case .ring(let phase):
            let middle = Double(radius + ringGap)
            var canvas = Canvas(half: radius + ringGap + 4)
            for block in 0..<icon.ringBlocks where (block + phase) % ringPhases != ringPhases - 1 {
                let angle = Double(block) * 2 * .pi / Double(icon.ringBlocks)
                let (x, y) = cell(angle: angle, distance: middle)
                canvas.fill(x: x - 2, y: y - 2, side: 5, Color(0x000000))
                canvas.fill(x: x - 1, y: y - 1, side: 3, blockColor(icon))
            }
            return canvas
        case .burst(let step):
            let distance = Double(radius + 6 + step * 3)
            var canvas = Canvas(half: radius + 6 + (burstSteps - 1) * 3 + 2)
            let color = blockColor(icon, alpha: 1 - Double(step) / Double(burstSteps))
            for block in 0..<8 {
                let angle = Double(block) * .pi / 4 + .pi / 8
                let x = Int((cos(angle) * distance).rounded()), y = Int((sin(angle) * distance).rounded())
                canvas.fill(x: x - 1, y: y - 1, side: 2, color)
            }
            return canvas
        }
    }

    private static func blockColor(_ icon: Icon, alpha: Double = 1) -> Color {
        Color(icon == .fire ? 0xFFCF4A : 0xFFFFFF, alpha: alpha)
    }

    /// The cell whose middle is nearest to a point round the centre.
    private static func cell(angle: Double, distance: Double) -> (Int, Int) {
        (Int((cos(angle) * distance - 0.5).rounded()), Int((sin(angle) * distance - 0.5).rounded()))
    }

    /// Light from above and to the left: a cell whose upper or left
    /// neighbour is empty is lit, one whose lower or right neighbour is
    /// empty is in shade, and the rest (and a corner that is both) is the
    /// material's own colour.
    private static func drawIcon(_ icon: Icon, lit: Bool, radius: Int) -> Canvas {
        let mask = mask(for: icon, radius: radius)
        let left = -(mask.width / 2), top = -(mask.height / 2)
        // Room for the outline, and for the shadow one right and two down.
        var canvas = Canvas(half: max(mask.width, mask.height) / 2 + 4)
        let black = Color(0x000000)
        func each(_ body: (_ x: Int, _ y: Int, _ on: Bool) -> Void) {
            for y in -1...mask.height { for x in -1...mask.width { body(x, y, mask[x, y] != .empty) } }
        }
        if !lit {
            each { x, y, on in
                if on { canvas.set(x: left + x + 1, y: top + y + 2, Color(0x000000, alpha: 0.55)) }
            }
        }
        each { x, y, on in
            let touches = mask[x - 1, y] != .empty || mask[x + 1, y] != .empty
                || mask[x, y - 1] != .empty || mask[x, y + 1] != .empty
            if !on, touches { canvas.set(x: left + x, y: top + y, black) }
        }
        each { x, y, on in
            guard on else { return }
            let part = mask[x, y]
            guard part != .groove else { return canvas.set(x: left + x, y: top + y, black) }
            let bright = mask[x, y - 1] == .empty || mask[x - 1, y] == .empty
            let dark = mask[x, y + 1] == .empty || mask[x + 1, y] == .empty
            let tones = lit ? Tones.lit : Tones.of(icon, part)
            canvas.set(x: left + x, y: top + y,
                       bright == dark ? tones.body : bright ? tones.light : tones.shade)
        }
        return canvas
    }

    /// The icon's cells for a disc this size. The pixel never changes size,
    /// so a control made bigger gets an icon of more pixels (doubled, with
    /// its slopes smoothed) and one too small for the full icon a simpler,
    /// smaller one. On screen the radius is from
    /// `TouchOverlayLayout.iconDiameter(for:)`, so that the layout editor and
    /// a session choose the same icon.
    static func mask(for icon: Icon, radius: Int) -> Mask {
        let full = Mask(PixelControlIcons.full(icon))
        if hypot(Double(full.width), Double(full.height)) / 2 > Double(radius) + 0.5 {
            return Mask(PixelControlIcons.small(icon))
        }
        var result = full
        var ratio = Double(2 * radius) / Double(icon.naturalCells)
        while ratio >= 2.0.squareRoot() {
            result = result.doubled()
            ratio /= 2
        }
        return result
    }

    // MARK: Colours

    private struct Tones {
        let light: Color, body: Color, shade: Color
        init(_ light: UInt32, _ body: UInt32, _ shade: UInt32) {
            (self.light, self.body, self.shade) = (Color(light), Color(body), Color(shade))
        }

        static let lit = Tones(0xFFFFFF, 0xFFF6C8, 0xFFCF4A)
        static let brass = Tones(0xFFE6A8, 0xE8B440, 0x9A6A10)
        static let copper = Tones(0xFFB08A, 0xD2582A, 0x7A2208)
        static let yellow = Tones(0xFFF2A0, 0xFFD23A, 0xA07808)
        static let pale = Tones(0xFFFFFF, 0xD8D2C4, 0x847C6C)
        /// The map's middle panel, folded away from the light.
        static let fold = Tones(0xD8D2C4, 0xA9A294, 0x6C6558)

        static func of(_ icon: Icon, _ part: Mask.Part) -> Tones {
            switch (icon, part) {
            case (.fire, .second): return copper
            case (.fire, _): return brass
            case (.use, _): return yellow
            case (.map, .second): return fold
            default: return pale
            }
        }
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

        mutating func fill(x: Int, y: Int, side: Int, _ color: Color) {
            for dy in 0..<side { for dx in 0..<side { set(x: x + dx, y: y + dy, color) } }
        }

        /// A disc with a stepped edge, the same on all four sides.
        mutating func fillDisc(radius: Int, _ color: (Int, Int) -> Color?) {
            for y in -radius..<radius {
                let off = Double(y) + 0.5
                let reach = Int((Double(radius * radius) - off * off).squareRoot().rounded())
                for x in -reach..<reach { if let color = color(x, y) { set(x: x, y: y, color) } }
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

    /// An icon's shape: which cells it covers and what each is made of.
    struct Mask {
        enum Part: Character { case empty = ".", first = "#", second = "+", groove = "-" }
        let width: Int
        let height: Int
        private var parts: [Part]

        init(_ rows: [String]) {
            width = rows[0].count
            height = rows.count
            precondition(rows.allSatisfy { $0.count == rows[0].count }, "ragged icon")
            parts = rows.joined().map { Part(rawValue: $0)! }
        }

        subscript(x: Int, y: Int) -> Part {
            guard x >= 0, x < width, y >= 0, y < height else { return .empty }
            return parts[y * width + x]
        }

        /// Twice the cells each way (the Scale2x rule): a slope keeps
        /// stepping one cell at a time instead of turning into stairs.
        func doubled() -> Mask {
            var rows = Array(repeating: "", count: height * 2)
            for y in 0..<height {
                for x in 0..<width {
                    let own = self[x, y]
                    let up = self[x, y - 1], down = self[x, y + 1]
                    let left = self[x - 1, y], right = self[x + 1, y]
                    let flat = up == down || left == right
                    rows[2 * y].append((!flat && left == up ? left : own).rawValue)
                    rows[2 * y].append((!flat && up == right ? right : own).rawValue)
                    rows[2 * y + 1].append((!flat && left == down ? left : own).rawValue)
                    rows[2 * y + 1].append((!flat && down == right ? right : own).rawValue)
                }
            }
            return Mask(rows)
        }
    }
}

/// The icons, drawn by hand. `#` is the icon's material, `+` its second one
/// (the shell's copper, the map's middle panel), `-` a black groove, `.`
/// nothing. The outline, the bevel and the shadow are added by the renderer.
private enum PixelControlIcons {
    static func full(_ icon: PixelControlArt.Icon) -> [String] {
        switch icon {
        case .fire: return [
            "....++....",
            "...++++...",
            "...++++...",
            "..++++++..",
            "..++++++..",
            ".++++++++.",
            ".++++++++.",
            ".++++++++.",
            ".--------.",
            ".########.",
            ".########.",
            ".########.",
            ".########.",
            ".########.",
            ".########.",
            ".########.",
            ".########.",
            ".########.",
            "##########",
            "##########",
        ]
        case .use: return [
            "......##......",
            "...##.##.##...",
            "...##.##.##...",
            "...##.##.##.##",
            "...##.##.##.##",
            "...##.##.##.##",
            "...##.##.##.##",
            "##.###########",
            "###.##########",
            ".#############",
            "..############",
            "...###########",
            "....#########.",
            ".....#######..",
        ]
        case .previous: return [
            ".......#",
            "......##",
            ".....###",
            "....####",
            "...#####",
            "..######",
            ".#######",
            "########",
            ".#######",
            "..######",
            "...#####",
            "....####",
            ".....###",
            "......##",
            ".......#",
        ]
        case .next: return full(.previous).map { String($0.reversed()) }
        case .map: return [
            "##..........##",
            "###..++++..###",
            "####++++++####",
            "####++++++####",
            "####++++++####",
            "####++++++####",
            "####++++++####",
            "####++++++####",
            "####++++++####",
            "####++++++####",
            ".###++++++###.",
            "....++++++....",
        ]
        case .menu: return [
            "############",
            "############",
            "............",
            "............",
            "############",
            "############",
            "............",
            "............",
            "############",
            "############",
        ]
        case .yes: return [
            "##..##............",
            "##..##............",
            "##..##..###...####",
            "##..##.##.##.##...",
            ".####..##.##.##...",
            "..##...#####..###.",
            "..##...##.......##",
            "..##...##.......##",
            "..##....####.####.",
        ]
        case .no: return [
            "##...##.......",
            "###..##.......",
            "####.##..####.",
            "####.##.##..##",
            "##.####.##..##",
            "##.####.##..##",
            "##..###.##..##",
            "##...##.##..##",
            "##...##..####.",
        ]
        }
    }

    static func small(_ icon: PixelControlArt.Icon) -> [String] {
        switch icon {
        case .fire: return [
            "..++..",
            ".++++.",
            ".++++.",
            ".++++.",
            ".----.",
            ".####.",
            ".####.",
            ".####.",
            ".####.",
            "######",
        ]
        case .use: return [
            "...#.#..",
            ".#.#.#.#",
            ".#.#.#.#",
            ".#.#.#.#",
            ".#######",
            "########",
            ".#######",
            "..#####.",
        ]
        case .previous: return [
            "...#",
            "..##",
            ".###",
            "####",
            ".###",
            "..##",
            "...#",
        ]
        case .next: return small(.previous).map { String($0.reversed()) }
        case .map: return [
            "##....##",
            "###++###",
            "###++###",
            "###++###",
            "###++###",
            ".##++##.",
        ]
        case .menu: return [
            "########",
            "........",
            "........",
            "########",
            "........",
            "........",
            "########",
        ]
        case .yes: return [
            "#.#........",
            "#.#..#...##",
            "#.#.#.#.#..",
            ".#..###..#.",
            ".#..#.....#",
            ".#...##.##.",
        ]
        case .no: return [
            "#..#....",
            "##.#..#.",
            "##.#.#.#",
            "#.##.#.#",
            "#.##.#.#",
            "#..#..#.",
        ]
        }
    }
}
