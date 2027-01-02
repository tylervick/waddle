import SwiftUI

/// Full-screen editor for the touch overlay's buttons: where they are
/// (issue #115) and how big (issue #647), opened from Control Feel's "Edit
/// Layout…". Direction A, "Inspector", of the 2026-12-14 redesign.
///
/// The canvas is the UIKit `TouchLayoutEditorCanvas`, filling the screen
/// under the safe areas so its geometry is the session overlay's. Over it:
///
/// - one pill at the top (`TouchLayoutEditorToolbar`), in the one band the
///   default arrangement leaves empty in both orientations;
/// - a chip beside the selected control (`TouchLayoutEditorChip`): its size
///   as a number, its opacity and a reset. Out of the way while a control
///   is dragged, and the number alone while its handle is pulled. The
///   corners and the handle that mark the control are the canvas's own
///   (issue #746);
/// - the layouts menu under the pill (`TouchLayoutEditorLayoutsMenu`),
///   which says which of the three layouts is on screen and whether a
///   change to it is a change to all of them (issue #677).
///
/// Done saves all three layouts (`TouchOverlayLayoutSet.save`). Close
/// discards, and asks first only if something would be lost. Undo and Redo
/// walk the steps taken in this visit (issue #676).
///
/// What is being edited is not this view's own state: see
/// `TouchLayoutEditorDraft`.
struct TouchLayoutEditorView: View {
    static let hint = "Tap a control to adjust it. Drag to move it."

    @Environment(\.dismiss) private var dismiss
    @Bindable var draft: TouchLayoutEditorDraft
    @State private var pill = CGSize(width: 250, height: TouchLayoutEditorToolbar.height)
    @State private var isShowingLayouts: Bool
    @State private var isAskingToDiscard = false

    init(draft: TouchLayoutEditorDraft, isShowingLayouts: Bool = false) {
        self.draft = draft
        _isShowingLayouts = State(initialValue: isShowingLayouts)
    }

    var body: some View {
        ZStack(alignment: .top) {
            TouchLayoutEditorCanvasRepresentable(draft: draft)
                .ignoresSafeArea()

            // The reader's size is the window less its safe area, which is
            // the rect the canvas lays the buttons out in.
            GeometryReader { proxy in
                chrome(in: TouchLayoutEditorSpace(size: proxy.size, insets: UIEdgeInsets(
                    top: proxy.safeAreaInsets.top, left: proxy.safeAreaInsets.leading,
                    bottom: proxy.safeAreaInsets.bottom, right: proxy.safeAreaInsets.trailing)))
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .background(Color.black)
        .alert("Discard your changes?", isPresented: $isAskingToDiscard) {
            Button("Discard", role: .destructive) { dismiss() }
                .accessibilityIdentifier("layoutEditorDiscardButton")
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The layout stays as it was.")
        }
    }

    private func chrome(in space: TouchLayoutEditorSpace) -> some View {
        let windows = TouchLayoutWindow.all(shape: draft.shape, size: space.window, insets: space.insets,
                                            hasHinge: draft.hasHinge)
        let here = windows.first(where: \.isOnScreen)?.name ?? ""
        return ZStack(alignment: .top) {
            if let control = draft.selection, !isChipAway, space.size.width > 0, space.size.height > 0 {
                TouchLayoutEditorPlacedChip(
                    draft: draft, control: control, space: space,
                    chrome: CGRect(x: (space.size.width - pill.width) / 2, y: TouchLayoutEditorToolbar.topPadding,
                                   width: pill.width, height: pill.height))
                    .transition(.opacity)
            }

            if isShowingLayouts {
                // Anywhere else closes it, and does nothing more.
                Color.black.opacity(0.3)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { isShowingLayouts = false }
                    .accessibilityLabel("Close layouts")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("layoutEditorLayoutsBackdrop")
                let top = TouchLayoutEditorToolbar.topPadding + pill.height + 8
                TouchLayoutEditorLayoutsMenu(draft: draft, windows: windows)
                    .accessibilityAction(.escape) { isShowingLayouts = false }
                    .frame(maxHeight: max(space.size.height - top - 8, 0), alignment: .top)
                    .padding(.top, top)
            }

            VStack(spacing: Self.hintSpacing) {
                TouchLayoutEditorToolbar(
                    canUndo: draft.canUndo, canRedo: draft.canRedo,
                    layoutsSymbol: Self.symbol(for: space.window, hasHinge: draft.hasHinge),
                    layoutsLabel: "Layouts, \(here)", isShowingLayouts: isShowingLayouts,
                    close: { if draft.hasChanges { isAskingToDiscard = true } else { dismiss() } },
                    undo: { draft.undo() }, redo: { draft.redo() },
                    layouts: { isShowingLayouts.toggle() },
                    done: {
                        draft.save()
                        dismiss()
                    })
                    .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { pill = $0 })
                if draft.selection == nil, !isShowingLayouts {
                    Self.hintView
                }
            }
            .padding(.top, TouchLayoutEditorToolbar.topPadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.15), value: isChipAway)
    }

    /// The hint under the pill while nothing is selected. Its own view, so
    /// that the test that it covers no control at its default place
    /// measures the one drawn.
    static var hintView: some View {
        Text(hint)
            .font(.footnote)
            .foregroundStyle(TouchLayoutEditorStyle.secondaryText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 330)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .allowsHitTesting(false)
    }

    /// Between the pill and the hint.
    static let hintSpacing: CGFloat = 10

    /// The chip is out of the way while a button is dragged and while the
    /// layouts menu is open.
    private var isChipAway: Bool { draft.isHolding || isShowingLayouts }

    /// The pill's symbol for the window on screen.
    static func symbol(for window: CGSize, hasHinge: Bool) -> String {
        if hasHinge, min(window.width, window.height) >= TouchLayoutWindow.openDuoSide {
            return "rectangle.split.2x1"
        }
        return window.height >= window.width ? "rectangle.portrait" : "rectangle"
    }
}

/// The room the editor's chrome is laid out in: the window less its safe
/// area, and what was taken off it.
struct TouchLayoutEditorSpace: Equatable {
    let size: CGSize
    var insets: UIEdgeInsets = .zero
    /// Over the paused game (issue #748): what the session lays out by.
    /// The layout is then the session's own, and not predicted.
    var live: TouchLayoutLiveGeometry?

