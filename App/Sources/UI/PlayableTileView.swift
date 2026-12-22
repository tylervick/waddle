import SwiftUI
import UIKit

/// Renders a single playable tile (spec §5): TITLEPIC art on a 4:3 shape, the
/// title on a bottom scrim, one shared corner radius. Wrapped by callers in a
/// `Button` for the tap action and the accessibility identifier/context menu,
/// since those differ per caller — the VoiceOver label goes on that same
/// button, so it replaces the whole tile's contents rather than reading them
/// out piecemeal.
///
/// `subtitle` is optional and unset on the shelf: the shelf mixes base games
/// and modded games in one grid with no kind labels (spec §2), so identity
/// comes from the art and the recognized title alone.
struct PlayableTileView: View {
    /// What a game waiting on the Get Freedoom download wears: that it needs
    /// one, and its size, before any tap (the same size the Get tile shows).
    static var needsDownloadBadge: String { "Needs download · \(FreedoomRelease.sizeText)" }

    let game: Game
    var subtitle: String?
    let library: LibraryService
    /// The tile's shape. 4:3 everywhere but the shelf in a window too short
    /// for a one-column tile, where the shelf passes a wider one
    /// (`PlayableTileLayout.tileAspectRatio(width:viewportHeight:contentPadding:)`).
    var aspectRatio: CGFloat = Theme.tileAspectRatio
    /// Whether the game is waiting on the Get Freedoom download
    /// (`LibraryService.needsFreedoomDownload`), as the caller last found it.
    /// An input, with `filesRevision`, and not asked of the library in this
    /// body: the answer is on disk, where SwiftUI sees no change, so a tile
    /// that asked for itself kept "Needs download" after the download had
    /// landed (#505's second review).
    var needsDownload = false
    /// `LibraryService.filesRevision` as the caller last read it; the art
    /// is loaded again when it moves (`TitleArtView`).
    var filesRevision = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        TitleArtView(game: game, library: library, aspectRatio: aspectRatio, filesRevision: filesRevision)
            .overlay(alignment: .bottom) { scrim }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            // The hairline that makes the tile an object (spec §5, amended
            // 2026-08-21): edge-to-edge art against the near-black page has
            // no boundary of its own, so without a stroke two adjacent tiles
            // read as one continuous poster whatever the gap between them.
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(Color.appHairline, lineWidth: Theme.tileHairlineWidth)
            )
            .overlay(alignment: .topTrailing) {
                // A warning, not a call to action: the badge used to wear the
                // accent, which spec §5 reserves for primary actions, so an
                // unpaired game looked like it was inviting a tap.
                if game.baseID == nil {
                    StatusBadge("Needs a base game", tone: .warning)
                        .padding(Theme.Spacing.sm)
                        .accessibilityIdentifier("unpairedBadge")
                } else if needsDownload {
                    // Its Freedoom file is not on this device (#505): the
                    // tile must not look playable, and a tap offers the Get
                    // Freedoom download rather than starting a session.
                    StatusBadge(Self.needsDownloadBadge, tone: .warning)
                        .padding(Theme.Spacing.sm)
                        .accessibilityIdentifier("needsDownloadBadge")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
    }

    /// The title's bed: a bottom-anchored gradient dark enough to keep white
    /// type legible over whatever the art happens to be there. It sits over the
    /// flat fallback tile too, so both states put the title in the same place.
    ///
    /// Every metric comes from `PlayableTileLayout` rather than being a literal
    /// here, because the scrim now has a ceiling to stay under — at most 40% of
    /// the tile at one line — and a budget checked against numbers the view does
    /// not actually draw with would not be checking anything.
    ///
    /// `lineLimit(1)` up to the default text size, where this used to allow
    /// two: on a 4:3 tile a second line puts the scrim straight back over that
    /// ceiling. The cost is accepted knowingly — long preset names such as
    /// "Freedoom Phase 2 + SCYTHE" truncate. VoiceOver is unaffected: the
    /// accessibility label sits on the wrapping `Button` and replaces the
    /// tile's contents, so the spoken title is still the whole one.
    ///
    /// Above the default size the title has two lines
    /// (`PlayableTileLayout.titleLineLimit`): the ceiling is a budget for the
    /// default size, and a reader who asked for larger type is owed the name
    /// before the art.
    private var scrim: some View {
        VStack(alignment: .leading, spacing: PlayableTileLayout.titleSubtitleSpacing) {
            title
                .foregroundStyle(.white)
            if let subtitle {
                Text(subtitle)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Color.appSecondaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PlayableTileLayout.scrimHorizontalPadding)
        .padding(.top, PlayableTileLayout.scrimTopPadding)
        .padding(.bottom, PlayableTileLayout.scrimBottomPadding)
        .background(TileScrimBackground())
    }

    private var title: some View {
        PlayableTileTitle(name: game.name)
    }
}

/// What a tile's words stand on: a gradient over the art, or the opaque
/// surface with Reduce Transparency on. The same size either way.
struct TileScrimBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            Color.appSurface
        } else {
            // Weighted stops, not a linear two-stop ramp: with 0 → 0.85 the
            // title's baseline sat in the ramp's thin half and the type read
            // as printed straight on the art, colliding with the wordmark
            // TITLEPIC itself carries (2026-08-21 design pass). Pulling the
            // bed to near-full density by the title's top keeps the fade but
            // gives the text an actual ground. Same height, same ceiling —
            // `PlayableTileLayout`'s numbers are untouched.
            LinearGradient(stops: [.init(color: .black.opacity(0), location: 0),
                                   .init(color: .black.opacity(0.75), location: 0.55),
                                   .init(color: .black.opacity(0.92), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// A tile's title: its own type so a test can lay it out in a line of a
/// chosen width (issue #458), as `ImportNoticeBannerTests` does a banner.
struct PlayableTileTitle: View {
    let name: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        title
    }

    @ViewBuilder
    private var title: some View {
        let lines = PlayableTileLayout.titleLineLimit(
            largerThanDefaultText: dynamicTypeSize > .large)
        if lines == 1 {
            oneLineTitle
        } else {
            // Larger type than the default (issue #426). The one-line shrink
            // reaches 0.85 and no further; from one Dynamic Type step up
            // "Freedoom Phase 1" and "Freedoom Phase 2" need less than that
            // in a two-column tile and were both cut before the digit.
            //
            // So: the one line, shrunk as before, wherever that holds the
            // whole name, and otherwise the name at its own size on a second
            // line. `ViewThatFits` takes the first whose ideal width fits,
            // and the one line declares the least it can be drawn in.
            ViewThatFits(in: .horizontal) {
                oneLineTitle
                    .frame(idealWidth: PlayableTileLayout.oneLineTitleMinimumWidth(
                        shrunkWidth: shrunkTitleWidth))
                // `WholeWordText` and not a `Text` with a scale factor: a
                // wrapped `Text` breaks a word wider than its line rather
                // than shrink
                // (`docs/learnings/words-broken-mid-word-at-accessibility-sizes.md`).
                // Its smaller sizes are plain system fonts, so the weight is
                // put back here. A name longer than the lines still truncates.
                WholeWordText(name, textStyle: Theme.Typography.tileTitleStyle)
                    .font(Theme.Typography.tileTitle)
                    .fontWeight(.semibold)
                    .lineLimit(lines)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    private var oneLineTitle: some View {
        Text(name)
            .font(Theme.Typography.tileTitle)
            .lineLimit(1)
            // Shrink a little before truncating: two games whose names
            // differ only in their last character must not read the same
            // (issue #353). Still one line, so the scrim's height and its
            // ceiling are untouched.
            .minimumScaleFactor(PlayableTileLayout.titleMinimumScaleFactor)
    }

    /// The name on one line at the smallest size the one-line title shrinks
    /// to, as `UIFont` measures it: set in the font at that size, not the
    /// full width scaled, which is narrower (issue #458). The font is the one
    /// for the environment's text size, so a change of it measures again and
    /// a test can lay the title out at any size.
    private var shrunkTitleWidth: CGFloat {
        Self.shrunkWidth(of: name, at: dynamicTypeSize)
    }

    static func shrunkWidth(of name: String, at size: DynamicTypeSize) -> CGFloat {
        let font = UIFont.preferredFont(
            forTextStyle: Theme.Typography.tileTitleStyle,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size)))
        let shrunk = font.withSize(font.pointSize * PlayableTileLayout.titleMinimumScaleFactor)
        return (name as NSString).size(withAttributes: [.font: shrunk]).width
    }
}
