import SwiftUI

/// Full-screen drag-and-drop editor for the touch overlay's button positions
/// (issue #115), opened from Control Feel's "Edit Layout…". The canvas is the
/// UIKit `TouchLayoutEditorCanvas`, filling the screen under the safe areas
/// so its geometry is the session overlay's; a small pill at the top centre
/// carries Cancel, Reset and Done (`TouchLayoutEditorToolbar`). Top centre
/// because that is the one band the default arrangement leaves empty in both
/// orientations: MAP and MENU hold the corners, the clusters are at the bottom.
///
/// Under the pill is the size control (`TouchLayoutEditorSizeControl`, issue
/// #647): a menu naming the selected button and, once one is selected, a
/// slider for its diameter. A slider and not a pinch or a drag handle: the
/// canvas is single-touch and a 48 pt weapon button has no room for two
/// fingers; a handle would be one more small target in a cluster whose
/// buttons already touch; and a slider is a control VoiceOver and Switch
/// Control can already work, which neither of the others is.
///
/// Done saves (`TouchOverlayLayoutOverrides.save`), Cancel discards, Reset
/// shows the default positions and sizes live and is saved by Done like any
/// other change.
///
/// What is being edited is not this view's own state: see
/// `TouchLayoutEditorDraft`.
struct TouchLayoutEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var draft: TouchLayoutEditorDraft

    var body: some View {
        ZStack(alignment: .top) {
            TouchLayoutEditorCanvasRepresentable(overrides: $draft.overrides, selection: $draft.selection)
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
                    overrides: $draft.overrides, selection: $draft.selection,
                    cancel: { dismiss() },
                    done: {
                        draft.overrides.save()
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
    var overrides = TouchOverlayLayoutOverrides.none
    var selection: TouchOverlayControl?

    /// Starts over from the saved layout with nothing selected, dropping
    /// whatever an editor closed with Cancel left here.
    func begin(defaults: UserDefaults = .standard) {
        overrides = .current(defaults: defaults)
        selection = nil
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
    static let hint = "Drag a button where your thumb wants it. Tap one to change its size."

    /// The window less its safe area, which is the rect this view is laid
    /// out in, and the insets that were taken off it.
    let safeAreaSize: CGSize
    var safeAreaInsets: UIEdgeInsets = .zero
    @Binding var overrides: TouchOverlayLayoutOverrides
    @Binding var selection: TouchOverlayControl?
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
                if selection == nil { stack(withHint: true) }
                stack(withHint: false)
            }
        }
    }

    private func stack(withHint: Bool) -> some View {
        VStack(spacing: Self.spacing) {
            TouchLayoutEditorToolbar(cancel: cancel, reset: { overrides = .none }, done: done)
            if withHint {
                Text(Self.hint)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
            TouchLayoutEditorSizeControl(
                overrides: $overrides, selection: $selection,
                layout: Self.layout(in: safeAreaSize, insets: safeAreaInsets, overrides: overrides))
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

/// Cancel, Reset and Done, in the pill at the top of the layout editor.
///
/// The band between MAP and MENU is narrow on a phone held upright
/// (`availableWidth(in:)`), and the three words do not fit across it at every
/// text size: at the largest accessibility size they need about 480 pt. A row
/// that is merely squeezed breaks each word two letters to a line (issue
/// #422), so the words are never squeezed. Each is one line at its own width,
/// and when the row does not fit the offered width the three stand in a
/// column instead, which fits at every size.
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

    static let rowSpacing: CGFloat = 18
    static let columnSpacing: CGFloat = 10
    static let horizontalPadding: CGFloat = 16
    static let verticalPadding: CGFloat = 8
    /// The column's corner radius. A capsule that tall is round for its
    /// whole width at each end, and would cut across the first and last word.
    static let columnCornerRadius: CGFloat = 22

    let cancel: () -> Void
    let reset: () -> Void
    let done: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Self.rowSpacing) { buttons }
                .padding(.horizontal, Self.horizontalPadding)
                .padding(.vertical, Self.verticalPadding)
                .background(Color.white.opacity(0.12), in: Capsule())
            VStack(spacing: Self.columnSpacing) { buttons }
                .padding(.horizontal, Self.horizontalPadding)
                .padding(.vertical, Self.verticalPadding)
                .background(Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: Self.columnCornerRadius))
        }
    }

    /// `fixedSize` is what keeps a word whole: without it a label offered
    /// less than its width wraps inside the word rather than overflow.
    @ViewBuilder private var buttons: some View {
        Button("Cancel", action: cancel)
            .lineLimit(1)
            .fixedSize()
            .accessibilityIdentifier("layoutEditorCancelButton")
        Button("Reset", action: reset)
            .lineLimit(1)
            .fixedSize()
            .accessibilityIdentifier("layoutEditorResetButton")
        Button("Done", action: done)
            .fontWeight(.semibold)
            .lineLimit(1)
            .fixedSize()
            .accessibilityIdentifier("layoutEditorDoneButton")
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
                       in: range, step: Double(Self.step)) {
                    Text("\(Self.name(of: control)) size")
                }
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

/// Hosts the UIKit canvas and keeps the SwiftUI copy of the table and the
/// canvas's working copy equal in both directions: a drag reports up through
/// `onChange`, Reset and the size slider flow down through `updateUIView`.
/// The selection goes both ways the same way. Equality is checked before
/// writing down so the round trip settles instead of looping.
private struct TouchLayoutEditorCanvasRepresentable: UIViewRepresentable {
    @Binding var overrides: TouchOverlayLayoutOverrides
    @Binding var selection: TouchOverlayControl?

    func makeUIView(context: Context) -> TouchLayoutEditorCanvas {
        let canvas = TouchLayoutEditorCanvas(overrides: overrides)
        canvas.selection = selection
        canvas.onChange = { overrides = $0 }
        canvas.onSelect = { selection = $0 }
        return canvas
    }

    func updateUIView(_ canvas: TouchLayoutEditorCanvas, context: Context) {
        if canvas.overrides != overrides {
            canvas.overrides = overrides
        }
        if canvas.selection != selection {
            canvas.selection = selection
        }
    }
}
