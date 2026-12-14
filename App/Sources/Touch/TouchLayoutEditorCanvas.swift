import UIKit

/// The drag-and-drop layout editor's canvas (issue #115): the six overlay
/// buttons, drawn with the same `OverlayButton` class and placed by the same
/// `TouchOverlayLayout` the session uses, over a black field with Doom's
/// status-bar band marked. A drag that begins inside a button's circle moves
/// that button; the offset stored is the clamped one for where the button
/// ended up, so the persisted layout is the one the player saw.
///
/// Touching a button also selects it (issue #647): it keeps the yellow ring
/// it has while dragged, and the host offers a size for it. Touching empty
/// space selects nothing. The canvas draws whatever size the table holds;
/// changing it is the host's business.
///
/// Pure UIKit like `TouchOverlayView`, and hosted by `TouchLayoutEditorView`.
/// The buttons do not take touches here (`isUserInteractionEnabled = false`):
/// the canvas owns every drag, so the press-and-hold machinery of
/// `OverlayButton` never fires in the editor. `beginDrag`/`continueDrag`/
/// `endDrag` are the whole behaviour, and `TouchLayoutEditorCanvasTests`
/// drives them without a `UITouch`.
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

    /// Called once per drag movement with the updated table of the layout
    /// on screen, so the host can keep its own copy current (and save it on
    /// Done).
    var onChange: ((TouchOverlayLayoutOverrides) -> Void)?

    /// Called when a gesture that began on a button ends, so the host knows
    /// where one step to undo stops (issue #676): once per drag, however
    /// many movements `onChange` reported.
    var onEnd: (() -> Void)?

    /// The control the size control is for, ringed in yellow. Set by a touch
    /// here or by the host (its menu, which is how VoiceOver chooses one).
    var selection: TouchOverlayControl? {
        didSet { if selection != oldValue { styleSelection() } }
    }

    /// Called when a touch here changes `selection`, and not when the host
    /// sets it.
    var onSelect: ((TouchOverlayControl?) -> Void)?

    private var buttons: [TouchOverlayControl: OverlayButton] = [:]
    private let statusBarBand = UIView()
    private let statusBarLabel = UILabel()
    /// The control being dragged and where in it the finger landed (finger
    /// minus center), so the button follows the finger without jumping to it.
    private var drag: (control: TouchOverlayControl, grab: CGPoint)?

    /// A canvas whose three layouts are all `overrides`, so that it shows
    /// that one whatever shape it is given.
    convenience init(overrides: TouchOverlayLayoutOverrides) {
        self.init(layouts: TouchOverlayLayoutSet(all: overrides))
    }

    init(layouts: TouchOverlayLayoutSet) {
        self.layouts = layouts
        super.init(frame: .zero)
        backgroundColor = .black
        isMultipleTouchEnabled = false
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
        // Not before there are bounds: an editor put up again after a turn
        // is first laid out with no size, which reads as upright.
        let shape = self.shape
        if !bounds.isEmpty, shape != reportedShape {
            reportedShape = shape
            onShape?(shape)
        }
        let layout = self.layout
        // Where the bar will be drawn, not the window's bottom edge: in a
        // letterboxed window those are different places (issue #351).
        statusBarBand.frame = layout.statusBarBand
        statusBarLabel.frame = statusBarBand.bounds
        for (control, button) in buttons {
            button.frame = layout.frame(for: control)
        }
    }

    /// Where the editor currently shows `control`, in canvas coordinates.
    func frame(for control: TouchOverlayControl) -> CGRect {
        buttons[control]?.frame ?? .zero
    }

    // MARK: Drag

    /// Starts a drag if `point` is inside a button's drawn circle (the same
    /// inscribed-circle rule `OverlayButton.point(inside:)` applies in the
    /// session, so a square corner is a miss here too). Returns whether it did.
    ///
    /// Where buttons overlap, the one drawn on top takes the touch, as it
    /// does in play. It used to be whichever came first in `allCases`, which
    /// is the bottom one: FIRE enlarged where it stands reaches past the
    /// centre of the weapon button drawn over it, and a touch on that
    /// button dragged FIRE.
    @discardableResult
    func beginDrag(at point: CGPoint) -> Bool {
        guard drag == nil else { return false }
        for control in TouchOverlayControl.drawOrder.reversed() {
            guard let button = buttons[control] else { continue }
            let frame = button.frame
            let radius = min(frame.width, frame.height) / 2
            let dx = point.x - frame.midX, dy = point.y - frame.midY
            if dx * dx + dy * dy <= radius * radius {
                drag = (control, CGPoint(x: dx, y: dy))
                select(control)
                return true
            }
        }
        select(nil)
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

    /// Moves the dragged button so the grab point stays under the finger,
    /// clamped into the window by the layout, and reports the new table.
    func continueDrag(to point: CGPoint) {
        guard let drag else { return }
        let center = CGPoint(x: point.x - drag.grab.x, y: point.y - drag.grab.y)
        overrides[drag.control] = layout.clampedOverrideOffset(placing: drag.control, at: center)
        onChange?(overrides)
    }

    /// The button keeps its ring: it is still the selected one.
    func endDrag() {
        guard drag != nil else { return }
        drag = nil
        onEnd?()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        beginDrag(at: touch.location(in: self))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        continueDrag(to: touch.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { endDrag() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { endDrag() }
}
