import SwiftUI

/// Full-screen drag-and-drop editor for the touch overlay's button positions
/// (issue #115), opened from Control Feel's "Edit Layout…". The canvas is the
/// UIKit `TouchLayoutEditorCanvas`, filling the screen under the safe areas
/// so its geometry is the session overlay's; a small pill at the top centre
/// carries Cancel, Undo, Redo, Reset and Done (`TouchLayoutEditorToolbar`). Top centre
/// because that is the one band the default arrangement leaves empty in both
/// orientations: MAP and MENU hold the corners, the clusters are at the bottom.
///
/// Under the pill is the size control (`TouchLayoutEditorSizeControl`, issue
/// #647): a menu naming the selected button and, once one is selected, a
/// slider for its diameter. The slider was once the only way to resize, and
/// the reasons given here for that have each been answered (issue #678).
/// The canvas now follows two fingers, and a pinch resizes the selected
/// button from anywhere on it, so a 48 pt weapon button needs no room for
/// them. The selected button carries a handle on its ring: one more small
/// target, but only ever one, kept clear of the other buttons, and it takes
/// no touch that is inside a button unless the touch is on its dot. The
/// slider and the menu stay as they were, because they are the controls
/// VoiceOver and Switch Control can work, which the handle and the pinch
/// are not: the handle is not an accessibility element. All three keep to
/// the same range and show the same size as it changes.
///
/// Done saves (`TouchOverlayLayoutOverrides.save`), Cancel discards, Reset
/// shows the default positions and sizes live and is saved by Done like any
/// other change. Undo and Redo walk the steps taken in this visit (issue
/// #676): a drag, a handle drag, a pinch, one touch of the slider and each
/// Reset are a step each.
///
/// What is being edited is not this view's own state: see
/// `TouchLayoutEditorDraft`.
struct TouchLayoutEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var draft: TouchLayoutEditorDraft

    var body: some View {
        ZStack(alignment: .top) {
            TouchLayoutEditorCanvasRepresentable(draft: draft)
                .ignoresSafeArea()

            // The reader's size is the window less its safe area, which is
            // the rect the canvas lays the buttons out in.
            GeometryReader { proxy in
                TouchLayoutEditorChrome(
                    safeAreaSize: proxy.size,
                    safeAreaInsets: UIEdgeInsets(top: proxy.safeAreaInsets.top,
                                                 left: proxy.safeAreaInsets.leading,
                                                 bottom: proxy.safeAreaInsets.bottom,
                                                 right: proxy.safeAreaInsets.trailing),
                    draft: draft,
                    cancel: { dismiss() },
                    done: {
                        draft.save()
                        dismiss()
                    })
                    .padding(.top, TouchLayoutEditorChrome.topPadding)
                    .frame(maxWidth: .infinity)
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .background(Color.black)
    }
}

/// The layout editor's working copy: the table as the player has it now,
/// saved or not, and the button whose size is on the slider.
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
    /// turn must not empty Undo.
    private(set) var history = TouchLayoutEditHistory(TouchOverlayLayoutOverrides.none)
    var selection: TouchOverlayControl? {
        // Choosing another button is not a step, but it is where one stops:
        // a size changed by VoiceOver's increments reports no end of its own.
        didSet { if selection != oldValue { history.endStep() } }
    }

    /// The table as the player has it now. A write is part of the step in
    /// progress until `endStep()`: a drag and a slider write many times
    /// between finger down and finger up.
    var overrides: TouchOverlayLayoutOverrides {
        get { history.value }
        set { history.value = newValue }
    }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    /// Whether anything differs from how the editor was opened, which is
    /// when As It Was has something to do.
    var canRevert: Bool { history.canRevert }

    /// Starts over from the saved layout with nothing selected and nothing
    /// to undo, dropping whatever an editor closed with Cancel left here.
    func begin(defaults: UserDefaults = .standard) {
        history = TouchLayoutEditHistory(.current(defaults: defaults))
        selection = nil
    }

    /// Done: saves the table on screen, which after an Undo is the one
    /// Undo went back to.
    func save(to defaults: UserDefaults = .standard) { overrides.save(to: defaults) }

    /// A gesture ended: what it changed is one step.
    func endStep() { history.endStep() }
    func undo() { history.undo() }
    func redo() { history.redo() }
    /// Reset's Default Layout: no button moved or resized, as one step.
    func resetToDefault() { history.apply(.none) }
    /// Reset's As It Was: the table the editor was opened with, as one step.
    func revert() { history.revert() }
}

