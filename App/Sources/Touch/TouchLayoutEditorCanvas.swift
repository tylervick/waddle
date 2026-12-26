import UIKit

/// The drag-and-drop layout editor's canvas (issue #115): the six overlay
/// buttons, drawn with the same `OverlayButton` class and placed by the same
/// `TouchOverlayLayout` the session uses, over a dimmed still of the game
/// with the stick's and the view's touch areas marked
/// (`TouchLayoutEditorBackdrop`, issue #701). A drag that begins inside a button's circle moves
/// that button; the offset stored is the clamped one for where the button
/// ended up, so the persisted layout is the one the player saw.
///
/// Touching a button also selects it (issue #647): it keeps the yellow ring
/// it has while dragged, and the host offers a size for it. A touch that
/// begins and ends on empty space selects nothing.
///
/// The selected button carries nothing but its ring. Its size is the
/// host's to change, on the card it shows beside the button
/// (`TouchLayoutEditorCard`, issue #678). Two fingers anywhere on the
/// canvas pinch it too, within the same range
/// (`TouchOverlayLayout.diameterRange(for:)`): a shortcut that nothing on
/// screen mentions. While the selected button is another size than its
/// default a dashed ring shows the default one, and any button it lies
/// over is ringed in red.
///
/// Pure UIKit like `TouchOverlayView`, and hosted by `TouchLayoutEditorView`.
/// The buttons do not take touches here (`isUserInteractionEnabled = false`):
/// the canvas owns every drag, so the press-and-hold machinery of
/// `OverlayButton` never fires in the editor. `beginDrag`/`continueDrag`/
/// `endDrag` are everything one finger does, `beginPinch`/`continuePinch`/
/// `endPinch` everything two do, and `TouchLayoutEditorCanvasTests` drives
/// them without a `UITouch`.
final class TouchLayoutEditorCanvas: UIView {
    /// The editor's buttons are addressable under their own identifiers,
    /// distinct from the session overlay's, so a UI test can never confuse
    /// the two.
    static func identifier(for control: TouchOverlayControl) -> String {
        "layoutEditor.\(control.rawValue)"
    }

    /// What each control is called where a glyph will not do: the size
    /// control's menu and what VoiceOver reads for it.
    static let names: [TouchOverlayControl: String] = [
        .fire: "Fire", .use: "Use", .weaponPrev: "Previous weapon", .weaponNext: "Next weapon",
        .automap: "Map", .menu: "Menu",
    ]

    /// The glyphs `TouchOverlayView` draws, so the editor looks like the game.
    static let titles: [TouchOverlayControl: String] = [
        .fire: "FIRE", .use: "USE", .weaponPrev: "◀", .weaponNext: "▶", .automap: "MAP", .menu: "≡",
    ]

    /// The working copy: the player's three layouts (issue #677), of which
    /// the canvas draws and edits the one for the shape of its own bounds
    /// (`shape`). Setting it (Undo, Reset, a copy from another layout)
    /// relays out immediately.
    var layouts: TouchOverlayLayoutSet {
        didSet { if layouts != oldValue { setNeedsLayout() } }
    }

    /// Which of the three is on screen. Never Tabletop: the editor has no
    /// half-open pose of its own, and editing that layout is issue #681.
    /// From the bounds alone, as the session takes it: the canvas fills
    /// the window as the overlay does, and the two have different safe areas.
    var shape: TouchLayoutShape {
        TouchLayoutShape(bounds: bounds)
    }

    /// Called when a layout pass finds the canvas in another shape than
    /// the last one did, which is a turn, and once for the first.
    var onShape: ((TouchLayoutShape) -> Void)?
    private var reportedShape: TouchLayoutShape?

    /// The layout on screen. A write goes to that one of the three and to
    /// no other.
    var overrides: TouchOverlayLayoutOverrides {
        get { layouts[shape] }
        set { layouts[shape] = newValue }
    }

    /// Called once per movement of a drag or a pinch with the
    /// updated table of the layout on screen, so the host can keep its own
    /// copy current (and save it on Done).
    var onChange: ((TouchOverlayLayoutOverrides) -> Void)?

