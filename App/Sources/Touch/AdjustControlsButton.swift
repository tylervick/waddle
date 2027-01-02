import SwiftUI
import UIKit

/// The one button that stands above Doom's menu in the player's own level:
/// Adjust Controls (issue #748). A capsule cut from the layout editor's
/// surface, with the system's sliders symbol and the words.
///
/// UIKit, and its own touches: it lives on the touch overlay in SDL's
/// window, where a gesture recognizer's action never runs
/// (docs/learnings/sdl-window-gesture-recognizers.md). It is a subview of the
/// overlay, so a touch on it is its own before the overlay routes anything
/// to the menu's rows, and a touch beside it is the overlay's as it always
/// was.
///
/// A press shows as a lighter surface, at once and with no motion. The
/// action runs when the finger lifts inside the capsule.
final class AdjustControlsButton: UIView {
    static let title = "Adjust Controls"
    static let identifier = "adjustControlsButton"
    static let symbol = "slider.horizontal.3"
    static let symbolSize: CGFloat = 18
    static let fontSize: CGFloat = 16
    private static let spacing: CGFloat = 8
    private static let sidePadding: CGFloat = 14

    /// The editor's surface (`TouchLayoutEditorStyle.surface`), and the
    /// same a little lighter while a finger is on the button.
    private static let surface = UIColor(TouchLayoutEditorStyle.surface)
    private static let pressedSurface = UIColor(red: 0.26, green: 0.26, blue: 0.275, alpha: 1)

    var onTap: (() -> Void)?

    private let symbolView = UIImageView()
    private let label = UILabel()
    private let row = UIStackView()
    private var isPressed = false {
        didSet {
            guard isPressed != oldValue else { return }
            backgroundColor = isPressed ? Self.pressedSurface : Self.surface
        }
    }

    init() {
        super.init(frame: CGRect(origin: .zero, size: AdjustControlsPlacement.buttonSize))
        isMultipleTouchEnabled = false
        backgroundColor = Self.surface
        layer.borderWidth = 1
        layer.borderColor = UIColor(TouchLayoutEditorStyle.surfaceEdge).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 6)

        symbolView.image = UIImage(
            systemName: Self.symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: Self.symbolSize, weight: .medium))
        symbolView.tintColor = .white
        symbolView.contentMode = .center
        symbolView.setContentHuggingPriority(.required, for: .horizontal)
        symbolView.setContentCompressionResistancePriority(.required, for: .horizontal)

        label.text = Self.title
        label.font = .systemFont(ofSize: Self.fontSize, weight: .semibold)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        // In a band narrower than the capsule the words get smaller before
        // they are cut short.
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7

        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Self.spacing
        row.isUserInteractionEnabled = false
        row.addArrangedSubview(symbolView)
        row.addArrangedSubview(label)
        addSubview(row)

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = Self.title
        accessibilityIdentifier = Self.identifier
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
        let room = bounds.insetBy(dx: Self.sidePadding, dy: 0)
        let fitted = row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let width = min(fitted.width, room.width)
        row.frame = CGRect(x: room.midX - width / 2, y: room.minY, width: width, height: room.height)
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        isPressed = true
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        isPressed = bounds.contains(touch.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let inside = touches.first.map { bounds.contains($0.location(in: self)) } ?? false
        isPressed = false
        if inside { onTap?() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        isPressed = false
    }

    /// VoiceOver's double tap and Switch Control's select.
    override func accessibilityActivate() -> Bool {
        guard onTap != nil, !isHidden else { return false }
        onTap?()
        return true
    }
}
