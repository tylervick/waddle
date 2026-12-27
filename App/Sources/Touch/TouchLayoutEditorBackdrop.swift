import UIKit

/// What the layout editor's controls are arranged over (issue #701): a
/// dimmed still of a real game frame where the picture will be, and
/// nothing else. The stick's and the view's touch areas were outlined and
/// named here until issue #746: two dashed boxes and two captions on a
/// screen whose job is six buttons.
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

    /// The game's picture, clipped to where the session will draw it.
    let picture = UIView()
    let still = UIImageView()
    private let dim = UIView()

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

    func place(picture rect: CGRect) {
        picture.frame = rect
        still.frame = Self.stillFrame(imageSize: still.image?.size ?? .zero, in: rect.size)
        dim.frame = picture.bounds
    }
}
