import UIKit

/// The circular controls the overlay lays out. Raw values are the
/// accessibility identifiers `TouchOverlayView` assigns, so the view can map
/// its own buttons onto this table and UI tests keep addressing them by the
/// same names.
enum TouchOverlayControl: String, CaseIterable {
    case fire = "fireButton"
    case use = "useButton"
    case weaponPrev = "weaponPrevButton"
    case weaponNext = "weaponNextButton"
    case automap = "automapButton"
    case menu = "menuButton"

    /// Back to front: the order the session's overlay adds its buttons in,
    /// so where two overlap the later one is drawn on top and takes the
    /// touch. The layout editor stacks and hit-tests its own buttons in
    /// this order, so it shows and does what play will (review of #648).
    /// `TouchOverlayView` asserts its buttons match.
    static let drawOrder: [TouchOverlayControl] = [.fire, .use, .weaponPrev, .weaponNext, .automap, .menu]

    /// Drawn diameter at scale 1.0 — the sizes tuned on-device for the
    /// phone. FIRE is biggest because it is held down constantly.
    var baseDiameter: CGFloat {
        switch self {
        case .fire: return 84
        case .use: return 64
        case .weaponPrev, .weaponNext, .automap, .menu: return 48
        }
    }
}

/// Pure geometry for the in-game touch overlay: bounds in, control frames
/// out. No UIKit views, no SDL, no engine — same shape as `TouchStickModel`
/// and `KeyboardGate`, and testable the same way.
///
/// ## Why a scale factor at all
///
/// Every offset used to be a literal point value measured on a phone
/// (`x: b.maxX - inset.right - 160`), so the overlay was the same physical
/// size on a 13" iPad as on an iPhone: proportionally tiny, and jammed into
/// a corner on top of Doom's status bar. The predecessor this app replaces
/// solved it by authoring controls in a virtual 480x320 landscape space and
/// scaling into the real screen (`SetHudSpot`, DOOM-iOS `code/iphone/hud.c`),
/// which is the model reproduced here.
///
/// The one deliberate difference: the reference is *this* app's own shipped
/// phone geometry rather than that 480x320 space, so the reference device
/// resolves to exactly 1.0 and every base value below is literally the
/// already-device-tuned iPhone number. Nothing about the phone layout had to
/// move to make the iPad work.
struct TouchOverlayLayout {
    /// Safe-area dimensions of the tuning device (iPhone 17 Pro), from its
    /// CoreSimulator profile: 1206x2622 px at scale 3 = 402x874 pt. Read
    /// from `mainScreenWidth`/`mainScreenHeight`/`mainScreenScale`, not
    /// recalled — if this pair is ever wrong, every device including the
    /// phone silently lays out at the wrong size.
    static let referenceShortSide: CGFloat = 402
    static let referenceLongSide: CGFloat = 874

    /// Floor and ceiling on the scale. The floor matters for iPadOS
    /// "Windowed Apps" multitasking, where the window can be dragged far
    /// below any phone size; the ceiling keeps a hypothetical very large
    /// display from producing comically large controls.
    static let minScale: CGFloat = 0.5
    static let maxScale: CGFloat = 1.75

    /// Doom's status bar (ammo/health/face/armor) as a fraction of the
    /// picture's height: it is drawn 32 rows tall in a 200-row frame — 16%.
    /// The predecessor reserved a near-identical band (`BOTTOM = 320 - 44` =
    /// 13.75%, DOOM-iOS `hud.c:91`).
    ///
    /// Used two ways. Without a picture rect it is a fraction of the *short*
    /// side, reserved along the window's bottom edge: in landscape the game
    /// fills the window and that is the real bar, and it is the arrangement
    /// every phone layout was tuned against. With a picture rect
    /// (`WoofIOS_GetPictureRect`) it is the bottom 16% of the picture the
    /// engine is actually drawing, wherever in the window that is — see
    /// `statusBarBand`.
    static let statusBarFraction: CGFloat = 0.16

    /// Multiplier applied to every size and offset. 1.0 on the reference
    /// device, ~1.57 on a 13" iPad, ~1.38 on an 11" iPad, below 1.0 in a
    /// small iPadOS window.
    let scale: CGFloat

