import Foundation
import SwiftData

/// What you play (spec §2.2): one base IWAD, zero or more other files in load
/// order, and everything that used to be split between an IWAD `WADFile` and
/// the old preset model — compat, touch-layout override, hidden flag, last
/// played. Its `id` is the saves key: `LibraryService.savesDirectory(forGameID:)`.
///
/// A base game (`isBaseGame`) is the IWAD's own game. Its `id` *is* the IWAD's
/// `WADFile.id` — `baseGame(for:)` is the only way one is made — which is what
/// keeps `Documents/Saves/<id>/` where the pre-`Game` build left it. A base
/// game cannot be deleted (hide it) and its base cannot change.
@Model
final class Game {
    @Attribute(.unique) var id: UUID
    var name: String
    /// An IWAD `WADFile`; `nil` means unpaired — the tile shows "Needs a base
    /// game" (plan 2) and the launcher refuses with `LaunchArgumentsError.missingBase`.
    var baseID: UUID?
    /// Who gave the game its base (`BasePairing`), which decides whether a
    /// real IWAD imported later may take it off the app's Freedoom (spec
    /// §4.1, issue #575). `nil` is a row from before this was recorded, or
    /// a base game: see `LibraryService.switchMapSetsOffFreedoom`.
    /// Optional with no default so existing stores migrate lightweight.
    var basePairingRaw: String?
    /// Every non-base file, in engine load order. Each entry's role comes from
    /// its `WADFile.role`; argument building emits `-file` for WADs and `-deh`
    /// for patches, each group in this order.
    var fileIDs: [UUID]
    var complevel: String?
    /// `TouchControlScheme` raw value; nil = the global default.
    var schemeOverrideRaw: String?
    /// Off the shelf, reversibly. The row, its files and its saves persist.
    var isHidden: Bool
    var lastPlayed: Date?
    var createdAt: Date
    var isBaseGame: Bool

    init(id: UUID = UUID(), name: String, baseID: UUID?, fileIDs: [UUID] = [],
         complevel: String? = nil, schemeOverrideRaw: String? = nil,
         isHidden: Bool = false, lastPlayed: Date? = nil,
         createdAt: Date = .now, isBaseGame: Bool = false,
         basePairing: BasePairing? = nil) {
        self.id = id
        self.name = name
        self.baseID = baseID
        self.fileIDs = fileIDs
        self.complevel = complevel
        self.schemeOverrideRaw = schemeOverrideRaw
        self.isHidden = isHidden
        self.lastPlayed = lastPlayed
        self.createdAt = createdAt
        self.isBaseGame = isBaseGame
        self.basePairingRaw = basePairing?.rawValue
    }

    var basePairing: BasePairing? {
        get { basePairingRaw.flatMap(BasePairing.init(rawValue:)) }
        set { basePairingRaw = newValue?.rawValue }
    }

    /// The IWAD's own game, sharing the IWAD's id. Not inserted — callers do that.
    static func baseGame(for iwad: WADFile) -> Game {
        Game(id: iwad.id, name: iwad.displayName, baseID: iwad.id, isBaseGame: true)
    }
}

/// Who gave a game its base. Only a base the app chose is the app's to change.
enum BasePairing: String {
    /// Import's own rule chose it (`Pairing.chooseBase`).
    case app
    /// The player chose it on the game's page. Never changed for them.
    case player
}

extension Game {
    /// Whether the store has let go of this row: deleted and not yet saved,
    /// or deleted and saved, after which it has no context.
    ///
    /// A view can still be holding the object then, and reading most of its
    /// properties traps inside SwiftData (`fileIDs` did, issue #574). Ask
    /// this first. A game that was never inserted reads as gone too; every
    /// game a screen is given comes from the library.
    var isGone: Bool { modelContext == nil || isDeleted }
}