/// The steps taken on one value since it was opened, for Undo and Redo
/// (issue #676).
///
/// It does not care what the value is, only that two can be compared: a
/// step is the value before it, kept whole. The layout editor's is one
/// table of offsets and sizes today.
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
    var canRevert: Bool { value != opened }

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

    /// Back to the value the history began with, as a step.
    mutating func revert() { apply(opened) }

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

/// Everything the editor draws over its canvas, top centre: the toolbar,
/// the hint, and the size control. One view so that it can be measured as
/// the editor composes it (`TouchLayoutEditorToolbarTests`).
///
/// It is never taller than the room above the first button under it
/// (`availableHeight(in:insets:width:)`). The hint is what gives way: at the largest
/// accessibility text size on a phone held upright it wraps to six lines,
/// and with it the size control used to land on USE and the previous-weapon
/// button and take their touches (review of #648). When all three do not
/// fit, the hint is left out; it is also left out once a button is
/// selected, since whoever has selected one has found out how.
struct TouchLayoutEditorChrome: View {
    static let topPadding: CGFloat = 4
    static let spacing: CGFloat = 6
    static let hint = "Drag to move a button. Tap one, then drag its dot or pinch to resize."

    /// The window less its safe area, which is the rect this view is laid
    /// out in, and the insets that were taken off it.
    let safeAreaSize: CGSize
    var safeAreaInsets: UIEdgeInsets = .zero
    @Bindable var draft: TouchLayoutEditorDraft
    let cancel: () -> Void
    let done: () -> Void

    /// The layout the canvas is using (`TouchLayoutEditorCanvas.layout`),
    /// rebuilt from the safe area's size and insets: the canvas fills the
    /// window, so its frames are in the window's coordinates.
    static func layout(in safeAreaSize: CGSize, insets: UIEdgeInsets = .zero,
                       overrides: TouchOverlayLayoutOverrides = .none) -> TouchOverlayLayout {
        let window = CGRect(x: 0, y: 0, width: safeAreaSize.width + insets.left + insets.right,
                            height: safeAreaSize.height + insets.top + insets.bottom)
        return TouchOverlayLayout(bounds: window, safeAreaInsets: insets, hudReserve: 0,
                                  overrides: overrides,
                                  pictureRect: TouchOverlayLayout.predictedPictureRect(in: window))
    }

    /// Each control's default frame in this view's coordinates, whose
    /// origin is the safe area's.
    static func defaultFrames(in safeAreaSize: CGSize, insets: UIEdgeInsets = .zero) -> [CGRect] {
        let layout = layout(in: safeAreaSize, insets: insets)
        return TouchOverlayControl.allCases.map {
            layout.defaultFrame(for: $0).offsetBy(dx: -insets.left, dy: -insets.top)
        }
    }

    /// The tallest a chrome `width` wide may be: down to `clearance` above
    /// the highest button, at its default place, that stands under it. The
    /// chrome is centred, so that is the buttons crossing the middle
    /// `width` of the safe area, and all of its height if there are none.
    ///
    /// `width` is the chrome's own, not the band between MAP and MENU. The
    /// band was used at first, and sideways on a phone it takes in a weapon
    /// button that a 320 pt chrome is nowhere near: the limit came out at
    /// about 189 pt, and at the largest text size the size label was cut to
    /// "Fire size: 10…" to meet it (second review of #648).
    static func availableHeight(in safeAreaSize: CGSize, insets: UIEdgeInsets = .zero,
                                width: CGFloat) -> CGFloat {
        availableHeight(under: defaultFrames(in: safeAreaSize, insets: insets),
                        in: safeAreaSize, width: width)
    }

