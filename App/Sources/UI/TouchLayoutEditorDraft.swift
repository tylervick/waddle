import Foundation
import Observation

/// The layout editor's working copy: the three layouts as the player has
/// them now, saved or not, which of them is on screen, and the button
/// that is selected.
///
/// Kept by whoever presents the editor (`SettingsPresentation`), not as
/// `@State` in the editor, because the editor is not presented once. Turning
/// an iPhone rebuilds the Control Feel sheet under it, and the cover goes
/// down with the old sheet and is put up again over the new one, as a new
/// view with new state: every button went back to where the saved layout
/// has it, and Done saved that (issue #649). A fold does the same to every
/// presentation of the panel (`PanelPresentation.swift`). The state that
/// says the editor is still wanted has always outlived that; this is what
/// it was showing.
///
/// `begin()` is the player opening the editor, and the only thing that
/// loads the saved layout: an editor put up again must not.
@MainActor
@Observable
final class TouchLayoutEditorDraft {
    /// The working copy and the steps that led to it (issue #676). Here and
    /// not in the editor's `@State` for the reason the working copy is: a
    /// turn must not empty Undo. One history for all three layouts (issue
    /// #677), so a step made in one can be taken back while another is on
    /// screen.
    private(set) var history = TouchLayoutEditHistory(TouchOverlayLayoutSet.none)
    var selection: TouchOverlayControl? {
        // Choosing another button is not a step, but it is where one stops:
        // a size changed by VoiceOver's increments reports no end of its own.
        didSet {
            guard selection != oldValue else { return }
            endStep()
            slidingFrom = nil
        }
    }

    /// Which of the three layouts is on screen: the one for the shape of
    /// the editor's window, as its canvas reports it. A turn is where a
    /// step stops, as choosing another button is.
    var shape: TouchLayoutShape = .upright {
        didSet {
            guard shape != oldValue else { return }
            endStep()
            // A touch of a slider belongs to the layout it began in, as a
            // drag on the canvas does: what it would still write after the
            // turn is dropped, so it neither reaches the new layout nor
            // makes a second step.
            if slidingFrom != nil { slideIsOver = true }
            slidingFrom = nil
        }
    }

    /// All three as the player has them now. A write is part of the step
    /// in progress until `endStep()`: a drag and a slider write many times
    /// between finger down and finger up.
    var layouts: TouchOverlayLayoutSet {
        get { history.value }
        set { history.value = newValue }
    }

    /// The layout on screen. A write changes that one, and the other two
    /// with it while the three are kept the same.
    var overrides: TouchOverlayLayoutOverrides {
        get { layouts[shape] }
        set { layouts[shape] = newValue }
    }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    /// Whether anything differs from how the editor was opened, which is
    /// when leaving without saving loses something.
    var hasChanges: Bool { layouts != history.opened }

    /// A finger has hold of a button on the canvas: its chip is in the way.
    var isHolding = false

    /// A finger has hold of the selected button's handle: its chip is the
    /// size alone until it lifts.
    var isResizing = false

    /// Whether the device folds, as its canvas reports: what the layouts
    /// are called follows from it.
    var hasHinge = false

    /// The two layouts that are not on screen, which are where this one can
    /// be copied to.
    var otherShapes: [TouchLayoutShape] { TouchLayoutShape.allCases.filter { $0 != shape } }

    /// Starts over from the saved layouts with nothing selected and nothing
    /// to undo, dropping whatever an editor closed with Cancel left here.
    func begin(defaults: UserDefaults = .standard) {
        begin(with: .current(defaults: defaults))
    }

    /// The same from `layouts`: the editor over the paused game (issue
    /// #748) starts from what the session is drawing.
    func begin(with layouts: TouchOverlayLayoutSet) {
        history = TouchLayoutEditHistory(layouts)
        selection = nil
        isHolding = false
        isResizing = false
        slidingFrom = nil
        lastSlideEnd = nil
        stepsBeforeSlide = 0
    }

    /// Done: saves the three as they stand, which after an Undo is where
    /// Undo went back to.
    func save(to defaults: UserDefaults = .standard) { layouts.save(to: defaults) }

    /// A gesture ended: what it changed is one step.
    func endStep() {
        lastSlideEnd = nil
        history.endStep()
    }

    /// The layout on screen as it was when the touch of the chip's slider
    /// that is going on began, and nil when there is none.
    private(set) var slidingFrom: TouchOverlayLayoutOverrides?

    /// A touch of the chip's slider began, or ended: one touch is one step,
    /// however many values it passed through.
    ///
    /// SwiftUI's `Slider` does not always say so once per touch. On a quick
    /// drag it reports the end before the last movements, then reports
    /// those as one or two edits of their own, each begun, written and
    /// ended within a tenth of a second or so after the first ended
    /// (measured on the iOS 27 simulator, where a late one with a new value
    /// made a second step of one drag). An edit of a slider that begins
    /// within `slideRejoin` of the end of one that changed something, with
    /// nothing done in between, goes on with that step. Only the same
    /// slider of the same control: a size and then an opacity are two
    /// steps however close together (review of pull request 703).
    func slide(began: Bool, _ slider: Slider = .size) {
        let source = SlideSource(slider: slider, control: selection)
        if began, let last = lastSlideEnd, last.source == source, now() - last.time < Self.slideRejoin {
            history.reopenStep()
        } else {
            history.endStep()
        }
        lastSlideEnd = nil
        if !began, history.stepCount > stepsBeforeSlide {
            lastSlideEnd = (now(), source)
        }
        stepsBeforeSlide = history.stepCount
        slideIsOver = false
        slidingFrom = began ? overrides : nil
    }

