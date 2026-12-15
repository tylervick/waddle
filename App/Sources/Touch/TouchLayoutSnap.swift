import CoreGraphics

/// Where a dragged button is pulled into line (issue #679): a pure function
/// of where the finger wants its centre and what is around it, with no
/// views, so `TouchLayoutSnapTests` pins every rule.
///
/// Across, a centre is pulled to another button's centre or to the middle
/// of the usable rect; down, to another button's centre or to where its
/// circle stands on Doom's status bar. Each axis by itself, within `reach`
/// screen points, and the nearest line wins. The snap comes before the
/// layout's clamp and the clamp wins: a line the clamp pulls the button off
/// is not in force, and shows no guide.
enum TouchLayoutSnap {
    /// How near, in screen points, a centre must come to a line to be
    /// pulled onto it. Screen points and not reference points: it is about
    /// a finger, which is the same size on every device.
    static let reach: CGFloat = 6

    /// What a guide lines a button up with.
    enum Line: Hashable {
        /// Another button's centre: across for a vertical guide, down for a
        /// horizontal one.
        case control(TouchOverlayControl)
        /// The middle of the usable rect, left to right.
        case middle
        /// The top of the status bar, with the button standing on it.
        case statusBar
    }

    enum Axis: Hashable {
        /// A line down the screen at an x.
        case vertical
        /// A line across the screen at a y.
        case horizontal
    }

    struct Guide: Equatable {
        let axis: Axis
        /// The x of a vertical guide, the y of a horizontal one.
        let position: CGFloat
        /// Everything on that line, in a fixed order.
        let lines: [Line]
    }

    struct Result: Equatable {
        let center: CGPoint
        let guides: [Guide]
    }

    /// - Parameters:
    ///   - wanted: where the finger would put the centre.
    ///   - diameter: the dragged button's, on screen.
    ///   - others: every other button's frame on screen.
    ///   - usable: the rect the layout keeps buttons inside.
    ///   - statusBar: where the layout says Doom's status bar is, if
    ///     anywhere.
    static func snap(wanted: CGPoint, diameter: CGFloat, others: [TouchOverlayControl: CGRect],
                     usable: CGRect, statusBar: CGRect?) -> Result {
        let radius = diameter / 2
        let ordered = TouchOverlayControl.drawOrder.compactMap { control in others[control].map { (control, $0) } }

        var across: [(CGFloat, Line)] = ordered.map { ($0.1.midX, .control($0.0)) }
        across.append((usable.midX, .middle))
        var down: [(CGFloat, Line)] = ordered.map { ($0.1.midY, .control($0.0)) }
        if let statusBar, !statusBar.isEmpty { down.append((statusBar.minY - radius, .statusBar)) }

        let x = nearest(to: wanted.x, in: across)
        let y = nearest(to: wanted.y, in: down)
        let snapped = CGPoint(x: x?.position ?? wanted.x, y: y?.position ?? wanted.y)
        let center = clamp(snapped, radius: radius, into: usable)

        var guides: [Guide] = []
        if let x, abs(center.x - x.position) < 0.01 {
            guides.append(Guide(axis: .vertical, position: x.position, lines: x.lines))
        }
        if let y, abs(center.y - y.position) < 0.01 {
            guides.append(Guide(axis: .horizontal, position: y.position, lines: y.lines))
        }
        return Result(center: center, guides: guides)
    }

    /// The nearest line within `reach`, and everything else on it.
    private static func nearest(to value: CGFloat, in candidates: [(CGFloat, Line)])
        -> (position: CGFloat, lines: [Line])? {
        guard let best = candidates.filter({ abs($0.0 - value) <= reach })
            .min(by: { abs($0.0 - value) < abs($1.0 - value) }) else { return nil }
        let lines = candidates.filter { abs($0.0 - best.0) < 0.5 }.map(\.1)
        return (best.0, lines)
    }

    /// The layout's clamp (`TouchOverlayLayout.clampedCenter`) with no
    /// debug strip, which the editor never has: the circle inside `usable`,
    /// and centred on an axis too short to hold it.
    static func clamp(_ center: CGPoint, radius: CGFloat, into usable: CGRect) -> CGPoint {
        func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            lo > hi ? (lo + hi) / 2 : min(max(v, lo), hi)
        }
        return CGPoint(x: clamp(center.x, usable.minX + radius, usable.maxX - radius),
                       y: clamp(center.y, usable.minY + radius, usable.maxY - radius))
    }

    /// What the label over the dragged button says for `guides`: "Level
    /// with ◀ ▶" for buttons on the same line across, "In line with FIRE"
    /// for the same line down, "Middle", "On the status bar". Nil with no
    /// guide in force.
    static func label(for guides: [Guide], titles: [TouchOverlayControl: String]) -> String? {
        var parts: [String] = []
        for guide in guides.sorted(by: { $0.axis == .horizontal && $1.axis == .vertical }) {
            let names = guide.lines.compactMap { line -> String? in
                if case .control(let control) = line { return titles[control] ?? control.rawValue }
                return nil
            }
            if !names.isEmpty {
                parts.append((guide.axis == .horizontal ? "Level with " : "In line with ")
                             + names.joined(separator: " "))
            }
            if guide.lines.contains(.statusBar) { parts.append("On the status bar") }
            if guide.lines.contains(.middle) { parts.append("Middle") }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
