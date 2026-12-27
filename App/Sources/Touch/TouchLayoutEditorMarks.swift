import UIKit

/// Where the layout editor's marks go (issue #746): the four corners round
/// the selected control, the one handle on them, the dashed squares and the
/// line a dragged control is pulled onto. Pure geometry with no views, so
/// `TouchLayoutEditorMarksTests` pins every number, and so that an editor
/// over the paused game (issue #748) draws the same marks from the same
/// rules.
enum TouchLayoutEditorMarks {
    /// How far outside the control's frame the corners' square stands.
    static let outset: CGFloat = 5
    /// A corner's two bars: this thick, and `barLength(for:)` long.
    static let thickness: CGFloat = 3
    static let shortestBar: CGFloat = 12
    static let barFraction: CGFloat = 0.22
    /// The black round each bar, so that white shows on a bright scene.
    static let edge: CGFloat = 1

    /// The handle's disc, and how far from its centre a touch is still on
    /// it: a circle 44 pt across, the smallest target Apple's guidelines
    /// call hittable, whatever the disc measures.
    static let handleDiameter: CGFloat = 26
    static let handleReach: CGFloat = 22
    /// How far from the handle's centre a touch is the handle's even on
    /// the body of another control: the disc and `handleGripMargin` round
    /// it. Between that and `handleReach` a touch that lands on another
    /// control selects that control, so that a neighbour standing by the
    /// handle is not half the handle's (review of #751: 38% of the
    /// previous-weapon button was FIRE's handle on a closed iPhone Duo).
    static let handleGripMargin: CGFloat = 4
    static let handleGrip: CGFloat = handleDiameter / 2 + handleGripMargin

    /// Kept between each end of a guide and the safe area's edge.
    static let guideInset: CGFloat = 8

    /// The square the corners are the corners of: `outset` outside the
    /// circle drawn in `frame`.
    static func square(round frame: CGRect) -> CGRect {
        let side = min(frame.width, frame.height)
        return CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side)
            .insetBy(dx: -outset, dy: -outset)
    }

    static func barLength(for square: CGRect) -> CGFloat {
        max(shortestBar, square.width * barFraction)
    }

    /// The square as it is drawn in `limits`: held inside them, `edge`
    /// from each side, so that the corners of a control standing against
    /// an edge of the screen are on the screen with their black round
    /// them, and not past it (review of #751: MENU grown at the top of a
    /// closed iPhone Duo had its two top corners off the screen). Nil
    /// where nothing of the square is inside.
    static func shown(_ square: CGRect, in limits: CGRect) -> CGRect? {
        let inside = square.intersection(limits.insetBy(dx: edge, dy: edge))
        return inside.isNull || inside.width < thickness || inside.height < thickness ? nil : inside
    }

    /// The eight bars of the four corners of `square`, each inside it: for
    /// every corner the bar along the top or bottom, then the one along
    /// the side. With `limits`, they are the corners of as much of the
    /// square as is inside them, as long as the whole square's would be.
    static func corners(of whole: CGRect, in limits: CGRect? = nil) -> [CGRect] {
        var square = whole
        if let limits {
            guard let inside = shown(whole, in: limits) else { return [] }
            square = inside
        }
        let length = min(barLength(for: whole), square.width, square.height), thick = thickness
        var bars: [CGRect] = []
        for right in [false, true] {
            for bottom in [false, true] {
                bars.append(CGRect(x: right ? square.maxX - length : square.minX,
                                   y: bottom ? square.maxY - thick : square.minY, width: length, height: thick))
                bars.append(CGRect(x: right ? square.maxX - thick : square.minX,
                                   y: bottom ? square.maxY - length : square.minY, width: thick, height: length))
            }
        }
        return bars
    }

    /// Which corner of the square the handle is on.
    struct Corner: Equatable {
        var isRight: Bool
        var isBottom: Bool
    }

    /// The corner of `square` nearest the middle of `bounds`: the left one
    /// if the square's centre is right of the middle, the upper one if it
    /// is below it. A handle there is always inside the window, wherever
    /// the control has been clamped to.
    static func handleCorner(for square: CGRect, in bounds: CGRect) -> Corner {
        Corner(isRight: square.midX <= bounds.midX, isBottom: square.midY <= bounds.midY)
    }

    static func handleCenter(for square: CGRect, in bounds: CGRect) -> CGPoint {
        let corner = handleCorner(for: square, in: bounds)
        return CGPoint(x: corner.isRight ? square.maxX : square.minX,
                       y: corner.isBottom ? square.maxY : square.minY)
    }

    /// The handle's disc round `center`.
    static func handleFrame(at center: CGPoint) -> CGRect {
        CGRect(x: center.x - handleDiameter / 2, y: center.y - handleDiameter / 2,
               width: handleDiameter, height: handleDiameter)
    }

    /// The two ends of the line drawn for `guide`: across or down the safe
    /// area, `guideInset` inside each of its edges.
    static func ends(of guide: TouchLayoutSnap.Guide, in safe: CGRect) -> (from: CGPoint, to: CGPoint) {
        switch guide.axis {
        case .vertical:
            return (CGPoint(x: guide.position, y: safe.minY + guideInset),
                    CGPoint(x: guide.position, y: safe.maxY - guideInset))
        case .horizontal:
            return (CGPoint(x: safe.minX + guideInset, y: guide.position),
                    CGPoint(x: safe.maxX - guideInset, y: guide.position))
        }
    }
}

