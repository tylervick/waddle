import SwiftUI

/// An opaque sRGB colour, as the pixel painter and the contrast tests both
/// need it: comparable, and readable as numbers rather than as a `Color`
/// whose components depend on the environment it resolves in.
struct PixelRGB: Hashable, Sendable {
    let red: UInt8, green: UInt8, blue: UInt8

    init(hex: Int) {
        red = UInt8((hex >> 16) & 0xff)
        green = UInt8((hex >> 8) & 0xff)
        blue = UInt8(hex & 0xff)
    }

    var color: Color {
        Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255,
              blue: Double(blue) / 255, opacity: 1)
    }
}

/// The bevelled pixel block the two button styles stand on (#708), painted
/// cell by cell on a `Theme.pixelSize` grid.
///
/// A block stands three cells proud of the wall: a black outline, a face
/// with a bevel lit from above-left, and under the face a dark lip, its side.
/// Pressed, the face sinks two cells (4 pt) into its slot: the slot's dark
/// floor shows above it, only one row of lip is left below it, and the bevel
/// turns round so the light falls on the far edges. Disabled is the same
/// block with a flat grey face and no bevel.
///
/// Pure arithmetic on purpose, so `PixelBlockTests` can read the cells the
/// screen will show. Ported from the mockup's painter (`paint.js`, round two).
struct PixelBlock: Sendable {
    enum Kind: Sendable { case primary, secondary }
    enum State: Sendable { case idle, pressed, disabled }

    /// How many cells of side the block shows below its face when idle.
    static let lip = 3
    /// How far a press sinks the face, in cells.
    static let sinkCells = lip - 1

    /// Where the label sits relative to the frame's centre, in points, so
    /// that it is centred on the face. The frame itself does not move: the
    /// face is the frame less one outline cell on top and the outline plus
    /// the lip below, so idle it is centred 1.5 cells high; pressed, the face
    /// is two cells lower and so is the label.
    static func labelOffset(pressed: Bool) -> CGFloat {
        let top = 1 + (pressed ? sinkCells : 0)
        let bottom = 1 + (pressed ? 1 : lip)
        return CGFloat(top - bottom) / 2 * Theme.pixelSize
    }

    /// One row's run of same-coloured cells.
    struct Run: Equatable, Sendable {
        let row: Int, column: Int, length: Int
        let color: PixelRGB
    }

    let columns: Int, rows: Int
    let kind: Kind, state: State

    /// The cell grid that fits in `size`: whole cells only, anchored at the
    /// origin, so every edge lands on a multiple of `Theme.pixelSize`.
    init(size: CGSize, kind: Kind, state: State) {
        self.init(columns: Int((size.width / Theme.pixelSize).rounded(.down)),
                  rows: Int((size.height / Theme.pixelSize).rounded(.down)),
                  kind: kind, state: state)
    }

    init(columns: Int, rows: Int, kind: Kind, state: State) {
        self.columns = max(0, columns)
        self.rows = max(0, rows)
        self.kind = kind
        self.state = state
    }

    // MARK: Materials

    private struct Material {
        /// Bevel rings, outermost first, per side.
        let top: [PixelRGB], left: [PixelRGB], right: [PixelRGB], bottom: [PixelRGB]
        /// The face above and below its midline.
        let high: PixelRGB, low: PixelRGB
        /// The lip under the face, top row first.
        let lip: [PixelRGB]
        let glint: PixelRGB?
    }

    private var material: Material {
        typealias P = Theme.ButtonPalette
        let g = P.green
        switch (kind, state) {
        case (_, .disabled):
            return Material(top: [], left: [], right: [], bottom: [],
                            high: P.grey27, low: P.grey27,
                            lip: [P.grey1b, P.grey13, P.grey0b], glint: nil)
        case (.primary, .idle):
            return Material(top: [P.greenLight, P.greenLight, g[0]], left: [P.greenLight, g[0]],
                            right: [g[6], g[4]], bottom: [g[8], g[6]],
                            high: g[1], low: g[3], lip: [g[10], g[11], g[13]], glint: P.greenGlint)
        case (.primary, .pressed):
            return Material(top: [g[9], g[6], g[3]], left: [g[6], g[3]],
                            right: [g[0], g[0]], bottom: [P.greenLight, P.greenLight],
                            high: g[1], low: g[0], lip: [g[11], g[12], g[13]], glint: nil)
        case (.secondary, .idle):
            return Material(top: [P.grey97, P.grey6b, P.grey4f], left: [P.grey7f, P.grey4f],
                            right: [P.grey27, P.grey2f], bottom: [P.grey1b, P.grey27],
                            high: P.grey43, low: P.grey37,
                            lip: [P.grey23, P.grey1b, P.grey0b], glint: nil)
        case (.secondary, .pressed):
            return Material(top: [P.grey0b, P.grey13, P.grey23], left: [P.grey13, P.grey23],
                            right: [P.grey37, P.grey2f], bottom: [P.grey4f, P.grey37],
                            high: P.grey23, low: P.grey27,
                            lip: [P.grey1b, P.grey13, P.grey0b], glint: nil)
        }
    }

