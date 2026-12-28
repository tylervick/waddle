import CoreGraphics

/// What the MAP button does while the engine draws its corner minimap
/// (issue #754, the "Show Minimap" switch in Settings).
///
/// The minimap is the engine's own drawing, in the picture; the overlay
/// cannot draw on it, but it can put a control over it. So while a minimap
/// is on screen the MAP button stops being a disc in the top row and becomes
/// the minimap itself: the same button, with the same label, traits and
/// identifier, laid over the minimap and drawing nothing. A tap on the
/// minimap is then a tap on MAP and opens the full map.
///
/// The engine hides the minimap while the full map is up, which would leave
/// nothing to tap to get back. For that time MAP is its ordinary disc again,
/// centred where the minimap was, so the finger that opened the map closes
/// it without moving.
///
/// Whenever the engine draws no minimap for any other reason (the switch is
/// off, strict mode, a WAD whose own status bar has none, no level on
/// screen) MAP is exactly where the layout puts it, a position the player
/// may have chosen. This type never changes or stores that position.
///
/// Pure, so `MinimapStandInTests` can pin it; `TouchOverlayView` feeds it
/// what the engine reports on each poll.
struct MinimapStandIn: Equatable {
    /// Apple's smallest comfortable target. The minimap is larger than this
    /// on every device measured, but a WAD's status bar may draw a small one.
    static let minimumTapSide: CGFloat = 44

    /// Kept between the minimap and the screen's edge or safe area, which
    /// is also what keeps it out of a rounded screen corner.
    static let edgeMargin: CGFloat = 8

    enum Placement: Equatable {
        /// MAP as the layout has it.
        case ordinary
        /// MAP draws nothing and takes this frame, which covers the minimap.
        case overMinimap(CGRect)
        /// MAP as an ordinary disc of its own size, centred here.
        case closeDisc(center: CGPoint)
    }

    /// Where the minimap was last drawn, kept only while the full map hides it.
    private(set) var remembered: CGRect?

    /// - Parameters:
    ///   - minimap: where the engine drew the minimap in its last frame, in
    ///     the overlay's coordinates; nil when it drew none.
    ///   - fullMapUp: the engine's full-screen map is open.
    ///   - bounds: the overlay's bounds; a tap target grown to the minimum
    ///     size is kept inside them.
    mutating func placement(minimap: CGRect?, fullMapUp: Bool, bounds: CGRect) -> Placement {
        if let minimap, !minimap.isEmpty {
            remembered = minimap
            return .overMinimap(Self.tapTarget(for: minimap, in: bounds))
        }
        if fullMapUp, let remembered {
            return .closeDisc(center: CGPoint(x: remembered.midX, y: remembered.midY))
        }
        remembered = nil
        return .ordinary
    }

    /// The minimap's own rect, grown about its centre to the minimum side
    /// where it is smaller, then slid back inside `bounds`.
    static func tapTarget(for minimap: CGRect, in bounds: CGRect) -> CGRect {
        let width = max(minimap.width, minimumTapSide)
        let height = max(minimap.height, minimumTapSide)
        var target = CGRect(x: minimap.midX - width / 2, y: minimap.midY - height / 2,
                            width: width, height: height)
        target.origin.x = min(max(target.minX, bounds.minX), max(bounds.minX, bounds.maxX - width))
        target.origin.y = min(max(target.minY, bounds.minY), max(bounds.minY, bounds.maxY - height))
        return target
    }

    /// Whether `point` is on one of the player's other controls, each given
    /// by its frame and hit as the disc drawn in it. MAP lying over the
    /// minimap declines such a point, so a FIRE, USE or weapon button the
    /// player has put in that corner goes on working where the two overlap,
    /// and the rest of the minimap still opens the map.
    static func isOnAnotherControl(_ point: CGPoint, controls: [CGRect]) -> Bool {
        controls.contains { frame in
            let radius = min(frame.width, frame.height) / 2
            let dx = point.x - frame.midX
            let dy = point.y - frame.midY
            return radius > 0 && dx * dx + dy * dy <= radius * radius
        }
    }

    /// The point the minimap may not start left of or above: the safe area's
    /// top-left corner, a margin in. Handed to the engine, which only ever
    /// moves the minimap right and down to meet it.
    static func origin(bounds: CGRect, safeAreaLeft: CGFloat, safeAreaTop: CGFloat) -> CGPoint {
        CGPoint(x: bounds.minX + max(safeAreaLeft, 0) + edgeMargin,
                y: bounds.minY + max(safeAreaTop, 0) + edgeMargin)
    }
}
