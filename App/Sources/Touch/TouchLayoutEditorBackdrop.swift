import UIKit

/// What the layout editor's controls are arranged over (issue #701): a
/// dimmed still of a real game frame where the picture will be, and the two
/// parts of the screen a touch that misses every button goes to, outlined
/// and named.
///
/// The still is a Freedoom Phase 1 frame (E1M8, at the foot of a stairway,
/// with nobody and nothing dead in view), captured from the app with the
/// touch overlay hidden, so every pixel is the game's. Its licence is
/// Freedoom's, in `App/Resources/Licenses/FREEDOOM-BSD.txt`.
///
/// Takes no touches and is not read by VoiceOver: it is a picture to place
/// things on.
final class TouchLayoutEditorBackdrop: UIView {
    static let imageName = "LayoutEditorBackdrop"
    static let stickText = "Move: the stick appears under your thumb"
    static let lookText = "Look: drag to turn"

    /// The game's picture, clipped to where the session will draw it.
    let picture = UIView()
    let still = UIImageView()
    private let dim = UIView()
    let stickArea = TouchAreaView(text: TouchLayoutEditorBackdrop.stickText)
    let lookArea = TouchAreaView(text: TouchLayoutEditorBackdrop.lookText)

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        isAccessibilityElement = false

        picture.clipsToBounds = true
        picture.backgroundColor = .black
        addSubview(picture)
        still.image = UIImage(named: Self.imageName)
        still.contentMode = .scaleToFill
        picture.addSubview(still)
        dim.backgroundColor = UIColor.black.withAlphaComponent(TouchLayoutEditorStyle.backdropDim)
        picture.addSubview(dim)

        addSubview(stickArea)
        addSubview(lookArea)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The still's frame inside a picture rect of `size`: as tall as the
    /// rect, so that its status bar is the rect's bottom 16 percent as the
    /// game's is (`TouchOverlayLayout.statusBarFraction`), and centred
    /// across it. A rect wider than the still shows black at its sides, as
    /// the game would have more to show there; a narrower one cuts the
    /// still's sides, which is only more wall.
    static func stillFrame(imageSize: CGSize, in size: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return CGRect(origin: .zero, size: size) }
        let width = size.height * imageSize.width / imageSize.height
        return CGRect(x: (size.width - width) / 2, y: 0, width: width, height: size.height)
    }

    /// Where a touch that is on no button starts the stick and where it
    /// turns the view, in a window of `bounds`: the two sides of
    /// `TouchTrackRouter.stickColumnLimit`, inside the safe area, from below
    /// the top row of buttons where they stand by default to the bottom.
    /// No look area under a scheme without drag-to-turn: a touch there does
    /// nothing.
    static func areas(bounds: CGRect, safeAreaInsets: UIEdgeInsets, layout: TouchOverlayLayout,
                      scheme: TouchControlScheme) -> (stick: CGRect, look: CGRect?) {
        let split = TouchTrackRouter(overlayWidth: bounds.width, scheme: scheme, buttons: []).stickColumnLimit
        let safe = bounds.inset(by: safeAreaInsets)
        let gap: CGFloat = 4
        let top = min(max(layout.defaultFrame(for: .automap).maxY + 8, safe.minY + hintBottom + 8), safe.maxY)
        let height = max(safe.maxY - gap - top, 0)
        let stick = CGRect(x: safe.minX + gap, y: top, width: max(split - gap - (safe.minX + gap), 0), height: height)
        let look = CGRect(x: split + gap, y: top, width: max(safe.maxX - gap - (split + gap), 0), height: height)
        return (stick, scheme.usesDragTurn ? look : nil)
    }

    /// In play a touch above this line is a stick or a turn too, except
    /// around MAP and MENU (`TouchTrackRouter.route`). The outlines begin
    /// below it all the same, so that they do not run through MAP, MENU,
    /// the pill and the hint, which are all that is there in the editor:
    /// what they show is which side moves and which turns, not where a
    /// touch stops counting.
    /// Where the pill and the one line of hint under it end, from the top
    /// of the safe area, at the default text size: the areas begin below
    /// it, so that their outline does not run through the hint's words.
    static var hintBottom: CGFloat {
        let footnote = UIFont.preferredFont(forTextStyle: .footnote,
                                            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        return TouchLayoutEditorToolbar.topPadding + TouchLayoutEditorToolbar.height
            + TouchLayoutEditorView.hintSpacing + footnote.lineHeight.rounded(.up)
    }

    func place(picture rect: CGRect, stick: CGRect, look: CGRect?) {
        picture.frame = rect
        still.frame = Self.stillFrame(imageSize: still.image?.size ?? .zero, in: rect.size)
        dim.frame = picture.bounds
        stickArea.frame = stick
        lookArea.frame = look ?? .zero
        lookArea.isHidden = look == nil || areasHidden
    }

    /// Whether the two areas are out of sight: they are while a control is
    /// chosen and still, when what matters is the card beside it.
    var areasHidden = false {
        didSet {
            stickArea.isHidden = areasHidden
            lookArea.isHidden = areasHidden || lookArea.frame.isEmpty
        }
    }
}

/// One outlined touch area and its name, at the bottom of it.
final class TouchAreaView: UIView {
    let label = UILabel()
    private let outline = CAShapeLayer()

    init(text: String) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        outline.fillColor = nil
        outline.strokeColor = TouchLayoutEditorStyle.touchAreaStroke.cgColor
        outline.lineWidth = 1.5
        outline.lineDashPattern = TouchLayoutEditorStyle.touchAreaDashes
        layer.addSublayer(outline)
        label.text = text
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.shadowColor = UIColor.black.withAlphaComponent(0.6)
        label.shadowOffset = CGSize(width: 0, height: 1)
        label.textColor = TouchLayoutEditorStyle.touchAreaText
        label.textAlignment = .center
        // As many lines as it takes: Move's name is three in the narrow
        // column of a phone held upright.
        label.numberOfLines = 0
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        outline.frame = bounds
        outline.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 18).cgPath
        let width = max(bounds.width - 16, 0)
        let height = min(label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height,
                         bounds.height)
        label.frame = CGRect(x: 8, y: bounds.height - height - 10, width: width, height: height)
    }
}