    /// How soon after a slider's edit ends a new one is still the same
    /// touch. Late edits came 40 to 110 ms after the end on a simulator;
    /// two deliberate touches of one slider this close are rare, and would
    /// only be one step to undo.
    static let slideRejoin: TimeInterval = 0.5

    /// What a slider may change. The chip has the opacity's; the size had
    /// one on the card the chip replaced (issue #746), and is the handle's
    /// now, which ends its own steps as a drag does.
    enum Slider: Equatable { case size, opacity }
    /// Which slider of which control an edit was of.
    struct SlideSource: Equatable {
        var slider: Slider
        var control: TouchOverlayControl?
    }

    /// When and of what the last edit of a slider that changed something
    /// ended, while nothing else has been done since.
    private var lastSlideEnd: (time: TimeInterval, source: SlideSource)?
    /// The steps there were when the slider's current edit began.
    private var stepsBeforeSlide = 0
    /// The clock, in seconds, which tests set: the time since the device
    /// started, which the wall clock being set back cannot move.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// The window changed shape during the touch of a slider that is still
    /// going on, which has written its last.
    private var slideIsOver = false

    /// What the chip's slider writes: a change to the layout on screen,
    /// unless the touch it belongs to began in another shape.
    func slid(_ change: (inout TouchOverlayLayoutOverrides) -> Void) {
        guard !slideIsOver else { return }
        change(&overrides)
    }

    func undo() {
        lastSlideEnd = nil
        history.undo()
    }
    func redo() {
        lastSlideEnd = nil
        history.redo()
    }

    /// The three after `change`, as one step.
    private func apply(_ change: (inout TouchOverlayLayoutSet) -> Void) {
        var changed = layouts
        change(&changed)
        lastSlideEnd = nil
        history.apply(changed)
    }

    /// Whether `control` is anywhere but its default place, or any size or
    /// opacity but its default.
    func isChanged(_ control: TouchOverlayControl) -> Bool {
        overrides[control] != nil || overrides.diameter(for: control) != nil
            || overrides.opacity(for: control) != nil
    }

    /// The chip's Reset: `control` at its default place, size and opacity
    /// in the layout on screen, as one step.
    func reset(_ control: TouchOverlayControl) {
        apply {
            $0[shape][control] = nil
            $0[shape].setDiameter(nil, for: control)
            $0[shape].setOpacity(nil, for: control)
        }
    }

    /// Put Back As It Was: all three as they were when the editor opened,
    /// kept as they were kept, as one step (Reset's second choice from
    /// issue #676, in the layouts menu).
    func putBack() { apply { $0 = history.opened } }

    /// Reset All: no button moved or resized in any layout, as one step.
    func resetAll() { apply { $0.clear() } }

    /// Same in Every Shape, switched on: the layout on screen becomes all
    /// three, as one step, so Undo puts back what the others held.
    func shareEverywhere() { apply { $0.shareEverywhere(shape) } }
    /// The same, switched off: nothing looks different until a change is
    /// made, and it is a step like any other.
    func keepApart() { apply { $0.keepApart() } }

    /// Copy to: `target` becomes the layout on screen, as one step.
    func copy(to target: TouchLayoutShape) { apply { $0[target] = overrides } }
}

/// The steps taken on one value since it was opened, for Undo and Redo
/// (issue #676).
///
/// It does not care what the value is, only that two can be compared: a
/// step is the value before it, kept whole. The layout editor's is one
/// set of three layouts (issue #677).
///
/// `value` is written freely while a gesture is under way, and `endStep()`
/// says the gesture is over: everything written since the last step becomes
/// one. Nothing has to say a gesture began. Writes that no `endStep()` ever
/// follows are not lost either: they are an open step, which Undo takes
/// back like any other, and which empties Redo the moment it differs from
/// the last step. So what the buttons offer is always worked out from the
/// value itself, and cannot fall out of step with it.
///
/// A change made in one go (a reset, a paste) is `apply(_:)`.
struct TouchLayoutEditHistory<Value: Equatable>: Equatable {
    /// The value as it stands, open step included.
    var value: Value
    /// The value when the history began.
    let opened: Value
    /// The value at the end of the last step.
    private var settled: Value
    /// The value before each step, oldest first.
    private var undoable: [Value] = []
    /// The value after each step taken back, the next to put back last.
    private var redoable: [Value] = []

    init(_ value: Value) {
        self.value = value
        opened = value
        settled = value
    }

    /// Whether writes have been made since the last step.
    private var hasOpenStep: Bool { value != settled }

    var canUndo: Bool { hasOpenStep || !undoable.isEmpty }
    /// A change made after an Undo empties Redo, and an open step is one.
    var canRedo: Bool { !hasOpenStep && !redoable.isEmpty }
    /// The steps there are to undo, not counting one still open.
    var stepCount: Int { undoable.count }

    /// Opens the last step again, so that what is written next joins it.
    /// Only when nothing is open: there is nothing to join otherwise.
    mutating func reopenStep() {
        guard !hasOpenStep, let last = undoable.popLast() else { return }
        settled = last
    }
    /// Closes the open step, if anything was written. A gesture that ended
    /// where it began is no step.
    mutating func endStep() {
        guard hasOpenStep else { return }
        undoable.append(settled)
        redoable.removeAll()
        settled = value
    }

    /// Replaces the value as a step of its own.
    mutating func apply(_ new: Value) {
        endStep()
        value = new
        endStep()
    }

    mutating func undo() {
        endStep()
        guard let previous = undoable.popLast() else { return }
        redoable.append(value)
        value = previous
        settled = previous
    }

    mutating func redo() {
        endStep()
        guard let next = redoable.popLast() else { return }
        undoable.append(value)
        value = next
        settled = next
    }
}
