import SwiftUI

/// The two button treatments the shell draws itself (design-system spec §3),
/// drawn as bevelled pixel blocks: the "acid" buttons (#708).
///
/// Primary is the one accent, worn by the primary action of whichever screen
/// is showing: Add Your Games on a factory shelf, Continue or Play on the game
/// page. Secondary is a dark grey block, for the action that sits next to it
/// (New Game beside Continue).
///
/// Why a style of our own rather than `.borderedProminent`: the accent is a
/// light green, and the system style's default white label measures 1.29:1
/// against it. The shelf fixed that with a `.foregroundStyle(.black)` at one
/// call site; the game page did not, and shipped the contrast failure. A
/// style that sets `Theme.onAccent` itself cannot be forgotten at the next
/// call site.
struct WaddlePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        WaddlePixelButtonBody(kind: .primary, isPressed: configuration.isPressed,
                              isEnabled: isEnabled) { configuration.label }
    }
}

struct WaddleSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        WaddlePixelButtonBody(kind: .secondary, isPressed: configuration.isPressed,
                              isEnabled: isEnabled) { configuration.label }
    }
}

/// What both styles draw, split out so the design-system previews can show a
/// pressed button without a finger on it.
///
/// The frame is what it was before the bevel (#708): the label plus
/// `Theme.buttonVerticalPadding` above and below, at least
/// `Theme.minimumTapTarget` high, and `Theme.Spacing.base` either side; the
/// shelf's and the game page's height budgets are built on it. The block,
/// its slot and the 4 pt sink are all drawn inside that frame, and the label
/// is moved with `offset`, which does not change layout, to sit on the face.
///
/// No state is made with opacity, and a press is a step, never a slide:
/// the change of state is drawn with animations disabled, so Reduce Motion
/// sees the same sunk block as everyone else.
struct WaddlePixelButtonBody<Label: View>: View {
    let kind: PixelBlock.Kind
    let isPressed: Bool
    let isEnabled: Bool
    @ViewBuilder let label: Label

    private var state: PixelBlock.State {
        !isEnabled ? .disabled : isPressed ? .pressed : .idle
    }

    private var labelColor: Color {
        switch (kind, state) {
        case (_, .disabled): Theme.ButtonPalette.disabledLabel.color
        case (.primary, _): Theme.onAccent
        case (.secondary, .pressed): Theme.ButtonPalette.secondaryPressedLabel.color
        case (.secondary, .idle): Theme.ButtonPalette.secondaryLabel.color
        }
    }

    var body: some View {
        label
            .font(Theme.Typography.button)
            .foregroundStyle(labelColor)
            .offset(y: PixelBlock.labelOffset(pressed: state == .pressed))
            .padding(.horizontal, Theme.Spacing.base)
            .padding(.vertical, Theme.buttonVerticalPadding)
            .frame(maxWidth: .infinity, minHeight: Theme.minimumTapTarget)
            .background { PixelBlockView(kind: kind, state: state) }
            .contentShape(Rectangle())
            .transaction { $0.animation = nil }
    }
}

extension ButtonStyle where Self == WaddlePrimaryButtonStyle {
    static var waddlePrimary: WaddlePrimaryButtonStyle { WaddlePrimaryButtonStyle() }
}

extension ButtonStyle where Self == WaddleSecondaryButtonStyle {
    static var waddleSecondary: WaddleSecondaryButtonStyle { WaddleSecondaryButtonStyle() }
}
