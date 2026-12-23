import CoreGraphics
import Foundation

/// The in-game buttons' art (issues #712 and #745): bevelled pixel icons in
/// Doom's own colours on a plain dark disc, and what a held control adds
/// round the thumb.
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

        /// Blocks standing round it while it is held.
        var ringBlocks: Int { self == .fire ? 12 : 8 }
    }

    enum Piece: Hashable {
        /// The idle disc: black, a little stronger at its edge. It only
        /// says where the button is.
        case shadow(opaque: Bool)
        /// The disc while the control is held.
        case heldDisc
        case icon(lit: Bool)
        /// The blocks round a held control. They do not move. Bit `n` of
        /// `leftOut` leaves out block `n`, counted clockwise from the one
        /// straight above the centre (`ringBlocksLeftOut`).
        case ring(leftOut: UInt16)
        case burst(step: Int)
    }

    /// An image centred on its control, `size` points square.
    struct Sprite {
        let image: CGImage
        let size: CGFloat
    }

    static let burstSteps = 4
    /// How far, in cells, a full icon's furthest cell may stand past its
    /// disc's edge (`mask(for:radius:)`).
    static let iconOverhang = 1.75
    static let discStrength = 0.3
    static let discEdgeStrength = 0.5
    static let heldDiscStrength = 0.92
    /// A block round a held control: this many cells square, on a black
    /// block one cell bigger all round.
    static let ringBlockCells = 4
    /// The blocks' middles are this many cells past the disc's edge, and
    /// never nearer the centre than `ringReach` points: past a thumb pad
    /// about 66 pt wide, even round a 48 pt button.
    static let ringClearance = 5
    static let ringReach: CGFloat = 46

    /// From the control's centre to the middle of its blocks, in cells.
    /// `ringReach` is rounded up to whole cells, so that it is a floor at
    /// every pixel size: 23 cells of 2 pt, and 16 of 3 pt (48 pt), where
    /// rounding to the nearest gave 15 (45 pt).
    static func ringDistance(radius: Int, pixel: CGFloat) -> Int {
        max(radius + ringClearance, Int((ringReach / pixel).rounded(.up)))
    }

    /// The top left cell of block `index`'s coloured square, from the
    /// control's centre. Block 0 is straight above it and the rest follow
    /// clockwise, evenly spaced.
    static func ringBlockOrigin(_ index: Int, of count: Int, distance: Int) -> (x: Int, y: Int) {
        let angle = Double(index) * 2 * .pi / Double(count) - .pi / 2
        let half = Double(ringBlockCells) / 2
        return (Int((cos(angle) * Double(distance) - half).rounded()),
                Int((sin(angle) * Double(distance) - half).rounded()))
    }

    /// Another control near a held one: what it shows and where.
    struct Neighbour {
        let icon: Icon
        let centre: CGPoint
        let iconDiameter: CGFloat
    }

    /// The blocks of a held control's ring that would land on a neighbour's
    /// icon, as `Piece.ring(leftOut:)` takes them: those that, with their
    /// black block, would cover any part of a cell of it. The ring gives
    /// way, the neighbour's icon does not. On a phone the blocks stand 46 pt
    /// out and the two weapon buttons are about that far apart, so one
    /// would otherwise sit on the other arrow; on an iPad the buttons stand
    /// further apart than that and next to none is left out.
    static func ringBlocksLeftOut(of icon: Icon, at centre: CGPoint, diameter: CGFloat, pixel: CGFloat,
                                  near neighbours: [Neighbour]) -> UInt16 {
        let distance = ringDistance(radius: radiusCells(diameter: diameter, pixel: pixel), pixel: pixel)
        var leftOut: UInt16 = 0
        for index in 0..<icon.ringBlocks {
            let origin = ringBlockOrigin(index, of: icon.ringBlocks, distance: distance)
            // With its black block.
            let block = CGRect(x: centre.x + CGFloat(origin.x - 1) * pixel, y: centre.y + CGFloat(origin.y - 1) * pixel,
                               width: CGFloat(ringBlockCells + 2) * pixel, height: CGFloat(ringBlockCells + 2) * pixel)
            let lands = neighbours.contains { neighbour in
                let mask = mask(for: neighbour.icon,
                                radius: radiusCells(diameter: neighbour.iconDiameter, pixel: pixel))
                let left = neighbour.centre.x - CGFloat(mask.width / 2) * pixel
                let top = neighbour.centre.y - CGFloat(mask.height / 2) * pixel
                let whole = CGRect(x: left, y: top, width: CGFloat(mask.width) * pixel,
                                   height: CGFloat(mask.height) * pixel)
                guard whole.intersects(block) else { return false }
                for y in 0..<mask.height {
                    for x in 0..<mask.width where mask[x, y] != .empty {
                        let cell = CGRect(x: left + CGFloat(x) * pixel, y: top + CGFloat(y) * pixel,
                                          width: pixel, height: pixel)
                        if cell.intersects(block) { return true }
                    }
                }
                return false
            }
            if lands { leftOut |= 1 << UInt16(index) }
        }
        return leftOut
    }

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
        let canvas = draw(piece, of: icon, radius: radius, pixel: pixel)
        let sprite = Sprite(image: canvas.image(pixel: Int(pixel)),
                            size: CGFloat(canvas.half * 2) * pixel)
        cache.setObject(Entry(sprite), forKey: key, cost: sprite.image.bytesPerRow * sprite.image.height)
        return sprite
    }

    // MARK: Drawing

    private static func draw(_ piece: Piece, of icon: Icon, radius: Int, pixel: CGFloat) -> Canvas {
        let distance = ringDistance(radius: radius, pixel: pixel)
        switch piece {
        case .shadow(let opaque):
            var canvas = Canvas(half: radius)
            let inside = Color(Palette.black, alpha: opaque ? 1 : discStrength)
            let edge = Color(Palette.black, alpha: opaque ? 1 : discEdgeStrength)
            canvas.fillDisc(radius: radius) { _, _, onEdge in onEdge ? edge : inside }
            return canvas
        case .heldDisc:
            var canvas = Canvas(half: radius)
            let flood = Color(icon == .fire ? Palette.red : Palette.amber, alpha: heldDiscStrength)
            let edge = Color(icon == .fire ? Palette.blockYellow : Palette.yellow)
            canvas.fillDisc(radius: radius) { _, _, onEdge in onEdge ? edge : flood }
            return canvas
        case .icon(let lit):
            return drawIcon(icon, lit: lit, radius: radius)
        case .ring(let leftOut):
            var canvas = Canvas(half: distance + ringBlockCells)
            for block in 0..<icon.ringBlocks where leftOut & (1 << UInt16(block)) == 0 {
                let (x, y) = ringBlockOrigin(block, of: icon.ringBlocks, distance: distance)
                canvas.fill(x: x - 1, y: y - 1, side: ringBlockCells + 2, Color(Palette.black))
                canvas.fill(x: x, y: y, side: ringBlockCells, Color(Palette.blockYellow))
            }
            return canvas
        case .burst(let step):
            // Out from between the blocks, in their yellow: one dot midway
            // between each two, so that none starts under a block (the ring
            // is drawn over the burst).
            let reach = Double(distance + step * 3)
            var canvas = Canvas(half: distance + (burstSteps - 1) * 3 + 2)
            let color = Color(Palette.blockYellow, alpha: 1 - Double(step) / Double(burstSteps))
            for block in 0..<icon.ringBlocks {
                let angle = (Double(block) + 0.5) * 2 * .pi / Double(icon.ringBlocks) - .pi / 2
                let x = Int((cos(angle) * reach).rounded()), y = Int((sin(angle) * reach).rounded())
                canvas.fill(x: x - 1, y: y - 1, side: 2, color)
            }
            return canvas
        }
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
        let black = Color(Palette.black)
        func each(_ body: (_ x: Int, _ y: Int, _ on: Bool) -> Void) {
            for y in -1...mask.height { for x in -1...mask.width { body(x, y, mask[x, y] != .empty) } }
        }
        if !lit {
            each { x, y, on in
                if on { canvas.set(x: left + x + 1, y: top + y + 2, Color(Palette.black, alpha: 0.55)) }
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
            if let flat = Tones.flat(icon, part, lit: lit) {
                return canvas.set(x: left + x, y: top + y, Color(flat))
            }
            let bright = mask[x, y - 1] == .empty || mask[x - 1, y] == .empty
            let dark = mask[x, y + 1] == .empty || mask[x + 1, y] == .empty
            let tones = lit ? Tones.lit : Tones.of(icon, part)
            canvas.set(x: left + x, y: top + y,
                       Color(bright == dark ? tones.body : bright ? tones.light : tones.shade))
        }
        return canvas
    }

    /// The icon's cells for a disc this size. The pixel never changes size,
    /// so a control made bigger gets an icon of more pixels (doubled, with
    /// its slopes smoothed) and one too small for the full icon a simpler,
    /// smaller one. The full icon is used when no cell of it stands more
    /// than `iconOverhang` cells past the disc's round edge. That keeps all
    /// six full on a closed iPhone Duo held upright (9 cells in radius, and
    /// MAP's corners 1.6 cells past) and gives MAP the simple icon on its
    /// side (8 cells, 2.6 past), where the full one was bigger than the
    /// circle a touch has to land in. On screen the radius is from
    /// `TouchOverlayLayout.iconDiameter(for:)`, so that the layout editor and
    /// a session choose the same icon.
    static func mask(for icon: Icon, radius: Int) -> Mask {
        let full = Mask(PixelControlIcons.full(icon))
        if full.reach > Double(radius) + iconOverhang {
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

    /// Every colour the art uses is an entry of Doom's palette, measured in
    /// the `PLAYPAL` of Freedoom 0.13's `freedoom1.wad`. The comment is the
    /// entry's number.
    enum Palette {
        static let black: UInt32 = 0x000000        // 0
        static let sheet: UInt32 = 0x1B1B1B        // 5
        static let copperLight: UInt32 = 0xFFB383  // 56
        static let grey: UInt32 = 0xC7C7C7         // 86
        static let greyShade: UInt32 = 0x777777    // 98
        static let yellow: UInt32 = 0xFFFF73       // 160
        static let brass: UInt32 = 0xD7BB43        // 162
        static let brassShade: UInt32 = 0xAF7B1F   // 164
        static let amber: UInt32 = 0x874307        // 166
        static let red: UInt32 = 0xBF0000          // 181
        static let copper: UInt32 = 0xCB5707       // 220
        static let white: UInt32 = 0xFFFFFF        // 224
        static let copperShade: UInt32 = 0x932F00  // 234
        static let blockYellow: UInt32 = 0xFFE74B  // 249

        static let all = [black, sheet, copperLight, grey, greyShade, yellow, brass, brassShade, amber, red,
                          copper, white, copperShade, blockYellow]
    }

    private struct Tones {
        let light: UInt32, body: UInt32, shade: UInt32

        static let lit = Tones(light: Palette.white, body: Palette.yellow, shade: Palette.brass)
        static let brass = Tones(light: Palette.yellow, body: Palette.brass, shade: Palette.brassShade)
        static let copper = Tones(light: Palette.copperLight, body: Palette.copper, shade: Palette.copperShade)
        static let pale = Tones(light: Palette.white, body: Palette.grey, shade: Palette.greyShade)

        /// The bevelled materials. Everything but FIRE is pale.
        static func of(_ icon: Icon, _ part: Mask.Part) -> Tones {
            switch (icon, part) {
            case (.fire, .second): return copper
            case (.fire, _): return brass
            default: return pale
            }
        }

        /// The parts with one colour and no bevel: a groove, and what is
        /// drawn on the map. A lit map keeps its parts apart.
        static func flat(_ icon: Icon, _ part: Mask.Part, lit: Bool) -> UInt32? {
            switch (icon, part) {
            case (.map, .groove): return lit ? Palette.amber : Palette.sheet
            case (.map, .second): return lit ? Palette.brass : Palette.red
            case (_, .arrow): return lit ? Palette.white : Palette.yellow
            case (_, .fold): return lit ? Palette.brass : Palette.greyShade
            case (_, .groove): return Palette.black
            default: return nil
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

    /// An icon's shape: which cells it covers and what each is made of.
    struct Mask {
        enum Part: Character {
            case empty = ".", first = "#", second = "+", groove = "-", arrow = "*", fold = "="
        }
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

        /// From the control's centre to the furthest corner of any cell of
        /// the icon, in cells, placed as `drawIcon` places it.
        var reach: Double {
            var furthest = 0.0
            for y in 0..<height {
                for x in 0..<width where self[x, y] != .empty {
                    let left = Double(x - width / 2), top = Double(y - height / 2)
                    furthest = max(furthest, hypot(max(abs(left), abs(left + 1)), max(abs(top), abs(top + 1))))
                }
            }
            return furthest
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

/// The icons, drawn by hand (issue #745's grids, cell for cell). `#` is the
/// icon's material, `+` its second one (the shell's copper, the map's
/// walls), `-` a groove or the map's sheet, `*` the map's arrow, `=` the
/// simple map's folded panel, `.` nothing. The outline, the bevel and the
/// shadow are added by the renderer.
enum PixelControlIcons {
    static func full(_ icon: PixelControlArt.Icon) -> [String] {
        switch icon {
        case .fire: return [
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
        ]
        case .use: return [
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
        ]
        case .previous: return [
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
        case .next: return full(.previous).map { String($0.reversed()) }
        case .map: return [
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
        ]
        case .menu: return [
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

    /// For a control too small for the full icon: #712's shapes.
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
            "###==###",
            "###==###",
            "###==###",
            "###==###",
            ".##==##.",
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