    /// How many points one pixel of the controls' discs covers (issue #712):
    /// 3 in a window with the room for it, which every full-screen iPad but
    /// the 768 by 1024 ones has, and 2 in anything smaller.
    /// One size for every disc, and a whole number of points, so it is a
    /// whole number of the screen's own pixels too. See `PixelControlArt`.
    ///
    /// From the whole window and not from `scale`, which leaves out the safe
    /// area: the layout editor keeps an iPad's status bar and a session
    /// hides it, so their scales differ by a few percent, and rounding those
    /// gave an upright iPad mini 2 in the editor and 3 in play.
    ///
    /// `roomyWindowRatio` is the middle of a gap between the two, measured
    /// as `scale` is but over the whole window: a 768 by 1024 iPad is at
    /// 1.17 and half of a 13" iPad at 1.18, and a 10.2" iPad is at 1.24.
    var pixelSize: CGFloat {
        let short = Swift.min(windowSize.width, windowSize.height)
        let long = Swift.max(windowSize.width, windowSize.height)
        let ratio = Swift.min(short / Self.referenceShortSide, long / Self.referenceLongSide)
        return ratio >= Self.roomyWindowRatio ? 3 : 2
    }

    private static let roomyWindowRatio: CGFloat = 1.21
    private let windowSize: CGSize

    /// `scale` as it would be with no status bar in the window: the same in
    /// the layout editor, which keeps the bar, as in a session, which hides
    /// it. For `iconDiameter(for:)`, not for placing anything.
    private let scaleWithoutStatusBar: CGFloat

    /// A bigger inset at the top is a phone's sensor housing, which is there
    /// with or without the bar. The bar alone is 20 to 32 pt, and the
    /// smallest housing's inset is 44.
    private static let tallestStatusBar: CGFloat = 40

    /// Movement/turn stick radius, scaled. 60 pt on the reference device.
    let stickRadius: CGFloat

    /// Radius of the knob drawn inside the stick base, scaled. 26 pt on the
    /// reference device.
    let knobRadius: CGFloat

    /// Height of the band kept clear along the window's bottom edge when
    /// the bar is assumed to be there: `statusBarFraction` of the short side.
    let statusBarReserve: CGFloat

    /// Where Doom's status bar is, in overlay coordinates: the bottom 16% of
    /// the picture when the layout was given one, and otherwise the
    /// window-bottom reserve. The bottom cluster's default frames never
    /// overlap it.
    let statusBarBand: CGRect

    /// The player's own positions (issue #115) and sizes (issue #647):
    /// per-control offsets from the default center and diameters, in
    /// reference points, applied by `frame(for:)` and clamped inside the
    /// window. `.none` is the shipped arrangement.
    let overrides: TouchOverlayLayoutOverrides

    private let usable: CGRect
    /// Where controls may be placed: the window less its safe area, or the
    /// part of that below the fold when the device stands half open. The
    /// layout editor pulls a dragged button to its middle (issue #679).
    var usableRect: CGRect { usable }
    private let topRowY: CGFloat
    private let bottomLimit: CGFloat

    /// The part of the window with room for a map outside the picture
    /// (issue #765), or nil where there is none. Standing half open it is the
    /// top of the lower half, from the top row down to where the bottom
    /// cluster's default places begin. Otherwise it is whatever lies between
    /// the top row and the picture, which is something only when the picture
    /// is centred in an upright window: wide, the picture starts at the top
    /// and there is no band. `MapStrip.rect` decides what, if anything, of it
    /// is drawn in.
    let mapStripBand: CGRect?

