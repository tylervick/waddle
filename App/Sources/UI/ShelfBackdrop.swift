import SwiftUI

/// The shelf's `WallBackdrop`, fixed to the window while the grid scrolls over
/// it (#709). This decides only where the pool starts.
struct ShelfBackdrop: View {
    /// The first tile row's bottom with the shelf scrolled to its top, from
    /// the safe area's top. Nil until the shelf is measured.
    var firstRowBottom: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let rowBottom = firstRowBottom.map { $0 + insets.top }
            let poolTop = Self.poolTop(
                windowHeight: proxy.size.height + insets.top + insets.bottom,
                firstRowBottom: rowBottom)
            WallBackdrop(ground: poolTop == nil ? .wall : .wallAndPool, poolTop: poolTop,
                         poolLimit: rowBottom.map { $0 + Self.clearance })
        }
    }

    /// The least wall left between the first tile row and the pool.
    static let clearance: CGFloat = Theme.Spacing.sm
    /// One brick course, the step the pool's top moves in.
    static let course = CGFloat(WallBackdropComposer.course) * WallBackdropComposer.pointsPerTexel
    /// The pool is a strip at the foot of the window, two courses deep at the
    /// least (the owner, on the Duo: less acid). Shallower is a stripe, not a
    /// pool.
    static let shallowestPool = course * 2

    /// Where the pool starts, from the window's top: the lowest whole brick
    /// course that leaves `shallowestPool` below it, so it does not cut one.
    /// Nil where that is not clear of the first tile row, so the pool is never
    /// behind that row: the wall goes to the floor instead.
    static func poolTop(windowHeight: CGFloat, firstRowBottom: CGFloat?) -> CGFloat? {
        let top = ((windowHeight - shallowestPool) / course).rounded(.down) * course
        return top >= (firstRowBottom ?? 0) + clearance ? top : nil
    }
}

extension View {
    /// A bed for text standing straight on the wall. The shelf scrolls over a
    /// fixed wall, so its caption can come to rest on the courses nearest the
    /// lamp, where `appSecondaryText` reaches only 3.06:1 (#707). Drawn behind
    /// the text and a little past it, taking no part in layout.
    func wallTextScrim() -> some View {
        background { WallTextScrim().padding(.horizontal, -Theme.Spacing.sm).padding(.vertical, -Theme.Spacing.xs) }
    }
}

struct WallTextScrim: View {
    /// Half the page colour puts `appSecondaryText` at 5.04:1 over the
    /// lightest texel the wall ever draws.
    static let opacity: Double = 0.5
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.Spacing.sm, style: .continuous)
            .fill(Color.appBackground.opacity(reduceTransparency ? 1 : Self.opacity))
    }
}

/// The automap's player arrow, beside Continue because it marks where you left
/// off (#709). Hand-placed pixel art in the colour of the text around it.
///
/// Its cells are whole device pixels, as many as bring it nearest the height
/// of the caption's capitals at the reader's text size, so it grows with the
/// type and never smears.
struct PlayerArrow: View {
    /// One row per string, `#` for a filled cell.
    static let rows = [
        "##.....",
        "####...",
        ".#####.",
        "..#####",
        ".#####.",
        "####...",
        "##.....",
    ]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale

    static func cellSize(for size: DynamicTypeSize, displayScale: CGFloat) -> CGFloat {
        let font = UIFont.preferredFont(
            forTextStyle: .subheadline,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size)))
        let scale = max(displayScale, 1)
        return max(1, (font.capHeight / CGFloat(rows.count) * scale).rounded()) / scale
    }

    var body: some View {
        let cell = Self.cellSize(for: dynamicTypeSize, displayScale: displayScale)
        let side = cell * CGFloat(Self.rows.count)
        Canvas { context, _ in
            var path = Path()
            for (y, row) in Self.rows.enumerated() {
                for (x, c) in row.enumerated() where c == "#" {
                    path.addRect(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell))
                }
            }
            context.fill(path, with: .foreground, style: FillStyle(antialiased: false))
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}
