import UIKit

/// One control's art on screen: `PixelControlArt`'s cached images as the
/// contents of a few layers, centred on `root`'s own origin, so whoever
/// owns it only says where the centre is.
///
/// Nothing is drawn while a control is held. The march and the burst are
/// discrete keyframes over images that exist already, and the press steps
/// in quarters, as a sprite would, instead of fading.
@MainActor
final class PixelControlLayers {
    /// The two settings the art answers to.
    struct Accommodations: Equatable {
        var reduceMotion = false
        var reduceTransparency = false

        @MainActor static func current() -> Accommodations {
            Accommodations(reduceMotion: UIAccessibility.isReduceMotionEnabled,
                           reduceTransparency: UIAccessibility.isReduceTransparencyEnabled)
        }
    }

    static let marchKey = "march"
    static let burstKey = "burst"
    static let stepsKey = "steps"
    static let marchFrame: CFTimeInterval = 1.0 / 12
    static let burstDuration: CFTimeInterval = 0.25

    private let icon: PixelControlArt.Icon?
    private var diameter: CGFloat = 0
    private var iconDiameter: CGFloat = 0
    private var pixel: CGFloat = 2
    private var steps = PixelPressSteps()
    private var heldSince: CFTimeInterval = 0

    let root = CALayer()
    // Back to front. `lit` is the icon held: one pixel lower, lit up.
    let shadow = CALayer()
    let heldDisc = CALayer()
    let burst = CALayer()
    let ring = CALayer()
    let idleIcon = CALayer()
    let litIcon = CALayer()
    private var parts: [CALayer] { [shadow, heldDisc, burst, ring, idleIcon, litIcon] }
    private var heldParts: [CALayer] { [heldDisc, ring, litIcon] }

    var accommodations: Accommodations {
        didSet {
            guard accommodations != oldValue else { return }
            still {
                show(.shadow(opaque: accommodations.reduceTransparency), in: shadow)
                if isHeld { startMoving() }
                if accommodations.reduceMotion { burst.removeAnimation(forKey: Self.burstKey) }
            }
        }
    }