/// Everything the layout editor draws round its controls that is not a
/// control: the selected one's corners, red corners on any it lies over,
/// the dashed square at its default size, the dashed square where a drag
/// began and the line it has been pulled onto. One view over the controls.
/// It takes no touches and VoiceOver does not read it.
final class TouchLayoutEditorMarksView: UIView {
    /// The square whose corners mark the selected control.
    var selected: CGRect? { didSet { if selected != oldValue { drawCorners() } } }
    /// The squares of the controls the selected one lies over.
    var overlapped: [CGRect] = [] { didSet { if overlapped != oldValue { drawCorners() } } }
    /// The selected control's default size, while it is another.
    var defaultSize: CGRect? { didSet { if defaultSize != oldValue { drawSquares() } } }
    /// Where the dragged control was when its drag began.
    var start: CGRect? { didSet { if start != oldValue { drawSquares() } } }
    /// What the corners are held inside: the canvas's bounds.
    var limits: CGRect? { didSet { if limits != oldValue { drawCorners() } } }
    /// The lines in force, as their two ends.
    var guides: [(from: CGPoint, to: CGPoint)] = [] { didSet { drawGuides() } }

    let cornerLayer = CAShapeLayer()
    let cornerEdgeLayer = CAShapeLayer()
    let overlappedLayer = CAShapeLayer()
    let overlappedEdgeLayer = CAShapeLayer()
    let defaultSizeLayer = CAShapeLayer()
    let startLayer = CAShapeLayer()
    let guideLayer = CAShapeLayer()
    let guideEdgeLayer = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear

        for dashed in [defaultSizeLayer, startLayer] {
            dashed.fillColor = nil
            dashed.lineWidth = 1.5
            dashed.lineDashPattern = TouchLayoutEditorStyle.dashes
            layer.addSublayer(dashed)
        }
        defaultSizeLayer.strokeColor = TouchLayoutEditorStyle.defaultSizeSquare.cgColor
        startLayer.strokeColor = TouchLayoutEditorStyle.startSquare.cgColor

        // A hair of black each side of the line: a wider line under it.
        guideEdgeLayer.strokeColor = TouchLayoutEditorStyle.guideEdge.cgColor
        guideEdgeLayer.lineWidth = 2
        guideLayer.strokeColor = TouchLayoutEditorStyle.guide.cgColor
        guideLayer.lineWidth = 1
        for line in [guideEdgeLayer, guideLayer] {
            line.fillColor = nil
            layer.addSublayer(line)
        }