    /// - Parameters:
    ///   - pictureRect: the rect the engine is drawing the game into, in
    ///     overlay coordinates, when it is known. `nil` keeps the
    ///     window-bottom reserve and nothing else.
    ///   - controlsArea: the part of the window the controls must stay in,
    ///     when the device is standing half open (`HalfOpenSplit`, issue
    ///     #373): the half below the fold. `nil` is the whole window.
    init(bounds: CGRect, safeAreaInsets: UIEdgeInsets, hudReserve: CGFloat,
         overrides: TouchOverlayLayoutOverrides = .none, pictureRect: CGRect? = nil,
         controlsArea: CGRect? = nil) {
        let window = bounds.inset(by: safeAreaInsets)

        // Short/long rather than width/height: a rotation must not resize
        // the controls under the player's thumbs mid-session, and Doom on a
        // phone is played in both orientations.
        //
        // The whole window's sides, also when the controls are held to part
        // of it: folding half open must not resize them either, and Apple's
        // condition for that layout is that the controls stay the same.
        let short = min(window.width, window.height)

        // min() of the two ratios, not max() and not per-axis: the overlay
        // must fit the *tighter* dimension, and scaling each axis separately
        // would stretch round buttons into ellipses.
        let scale = Self.scale(of: window.size)

        // Where controls may be placed. Half open, that is the window from
        // the lower edge of the fold's band down: the top row stands there
        // instead of at the top of the window, and a position the player
        // saved is clamped there. The debug strip stays at the window's top,
        // so it only pushes the row down if it reaches that far.
        var usable = window
        var topRowY = window.minY + hudReserve
        if let area = controlsArea, area.minY > window.minY, area.minY < window.maxY {
            usable = CGRect(x: window.minX, y: area.minY,
                            width: window.width, height: window.maxY - area.minY)
            topRowY = Swift.max(topRowY, area.minY)
        }

        self.scale = scale
        self.windowSize = bounds.size
        var insets = safeAreaInsets
        if insets.top <= Self.tallestStatusBar { insets.top = 0 }
        self.scaleWithoutStatusBar = Self.scale(of: bounds.inset(by: insets).size)
        self.overrides = overrides
        self.usable = usable
        self.stickRadius = 60 * scale
        self.knobRadius = 26 * scale
        self.statusBarReserve = short * Self.statusBarFraction
        self.topRowY = topRowY

        let windowLimit = usable.maxY - statusBarReserve
        if let picture = pictureRect, picture.width > 0, picture.height > 0 {
            let bandHeight = picture.height * Self.statusBarFraction
            let band = CGRect(x: picture.minX, y: picture.maxY - bandHeight,
                              width: picture.width, height: bandHeight)
            self.statusBarBand = band
            self.bottomLimit = Self.bottomLimit(clearing: band, windowLimit: windowLimit,
                                                usable: usable, scale: scale)
        } else {
            self.statusBarBand = CGRect(x: usable.minX, y: windowLimit,
                                        width: usable.width, height: statusBarReserve)
            self.bottomLimit = windowLimit
        }

        let halfOpen = usable.minY > window.minY
        var bandBottom: CGFloat?
        if halfOpen {
            let clusterTop = bottomLimit - Self.bottomClusterBaseHeight * scale
            bandBottom = Swift.min(clusterTop, topRowY + MapStrip.maximumHeight + 2 * MapStrip.gap)
        } else if let picture = pictureRect, picture.width > 0, picture.height > 0,
                  Self.spansWidth(picture, of: bounds) {
            bandBottom = picture.minY
        }
        if let bandBottom, bandBottom > topRowY {
            self.mapStripBand = CGRect(x: usable.minX, y: topRowY,
                                       width: usable.width, height: bandBottom - topRowY)
        } else {
            self.mapStripBand = nil
        }
    }

    /// Whether a picture with room above it can be this window's picture.
    ///
    /// The picture rect is the engine's and reaches the overlay on a poll,
    /// while a turn lays the overlay out at once, so for a moment the layout
    /// holds the new window and the old picture. A picture that leaves room
    /// above itself is as wide as its window; one that is not was drawn for
    /// another shape of window, and a band measured from it would lie across
    /// the game.
    private static func spansWidth(_ picture: CGRect, of bounds: CGRect) -> Bool {
        abs(picture.minX - bounds.minX) < 1 && abs(picture.width - bounds.width) < 1
            && picture.maxY <= bounds.maxY + 1
    }

    private static func scale(of size: CGSize) -> CGFloat {
        let short = Swift.min(size.width, size.height)
        let long = Swift.max(size.width, size.height)
        let raw = Swift.min(short / referenceShortSide, long / referenceLongSide)
        return Swift.min(Swift.max(raw, minScale), maxScale)
    }

    /// Gap left between the picture's bottom edge and the cluster when the
    /// cluster moves below the picture, at scale 1.0.
    static let pictureClearance: CGFloat = 8

    /// How far the bottom cluster reaches above its limit line at scale 1.0:
    /// the weapon pair's centre (116) plus its radius (24).
    static let bottomClusterBaseHeight: CGFloat = 140

