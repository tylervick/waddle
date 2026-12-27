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

/// Strokes the engine's map segments. Nothing else: no background, no frame,
/// no animation. Draws in the colours the engine chose for each line.
final class MapStripView: UIView {
    private var lines: [WoofIOS_MapLine] = []
    private var serial: UInt32?

    /// Debug telemetry for the frame-cost measurement in #765: how many
    /// frames this process has stroked, how long that took in all and at
    /// worst, and the most segments in one frame.
    private(set) static var strokeCount = 0
    private(set) static var strokeSeconds: CFTimeInterval = 0
    private(set) static var worstStrokeSeconds: CFTimeInterval = 0
    private(set) static var mostSegments = 0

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

    /// Takes the engine's last finished frame. True while there is a map;
    /// false, hiding the view, when that frame recorded none. Must run on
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
        let started = CACurrentMediaTime()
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
        let took = CACurrentMediaTime() - started
        Self.strokeCount += 1
        Self.strokeSeconds += took
        Self.worstStrokeSeconds = max(Self.worstStrokeSeconds, took)
        Self.mostSegments = max(Self.mostSegments, lines.count)
    }
}
