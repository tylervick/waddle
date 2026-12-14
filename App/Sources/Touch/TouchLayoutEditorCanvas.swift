import UIKit

/// The drag-and-drop layout editor's canvas (issue #115): the six overlay
/// buttons, drawn with the same `OverlayButton` class and placed by the same
/// `TouchOverlayLayout` the session uses, over a black field with Doom's
/// status-bar band marked. A drag that begins inside a button's circle moves
/// that button; the offset stored is the clamped one for where the button
/// ended up, so the persisted layout is the one the player saw.
///
/// Touching a button also selects it (issue #647): it keeps the yellow ring
/// it has while dragged, and the host offers a size for it. A touch that
/// begins and ends on empty space selects nothing.
///
/// The selected button is resized here as well as from the host's slider
/// (issue #678). It carries a yellow handle on its ring, on the side facing
/// the middle of the screen, and a drag that begins on the handle sets the
/// diameter to twice the finger's distance from the button's centre. Two
/// fingers anywhere on the canvas pinch it: the fingers need not be on the
/// button, which is what makes a pinch usable on a 48 pt one. Both keep to
/// `TouchOverlayLayout.diameterRange(for:)`, the range the slider offers.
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

    /// The working copy. Setting it (Reset, or the host restoring a saved
    /// table) relays out immediately.
    var overrides: TouchOverlayLayoutOverrides {
        didSet { if overrides != oldValue { setNeedsLayout() } }
    }

    /// Called once per movement of a drag, a handle drag or a pinch with the
    /// updated table, so the host can keep its own copy current (and save
    /// it on Done).
    var onChange: ((TouchOverlayLayoutOverrides) -> Void)?

    /// Called when a gesture that took hold of a button ends, so the host
    /// knows where one step to undo stops (issue #676): once per drag, per
    /// handle drag and per pinch, however many movements `onChange` reported.
    var onEnd: (() -> Void)?

    /// The control the size control is for, ringed in yellow. Set by a touch
    /// here or by the host (its menu, which is how VoiceOver chooses one).
    var selection: TouchOverlayControl? {
        didSet {
            guard selection != oldValue else { return }
            styleSelection()
            placeHandle()
        }
    }

    /// Called when a touch here changes `selection`, and not when the host
    /// sets it.
    var onSelect: ((TouchOverlayControl?) -> Void)?

    private var buttons: [TouchOverlayControl: OverlayButton] = [:]
    private let statusBarBand = UIView()
    private let statusBarLabel = UILabel()
    private let handle = UIView()

    /// The handle's diameter, and how far from its centre a touch still
    /// takes it: a 44 pt target round a 26 pt dot.
    static let handleDiameter: CGFloat = 26
    static let handleGrabRadius: CGFloat = 22
    /// The handle is not an accessibility element; this is for UI tests.
    static let handleIdentifier = "layoutEditor.resizeHandle"

    /// What one finger is doing.
    private enum Drag {
        /// Moving a button: where in it the finger landed (finger minus
        /// center), so the button follows the finger without jumping to it.
        case move(TouchOverlayControl, grab: CGPoint)
        /// Resizing a button by its handle, about the centre it was drawn
        /// at when the finger landed. Not the centre it is drawn at now: a
        /// button grown against an edge is pushed off it by the layout's
        /// clamp, and a size measured from a centre that the size moves
        /// would chase itself.
        case resize(TouchOverlayControl, center: CGPoint)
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

    init(overrides: TouchOverlayLayoutOverrides) {
        self.overrides = overrides
        super.init(frame: .zero)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "touchLayoutEditor"

        statusBarBand.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        statusBarBand.isUserInteractionEnabled = false
        addSubview(statusBarBand)
        statusBarLabel.text = "Doom status bar"
        statusBarLabel.font = .systemFont(ofSize: 11, weight: .medium)
        statusBarLabel.textColor = UIColor.white.withAlphaComponent(0.35)
        statusBarLabel.textAlignment = .center
        statusBarLabel.isUserInteractionEnabled = false
        statusBarBand.addSubview(statusBarLabel)

        // Stacked as the session stacks them, and left that way: a dragged
        // button is not brought to the front, because in play it will not be.
        for control in TouchOverlayControl.drawOrder {
            let button = OverlayButton(title: Self.titles[control] ?? control.rawValue,
                                       size: control.baseDiameter) { _ in }
            button.isUserInteractionEnabled = false // the canvas owns the drag
            button.accessibilityIdentifier = Self.identifier(for: control)
            buttons[control] = button
            addSubview(button)
        }

        // Above every button, whichever it belongs to: it is what a touch
        // there takes. Not an accessibility element (the menu and the
        // slider are how VoiceOver and Switch Control change a size), and
        // it takes no touches of its own: the canvas owns them all.
        handle.backgroundColor = .systemYellow
        handle.layer.cornerRadius = Self.handleDiameter / 2
        handle.layer.borderWidth = 2
        handle.layer.borderColor = UIColor.black.withAlphaComponent(0.55).cgColor
        handle.isUserInteractionEnabled = false
        handle.isAccessibilityElement = false
        handle.accessibilityIdentifier = Self.handleIdentifier
        handle.isHidden = true
        addSubview(handle)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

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
        let layout = self.layout
        // Where the bar will be drawn, not the window's bottom edge: in a
        // letterboxed window those are different places (issue #351).
        statusBarBand.frame = layout.statusBarBand
        statusBarLabel.frame = statusBarBand.bounds
        for (control, button) in buttons {
            button.frame = layout.frame(for: control)
        }
        placeHandle(in: layout)
    }

    // MARK: The handle

    /// Where the handle of a button drawn in `frame` belongs: on its circle,
    /// on the line from its centre towards `middle`. A button standing on
    /// the middle itself has no such line, and gets its handle at the top.
    static func handleCenter(on frame: CGRect, towards middle: CGPoint) -> CGPoint {
        let radius = min(frame.width, frame.height) / 2
        let dx = middle.x - frame.midX, dy = middle.y - frame.midY
        let length = hypot(dx, dy)
        guard length > 0.5 else { return CGPoint(x: frame.midX, y: frame.midY - radius) }
        return CGPoint(x: frame.midX + dx / length * radius, y: frame.midY + dy / length * radius)
    }

    /// The centre of the selected button's handle, in canvas coordinates:
    /// on the side of its ring that faces the middle of the usable rect, so
    /// it is never off an edge. Nil with nothing selected.
    var handleCenter: CGPoint? { handleCenter(in: layout) }

    private func handleCenter(in layout: TouchOverlayLayout) -> CGPoint? {
        guard let selection else { return nil }
        let usable = layout.usableRect
        return Self.handleCenter(on: layout.frame(for: selection),
                                 towards: CGPoint(x: usable.midX, y: usable.midY))
    }

    private func placeHandle(in layout: TouchOverlayLayout? = nil) {
        guard let center = handleCenter(in: layout ?? self.layout) else {
            handle.isHidden = true
            return
        }
        handle.isHidden = false
        handle.bounds = CGRect(x: 0, y: 0, width: Self.handleDiameter, height: Self.handleDiameter)
        handle.center = center
    }

    /// Where the editor currently shows `control`, in canvas coordinates.
    func frame(for control: TouchOverlayControl) -> CGRect {
        buttons[control]?.frame ?? .zero
    }

    // MARK: One finger

    /// A finger landed at `point`. Within `handleGrabRadius` of the selected
    /// button's handle it takes the handle, whatever button is underneath.
    /// Otherwise, inside a button's drawn circle (the same inscribed-circle
    /// rule `OverlayButton.point(inside:)` applies in the session, so a
    /// square corner is a miss here too) it takes and selects that button.
    /// Returns whether it took either.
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
        if let selection, let handle = handleCenter,
           hypot(point.x - handle.x, point.y - handle.y) <= Self.handleGrabRadius {
            let frame = layout.frame(for: selection)
            drag = .resize(selection, center: CGPoint(x: frame.midX, y: frame.midY))
            return true
        }
        for control in TouchOverlayControl.drawOrder.reversed() {
            guard let button = buttons[control] else { continue }
            let frame = button.frame
            let radius = min(frame.width, frame.height) / 2
            let dx = point.x - frame.midX, dy = point.y - frame.midY
            if dx * dx + dy * dy <= radius * radius {
                drag = .move(control, grab: CGPoint(x: dx, y: dy))
                select(control)
                return true
            }
        }
        touchedEmptySpace = true
        return false
    }

    private func select(_ control: TouchOverlayControl?) {
        guard control != selection else { return }
        selection = control
        onSelect?(control)
    }

    private func styleSelection() {
        for (control, button) in buttons {
            button.layer.borderColor = control == selection
                ? UIColor.systemYellow.cgColor
                : UIColor.white.withAlphaComponent(0.35).cgColor
        }
    }

    /// The finger moved to `point`. A button being moved keeps its grab
    /// point under the finger, clamped into the window by the layout. One
    /// held by its handle keeps its centre and takes twice the finger's
    /// distance from it as its diameter. Either way the new table is
    /// reported.
    func continueDrag(to point: CGPoint) {
        switch drag {
        case let .move(control, grab):
            let center = CGPoint(x: point.x - grab.x, y: point.y - grab.y)
            overrides[control] = layout.clampedOverrideOffset(placing: control, at: center)
        case let .resize(control, center):
            let layout = self.layout
            let drawn = 2 * hypot(point.x - center.x, point.y - center.y)
            setDiameter(drawn / layout.scale, for: control, in: layout)
        case nil:
            return
        }
        onChange?(overrides)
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
        onEnd?()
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

    /// Third and later fingers are not followed.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            switch fingers.count {
            case 0:
                fingers.append(touch)
                beginDrag(at: touch.location(in: self))
            case 1:
                fingers.append(touch)
                beginPinch(fingers[0].location(in: self), touch.location(in: self))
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
