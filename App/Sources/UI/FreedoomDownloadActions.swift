import SwiftUI

/// A game page's action buttons while the game is waiting on the Get
/// Freedoom download (issue #568).
///
/// Play on such a page offers the download (#505), and once the offer was
/// accepted the page showed nothing more until the files had landed: the
/// progress, Cancel and the failure were drawn only by the shelf's
/// `GetFreedoomTile`, which on an iPhone is under the pushed page. This
/// puts the same download on the page, read from the same `GetFreedoom` the
/// tile reads:
///
/// - while it downloads or is being added, the buttons give way to the
///   download's progress, in the tile's words and with its ring, which
///   cancels as the tile's does. Nothing here looks like it starts a game;
/// - after a failure the buttons are back, with the tile's short reason
///   under them, and Play offers the download again.
///
/// A view of its own, with the model read in its own body, so a download's
/// progress re-runs this and not the whole page, and so the page's `game`
/// is not read each time the progress moves
/// (`docs/learnings/swiftui-does-not-see-the-file-system.md`).
struct FreedoomDownloadActions<Actions: View>: View {
    /// The shelf's download, or nil when this game is not waiting on it:
    /// then the buttons are drawn as they are for any game.
    let model: GetFreedoom?
    @ViewBuilder var actions: Actions

    var body: some View {
        switch model?.state {
        case nil, .offered(failure: nil):
            actions
        case .offered(let failure?):
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                actions
                // Not a `Label`: in a form row one is set out as a list
                // row's is, its title a column away from its icon.
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(failure)
                }
                    .font(Theme.Typography.secondary.weight(.semibold))
                    .foregroundStyle(Color.appWarning)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(failure)
                    .accessibilityHint("Freedoom was not downloaded. Play offers the download again.")
                    .accessibilityIdentifier("gamePageFreedoomFailure")
            }
        case .downloading(let received, let expected):
            status(.downloading(received: received, expected: expected), title: "Downloading Freedoom") {
                Button {
                    model?.cancel()
                } label: {
                    ProgressRing(fraction: GetFreedoomTile.fraction(received, expected))
                        .frame(minWidth: Theme.minimumTapTarget, minHeight: Theme.minimumTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel Download")
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityValue("\(Int((GetFreedoomTile.fraction(received, expected) * 100).rounded())) percent")
                .accessibilityIdentifier("gamePageFreedoomCancel")
            }
        case .importing:
            status(.importing, title: "Adding Freedoom") {
                ProgressView()
                    .tint(.white)
                    .fixedSize()
                    .frame(minWidth: Theme.minimumTapTarget, minHeight: Theme.minimumTapTarget)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The download where the buttons were: what is happening and how far
    /// it has got, then its control. The secondary button's surface and
    /// hairline, so it sits in the caption as they do, and neither the
    /// accent nor a play symbol.
    private func status(_ state: GetFreedoom.State, title: String,
                        @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs / 2) {
                Text(title)
                    .font(Theme.Typography.button)
                    .foregroundStyle(.white)
                if case .downloading = state {
                    Text(GetFreedoomTile.subtitle(for: state))
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Color.appSecondaryText)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // One element that reads what the tile's words read.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(GetFreedoomTile.accessibilityLabel(for: state))
            .accessibilityIdentifier("gamePageFreedoomStatus")
            control()
        }
        .padding(.leading, Theme.Spacing.base)
        .padding(.trailing, Theme.Spacing.sm)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(maxWidth: .infinity, minHeight: Theme.minimumTapTarget)
        .background(Color.appSurface,
                    in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(Color.appHairline, lineWidth: Theme.tileHairlineWidth)
        )
    }
}