    static func availableHeight(under buttons: [CGRect], in safeAreaSize: CGSize, width: CGFloat) -> CGFloat {
        let column = (safeAreaSize.width - width) / 2 ... (safeAreaSize.width + width) / 2
        let tops = buttons
            .filter { $0.maxX > column.lowerBound && $0.minX < column.upperBound }
            .map(\.minY)
        let limit = (tops.min() ?? safeAreaSize.height) - TouchLayoutEditorToolbar.clearance - topPadding
        return max(limit, 0)
    }

    var body: some View {
        TouchLayoutEditorChromeFit(
            maxWidth: TouchLayoutEditorToolbar.availableWidth(in: safeAreaSize),
            safeAreaSize: safeAreaSize,
            buttons: Self.defaultFrames(in: safeAreaSize, insets: safeAreaInsets)
        ) {
            ViewThatFits(in: .vertical) {
                if draft.selection == nil { stack(withHint: true) }
                stack(withHint: false)
            }
        }
    }

    private func stack(withHint: Bool) -> some View {
        VStack(spacing: Self.spacing) {
            TouchLayoutEditorToolbar(
                canUndo: draft.canUndo, canRedo: draft.canRedo, canRevert: draft.canRevert,
                cancel: cancel, undo: { draft.undo() }, redo: { draft.redo() },
                resetToDefault: { draft.resetToDefault() }, revert: { draft.revert() }, done: done)
            if withHint {
                Text(Self.hint)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
            TouchLayoutEditorSizeControl(
                overrides: $draft.overrides, selection: $draft.selection,
                layout: Self.layout(in: safeAreaSize, insets: safeAreaInsets, overrides: draft.overrides),
                endStep: { draft.endStep() })
                .frame(maxWidth: TouchLayoutEditorSizeControl.maximumWidth)
        }
    }
}

/// Offers its one subview no more than a width and the height there is
/// above the buttons under it, and is the size the subview takes.
/// `.frame(maxWidth:maxHeight:)` would do the first half and then grow to
/// the limits itself, which is no use to a test that asks how big the
/// chrome came out, nor to `ViewThatFits`, which needs the height it is
/// offered to be the real limit.
///
/// The height depends on how wide the subview is, which is not known until
/// it is asked. So it is asked twice: once with all the safe area's height,
/// which gives the width of everything the chrome can show, and then with
/// the height above the buttons under that width. What it shows after
/// giving something up is no wider than that, so the limit holds for it too.
struct TouchLayoutEditorChromeFit: Layout {
    let maxWidth: CGFloat
    let safeAreaSize: CGSize
    /// The buttons' default frames, in the safe area's coordinates.
    let buttons: [CGRect]