    var window: CGSize {
        CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }

    /// The layout the canvas is using (`TouchLayoutEditorCanvas.layout`):
    /// the canvas fills the window, so its frames are in the window's
    /// coordinates.
    func layout(_ overrides: TouchOverlayLayoutOverrides = .none) -> TouchOverlayLayout {
        if let live { return live.layout(overrides) }
        let window = CGRect(origin: .zero, size: window)
        return TouchOverlayLayout(bounds: window, safeAreaInsets: insets, hudReserve: 0, overrides: overrides,
                                  pictureRect: TouchOverlayLayout.predictedPictureRect(in: window))
    }

    /// Where `layout` draws `control`, in the safe area's coordinates.
    func frame(for control: TouchOverlayControl, in layout: TouchOverlayLayout) -> CGRect {
        layout.frame(for: control).offsetBy(dx: -insets.left, dy: -insets.top)
    }
}

/// Hosts the UIKit canvas and keeps the draft's three layouts and the canvas's
/// working copy equal in both directions: a drag and a pinch report up
/// through `onChange`, which is how the chip follows them (issue #678), and
/// Undo, Redo, every reset and the chip's slider flow down through
/// `updateUIView`. The selection goes both ways the same way. Equality is
/// checked before writing down so the round trip settles instead of looping.
///
/// The canvas also says when a gesture is over (`onEnd`), which is where a
/// step to undo stops (issue #676).
struct TouchLayoutEditorCanvasRepresentable: UIViewRepresentable {
    let draft: TouchLayoutEditorDraft
    /// Over the paused game (issue #748): the session's geometry as it
    /// stands. Nil in the Settings editor.
    var live: TouchLayoutLiveGeometryModel?

    /// Everything the canvas tells the draft. Apart from the view so that
    /// the tests drive the editor's own wiring.
    static func connect(_ canvas: TouchLayoutEditorCanvas, to draft: TouchLayoutEditorDraft) {
        // A drag's first movement closes whatever step was open before it:
        // a size changed by VoiceOver's increments reports no end, and a
        // drag of the same button changes no selection to close it either.
        var dragging = false
        // The shape first, so that what a drag reports is written to the
        // layout the canvas is showing. A canvas not yet given a window
        // says nothing: an editor put up again after a turn would call a
        // sideways layout upright until its first layout pass.
        canvas.onShape = { [draft] in draft.shape = $0 }
        if !canvas.bounds.isEmpty { draft.shape = canvas.shape }
        canvas.onChange = { [draft] in
            if !dragging {
                dragging = true
                draft.endStep()
            }
            draft.overrides = $0
        }
        // A canvas put up after a turn never hears the end of what the one
        // before it was in the middle of.
        draft.isHolding = false
        draft.isResizing = false
        canvas.onHold = { [draft] in draft.isHolding = $0 }
        canvas.onPull = { [draft] in draft.isResizing = $0 }
        // A size stepped by VoiceOver: no touch began it and none ends it.
        // It is an open step until something else is done, as it was when
        // the card's slider took the steps.
        canvas.onAdjust = { [draft] in draft.overrides = $0 }
        canvas.onHinge = { [draft] in draft.hasHinge = $0 }
        canvas.onSelect = { [draft] in draft.selection = $0 }
        canvas.onEnd = { [draft] in
            dragging = false
            draft.endStep()
        }
    }

    /// Everything the draft tells the canvas.
    static func update(_ canvas: TouchLayoutEditorCanvas, from draft: TouchLayoutEditorDraft) {
        if canvas.layouts != draft.layouts {
            canvas.layouts = draft.layouts
        }
        if canvas.selection != draft.selection {
            canvas.selection = draft.selection
        }
    }

    func makeUIView(context: Context) -> TouchLayoutEditorCanvas {
        let canvas = TouchLayoutEditorCanvas(layouts: draft.layouts, isLive: live != nil)
        canvas.geometry = live?.value
        canvas.selection = draft.selection
        Self.connect(canvas, to: draft)
        return canvas
    }

    func updateUIView(_ canvas: TouchLayoutEditorCanvas, context: Context) {
        if let live, canvas.geometry != live.value { canvas.geometry = live.value }
        Self.update(canvas, from: draft)
    }
}