    /// Called when a gesture that took hold of a button ends, so the host
    /// knows where one step to undo stops (issue #676): once per drag and
    /// per pinch, however many movements `onChange` reported.
    var onEnd: (() -> Void)?

    /// The control the size control is for, ringed in yellow. Set by a touch
    /// here or by the host (its menu, which is how VoiceOver chooses one).
    var selection: TouchOverlayControl? {
        didSet {
            guard selection != oldValue else { return }
            styleRings()
            placeGhost(in: layout)
            showOrHideAreas()
        }
    }

    /// Called when a touch here changes `selection`, and not when the host
    /// sets it.
    var onSelect: ((TouchOverlayControl?) -> Void)?

    private var buttons: [TouchOverlayControl: OverlayButton] = [:]
    let backdrop = TouchLayoutEditorBackdrop()
    private let ghost = CAShapeLayer()

    // MARK: Lining up (issue #679)

    /// The lines the dragged button has been pulled onto, while it is.
    private(set) var guides: [TouchLayoutSnap.Guide] = [] {
        didSet { if guides != oldValue { drawGuides() } }
    }
    private let guideLayer = CAShapeLayer()
    /// Names what the dragged button lines up with, over it.
    let snapLabel = UILabel()
    /// The dashed ring where the dragged button was when the drag began.
    private let startRing = CAShapeLayer()
    var isShowingStartRing: Bool { !startRing.isHidden }
    var startRingFrame: CGRect? { startRing.path?.boundingBox }
    /// Played when a dragged button comes into a line it was not on. A
    /// light tap under the finger by default; the tests count them.
    var onTick: () -> Void = { UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7) }

    /// The scheme whose touch areas the backdrop shows: under one with no
    /// drag-to-turn there is no look area.
    var scheme: TouchControlScheme {
        didSet { if scheme != oldValue { setNeedsLayout() } }
    }

    /// How far a finger may wander before it is moving the button it is on.
    /// A tap is how a button is chosen, and a finger never taps on one
    /// point: without this a tap nudged the button by what the finger
    /// rolled and left a step to undo.
    static let moveSlop: CGFloat = 5

    /// Called with true when a finger takes hold of a button that was not
    /// the selected one, or starts to move one that was, and with false
    /// when that finger is done: whatever the host shows beside the
    /// button is in the way until then.
    var onHold: ((Bool) -> Void)?
    private var isHolding = false {
        didSet { if isHolding != oldValue { onHold?(isHolding) } }
    }

    /// The button one finger is on: where in it the finger landed (finger
    /// minus centre), so that the button follows the finger without jumping
    /// to it, and where on the canvas, until it has gone `moveSlop`.
    private struct Drag {
        let control: TouchOverlayControl
        let grab: CGPoint
        let landed: CGPoint
        var isMoving = false
    }

    private var drag: Drag?
    /// The pinch under way: the fingers' distance and the button's diameter
    /// (reference points) when the second finger went down.
    private var pinch: (control: TouchOverlayControl, distance: CGFloat, diameter: CGFloat)?
    /// A finger is down on empty space. It selects nothing when it lifts,
    /// unless a second finger joins it first: a pinch is made anywhere, and
    /// its first finger must not take away what it is about to resize.
    private var touchedEmptySpace = false
    /// The fingers on the canvas in the order they landed, two at most.
    private var fingers: [UITouch] = []

    /// A canvas whose three layouts are all `overrides`, so that it shows
    /// that one whatever shape it is given.
    convenience init(overrides: TouchOverlayLayoutOverrides) {
        self.init(layouts: TouchOverlayLayoutSet(all: overrides))
    }

    init(layouts: TouchOverlayLayoutSet, scheme: TouchControlScheme = .current()) {
        self.layouts = layouts
        self.scheme = scheme
        super.init(frame: .zero)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "touchLayoutEditor"

        addSubview(backdrop)

        // Stacked as the session stacks them, and left that way: a dragged
        // button is not brought to the front, because in play it will not be.
        for control in TouchOverlayControl.drawOrder {
            let button = OverlayButton(title: Self.titles[control] ?? control.rawValue,
                                       size: control.baseDiameter) { _ in }
            button.isUserInteractionEnabled = false // the canvas owns the drag
            button.accessibilityIdentifier = Self.identifier(for: control)
            // In play VoiceOver hands touches on a button straight through
            // (`OverlayButton`). Here a double tap chooses the button, as
            // it does any other, and the card is where it is then changed.
            button.accessibilityTraits = .button
            button.accessibilityLabel = Self.names[control]
            button.layer.borderWidth = 2
            buttons[control] = button
            addSubview(button)
        }

        ghost.fillColor = nil
        ghost.strokeColor = TouchLayoutEditorStyle.ghostRing.cgColor
        ghost.lineWidth = 1.5
        ghost.lineDashPattern = TouchLayoutEditorStyle.ghostDashes
        ghost.isHidden = true
        layer.addSublayer(ghost)

        startRing.fillColor = nil
        startRing.strokeColor = TouchLayoutEditorStyle.startRing.cgColor
        startRing.lineWidth = 1.5
        startRing.lineDashPattern = TouchLayoutEditorStyle.ghostDashes
        startRing.isHidden = true
        layer.addSublayer(startRing)
        guideLayer.strokeColor = TouchLayoutEditorStyle.guide.cgColor
        guideLayer.lineWidth = 1
        guideLayer.fillColor = nil
        layer.addSublayer(guideLayer)
        snapLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        snapLabel.textColor = TouchLayoutEditorStyle.snapLabelText
        snapLabel.backgroundColor = TouchLayoutEditorStyle.snapLabelSurface
        snapLabel.textAlignment = .center
        snapLabel.layer.cornerRadius = 11
        snapLabel.layer.masksToBounds = true
        snapLabel.isHidden = true
        snapLabel.isUserInteractionEnabled = false
        snapLabel.isAccessibilityElement = false
        addSubview(snapLabel)
        observeHinge()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Called when the system says whether this device has a hinge, which is
    /// what makes it an iPhone Duo to the layouts menu.
    var onHinge: ((Bool) -> Void)?

    /// The API is iOS 27.1's. On anything older there is no hinge.
    private func observeHinge() {
        guard #available(iOS 27.1, *) else { return }
        addInteraction(UIHingeInteraction { [weak self] _, update in
            self?.onHinge?(update.hinge != nil)
        })
    }

    /// Live geometry for the current bounds, as the session computes it (no
    /// debug-HUD reserve: the editor has no strip). There is no engine here
    /// to ask where the picture is, so the editor uses the layout's own
    /// prediction, which is also what a session starts from.
    private var layout: TouchOverlayLayout {
        TouchOverlayLayout(bounds: bounds, safeAreaInsets: safeAreaInsets, hudReserve: 0,
                           overrides: overrides,
                           pictureRect: TouchOverlayLayout.predictedPictureRect(in: bounds))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Not before there are bounds: an editor put up again after a turn
        // is first laid out with no size, which reads as upright.
        let shape = self.shape
        if !bounds.isEmpty, shape != reportedShape {
            // A gesture under way belongs to the layout it began in: it
            // ends there, as its own step, before the host hears of the
            // new shape. Its grab point and starting size are the old
            // shape's, and would be written into the new one's table.
            // The fingers still down hold nothing, as after a pinch.
            if reportedShape != nil { endGesture() }
            reportedShape = shape
            onShape?(shape)
        }
        let layout = self.layout
        // Where the picture will be drawn, not the window: in a letterboxed
        // window those are different places (issue #351), and the still's
        // status bar is then where the layout says the bar is.
        backdrop.frame = bounds
        let areas = TouchLayoutEditorBackdrop.areas(bounds: bounds, safeAreaInsets: safeAreaInsets,
                                                    layout: layout, scheme: scheme)
        backdrop.place(picture: TouchOverlayLayout.predictedPictureRect(in: bounds),
                       stick: areas.stick, look: areas.look)
        showOrHideAreas()
        for (control, button) in buttons {
            button.pixelSize = layout.pixelSize
            button.iconDiameter = layout.iconDiameter(for: control)
            button.frame = layout.frame(for: control)
            // The editor's own ring, on the circle the button is hit as. In
            // play there is none (issue #712).
            button.layer.cornerRadius = min(button.bounds.width, button.bounds.height) / 2
            // As faint as it will be in play (issue #702).
            button.alpha = layout.opacity(for: control)
        }
        styleRings()
        placeGhost(in: layout)
    }

    // MARK: Rings

    private static func circle(_ frame: CGRect, contains point: CGPoint) -> Bool {
        hypot(point.x - frame.midX, point.y - frame.midY) <= min(frame.width, frame.height) / 2
    }

    /// Whether the circles drawn in two frames share any area worth saying
    /// so: half a point, since default neighbours all but touch.
    static func circlesOverlap(_ a: CGRect, _ b: CGRect) -> Bool {
        guard a.width > 0, b.width > 0 else { return false }
        return hypot(a.midX - b.midX, a.midY - b.midY)
            < (min(a.width, a.height) + min(b.width, b.height)) / 2 - 0.5
    }

    /// The button drawn on top at `point`, if one is there.
    private func button(at point: CGPoint) -> TouchOverlayControl? {
        TouchOverlayControl.drawOrder.reversed().first { control in
            buttons[control].map { Self.circle($0.frame, contains: point) } ?? false
        }
    }

    /// The touch areas are shown while nothing is chosen and while a
    /// button is dragged, and are out of the way while the card is up.
    private func showOrHideAreas() {
        backdrop.areasHidden = selection != nil && drag?.isMoving != true
    }

    private func styleRings() {
        let chosen = selection.flatMap { buttons[$0]?.frame }
        for (control, button) in buttons {
            let color: UIColor
            if control == selection {
                color = TouchLayoutEditorStyle.selectedRing
            } else if let chosen, Self.circlesOverlap(chosen, button.frame) {
                color = TouchLayoutEditorStyle.overlappedRing
            } else {
                color = TouchLayoutEditorStyle.ring
            }
            button.layer.borderColor = color.cgColor
        }
        if selection == nil { ghost.isHidden = true }
    }

    /// The dashed ring: the selected button's default size, round where it
    /// stands, while it is another size.
    private func placeGhost(in layout: TouchOverlayLayout) {
        guard let selection, let frame = buttons[selection]?.frame else { return }
        let diameter = selection.baseDiameter * layout.scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ghost.isHidden = abs(diameter - frame.width) < 1
        ghost.path = UIBezierPath(ovalIn: CGRect(x: frame.midX - diameter / 2, y: frame.midY - diameter / 2,
                                                 width: diameter, height: diameter)).cgPath
        CATransaction.commit()
    }

    /// Where the editor currently shows `control`, in canvas coordinates.
    func frame(for control: TouchOverlayControl) -> CGRect {
        buttons[control]?.frame ?? .zero
    }

    // MARK: One finger

    /// Starts a drag if `point` is inside a button's drawn circle (the same
    /// inscribed-circle rule `OverlayButton.point(inside:)` applies in the
    /// session, so a square corner is a miss here too), and selects that
    /// button. Returns whether it did.
    ///
    /// Where buttons overlap, the one drawn on top takes the touch, as it
    /// does in play. It used to be whichever came first in `allCases`, which
    /// is the bottom one: FIRE enlarged where it stands reaches past the
    /// centre of the weapon button drawn over it, and a touch on that
    /// button dragged FIRE.
    @discardableResult
    func beginDrag(at point: CGPoint) -> Bool {
        guard drag == nil, pinch == nil else { return false }
        touchedEmptySpace = false
        guard let control = button(at: point), let frame = buttons[control]?.frame else {
            touchedEmptySpace = true
            return false
        }
        drag = Drag(control: control, grab: CGPoint(x: point.x - frame.midX, y: point.y - frame.midY),
                    landed: point)
        // Before the selection, so that the host never shows the card of a
        // button that is about to be dragged away from under it.
        if control != selection { isHolding = true }
        select(control)
        return true
    }

    private func select(_ control: TouchOverlayControl?) {
        guard control != selection else { return }
        selection = control
        onSelect?(control)
    }

    /// Moves the dragged button so the grab point stays under the finger,
    /// clamped into the window by the layout, and reports the new table.
    /// Nothing moves until the finger has gone `moveSlop`.
    func continueDrag(to point: CGPoint) {
        guard var held = drag else { return }
        if !held.isMoving {
            guard hypot(point.x - held.landed.x, point.y - held.landed.y) >= Self.moveSlop else { return }
            held.isMoving = true
            drag = held
            isHolding = true
            showOrHideAreas()
            if let frame = buttons[held.control]?.frame {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                startRing.path = UIBezierPath(ovalIn: frame).cgPath
                startRing.isHidden = false
                CATransaction.commit()
            }
        }
        let wanted = CGPoint(x: point.x - held.grab.x, y: point.y - held.grab.y)
        let layout = self.layout
        let others = buttons.filter { $0.key != held.control }.mapValues(\.frame)
        let snap = TouchLayoutSnap.snap(wanted: wanted, diameter: layout.diameter(for: held.control),
                                        others: others, usable: layout.usableRect,
                                        statusBar: layout.statusBarBand)
        overrides[held.control] = layout.clampedOverrideOffset(placing: held.control, at: snap.center)
        // What the session will draw, which the guides must agree with.
        let placed = self.layout.frame(for: held.control)
        let inForce = snap.guides.filter { guide in
            abs((guide.axis == .vertical ? placed.midX : placed.midY) - guide.position) < 0.01
        }
        if inForce.contains(where: { new in !guides.contains { $0.axis == new.axis && $0.position == new.position } }) {
            onTick()
        }
        guides = inForce
        showSnapLabel(over: placed)
        onChange?(overrides)
    }

    /// The guides across the whole canvas.
    private func drawGuides() {
        let path = UIBezierPath()
        for guide in guides {
            switch guide.axis {
            case .vertical:
                path.move(to: CGPoint(x: guide.position, y: bounds.minY))
                path.addLine(to: CGPoint(x: guide.position, y: bounds.maxY))
            case .horizontal:
                path.move(to: CGPoint(x: bounds.minX, y: guide.position))
                path.addLine(to: CGPoint(x: bounds.maxX, y: guide.position))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guideLayer.path = guides.isEmpty ? nil : path.cgPath
        CATransaction.commit()
    }

    /// The label over the dragged button, or under it where there is no
    /// room above, kept inside the canvas.
    private func showSnapLabel(over frame: CGRect) {
        guard let text = TouchLayoutSnap.label(for: guides, titles: Self.titles) else {
            snapLabel.isHidden = true
            return
        }
        snapLabel.text = text
        let size = snapLabel.sizeThatFits(CGSize(width: bounds.width - 16, height: 40))
        let width = min(size.width + 20, bounds.width - 8), height: CGFloat = 22
        let safe = bounds.inset(by: safeAreaInsets)
        var y = frame.minY - 8 - height
        if y < safe.minY { y = frame.maxY + 8 }
        let x = min(max(frame.midX - width / 2, safe.minX + 4), safe.maxX - 4 - width)
        snapLabel.frame = CGRect(x: x, y: min(y, bounds.maxY - height), width: width, height: height)
        snapLabel.isHidden = false
        bringSubviewToFront(snapLabel)
    }

    /// The finger lifted. A button it held keeps its ring: it is still the
    /// selected one. A finger that was on empty space selects nothing.
    func endDrag() {
        if touchedEmptySpace {
            touchedEmptySpace = false
            select(nil)
        }
        guard drag != nil else { return }
        drag = nil
        guides = []
        snapLabel.isHidden = true
        startRing.isHidden = true
        showOrHideAreas()
        onEnd?()
        isHolding = false
    }

    /// Ends whatever the fingers are doing, where it is, without the
    /// selection changing: a finger on empty space is forgotten too.
    private func endGesture() {
        touchedEmptySpace = false
        endPinch()
        endDrag()
    }

    /// Gives `control` the nearest size to `diameter` (reference points)
    /// that the slider could: a whole number inside the layout's range for
    /// it in this window. Its place is not touched. The layout's clamp is
    /// what keeps a button grown next to an edge on the screen.
    private func setDiameter(_ diameter: CGFloat, for control: TouchOverlayControl,
                             in layout: TouchOverlayLayout) {
        guard diameter.isFinite else { return }
        let range = layout.diameterRange(for: control)
        overrides.setDiameter(min(max(diameter.rounded(), range.lowerBound), range.upperBound),
                              for: control)
    }

    // MARK: Two fingers

    /// A second finger landed: the two are at `first` and `second`. Whatever
    /// the first was doing ends where it is, as a gesture of its own, and
    /// with a button selected the two now pinch it. With nothing selected
    /// they do nothing. Returns whether a pinch began.
    @discardableResult
    func beginPinch(_ first: CGPoint, _ second: CGPoint) -> Bool {
        guard pinch == nil else { return false }
        touchedEmptySpace = false
        endDrag()
        return startPinch(first, second)
    }

    /// Two fingers landed at once, at `first` and `second`: there was no
    /// first finger to have selected anything, and which of the two UIKit
    /// lists first means nothing, so what they pinch is worked out from
    /// where both are.
    ///
    /// The selected button, if either finger is on it or both are on empty
    /// space. Otherwise the button under a finger,
    /// which is selected; with a button under each, the one whose finger is
    /// nearer its centre. With nothing selected and both on empty space,
    /// nothing. Returns whether a pinch began.
    @discardableResult
    func beginPinch(landingTogether first: CGPoint, _ second: CGPoint) -> Bool {
        guard drag == nil, pinch == nil else { return false }
        touchedEmptySpace = false
        let layout = self.layout
        let points = [first, second]
        let under = points.map(button(at:))
        let onSelection = selection.map { selection in
            points.contains { Self.circle(layout.frame(for: selection), contains: $0) }
        } ?? false
        if !onSelection {
            let nearest = zip(points, under).compactMap { point, control -> (TouchOverlayControl, CGFloat)? in
                guard let control, let frame = buttons[control]?.frame else { return nil }
                return (control, hypot(point.x - frame.midX, point.y - frame.midY))
            }.min { $0.1 < $1.1 }
            if let nearest { select(nearest.0) }
        }
        return startPinch(first, second)
    }

    private func startPinch(_ first: CGPoint, _ second: CGPoint) -> Bool {
        guard let selection else { return false }
        // Two fingers on one spot are no distance to take a ratio of.
        let distance = max(hypot(second.x - first.x, second.y - first.y), 1)
        pinch = (selection, distance, layout.shownDiameter(for: selection))
        return true
    }

    /// The fingers moved: the button's diameter is the one it had when the
    /// pinch began, times how far apart they are now over how far apart
    /// they were then.
    func continuePinch(_ first: CGPoint, _ second: CGPoint) {
        guard let pinch else { return }
        let distance = hypot(second.x - first.x, second.y - first.y)
        setDiameter(pinch.diameter * distance / pinch.distance, for: pinch.control, in: layout)
        onChange?(overrides)
    }

    /// One of the two lifted. The one still down holds nothing: it does not
    /// go on to move the button.
    func endPinch() {
        guard pinch != nil else { return }
        pinch = nil
        onEnd?()
    }

    // MARK: Touches

    /// Third and later fingers are not followed. Fingers that land in one
    /// event are taken in the order of where they are, left to right, and
    /// not in the order a `Set` happens to give them.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let landing = touches.filter { !fingers.contains($0) }
            .map { (touch: $0, at: $0.location(in: self)) }
            .sorted { ($0.at.x, $0.at.y) < ($1.at.x, $1.at.y) }
        if fingers.isEmpty, landing.count >= 2 {
            fingers = landing.prefix(2).map(\.touch)
            beginPinch(landingTogether: landing[0].at, landing[1].at)
            return
        }
        for (touch, point) in landing {
            switch fingers.count {
            case 0:
                fingers.append(touch)
                beginDrag(at: point)
            case 1:
                fingers.append(touch)
                beginPinch(fingers[0].location(in: self), point)
            default:
                break
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard fingers.contains(where: touches.contains) else { return }
        if fingers.count == 2 {
            continuePinch(fingers[0].location(in: self), fingers[1].location(in: self))
        } else if let finger = fingers.first {
            continueDrag(to: finger.location(in: self))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        let before = fingers.count
        fingers.removeAll(where: touches.contains)
        if before == 2, fingers.count < 2 { endPinch() }
        if before > 0, fingers.isEmpty { endDrag() }
    }
}