    /// The line FIRE and USE stand on, given where the status bar really is.
    ///
    /// The window-bottom line is kept whenever the cluster it produces is
    /// already clear of the bar. That is every phone in both orientations and
    /// any window the picture fills, so none of those layouts move: with a
    /// tall letterbox the cluster sits well below the picture, and with the
    /// picture filling the window the reserve is the bar.
    ///
    /// It is not clear in a letterboxed window close to square. An iPhone
    /// Duo's two portrait poses and an iPad in portrait put the picture's
    /// bottom edge inside the cluster, and the weapon pair lands on the bar
    /// (issue 351). Then the cluster goes wholly below the picture if the
    /// window has the room, which keeps it out of the game entirely, and
    /// otherwise wholly above the bar, over the 3D view, which is where it
    /// sits whenever the picture fills the window.
    private static func bottomLimit(clearing band: CGRect, windowLimit: CGFloat,
                                    usable: CGRect, scale: CGFloat) -> CGFloat {
        let collides = bottomCluster.contains { control in
            overlaps(clusterFrame(for: control, right: usable.maxX,
                                  bottomLimit: windowLimit, scale: scale), band)
        }
        guard collides else { return windowLimit }
        let below = band.maxY + (pictureClearance + bottomClusterBaseHeight) * scale
        return below <= usable.maxY ? below : band.minY
    }