        for edge in [overlappedEdgeLayer, cornerEdgeLayer] {
            edge.fillColor = TouchLayoutEditorStyle.cornerEdge.cgColor
        }
        overlappedLayer.fillColor = TouchLayoutEditorStyle.overlappedRing.cgColor
        cornerLayer.fillColor = TouchLayoutEditorStyle.corner.cgColor
        for corners in [overlappedEdgeLayer, overlappedLayer, cornerEdgeLayer, cornerLayer] {
            corners.strokeColor = nil
            layer.addSublayer(corners)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Nothing here animates: a mark is where its control is.
    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private static func path(of bars: [CGRect], grownBy edge: CGFloat = 0) -> CGPath? {
        guard !bars.isEmpty else { return nil }
        let path = UIBezierPath()
        for bar in bars { path.append(UIBezierPath(rect: bar.insetBy(dx: -edge, dy: -edge))) }
        // One fill for the whole path: where two bars meet, the edge is
        // drawn once and not twice as dark.
        path.usesEvenOddFillRule = false
        return path.cgPath
    }

    private func drawCorners() {
        let limits = self.limits
        let own = selected.map { TouchLayoutEditorMarks.corners(of: $0, in: limits) } ?? []
        let others = overlapped.flatMap { TouchLayoutEditorMarks.corners(of: $0, in: limits) }
        still {
            cornerLayer.path = Self.path(of: own)
            cornerEdgeLayer.path = Self.path(of: own, grownBy: TouchLayoutEditorMarks.edge)
            overlappedLayer.path = Self.path(of: others)
            overlappedEdgeLayer.path = Self.path(of: others, grownBy: TouchLayoutEditorMarks.edge)
        }
    }

    private func drawSquares() {
        still {
            defaultSizeLayer.path = defaultSize.map { UIBezierPath(rect: $0).cgPath }
            startLayer.path = start.map { UIBezierPath(rect: $0).cgPath }
        }
    }

    private func drawGuides() {
        let path = UIBezierPath()
        for guide in guides {
            path.move(to: guide.from)
            path.addLine(to: guide.to)
        }
        still {
            guideLayer.path = guides.isEmpty ? nil : path.cgPath
            guideEdgeLayer.path = guides.isEmpty ? nil : path.cgPath
        }
    }
}

/// The one handle on the selected control's corners: a white disc with a
/// two-headed arrow, pulled to resize the control about its own centre.
///
/// It takes no touches itself. The canvas owns every touch, and gives the
/// handle the ones within `TouchLayoutEditorMarks.handleReach` of its
/// centre. To VoiceOver it is the control's size: adjustable, a step at a
/// time.
final class TouchLayoutEditorHandle: UIView {
    static let identifier = "layoutEditorSizeHandle"

    private let arrow = UIImageView()

    /// Called with true for a step up and false for a step down.
    var onAdjust: ((Bool) -> Void)?

    /// A pulled handle loses its arrow.
    var isPulled = false { didSet { arrow.isHidden = isPulled } }

    /// The arrow points along the diagonal the handle is pulled on.
    var corner = TouchLayoutEditorMarks.Corner(isRight: false, isBottom: false) {
        didSet {
            let mirrored = corner.isRight != corner.isBottom
            arrow.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        }
    }

    init() {
        let side = TouchLayoutEditorMarks.handleDiameter
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        isUserInteractionEnabled = false
        backgroundColor = TouchLayoutEditorStyle.handle
        layer.cornerRadius = side / 2
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.6
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath

        arrow.image = UIImage(systemName: "arrow.up.left.and.arrow.down.right",
                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        arrow.tintColor = TouchLayoutEditorStyle.handleArrow
        arrow.contentMode = .center
        arrow.frame = bounds
        addSubview(arrow)

        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = "Size"
        accessibilityIdentifier = Self.identifier
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func accessibilityIncrement() { onAdjust?(true) }
    override func accessibilityDecrement() { onAdjust?(false) }
}
