import Foundation

struct LaunchPlan {
    let arguments: [String]
    let scheme: TouchControlScheme
}

/// How a launch enters the game.
enum LaunchMode {
    /// The engine's own entry point: title screen, then the player's menus.
    case newGame
    /// Straight into the item's most recently modified loadable save, via
    /// `-loadgame` (see `EngineSaveSlot`). Falls back to `.newGame`'s argv when
    /// the item has no loadable save, so an item without saves is unchanged.
    case continueNewest
}

enum GameLaunchError: Error, Equatable {
    /// A file the game loads has no row, or its row has no file on disk.
    case missingWAD(UUID)
}

/// Why a game cannot start a session, known before the engine is asked
/// (`LibraryService.launchBlocker(for:)`). A game with a file that is not on
/// disk must never reach the engine: its own alert for that is a path
/// ("IWAD file '…/freedoom2.wad' not found!"), and the game would be stamped
/// as played for a session that never ran (#505's review).
enum LaunchBlocker: Equatable {
    /// Every file that is missing is Freedoom 0.13.0, which the Get Freedoom
    /// download brings back under the same rows: the games of a player who
    /// updated straight from a build that bundled Freedoom (#503), or whose
    /// copy was removed in the Files app. The launch offers that download.
    case needsFreedoom
    /// Some other file is missing; only the player can bring it back.
    case missingFile
}

/// The sentence the shelf shows when a launch cannot even build its argv.
enum LaunchFailure {
    static func message(for error: Error) -> String {
        if case LaunchArgumentsError.missingBase = error {
            return "This game needs a base game. Choose one on its page."
        }
        return "A file in this game is missing from the library."
    }
}

/// Turns a `Game` into a ready-to-run `LaunchPlan`: builds engine argv,
/// resolves the effective touch scheme (per-game override ?? global), and
/// stamps `lastPlayed`. Saves are keyed by the game's id.
@MainActor
enum GameLauncher {
    static func prepare(_ game: Game, library: LibraryService,
                        mode: LaunchMode = .newGame,
                        at date: Date = .now) throws -> LaunchPlan {
        let scheme = TouchControlScheme.effective(override: game.schemeOverrideRaw)
        let loadGameSlot = mode == .continueNewest ? continuableSlot(for: game, library: library) : nil
        let args = try LaunchArguments.build(game: game, resolve: { id in
            guard let wad = try library.wad(id: id), let kind = wad.kind,
                  // A row whose file is gone is as missing as no row: the
                  // engine must not be the one to find out, and nothing is
                  // stamped as played (the throw comes before `markPlayed`).
                  library.fileStatus(for: wad) != .missing else {
                throw GameLaunchError.missingWAD(id)
            }
            return ResolvedFile(url: library.fileURL(for: wad), kind: kind)
        }, loadGameSlot: loadGameSlot)
        try library.markPlayed(game, at: date)
        return LaunchPlan(arguments: args, scheme: scheme)
    }

    /// The `-loadgame` slot a Continue on `game` would resume, or `nil` when it
    /// has nothing resumable. Also what the UI asks to decide whether to offer
    /// Continue at all, so the offer and the launch can never disagree.
    static func continuableSlot(for game: Game, library: LibraryService) -> Int? {
        EngineSaveSlot.newestLoadGameArgument(in: library.saveSlots(forKey: game.id))
    }
}
