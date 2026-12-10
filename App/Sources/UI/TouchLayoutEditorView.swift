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
struct TouchLayoutEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var overrides = TouchOverlayLayoutOverrides.current()
    @State private var selection: TouchOverlayControl?

    var body: some View {
        ZStack(alignment: .top) {
            TouchLayoutEditorCanvasRepresentable(overrides: $overrides, selection: $selection)
                .ignoresSafeArea()

            // The reader's size is the window less its safe area, which is
            // the rect the canvas lays MAP and MENU out in.
            GeometryReader { proxy in
                VStack(spacing: 6) {
                    TouchLayoutEditorToolbar(
                        cancel: { dismiss() },
                        reset: { overrides = .none },
                        done: {
                            overrides.save()
                            dismiss()
                        })

                    // The hint gives its place to the slider: the band is
                    // short on a phone held sideways, and whoever has
                    // selected a button has found out how.
                    if selection == nil {
                        Text("Drag a button where your thumb wants it. Tap one to change its size.")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.6))
                            .multilineTextAlignment(.center)
                    }

                    TouchLayoutEditorSizeControl(overrides: $overrides, selection: $selection)
                        .frame(maxWidth: TouchLayoutEditorSizeControl.maximumWidth)
                }
                .frame(maxWidth: TouchLayoutEditorToolbar.availableWidth(in: proxy.size))
                .padding(.top, 4)
                .frame(maxWidth: .infinity)
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .background(Color.black)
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
/// size as a percentage of the default, so the slider needs no second label
/// beside it in a band that has no width to spare.
struct TouchLayoutEditorSizeControl: View {
    @Binding var overrides: TouchOverlayLayoutOverrides
    @Binding var selection: TouchOverlayControl?

    /// The widest the control is drawn. The band between MAP and MENU is
    /// over a thousand points on an iPad, and a slider that long is all
    /// travel: about the width of a phone's band is enough.
    static let maximumWidth: CGFloat = 320

    /// The slider moves in whole reference points.
    static let step: CGFloat = 1

    /// `control`'s diameter in reference points: the player's, or its default.
    static func diameter(of control: TouchOverlayControl,
                         in overrides: TouchOverlayLayoutOverrides) -> CGFloat {
        overrides.diameter(for: control) ?? control.baseDiameter
    }

    /// The diameter as a whole percentage of the control's default.
    static func percent(of control: TouchOverlayControl,
                        in overrides: TouchOverlayLayoutOverrides) -> Int {
        Int((diameter(of: control, in: overrides) / control.baseDiameter * 100).rounded())
    }

    static func name(of control: TouchOverlayControl) -> String {
        TouchLayoutEditorCanvas.names[control] ?? control.rawValue
    }

    /// What the menu's label says: which button, and how big.
    static func title(for selection: TouchOverlayControl?,
                      in overrides: TouchOverlayLayoutOverrides) -> String {
        guard let control = selection else { return "Button Size" }
        return "\(name(of: control)) size: \(percent(of: control, in: overrides))%"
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
                    Text(Self.title(for: selection, in: overrides))
                        .multilineTextAlignment(.center)
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                .font(.footnote)
            }
            .accessibilityIdentifier("layoutEditorSizeMenu")

            if let control = selection {
                Slider(value: Binding(
                    get: { Double(Self.diameter(of: control, in: overrides)) },
                    set: { overrides.setDiameter(CGFloat($0), for: control) }),
                       in: Double(TouchOverlayLayoutOverrides.diameterRange.lowerBound)
                           ... Double(TouchOverlayLayoutOverrides.diameterRange.upperBound),
                       step: Double(Self.step)) {
                    Text("\(Self.name(of: control)) size")
                }
                .accessibilityValue("\(Self.percent(of: control, in: overrides)) percent")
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