    private func capped(_ proposal: ProposedViewSize, for subview: LayoutSubview) -> ProposedViewSize {
        let width = min(proposal.width ?? maxWidth, maxWidth)
        let full = subview.sizeThatFits(ProposedViewSize(width: width, height: safeAreaSize.height))
        let height = TouchLayoutEditorChrome.availableHeight(under: buttons, in: safeAreaSize,
                                                             width: full.width)
        return ProposedViewSize(width: width, height: height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        return subview.sizeThatFits(capped(proposal, for: subview))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top,
                      proposal: capped(proposal, for: subview))
    }
}

/// Cancel, Undo, Redo, Reset and Done, in the pill at the top of the layout
/// editor.
///
/// The band between MAP and MENU is narrow on a phone held upright
/// (`availableWidth(in:)`), and the five do not fit across it at every text
/// size: at the largest accessibility size they need about 620 pt. A row
/// that is merely squeezed breaks each word two letters to a line (issue
/// #422), so nothing is ever squeezed. Each word is one line at its own
/// width, and the toolbar is the first of three arrangements that fits the
/// offered width:
///
/// 1. One row of all five.
/// 2. Two rows: the three words, as the toolbar was before Undo (issue
///    #676), over the two arrows. This is a phone held upright from the
///    text size above the default.
/// 3. A column of three lines: Cancel, then Undo, Redo and Reset on one
///    line, then Done. This is a phone held upright at the first three
///    accessibility sizes.
/// 4. The same with Reset drawn as a symbol, where its word does not fit
///    beside the arrows: a phone held upright at the two largest sizes.
/// 5. Cancel, a menu, Done, with Undo, Redo and Reset's two choices in the
///    menu. It fits at every size, and is used only where the arrows and a
///    symbol are wider than the band: the largest text size on a 360 pt
///    phone, and windows narrower than a phone's.
///
/// Which one is drawn follows from the offered width alone, so the toolbar
/// is the same size wherever it is measured. The column is never more than
/// three lines. At the largest text size on a closed iPhone Duo and on a
/// 360 pt phone, with the previous-weapon button selected, the column of
/// three words that was here before Undo ended 11 pt above the buttons
/// under the size control (`TouchLayoutEditorChrome.availableHeight`), and
/// a fourth line there covers them; at every other size and window a
/// fourth line would have fitted, but a toolbar that chose by height would
/// be one size alone and another in the chrome.
struct TouchLayoutEditorToolbar: View {
    /// Kept clear between the toolbar and each of MAP and MENU.
    static let clearance: CGFloat = 8
    /// Never offered less than this, however small the window: narrower than
    /// one word at a large text size helps nobody.
    static let minimumWidth: CGFloat = 120

    /// The widest the toolbar and the hint under it may be in a window whose
    /// safe area is `safeAreaSize`: the band between MAP and MENU where the
    /// overlay puts them by default, less `clearance` on each side. It was a
    /// fixed 260 pt, which is wider than that band on the narrowest phone and
    /// a small part of it on an open iPhone Duo.
    static func availableWidth(in safeAreaSize: CGSize) -> CGFloat {
        let layout = TouchOverlayLayout(bounds: CGRect(origin: .zero, size: safeAreaSize),
                                        safeAreaInsets: .zero, hudReserve: 0)
        let band = layout.defaultFrame(for: .menu).minX - layout.defaultFrame(for: .automap).maxX
        return max(minimumWidth, band - clearance * 2)
    }

    /// Between two neighbours in a row. It was 18 pt between three words;
    /// at 12 pt the row of five fits the band of a phone held upright at
    /// the default text size. Each button's touch area takes in half the
    /// gap on either side (`target`), so the arrows are not the 19 pt
    /// targets they are drawn as.
    static let rowSpacing: CGFloat = 12
    static let columnSpacing: CGFloat = 10
    static let horizontalPadding: CGFloat = 16
    static let verticalPadding: CGFloat = 8
    /// The column's corner radius. A capsule that tall is round for its
    /// whole width at each end, and would cut across the first and last word.
    static let columnCornerRadius: CGFloat = 22

    static let undoSymbol = "arrow.uturn.backward"
    static let redoSymbol = "arrow.uturn.forward"
    static let moreSymbol = "ellipsis.circle"

    /// Whether there is a step to take back, one to put back, and anything
    /// that differs from how the editor was opened.
    var canUndo = false
    var canRedo = false
    var canRevert = false
    let cancel: () -> Void
    var undo: () -> Void = {}
    var redo: () -> Void = {}
    /// Reset's two choices (issue #676): the shipped layout, and the one
    /// the editor was opened with.
    var resetToDefault: () -> Void = {}
    var revert: () -> Void = {}
    let done: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                cancelButton
                undoButton
                redoButton
                resetMenu
                doneButton
            }
            .modifier(Pill(shape: Capsule()))

