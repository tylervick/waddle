import UIKit

/// One control's art on screen: `PixelControlArt`'s cached images as the
/// contents of three layers, centred on `root`'s own origin, so whoever
/// owns it only says where the centre is.
///
/// A held control is the same control pushed in: its disc darker, its glyph
/// two points lower and without its shadow. That is one change as the
/// finger lands and one as it lifts. Nothing fades, nothing is animated and
/// nothing moves while the control is held.
@MainActor
final class PixelControlLayers {
    /// The setting the art answers to. Nothing of it moves, so Reduce
    /// Motion has nothing to turn off.
    struct Accommodations: Equatable {
        var reduceTransparency = false

        @MainActor static func current() -> Accommodations {
            Accommodations(reduceTransparency: UIAccessibility.isReduceTransparencyEnabled)
        }
    }

    /// How far a held control's glyph drops, in points.
    static let pressDrop: CGFloat = 2

    let icon: PixelControlArt.Icon?
    private var diameter: CGFloat = 0
    private var iconDiameter: CGFloat = 0
    private var pixel: CGFloat = 2
    private var scale: CGFloat = 1

    let root = CALayer()
    // Back to front.
    let disc = CALayer()
    let pressedDisc = CALayer()
    let glyph = CALayer()

    var accommodations: Accommodations {
        didSet {
            guard accommodations != oldValue else { return }
            still { show(.disc(opaque: accommodations.reduceTransparency), in: disc) }
        }
    }

    init(icon: PixelControlArt.Icon?, accommodations: Accommodations) {
        self.icon = icon
        self.accommodations = accommodations
        still {
            // A disc is cells, scaled by whole numbers; the glyph is drawn
            // at the screen's scale and not scaled at all.
            for part in [disc, pressedDisc] {
                part.magnificationFilter = .nearest
                part.minificationFilter = .nearest
            }
            for part in [disc, pressedDisc, glyph] { root.addSublayer(part) }
            pressedDisc.opacity = 0
        }
    }

    /// Moving the art is placing it, never a glide.
    func place(at centre: CGPoint) {
        guard root.position != centre else { return }
        still { root.position = centre }
    }

    private func still(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    // MARK: Size

    /// The glyph is sized for `iconDiameter` and the disc for `diameter`:
    /// see `TouchOverlayLayout.iconDiameter(for:)`. `scale` is the screen's.
    func update(diameter: CGFloat, iconDiameter: CGFloat, pixel: CGFloat, scale: CGFloat) {
        guard icon != nil, diameter > 0, diameter != self.diameter || iconDiameter != self.iconDiameter
                || pixel != self.pixel || scale != self.scale else { return }
        func sameCells(_ one: CGFloat, _ other: CGFloat) -> Bool {
            PixelControlArt.radiusCells(diameter: one, pixel: pixel)
                == PixelControlArt.radiusCells(diameter: other, pixel: pixel)
        }
        let sameArt = self.diameter > 0 && pixel == self.pixel && scale == self.scale
            && sameCells(diameter, self.diameter) && sameCells(iconDiameter, self.iconDiameter)
        self.diameter = diameter
        self.iconDiameter = iconDiameter
        self.pixel = pixel
        self.scale = scale
        guard !sameArt else { return }
        still {
            show(.disc(opaque: accommodations.reduceTransparency), in: disc)
            showPress()
        }
    }

    private func show(_ piece: PixelControlArt.Piece, in layer: CALayer, down: CGFloat = 0) {
        guard let icon, diameter > 0 else { return }
        var diameter = diameter
        if case .icon = piece { diameter = iconDiameter }
        let sprite = PixelControlArt.sprite(piece, of: icon, diameter: diameter, pixel: pixel, scale: scale)
        layer.contents = sprite.image
        layer.bounds = CGRect(x: 0, y: 0, width: sprite.size, height: sprite.size)
        layer.position = CGPoint(x: 0, y: down)
    }

    /// The glyph as it is now, and the darker disc if the control is held.
    /// Its image is asked for when the control is first held; until then
    /// the layout editor's slider costs two small images a size.
    private func showPress() {
        show(.icon(shadowed: !isHeld), in: glyph, down: isHeld ? Self.pressDrop : 0)
        if isHeld { show(.pressedDisc, in: pressedDisc) }
        pressedDisc.opacity = isHeld ? 1 : 0
    }

    // MARK: Held

    var isHeld = false {
        didSet {
            guard isHeld != oldValue, icon != nil, diameter > 0 else { return }
            still { showPress() }
        }
    }
}
