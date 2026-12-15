#if DEBUG
import SwiftUI

/// The design system's components, one canvas each, in every state they have
/// (design-system spec §3). The repo has no automated eye, so this is where a
/// human one plugs in before trusting that a token change still composes —
/// `docs/learnings/geometry-tests-cannot-see-the-screen.md`.
private struct ComponentSheet: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                group("Buttons") {
                    ButtonBoard()
                    Button("Play") {}.buttonStyle(.waddlePrimary)
                    Button("Play") {}.buttonStyle(.waddlePrimary).disabled(true)
                }
                group("Badges") {
                    HStack(spacing: Theme.Spacing.sm) {
                        StatusBadge("Needs a base game", tone: .warning)
                        StatusBadge("Missing", tone: .danger)
                        StatusBadge("Bundled", tone: .neutral)
                    }
                }
                group("Empty state") {
                    EmptyStateView(systemImage: "clock.arrow.circlepath", title: "No saves yet")
                    EmptyStateView(systemImage: "eye.slash", title: "Nothing is hidden.",
                                   hint: "Long-press a tile on the shelf to hide it.")
                }
                group("Card") {
                    VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        Text("Bring your own WADs, or start with the Freedoom games below.")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(Color.appSecondaryText)
                        Button("Add Your Games") {}.buttonStyle(.waddlePrimary)
                    }
                    .waddleCard()
                }
                group("Type") {
                    Text("Hero title").font(Theme.Typography.heroTitle)
                    Text("Tile title").font(Theme.Typography.tileTitle)
                    Text("Body").font(.body)
                    Text("Secondary").font(Theme.Typography.secondary)
                        .foregroundStyle(Color.appSecondaryText)
                    Text("Caption").font(Theme.Typography.caption)
                        .foregroundStyle(Color.appSecondaryText)
                    Text("mono 798acebd").font(Theme.Typography.mono)
                        .foregroundStyle(Color.appSecondaryText)
                }
                group("Wordmark") {
                    Image("WaddleWordmark")
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(height: Theme.wordmarkHeight)
                }
            }
            .padding(Theme.Spacing.base)
        }
        .background(Color.appBackground)
        .preferredColorScheme(.dark)
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            WaddleSectionHeader(title)
            content()
        }
    }
}

/// The button board (#708): idle, pressed and disabled for both styles, the
/// three labels the shell puts on them. Pressed is drawn by
/// `WaddlePixelButtonBody` directly, since no preview holds a finger down.
private struct ButtonBoard: View {
    private enum Row: String, CaseIterable { case idle = "Idle", pressed = "Pressed", disabled = "Disabled" }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            ForEach(Row.allCases, id: \.self) { row in
                Text(row.rawValue).font(Theme.Typography.caption)
                    .foregroundStyle(Color.appSecondaryText)
                AccessibilityStack(spacing: Theme.Spacing.md) {
                    face(.primary, row) { HeroSideBySideCaption.continueLabel }
                    face(.secondary, row) { HeroSideBySideCaption.newGameLabel }
                }
                face(.primary, row) { Text("Add Your Games") }
            }
        }
    }

    private func face<L: View>(_ kind: PixelBlock.Kind, _ row: Row,
                               @ViewBuilder label: () -> L) -> some View {
        WaddlePixelButtonBody(kind: kind, isPressed: row == .pressed,
                              isEnabled: row != .disabled, label: label)
    }
}

/// The largest accessibility size, where Continue and New Game stack and
/// each keeps its label on one line (#708).
private struct LargestTextButtons: View {
    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            Button {} label: { HeroSideBySideCaption.continueLabel }.buttonStyle(.waddlePrimary)
            Button {} label: { HeroSideBySideCaption.newGameLabel }.buttonStyle(.waddleSecondary)
            Button("Add Your Games") {}.buttonStyle(.waddlePrimary)
        }
        .padding(Theme.Spacing.base)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.appBackground)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Components") {
    ComponentSheet()
}

#Preview("Components, accessibility3") {
    ComponentSheet()
        .dynamicTypeSize(.accessibility3)
}

// The menus' backdrop alone (#707), at the sizes it will stand behind, in
// points: an iPhone 18 Pro, an open iPhone Duo held wide and a 13-inch iPad,
// CI's three devices. No screen uses it yet; these are where its review looks.
#Preview("Backdrop, iPhone", traits: .fixedLayout(width: 402, height: 874)) {
    WallBackdrop(ground: .wallAndPool)
}

#Preview("Backdrop, iPhone, wall only", traits: .fixedLayout(width: 402, height: 874)) {
    WallBackdrop(ground: .wall)
}

#Preview("Backdrop, iPhone, 3 steps darker", traits: .fixedLayout(width: 402, height: 874)) {
    WallBackdrop(ground: .wallAndPool, darkening: 3)
}

#Preview("Backdrop, iPhone Duo open", traits: .fixedLayout(width: 951, height: 669)) {
    WallBackdrop(ground: .wallAndPool)
}

#Preview("Backdrop, iPhone Duo open, wall only", traits: .fixedLayout(width: 951, height: 669)) {
    WallBackdrop(ground: .wall)
}

#Preview("Backdrop, iPad", traits: .fixedLayout(width: 1032, height: 1376)) {
    WallBackdrop(ground: .wallAndPool)
}

#Preview("Backdrop, iPad, wall only", traits: .fixedLayout(width: 1032, height: 1376)) {
    WallBackdrop(ground: .wall)
}

#Preview("Buttons, largest text") {
    LargestTextButtons()
}
#endif