            VStack(spacing: Self.columnSpacing) {
                HStack(spacing: 0) {
                    cancelButton
                    resetMenu
                    doneButton
                }
                HStack(spacing: Self.rowSpacing) {
                    undoButton
                    redoButton
                }
            }
            .modifier(Pill(shape: RoundedRectangle(cornerRadius: Self.columnCornerRadius)))

            VStack(spacing: Self.columnSpacing) {
                cancelButton
                HStack(spacing: 0) {
                    undoButton
                    redoButton
                    resetMenu
                }
                doneButton
            }
            .modifier(Pill(shape: RoundedRectangle(cornerRadius: Self.columnCornerRadius)))

            VStack(spacing: Self.columnSpacing) {
                cancelButton
                HStack(spacing: 0) {
                    undoButton
                    redoButton
                    resetSymbolMenu
                }
                doneButton
            }
            .modifier(Pill(shape: RoundedRectangle(cornerRadius: Self.columnCornerRadius)))

            VStack(spacing: Self.columnSpacing) {
                cancelButton
                moreMenu
                doneButton
            }
            .modifier(Pill(shape: RoundedRectangle(cornerRadius: Self.columnCornerRadius)))
        }
    }

    /// The pill round an arrangement. The padding at its sides is less
    /// half a gap, which every button carries inside itself.
    private struct Pill<Background: Shape>: ViewModifier {
        let shape: Background

        func body(content: Content) -> some View {
            content
                .padding(.horizontal, TouchLayoutEditorToolbar.horizontalPadding
                         - TouchLayoutEditorToolbar.rowSpacing / 2)
                .padding(.vertical, TouchLayoutEditorToolbar.verticalPadding)
                .background(Color.white.opacity(0.12), in: shape)
        }
    }

    /// A button's label with half the gap to each neighbour inside it, so
    /// that a touch in the gap goes to the nearer button and not to the
    /// canvas underneath.
    private func target(_ label: some View) -> some View {
        label
            .padding(.horizontal, Self.rowSpacing / 2)
            .contentShape(Rectangle())
    }

    /// `fixedSize` is what keeps a word whole: without it a label offered
    /// less than its width wraps inside the word rather than overflow.
    private func word(_ text: String) -> some View {
        target(Text(text).lineLimit(1).fixedSize())
    }

    private var cancelButton: some View {
        Button(action: cancel) { word("Cancel") }
            .accessibilityIdentifier("layoutEditorCancelButton")
    }

    private var doneButton: some View {
        Button(action: done) { word("Done").fontWeight(.semibold) }
            .accessibilityIdentifier("layoutEditorDoneButton")
    }

    private var undoButton: some View {
        Button(action: undo) { target(Image(systemName: Self.undoSymbol)) }
            .disabled(!canUndo)
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("layoutEditorUndoButton")
    }

    private var redoButton: some View {
        Button(action: redo) { target(Image(systemName: Self.redoSymbol)) }
            .disabled(!canRedo)
            .accessibilityLabel("Redo")
            .accessibilityIdentifier("layoutEditorRedoButton")
    }

    /// Reset's two choices. No confirmation before either: Undo takes a
    /// reset back.
    @ViewBuilder private var resetChoices: some View {
        Button("Default Layout", action: resetToDefault)
            .accessibilityIdentifier("layoutEditorResetToDefaultButton")
        Button("As It Was", action: revert)
            .disabled(!canRevert)
            .accessibilityIdentifier("layoutEditorRevertButton")
    }

    private var resetMenu: some View {
        Menu {
            resetChoices
        } label: {
            word("Reset")
        }
        .accessibilityIdentifier("layoutEditorResetButton")
    }

    /// The Reset menu where its word does not fit beside the arrows: a
    /// symbol that is not a third arrow, read out as "Reset".
    private var resetSymbolMenu: some View {
        Menu {
            resetChoices
        } label: {
            target(Image(systemName: Self.moreSymbol))
        }
        .accessibilityLabel("Reset")
        .accessibilityIdentifier("layoutEditorResetButton")
    }

    /// The last column's middle line: Undo, Redo and Reset's choices in one
    /// menu, under the identifier the Reset menu has in a row.
    private var moreMenu: some View {
        Menu {
            Button(action: undo) { Label("Undo", systemImage: Self.undoSymbol) }
                .disabled(!canUndo)
                .accessibilityIdentifier("layoutEditorUndoButton")
            Button(action: redo) { Label("Redo", systemImage: Self.redoSymbol) }
                .disabled(!canRedo)
                .accessibilityIdentifier("layoutEditorRedoButton")
            // A Divider and not a Section: a button in a menu's Section
            // loses its accessibility identifier.
            Divider()
            resetChoices
        } label: {
            target(Image(systemName: Self.moreSymbol))
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("layoutEditorResetButton")
    }
}

