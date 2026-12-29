import UIKit
import WoofEngine

/// Where the map is drawn when there is room for it outside the picture
/// (issue #765): the lower display of a Duo standing half open, and the band
/// above the picture in an upright window.
///
/// The map itself is the engine's minimap. Where this gives a rect, the
/// engine stops drawing the minimap in the picture and hands over its line
/// segments each frame (`WoofIOS_GetMapLines`); `MapStripView` strokes them.
/// What is on the map, and whether there is one at all (the Show Minimap
/// switch, strict mode, a WAD's own status bar, the full map being up), stays
/// the engine's decision.
///
/// The strip is passive. It takes no touches and moves no control: it is cut
/// back to stay clear of the controls that stand in its band, wherever the
/// player has put them, and refused when what is left is too small.
///
/// Pure, so `MapStripTests` can pin it.
enum MapStrip {
    /// Kept between the strip and the band's edges, and between the strip
    /// and a control.
    static let gap: CGFloat = 8
    /// The strip is never taller or wider than this, however much room the
    /// band has: on an upright iPad the band is 300 pt by 1000.
    static let maximumHeight: CGFloat = 150
    static let maximumWidth: CGFloat = 500
    /// Below either of these there is no strip, and the minimap stays in
    /// the picture's corner.
    static let minimumHeight: CGFloat = 80
    static let minimumWidth: CGFloat = 160

    /// - Parameters:
    ///   - band: `TouchOverlayLayout.mapStripBand`.
    ///   - controls: the frames of the overlay's controls.
    /// - Returns: where to draw the map, or nil for nowhere.
    static func rect(band: CGRect?, controls: [CGRect]) -> CGRect? {
        guard let band else { return nil }
        let height = min(band.height - 2 * gap, maximumHeight)
        guard height >= minimumHeight else { return nil }
        // The bottom of the band: next to the picture when the band is above
        // it, and below the top row's buttons where the band is tall enough
        // for both.
        let top = band.maxY - gap - height
        var minX = band.minX + gap
        var maxX = band.maxX - gap
        let rows = CGRect(x: minX, y: top - gap, width: maxX - minX, height: height + 2 * gap)
        for control in controls where control.intersects(rows) {
            if control.midX < band.midX {
                minX = max(minX, control.maxX + gap)
            } else {
                maxX = min(maxX, control.minX - gap)
            }
        }
        var width = maxX - minX
        guard width >= minimumWidth else { return nil }
        if width > maximumWidth {
            // As near the band's middle as the controls allow.
            minX = min(max(band.midX - maximumWidth / 2, minX), maxX - maximumWidth)
            width = maximumWidth
        }
        return CGRect(x: minX, y: top, width: width, height: height)
    }
}

/// Where the map goes, for one layout of the overlay: the one decision the
/// engine asks the app for (`WoofIOS_MapHost`), made in one place.
///
/// The engine draws no frame without having asked, and asks again whenever
/// its window or picture changes; whatever else can change the answer (the
/// safe area, the fold, a controller hiding the controls, the player's
/// layout) goes through the overlay's layout pass, which decides again and
/// tells the engine. Nothing polls for it and nothing waits for it.
///
/// Pure, so `MapStripTests` can pin it.
struct MapPlacement: Equatable {
    /// The point the minimap in the picture may not start left of or above
    /// (`MinimapStandIn.origin`), in the overlay's coordinates. Given
    /// whether or not there is a strip: it is where the minimap goes the
    /// moment there is none.
    var corner: CGPoint
    /// Where the overlay draws the map outside the picture, or nil for the
    /// minimap in the picture's corner.
    var strip: CGRect?

    /// - Parameter controlsHidden: a controller or a hardware keyboard is
    ///   connected and the overlay is hidden. It has no strip then, and the
    ///   engine draws its minimap in the picture as it does without one.
    static func decide(layout: TouchOverlayLayout, bounds: CGRect, safeAreaInsets: UIEdgeInsets,
                       controlsHidden: Bool) -> MapPlacement {
        let corner = MinimapStandIn.origin(bounds: bounds, safeAreaLeft: safeAreaInsets.left,
                                           safeAreaTop: safeAreaInsets.top)
        guard !controlsHidden else { return MapPlacement(corner: corner, strip: nil) }
        let strip = MapStrip.rect(band: layout.mapStripBand,
                                  controls: TouchOverlayControl.allCases.map { layout.frame(for: $0) })
        return MapPlacement(corner: corner, strip: strip)
    }
}

/// Strokes the engine's map segments. Nothing else: no background, no frame,
/// no animation. Draws in the colours the engine chose for each line.
final class MapStripView: UIView {
    private var lines: [WoofIOS_MapLine] = []
    private var serial: UInt32?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        clipsToBounds = true
        isHidden = true
        isAccessibilityElement = true
        accessibilityIdentifier = "mapStrip"
        accessibilityLabel = "Map"
        accessibilityTraits = [.image, .updatesFrequently]
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// For the debug readout the UI tests read (`heldstale=` in
    /// `mapStripLabel`): the frames of the last session that the engine was
    /// about to hold on screen through a wipe while this view still had
    /// that frame's map to draw.
    @MainActor static var heldStale = 0

    /// Whether the map taken last has yet to be drawn.
    var hasAMapToDraw: Bool { !isHidden && layer.needsDisplay() }

    /// Takes the engine's last frame. True while there is a map; false,
    /// hiding the view, when that frame recorded none. The engine says when
    /// there is a frame to take (`WoofIOS_MapHost.map_shown`). Must run on
    /// the engine's thread, which is the main one.
    @discardableResult
    func takeFrame() -> Bool {
        var pointer: UnsafePointer<WoofIOS_MapLine>?
        var newSerial: UInt32 = 0
        let count = WoofIOS_GetMapLines(&pointer, &newSerial)
        guard count >= 0 else {
            if !isHidden {
                isHidden = true
                lines.removeAll(keepingCapacity: true)
                serial = nil
            }
            return false
        }
        if serial != newSerial {
            serial = newSerial
            lines.removeAll(keepingCapacity: true)
            if let pointer, count > 0 {
                lines.append(contentsOf: UnsafeBufferPointer(start: pointer, count: Int(count)))
            }
            setNeedsDisplay()
        }
        if isHidden { isHidden = false }
        return true
    }

    override func draw(_ rect: CGRect) {
        guard !lines.isEmpty, let context = UIGraphicsGetCurrentContext() else { return }
        let unit = 1 / CGFloat(WOOFIOS_MAP_LINE_SCALE)
        context.setLineWidth(1)
        context.setLineCap(.round)
        context.setShouldAntialias(true)
        // In the engine's order, so what it drew last (the player's arrow)
        // is on top; a run of one colour is one stroke.
        var points: [CGPoint] = []
        points.reserveCapacity(lines.count * 2)
        var colour: (UInt8, UInt8, UInt8)?
        func flush() {
            guard let colour, !points.isEmpty else { return }
            context.setStrokeColor(red: CGFloat(colour.0) / 255, green: CGFloat(colour.1) / 255,
                                   blue: CGFloat(colour.2) / 255, alpha: 1)
            context.strokeLineSegments(between: points)
            points.removeAll(keepingCapacity: true)
        }
        for line in lines {
            if let current = colour, current != (line.r, line.g, line.b) { flush() }
            colour = (line.r, line.g, line.b)
            points.append(CGPoint(x: CGFloat(line.x1) * unit, y: CGFloat(line.y1) * unit))
            points.append(CGPoint(x: CGFloat(line.x2) * unit, y: CGFloat(line.y2) * unit))
        }
        flush()
    }
}