    init(icon: PixelControlArt.Icon?, accommodations: Accommodations) {
        self.icon = icon
        self.accommodations = accommodations
        still {
            for part in parts {
                part.magnificationFilter = .nearest
                part.minificationFilter = .nearest
                root.addSublayer(part)
            }
            for part in heldParts + [burst] { part.opacity = 0 }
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

    /// The icon is chosen for `iconDiameter` and everything round it is
    /// drawn for `diameter`: see `TouchOverlayLayout.iconDiameter(for:)`.
    func update(diameter: CGFloat, iconDiameter: CGFloat, pixel: CGFloat) {
        guard let icon, diameter > 0, diameter != self.diameter || iconDiameter != self.iconDiameter
                || pixel != self.pixel else { return }
        func sameCells(_ one: CGFloat, _ other: CGFloat) -> Bool {
            PixelControlArt.radiusCells(diameter: one, pixel: pixel)
                == PixelControlArt.radiusCells(diameter: other, pixel: pixel)
        }
        let sameArt = self.diameter > 0 && pixel == self.pixel
            && sameCells(diameter, self.diameter) && sameCells(iconDiameter, self.iconDiameter)
        self.diameter = diameter
        self.iconDiameter = iconDiameter
        self.pixel = pixel
        guard !sameArt else { return }
        still {
            show(.shadow(opaque: accommodations.reduceTransparency), in: shadow)
            show(.icon(lit: false), in: idleIcon)
            // The rest is asked for when the control is first held; until
            // then the layout editor's slider costs two small images a size.
            if isHeld {
                showHeldArt(icon)
                startMoving()
            }
        }
    }

    private func show(_ piece: PixelControlArt.Piece, in layer: CALayer, down: CGFloat = 0) {
        guard let icon, diameter > 0 else { return }
        var diameter = diameter
        if case .icon = piece { diameter = iconDiameter }
        let sprite = PixelControlArt.sprite(piece, of: icon, diameter: diameter, pixel: pixel)
        layer.contents = sprite.image
        layer.bounds = CGRect(x: 0, y: 0, width: sprite.size, height: sprite.size)
        layer.position = CGPoint(x: 0, y: down)
    }

    private func showHeldArt(_ icon: PixelControlArt.Icon) {
        show(.heldDisc, in: heldDisc)
        show(.icon(lit: true), in: litIcon, down: pixel)
        show(.ring(phase: 0), in: ring)
        show(.burst(step: 0), in: burst)
    }

    // MARK: Held

    var isHeld = false {
        didSet {
            guard isHeld != oldValue, let icon, diameter > 0 else { return }
            let now = CACurrentMediaTime()
            let levels = steps.turn(held: isHeld, at: now)
            still {
                if isHeld {
                    showHeldArt(icon)
                    heldSince = now
                    startMoving()
                } else if !accommodations.reduceMotion {
                    // Stops where it is and steps away.
                    let phase = Int((now - heldSince) / Self.marchFrame) % PixelControlArt.ringPhases
                    show(.ring(phase: phase), in: ring)
                    ring.removeAnimation(forKey: Self.marchKey)
                }
                step(through: levels)
            }
        }
    }

    /// Sets every part to where the press ends up and plays the quarters it
    /// passes through on the way there.
    private func step(through levels: [Int]) {
        let duration = Double(levels.count) * PixelPressSteps.duration(held: isHeld)
        func set(_ part: CALayer, _ opacity: (Int) -> Float) {
            part.opacity = opacity(isHeld ? PixelPressSteps.full : 0)
            let change = CAKeyframeAnimation(keyPath: "opacity")
            change.values = levels.map(opacity)
            change.keyTimes = Self.even(levels.count)
            change.calculationMode = .discrete
            change.duration = duration
            part.add(change, forKey: Self.stepsKey)
        }
        func share(_ level: Int) -> Float { Float(level) / Float(PixelPressSteps.full) }
        set(shadow) { 1 - share($0) }
        set(heldDisc, share)
        set(ring, share)
        // The icon is one or the other, and drops at the halfway step.
        set(idleIcon) { share($0) < 0.5 ? 1 : 0 }
        set(litIcon) { share($0) < 0.5 ? 0 : 1 }
    }

    /// The march and, when the press is new, the burst. Neither under
    /// Reduce Motion: the ring then stands in one phase.
    private func startMoving() {
        guard let icon else { return }
        ring.removeAnimation(forKey: Self.marchKey)
        guard !accommodations.reduceMotion else {
            burst.removeAnimation(forKey: Self.burstKey)
            return
        }
        func images(_ pieces: [PixelControlArt.Piece]) -> [CGImage] {
            pieces.map { PixelControlArt.sprite($0, of: icon, diameter: diameter, pixel: pixel).image }
        }
        let march = Self.frames(images((0..<PixelControlArt.ringPhases).map { .ring(phase: $0) }),
                                duration: Self.marchFrame * Double(PixelControlArt.ringPhases))
        march.repeatCount = .infinity
        ring.add(march, forKey: Self.marchKey)

        guard CACurrentMediaTime() - heldSince < Self.marchFrame else { return }
        let blocks = Self.frames(images((0..<PixelControlArt.burstSteps).map { .burst(step: $0) }),
                                 duration: Self.burstDuration)
        // The layer itself is invisible; it is shown for as long as this runs.
        let shown = CABasicAnimation(keyPath: "opacity")
        (shown.fromValue, shown.toValue) = (1, 1)
        shown.duration = Self.burstDuration
        let group = CAAnimationGroup()
        group.animations = [blocks, shown]
        group.duration = Self.burstDuration
        burst.add(group, forKey: Self.burstKey)
    }

    private static func frames(_ images: [CGImage], duration: CFTimeInterval) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = images
        animation.keyTimes = even(images.count)
        animation.calculationMode = .discrete
        animation.duration = duration
        return animation
    }

    /// A discrete animation takes one key time more than it has values: each
    /// value is shown from its own to the next.
    private static func even(_ count: Int) -> [NSNumber] {
        (0...count).map { NSNumber(value: Double($0) / Double(count)) }
    }
}

/// A press in quarters: which fixed steps a control passes through going
/// down and coming up, from wherever the last turn had got to.
struct PixelPressSteps {
    /// All the way down.
    static let full = 4

    /// How long each step is shown. Down is a frame at 60 Hz, so a press is
    /// complete before a tap is over; up is slower, to be seen.
    static func duration(held: Bool) -> TimeInterval { held ? 1.0 / 60 : 2.0 / 60 }

    private var from = 0
    private var held = false
    private var turnedAt: TimeInterval = -.infinity

    func level(at time: TimeInterval) -> Int {
        let taken = (time - turnedAt) / Self.duration(held: held)
        // The first step is taken as the finger lands or lifts.
        let steps = taken >= Double(Self.full) ? Self.full : 1 + Int(max(0, taken))
        return held ? min(Self.full, from + steps) : max(0, from - steps)
    }

    /// Turns round at `time` and returns the levels from there to the end.
    mutating func turn(held: Bool, at time: TimeInterval) -> [Int] {
        from = level(at: time)
        self.held = held
        turnedAt = time
        let levels = held ? Array(stride(from: from + 1, through: Self.full, by: 1))
            : Array(stride(from: from - 1, through: 0, by: -1))
        return levels.isEmpty ? [held ? Self.full : 0] : levels
    }
}