/// The size of one button (issue #647): a menu that names the selected
/// button and chooses another, and a slider for the selected one's diameter.
///
/// The menu is there for whoever cannot select by touching the canvas: the
/// editor's buttons pass VoiceOver's touches straight through, as the game's
/// do, so a double tap does not choose one. The menu and the slider are
/// ordinary controls and need nothing special. The menu's label carries the
/// size drawn, as a percentage of the default, so the slider needs no second label
/// beside it in a band that has no width to spare.
struct TouchLayoutEditorSizeControl: View {
    @Binding var overrides: TouchOverlayLayoutOverrides
    @Binding var selection: TouchOverlayControl?
    /// The canvas's layout for the table as it stands: it knows what each
    /// size is drawn at here, and which sizes draw differently.
    let layout: TouchOverlayLayout
    /// Called when a touch of the slider begins and when it ends, so that
    /// one touch is one step to undo however many sizes it passed through
    /// (issue #676).
    var endStep: () -> Void = {}

    /// The widest the control is drawn. The band between MAP and MENU is
    /// over a thousand points on an iPad, and a slider that long is all
    /// travel: about the width of a phone's band is enough.
    static let maximumWidth: CGFloat = 320

    /// The slider moves in whole reference points.
    static let step: CGFloat = 1

    /// The size the slider stands at and the label reports: what `layout`
    /// draws, in reference points.
    static func diameter(of control: TouchOverlayControl, in layout: TouchOverlayLayout) -> CGFloat {
        layout.shownDiameter(for: control)
    }

    /// The drawn size as a whole percentage of the control's default.
    static func percent(of control: TouchOverlayControl, in layout: TouchOverlayLayout) -> Int {
        Int((diameter(of: control, in: layout) / control.baseDiameter * 100).rounded())
    }

    static func name(of control: TouchOverlayControl) -> String {
        TouchLayoutEditorCanvas.names[control] ?? control.rawValue
    }

    /// The range the slider for `control` offers, or nil when there is
    /// nothing to choose between: no room for a size above the smallest.
    /// That is a window with no size, which is what the editor is laid out
    /// in for a moment each time it is presented. `Slider` traps on a range
    /// narrower than its step, and since the selection outlives a turn
    /// (issue #649) an editor can be presented with a button already
    /// selected, so the slider is left out until there is a range.
    static func sliderRange(for control: TouchOverlayControl,
                            in layout: TouchOverlayLayout) -> ClosedRange<Double>? {
        let range = layout.diameterRange(for: control)
        guard range.upperBound - range.lowerBound >= step else { return nil }
        return Double(range.lowerBound) ... Double(range.upperBound)
    }

