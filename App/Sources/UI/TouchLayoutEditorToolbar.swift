import SwiftUI

/// The layout editor's one pill, top centre: close, undo, redo, the layouts
/// menu and Done.
///
/// Over the paused game (issue #748) it is the same pill with less in it:
/// undo, redo, a hairline and Done. There is nothing to close without
/// saving there, and no layouts menu, so `close` and `layouts` are nil.
///
/// Five things in one row at every text size. It was five words and arrows
/// in five arrangements, chosen by width, because words grow with the
/// player's text and the band between MAP and MENU on a phone held upright
/// does not (docs/learnings/the-layout-editor-toolbar-has-no-line-to-spare.md).
/// Four are symbols now, so the row does what the system's own bars do: its
/// text stops growing at `largestText`, and at the sizes past that a long
/// press on any of the five shows it large in the middle of the screen.
struct TouchLayoutEditorToolbar: View {
    /// Between the pill and the top of the safe area.
    static let topPadding: CGFloat = 4
    /// Kept clear between the pill and each of MAP and MENU.
    static let clearance: CGFloat = 8
    static let height: CGFloat = 44
    static let largestText = DynamicTypeSize.xLarge

    /// Never offered less than this, however small the window: narrower than
    /// one word at a large text size helps nobody, and the feedback banner
    /// measures itself against it too.
    static let minimumWidth: CGFloat = 120

    /// The widest the pill may be in a window whose safe area is
    /// `safeAreaSize`: the band between MAP and MENU where the overlay puts
    /// them by default, less `clearance` on each side, and never less than
    /// `minimumWidth`.
    static func availableWidth(in safeAreaSize: CGSize) -> CGFloat {
        let layout = TouchOverlayLayout(bounds: CGRect(origin: .zero, size: safeAreaSize),
                                        safeAreaInsets: .zero, hudReserve: 0)
        let band = layout.defaultFrame(for: .menu).minX - layout.defaultFrame(for: .automap).maxX
        return max(minimumWidth, band - clearance * 2)
    }

    /// Whether there is a step to take back and one to put back.
    var canUndo = false
    var canRedo = false
    /// The symbol of the shape on screen, and whether its menu is open.
    var layoutsSymbol = "rectangle.portrait"
    var layoutsLabel = "Layouts"
    var isShowingLayouts = false
    /// Nil leaves the button out.
    let close: (() -> Void)?
    var undo: () -> Void = {}
    var redo: () -> Void = {}
    /// Nil leaves the menu's button, and the hairline before it, out.
    var layouts: (() -> Void)? = {}
    let done: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if let close {
                button("Close", "xmark", "layoutEditorCancelButton", action: close)
            }
            button("Undo", "arrow.uturn.backward", "layoutEditorUndoButton", enabled: canUndo, action: undo)
            button("Redo", "arrow.uturn.forward", "layoutEditorRedoButton", enabled: canRedo, action: redo)
            if let layouts {
                separator
                Button(action: layouts) {
                    HStack(spacing: 4) {
                        Image(systemName: layoutsSymbol)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                            .rotationEffect(.degrees(isShowingLayouts ? 180 : 0))
                    }
                    .padding(.horizontal, 6)
                    .frame(minHeight: 32)
                    .background(.white.opacity(isShowingLayouts ? 0.16 : 0), in: Capsule())
                    .padding(.horizontal, 2)
                    .frame(minHeight: Self.height)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(layoutsLabel)
                .accessibilityIdentifier("layoutEditorLayoutsButton")
                .accessibilityShowsLargeContentViewer { Label("Layouts", systemImage: layoutsSymbol) }
            }
            separator
            Button(action: done) {
                Text("Done").fontWeight(.semibold).lineLimit(1).fixedSize()
                    .padding(.horizontal, 8)
                    .frame(minHeight: Self.height)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("layoutEditorDoneButton")
            .accessibilityShowsLargeContentViewer()
        }
        .font(.body)
        .foregroundStyle(TouchLayoutEditorStyle.text)
        .padding(.horizontal, 4)
        .touchLayoutEditorSurface(in: Capsule())
        .dynamicTypeSize(...Self.largestText)
    }

    private var separator: some View {
        Rectangle().fill(TouchLayoutEditorStyle.separator).frame(width: 1, height: 20)
    }

    private func button(_ label: String, _ symbol: String, _ identifier: String, enabled: Bool = true,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .fontWeight(.medium)
                .opacity(enabled ? 1 : 0.3)
                .frame(minWidth: 36, minHeight: Self.height)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: symbol) }
    }
}