    /// The rows the face (bevel included) covers: below the outline and,
    /// pressed, the two rows of slot it has sunk past; above the lip.
    var faceRows: ClosedRange<Int> {
        let pressed = state == .pressed
        let top = 1 + (pressed ? Self.sinkCells : 0)
        return top...max(top, rows - 2 - (pressed ? 1 : Self.lip))
    }

    /// Every face colour the label can sit on in this state.
    var faceColors: Set<PixelRGB> { [material.high, material.low] }

    /// Where the acid has run over the lower edge: from the left (or, if
    /// negative, the right), width, how far down. Primary and idle only.
    private static let drips: [(start: Int, width: Int, depth: Int)] = [(9, 4, 3), (-18, 3, 2)]

    // MARK: Painting

    /// The colour of one cell, or nil where the block's stepped corner leaves
    /// the wall showing.
    func color(column x: Int, row y: Int) -> PixelRGB? {
        let w = columns, h = rows
        guard x >= 0, y >= 0, x < w, y < h else { return nil }
        let corner = min(x, w - 1 - x) + min(y, h - 1 - y)
        if corner < 2 { return nil }
        let p = Theme.ButtonPalette.self
        if x == 0 || y == 0 || x == w - 1 || y == h - 1 || corner < 3 { return p.outline }

        let m = material
        let pressed = state == .pressed
        let sink = pressed ? Self.sinkCells : 0
        if y <= sink { return p.grey0b }

        let faceTop = faceRows.lowerBound
        let faceBottom = faceRows.upperBound
        let faceWidth = w - 2, faceHeight = faceBottom - faceTop + 1
        let fx = x - 1, fy = y - faceTop

        if y > faceBottom {
            let d = y - faceBottom
            if kind == .primary, state == .idle, faceWidth > 50 {
                for drip in Self.drips {
                    let s = drip.start < 0 ? faceWidth + drip.start : drip.start
                    let edge = (fx == s || fx == s + drip.width - 1) && drip.width > 2
                    if fx >= s, fx < s + drip.width, d <= drip.depth - (edge ? 1 : 0) {
                        let g = p.green
                        return fx == s + drip.width - 1 ? g[8] : d == drip.depth ? g[7] : g[5]
                    }
                }
            }
            return m.lip[pressed ? 2 : min(2, d - 1)]
        }

        let u = fx, r = faceWidth - 1 - fx, v = fy, b = faceHeight - 1 - fy
        let k = min(u, v, r, b)
        if v == k, v < m.top.count, v <= u { return m.top[v] }
        if b == k, b < m.bottom.count { return m.bottom[b] }
        if u == k, u < m.left.count { return m.left[u] }
        if r == k, r < m.right.count { return m.right[r] }
        if let glint = m.glint, faceWidth > 40, v == 4, (5..<12).contains(fx) || (14..<16).contains(fx) {
            return glint
        }
        return v < Int((Double(faceHeight) * 0.52).rounded()) ? m.high : m.low
    }

    /// The block as runs of same-coloured cells, row by row.
    var runs: [Run] {
        guard columns >= 8, rows >= 8 else { return [] }
        var result: [Run] = []
        for y in 0..<rows {
            var x = 0
            while x < columns {
                guard let c = color(column: x, row: y) else { x += 1; continue }
                var end = x + 1
                while end < columns, color(column: end, row: y) == c { end += 1 }
                result.append(Run(row: y, column: x, length: end - x, color: c))
                x = end
            }
        }
        return result
    }
}

/// Draws a `PixelBlock` filling its frame. Every fill is opaque, so Reduce
/// Transparency has nothing to change.
struct PixelBlockView: View {
    let kind: PixelBlock.Kind
    let state: PixelBlock.State

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let block = PixelBlock(size: size, kind: kind, state: state)
            var paths: [PixelRGB: Path] = [:]
            let cell = Theme.pixelSize
            for run in block.runs {
                paths[run.color, default: Path()].addRect(
                    CGRect(x: CGFloat(run.column) * cell, y: CGFloat(run.row) * cell,
                           width: CGFloat(run.length) * cell, height: cell))
            }
            for (color, path) in paths {
                context.fill(path, with: .color(color.color))
            }
        }
        .accessibilityHidden(true)
    }
}