    /// Overlap by more than a hundredth of a point. Rects that only share an
    /// edge do not count: FIRE stands exactly on the bar's top edge whenever
    /// the picture fills the window, and the two sides of that comparison
    /// are computed by different routes, so an exact test would call a
    /// rounding difference in the last bit a collision.
    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let slack: CGFloat = 0.01
        return a.minX < b.maxX - slack && b.minX < a.maxX - slack
            && a.minY < b.maxY - slack && b.minY < a.maxY - slack
    }

    /// The picture rect to assume before the engine reports one, and in the
    /// layout editor, which has no session: the window's own shape clamped
    /// to the aspects the engine renders (4:3 up to 3.6:1, `i_video.c`
    /// `CurrentAspectRatio`), fitted and centred as SDL's letterbox does.
    /// A live session can differ — its aspect is fixed when it starts — which
    /// is why the session asks the engine instead.
    static func predictedPictureRect(in bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return bounds }
        let aspect = Swift.min(Swift.max(bounds.width / bounds.height, 4.0 / 3.0), 3.6)
        var size = CGSize(width: bounds.width, height: bounds.width / aspect)
        if size.height > bounds.height {
            size = CGSize(width: bounds.height * aspect, height: bounds.height)
        }
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// The controls that stand on `bottomLimit`.
    private static let bottomCluster: [TouchOverlayControl] = [.fire, .use, .weaponPrev, .weaponNext]

    /// A bottom-cluster control's default frame for a given limit line.
    /// `defaultFrame(for:)` and the status-bar check both go through this, so
    /// the check measures the frames that would actually be drawn.
    private static func clusterFrame(for control: TouchOverlayControl, right: CGFloat,
                                     bottomLimit: CGFloat, scale s: CGFloat) -> CGRect {
        let center: CGPoint
        switch control {
        case .fire:
            // Sits on the reserve line: its own radius up from `bottomLimit`.
            center = CGPoint(x: right - 70 * s, y: bottomLimit - 42 * s)
        case .use:
            center = CGPoint(x: right - 160 * s, y: bottomLimit - 32 * s)
        case .weaponNext:
            center = CGPoint(x: right - 46 * s, y: bottomLimit - 116 * s)
        case .weaponPrev:
            center = CGPoint(x: right - 102 * s, y: bottomLimit - 116 * s)
        case .automap, .menu:
            preconditionFailure("\(control) is not in the bottom cluster")
        }
        let diameter = control.baseDiameter * s
        return CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2,
                      width: diameter, height: diameter)
    }

    /// Where `control` belongs, in overlay coordinates: its default frame,
    /// resized to the player's diameter and moved by the player's offset
    /// (each times `scale`) when there is one, and then clamped so the whole
    /// circle stays inside the usable rect and below the debug-HUD strip.
    /// The clamp is what lets a layout saved in landscape, or on an iPad,
    /// install in portrait or in a small iPadOS window without a button
    /// leaving the screen (issue #115's hard requirement, and issue #52's
    /// containment property extended to every position a user can persist).
    /// It is also what keeps a button made bigger where it stands, next to
    /// an edge, on the screen (issue #647). A control the player neither
    /// moved nor resized is returned as it is, unclamped, as before.
    func frame(for control: TouchOverlayControl) -> CGRect {
        let base = defaultFrame(for: control)
        let offset = overrides[control]
        guard offset != nil || overrides.diameter(for: control) != nil else { return base }
        let diameter = self.diameter(for: control)
        let wanted = CGPoint(x: base.midX + (offset?.x ?? 0) * scale,
                             y: base.midY + (offset?.y ?? 0) * scale)
        let center = clampedCenter(wanted, diameter: diameter)
        return CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2,
                      width: diameter, height: diameter)
    }

    /// How strongly `control` is drawn: the player's opacity, or 1, which
    /// is how every button was drawn before there was a choice (issue
    /// #702). It changes nothing about where a touch lands.
    func opacity(for control: TouchOverlayControl) -> CGFloat {
        overrides.opacity(for: control) ?? 1
    }

    /// The diameter `control` is drawn and hit at. Its default, `baseDiameter`
    /// times `scale`, unless the player resized it; then the player's
    /// diameter times `scale`, never under `minimumDiameter(for:)` and never
    /// more than the usable rect can hold, so the clamp always has
    /// somewhere to put it.
    func diameter(for control: TouchOverlayControl) -> CGFloat {
        guard let chosen = overrides.diameter(for: control) else {
            return control.baseDiameter * scale
        }
        let wanted = Swift.max(chosen * scale, minimumDiameter(for: control))
        let room = Swift.min(usable.width, usable.maxY - topRowY)
        return room > 0 ? Swift.min(wanted, room) : wanted
    }

    /// The diameter `control`'s glyph is sized for (`PixelControlArt`):
    /// `diameter(for:)`, but by `scaleWithoutStatusBar`, so that a control
    /// on an upright iPad has the same glyph in the editor as in play.
    func iconDiameter(for control: TouchOverlayControl) -> CGFloat {
        let base = control.baseDiameter * scaleWithoutStatusBar
        guard let chosen = overrides.diameter(for: control) else { return base }
        return Swift.max(chosen * scaleWithoutStatusBar,
                         Swift.min(TouchOverlayLayoutOverrides.diameterRange.lowerBound, base))
    }

    /// The smallest `control` is drawn, on screen: 44 pt, the smallest
    /// target Apple's guidelines call hittable, or its own default size
    /// here if that is already smaller.
    ///
    /// The second half is not a nicety. The scale is under 1 on every phone
    /// (0.89 on an iPhone 18 Pro upright), so MAP, MENU and the weapon
    /// buttons, 48 pt at the reference scale, are drawn at about 42.7 pt
    /// untouched. A flat 44 pt floor made the first move of their slider
    /// towards "smaller" draw them bigger (review of #648). With this floor
    /// a control that starts under 44 pt cannot be made smaller than it
    /// starts, and one that starts over it stops at 44.
    func minimumDiameter(for control: TouchOverlayControl) -> CGFloat {
        Swift.min(TouchOverlayLayoutOverrides.diameterRange.lowerBound, control.baseDiameter * scale)
    }

    /// The diameters a slider for `control` should offer here, in reference
    /// points: the ones that each draw a different size. Below the lower
    /// bound every stored diameter draws `minimumDiameter(for:)`; above the
    /// upper one every diameter draws the most the window holds. Both ends
    /// are whole reference points, so whole steps from the lower one reach
    /// the control's own default exactly. For a control that is drawn under
    /// 44 pt untouched, the lower bound is its default.
    func diameterRange(for control: TouchOverlayControl) -> ClosedRange<CGFloat> {
        let stored = TouchOverlayLayoutOverrides.diameterRange
        // Not `minimumDiameter / scale`: for a control whose default is the
        // floor that must come out as `baseDiameter` to the last bit.
        let floor = Swift.min((stored.lowerBound / scale).rounded(.up), control.baseDiameter)
        let lower = Swift.min(Swift.max(stored.lowerBound, floor), stored.upperBound)
        let room = Swift.min(usable.width, usable.maxY - topRowY)
        let upper = Swift.min(stored.upperBound, (room / scale).rounded(.down))
        return lower...Swift.max(lower, upper)
    }

    /// The size `control` is drawn at, in reference points: what the editor
    /// shows as its size and where its slider stands. The control's default
    /// when it has no stored size, and otherwise the stored size held to
    /// `diameterRange(for:)`, so a size saved on another device that this
    /// one draws at its floor reads as the floor and not as the number
    /// stored.
    func shownDiameter(for control: TouchOverlayControl) -> CGFloat {
        guard let chosen = overrides.diameter(for: control) else { return control.baseDiameter }
        let range = diameterRange(for: control)
        return Swift.min(Swift.max(chosen, range.lowerBound), range.upperBound)
    }

    /// The offset (reference points) that puts `control`'s center at
    /// `center`, already clamped: what the layout editor stores while a
    /// button is dragged, so the persisted position is the one the player
    /// saw and `frame(for:)` reproduces it exactly. Placing a control at its
    /// default center yields zero, so "dragged back" and "never moved" are
    /// the same stored state.
    func clampedOverrideOffset(placing control: TouchOverlayControl, at center: CGPoint) -> CGPoint {
        let base = defaultFrame(for: control)
        let clamped = clampedCenter(center, diameter: diameter(for: control))
        return CGPoint(x: (clamped.x - base.midX) / scale, y: (clamped.y - base.midY) / scale)
    }

    /// `center` moved the least distance that keeps a circle of `diameter`
    /// inside the usable rect and below the HUD reserve. A window too small
    /// for the circle centers it on that axis rather than inverting the range.
    private func clampedCenter(_ center: CGPoint, diameter: CGFloat) -> CGPoint {
        let r = diameter / 2
        func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            lo > hi ? (lo + hi) / 2 : Swift.min(Swift.max(v, lo), hi)
        }
        return CGPoint(x: clamp(center.x, usable.minX + r, usable.maxX - r),
                       y: clamp(center.y, topRowY + r, usable.maxY - r))
    }

    /// Where `control` belongs with nothing moved, in overlay coordinates.
    ///
    /// ## The arrangement
    ///
    /// Two clusters, plus two corners:
    ///
    /// - **Bottom right, in the thumb arc** — FIRE, USE inboard of it, and
    ///   the weapon-cycle pair stacked above FIRE. Weapon switching happens
    ///   mid-combat, so it has to be reachable without regripping. It used
    ///   to live in the two *top* corners, which on a 13" iPad is a
    ///   two-handed stretch across the whole screen.
    /// - **Bottom left** — the movement stick, which has no fixed frame: it
    ///   is drawn wherever the finger lands (`TouchOverlayView.drawStick`).
    /// - **Top corners** — MAP and MENU. Deliberately outside the thumb arc:
    ///   both pause the action, and reaching for them is not a cost during
    ///   play. This is also where the predecessor put them (DOOM-iOS
    ///   `hud.c` scheme 0: map at 24,24 and menu at 456,24 of 480x320).
    ///
    /// Offsets are the phone-tuned values multiplied by `scale`, so the
    /// clusters keep their shape and spacing at every size.
    func defaultFrame(for control: TouchOverlayControl) -> CGRect {
        let s = scale
        let center: CGPoint
        switch control {
        case .fire, .use, .weaponNext, .weaponPrev:
            return Self.clusterFrame(for: control, right: usable.maxX,
                                     bottomLimit: bottomLimit, scale: s)
        case .automap:
            center = CGPoint(x: usable.minX + 40 * s, y: topRowY + 32 * s)
        case .menu:
            center = CGPoint(x: usable.maxX - 40 * s, y: topRowY + 32 * s)
        }

        let diameter = control.baseDiameter * s
        return CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2,
                      width: diameter, height: diameter)
    }

    /// Diameter of the Yes/No prompt buttons at scale 1.0: USE's, since
    /// they answer the same kind of one-shot question USE confirms.
    static let promptButtonBaseDiameter: CGFloat = 64

    /// Where the Yes/No buttons go while the engine shows a Y/N prompt:
    /// side by side in the top band, centred between MAP and ≡, No on the
    /// left and Yes on the right as iOS orders them. The top band rather
    /// than the bottom one because USE's default centre is 160 pt in from
    /// the right edge, which in portrait is exactly where a centred bottom
    /// pair would sit. Not a `TouchOverlayControl`: they are transient, and
    /// the layout editor must not offer to move them.
    func promptButtonFrames() -> PromptButtonFrames {
        let s = scale
        let diameter = Self.promptButtonBaseDiameter * s
        let y = topRowY + 36 * s
        let mid = usable.midX
        func frame(centeredAt x: CGFloat) -> CGRect {
            CGRect(x: x - diameter / 2, y: y - diameter / 2, width: diameter, height: diameter)
        }
        return PromptButtonFrames(no: frame(centeredAt: mid - 40 * s),
                                  yes: frame(centeredAt: mid + 40 * s))
    }
}

/// The two prompt-button frames, in overlay coordinates.
struct PromptButtonFrames: Equatable {
    let no: CGRect
    let yes: CGRect
}
