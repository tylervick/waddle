import SwiftUI

/// The two button treatments the shell draws itself (design-system spec §3):
/// native glass capsules, the same family as the toolbar's glass circles and
/// the Get pill (#708).
///
/// Primary is the one accent, worn by the primary action of whichever screen
/// is showing: Add Your Games on a factory shelf, Continue or Play on the game
/// page. It is glass tinted with the accent. Secondary is plain glass, for the
/// action that sits next to it (New Game beside Continue).
///
/// The owner tried a bevelled pixel block first (#715's first commit) on a
/// phone and did not like it; of five directions they chose this one, native
/// glass with one pixel accent (`PixelImportGlyph`).
///
/// Why a style of our own rather than `.borderedProminent` or
/// `.glassProminent`:
/// - The accent is a light green, and the system's default white label
///   measures 1.29:1 against it. A style that sets `Theme.onAccent` itself
///   cannot be forgotten at the next call site (the game page once shipped
///   the white label).
/// - `.glassProminent` honours a black label, but at `.large` it draws a
///   50 pt capsule and at `.regular` a shorter one; the shelf's and the game
///   page's height budgets are built on the frame below, which this style
///   keeps exactly.
///
/// The press is drawn here (`WaddleButtonPress`), not by `.interactive()`
/// glass: on iOS 27 a tap on a context menu shown over interactive glass is
/// swallowed, so a tile's menu over Add Your Games at an accessibility text
/// size could not open Details (`GamePageTests`; see
/// `docs/learnings/interactive-glass-swallows-menu-taps.md`). Apple's
/// `.glassProminent` fails the same way.
struct WaddlePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.button)
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? Theme.onAccent : Color.appSecondaryText)
            .waddleButtonFrame()
            .glassEffect(isEnabled ? Theme.primaryButtonGlass : Theme.disabledButtonGlass,
                         in: Capsule())
            .contentShape(Capsule())
            .waddlePress(configuration.isPressed, reduceMotion: reduceMotion)
    }
}

struct WaddleSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.button)
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? Color.white : Color.appSecondaryText)
            .waddleButtonFrame()
            .glassEffect(isEnabled ? Theme.secondaryButtonGlass : Theme.disabledButtonGlass,
                         in: Capsule())
            .contentShape(Capsule())
            .waddlePress(configuration.isPressed, reduceMotion: reduceMotion)
    }
}

extension Theme {
    /// The primary button: glass tinted with the one accent. Not
    /// `.interactive()`; see `WaddlePrimaryButtonStyle`.
    static let primaryButtonGlass: Glass = .regular.tint(.appAccent)
    /// The secondary button: the toolbar's plain glass.
    static let secondaryButtonGlass: Glass = .regular
    /// Either button while disabled: plain glass, with the secondary text
    /// colour as its label.
    static let disabledButtonGlass: Glass = .regular
}

/// The press both styles draw, close to iOS 26 glass under a finger: the
/// capsule grows a little and brightens, on a spring. Under Reduce Motion it
/// only brightens.
enum WaddleButtonPress {
    static let grownScale: CGFloat = 1.04
    static let brightening: Double = 0.08
    static let animation: Animation = .spring(duration: 0.25, bounce: 0.3)

    static func scale(isPressed: Bool, reduceMotion: Bool) -> CGFloat {
        isPressed && !reduceMotion ? grownScale : 1
    }

    static func brightness(isPressed: Bool) -> Double {
        isPressed ? brightening : 0
    }
}

private extension View {
    func waddlePress(_ isPressed: Bool, reduceMotion: Bool) -> some View {
        scaleEffect(WaddleButtonPress.scale(isPressed: isPressed, reduceMotion: reduceMotion))
            .brightness(WaddleButtonPress.brightness(isPressed: isPressed))
            .animation(WaddleButtonPress.animation, value: isPressed)
    }

    /// The frame both styles have always had, which the shelf's and the game
    /// page's height budgets are built on: the label plus
    /// `Theme.buttonVerticalPadding` above and below, at least
    /// `Theme.minimumTapTarget` high, `Theme.Spacing.base` either side.
    func waddleButtonFrame() -> some View {
        padding(.horizontal, Theme.Spacing.base)
            .padding(.vertical, Theme.buttonVerticalPadding)
            .frame(maxWidth: .infinity, minHeight: Theme.minimumTapTarget)
    }
}

extension ButtonStyle where Self == WaddlePrimaryButtonStyle {
    static var waddlePrimary: WaddlePrimaryButtonStyle { WaddlePrimaryButtonStyle() }
}

extension ButtonStyle where Self == WaddleSecondaryButtonStyle {
    static var waddleSecondary: WaddleSecondaryButtonStyle { WaddleSecondaryButtonStyle() }
}

/// The control's one piece of pixel art (#708): a hand-placed 8×8 "import"
/// glyph, an arrow down into a tray, on Add Your Games. Drawn in the label's
/// colour on whole cells, 2 pt each, so it sits on the same grid as the wall
/// and never smears.
///
/// At the accessibility text sizes it is left out, as `WaddleRowLabelStyle`
/// leaves out a row's icon: the title alone keeps the room the shelf's
/// height budget gives it.
struct PixelImportGlyph: View {
    /// One row per string, `#` for a filled cell.
    static let rows = [
        "...##...",
        "...##...",
        "...##...",
        ".######.",
        "..####..",
        "#..##..#",
        "#......#",
        "########",
    ]
    static let cellSize: CGFloat = 2
    static var side: CGFloat { CGFloat(rows.count) * cellSize }

    /// The filled cells as rectangles, in points from the glyph's origin.
    static var cells: [CGRect] {
        rows.enumerated().flatMap { y, row in
            row.enumerated().compactMap { x, c in
                c == "#" ? CGRect(x: CGFloat(x) * cellSize, y: CGFloat(y) * cellSize,
                                  width: cellSize, height: cellSize) : nil
            }
        }
    }

    var body: some View {
        Canvas { context, _ in
            var path = Path()
            for cell in Self.cells { path.addRect(cell) }
            context.fill(path, with: .foreground)
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityHidden(true)
    }
}

/// Add Your Games' label: the pixel glyph and the title at the ordinary text
/// sizes, the title alone at the accessibility sizes. Its accessibility label
/// is the title either way.
struct AddYourGamesLabel: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Text("Add Your Games")
        } else {
            Label {
                Text("Add Your Games")
            } icon: {
                PixelImportGlyph()
            }
        }
    }
}