    /// What the menu's label says: which button, and how big.
    static func title(for selection: TouchOverlayControl?, in layout: TouchOverlayLayout) -> String {
        guard let control = selection else { return "Button Size" }
        return "\(name(of: control)) size: \(percent(of: control, in: layout))%"
    }

    var body: some View {
        VStack(spacing: 4) {
            Menu {
                Picker("Button", selection: $selection) {
                    ForEach(TouchOverlayControl.allCases, id: \.self) { control in
                        Text(Self.name(of: control)).tag(TouchOverlayControl?.some(control))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    // Never cut short, whatever height is on offer: the
                    // percentage at its end is the only place the size is
                    // shown. It wraps instead, between words.
                    Text(Self.title(for: selection, in: layout))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                .font(.footnote)
            }
            .accessibilityIdentifier("layoutEditorSizeMenu")

            // The layout's range, not the stored one: every position in
            // it draws a different size, and none draws bigger for
            // being moved towards smaller.
            if let control = selection, let range = Self.sliderRange(for: control, in: layout) {
                Slider(value: Binding(
                    get: { Double(Self.diameter(of: control, in: layout)) },
                    set: { overrides.setDiameter(CGFloat($0), for: control) }),
                       in: range, step: Double(Self.step),
                       label: { Text("\(Self.name(of: control)) size") },
                       onEditingChanged: { _ in endStep() })
                .accessibilityValue("\(Self.percent(of: control, in: layout)) percent")
                .accessibilityIdentifier("layoutEditorSizeSlider")
            }
        }
        .padding(.horizontal, TouchLayoutEditorToolbar.horizontalPadding)
        .padding(.vertical, TouchLayoutEditorToolbar.verticalPadding)
        .background(Color.white.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: TouchLayoutEditorToolbar.columnCornerRadius))
    }
}

/// Hosts the UIKit canvas and keeps the draft's table and the canvas's
/// working copy equal in both directions: a drag, a handle drag and a pinch
/// report up through `onChange`, which is how the slider and the menu's
/// percentage follow them (issue #678), and Undo, Redo, Reset and the size
/// slider flow down through
/// `updateUIView`. The selection goes both ways the same way. Equality is
/// checked before writing down so the round trip settles instead of looping.
///
/// The canvas also says when a gesture is over (`onEnd`), which is where a
/// step to undo stops (issue #676).
struct TouchLayoutEditorCanvasRepresentable: UIViewRepresentable {
    let draft: TouchLayoutEditorDraft

    /// Everything the canvas tells the draft. Apart from the view so that
    /// the tests drive the editor's own wiring.
    static func connect(_ canvas: TouchLayoutEditorCanvas, to draft: TouchLayoutEditorDraft) {
        // A drag's first movement closes whatever step was open before it:
        // a size changed by VoiceOver's increments reports no end, and a
        // drag of the same button changes no selection to close it either.
        var dragging = false
        canvas.onChange = { [draft] in
            if !dragging {
                dragging = true
                draft.endStep()
            }
            draft.overrides = $0
        }
        canvas.onSelect = { [draft] in draft.selection = $0 }
        canvas.onEnd = { [draft] in
            dragging = false
            draft.endStep()
        }
    }

    /// Everything the draft tells the canvas.
    static func update(_ canvas: TouchLayoutEditorCanvas, from draft: TouchLayoutEditorDraft) {
        if canvas.overrides != draft.overrides {
            canvas.overrides = draft.overrides
        }
        if canvas.selection != draft.selection {
            canvas.selection = draft.selection
        }
    }

    func makeUIView(context: Context) -> TouchLayoutEditorCanvas {
        let canvas = TouchLayoutEditorCanvas(overrides: draft.overrides)
        canvas.selection = draft.selection
        Self.connect(canvas, to: draft)
        return canvas
    }

    func updateUIView(_ canvas: TouchLayoutEditorCanvas, context: Context) {
        Self.update(canvas, from: draft)
    }
}
