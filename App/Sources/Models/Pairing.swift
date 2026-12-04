import Foundation

/// Which installed IWAD a newly imported map set loads under (spec §4.1).
/// Pure so the preference order is a test, not a comment.
enum Pairing {
    struct Candidate {
        let file: WADFile
        /// The IWAD's own base game's `lastPlayed`.
        let lastPlayed: Date?
        /// False when the IWAD's file is missing from disk — a Freedoom the
        /// app no longer bundles (issue #503), or an import deleted out of
        /// band. Such a base cannot launch until it is restored.
        var fileIsPresent: Bool = true
        /// True for a bundled Freedoom's copy in the store (issue #562,
        /// `LibraryService.cameWithTheApp`): no longer bundled, but still the
        /// app's Freedoom, not an IWAD the player brought.
        var cameWithTheApp: Bool = false
        /// True for an IWAD the engine loads no other file with: the
        /// shareware episode (issue #581). The answer comes from the file's
        /// lumps, so it is handed in (`LibraryService.isSharewareEpisode`).
        var refusesMapSets: Bool = false

        /// An IWAD the player brought, as against the app's Freedoom.
        ///
        /// Draft pull request 565 renames `cameWithTheApp` to `isFreedoom`
        /// (known by content hash once no build bundles Freedoom). What the
        /// two changes need of each other when they meet is listed in a
        /// comment on that pull request and in the description of 580.
        var isThePlayersOwn: Bool { !file.isBundled && !cameWithTheApp }
    }

    /// Same family only, and never an IWAD that refuses map sets (the
    /// shareware episode: a game paired with it could not start, so with no
    /// other base the map set is left unpaired); a base whose file is present
    /// beats one whose file is missing; then an imported IWAD beats bundled Freedoom; among several
    /// imported, the most recently played, then by title. `.unknown` never
    /// pairs. Runs at import; afterwards only
    /// `switchesOffFreedoom` revisits it, when a real IWAD arrives.
    ///
    /// A missing base is still chosen when it is the family's only one: the
    /// row survives so it can be restored, and the map set then plays.
    static func chooseBase(forFamily family: GameFamily, among candidates: [Candidate]) -> WADFile? {
        guard family != .unknown else { return nil }
        let sameFamily = candidates.filter { $0.file.gameFamily == family && !$0.refusesMapSets }
        let present = sameFamily.filter(\.fileIsPresent)
        let matching = present.isEmpty ? sameFamily : present
        let imported = matching.filter(\.isThePlayersOwn)
        let pool = imported.isEmpty ? matching : imported
        return pool.sorted { lhs, rhs in
            switch (lhs.lastPlayed, rhs.lastPlayed) {
            case let (l?, r?) where l != r: return l > r
            case (.some, .none): return true
            case (.none, .some): return false
            default: return lhs.file.displayName.localizedStandardCompare(rhs.file.displayName) == .orderedAscending
            }
        }.first?.file
    }

    /// Whether a game the app's Freedoom is the base of moves to a real IWAD
    /// of its family that has just arrived (spec §4.1, issue #575; the
    /// owner's decision of 2026-11-29).
    ///
    /// A base the app chose moves; a base the player chose never does. A row
    /// from before the choice was recorded (`nil`) moves only when the
    /// player had no IWAD of their own in the family until now: Freedoom was
    /// then the family's only base, so it cannot have been picked over a
    /// real one. With an IWAD of theirs already there, Freedoom may have
    /// been their choice, and it is left alone.
    ///
    /// The one-time pass over an existing library has no arriving IWAD to
    /// date "until now" by, and asks the same of the day the game was made
    /// (`LibraryService.switchExistingMapSetsOffFreedoom`, issue #587).
    static func switchesOffFreedoom(pairing: BasePairing?, playerHadOwnBaseOfFamily: Bool) -> Bool {
        switch pairing {
        case .app?: return true
        case .player?: return false
        case nil: return !playerHadOwnBaseOfFamily
        }
    }
}
