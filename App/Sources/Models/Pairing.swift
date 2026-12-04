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
        /// True for the Freedoom the app offers (`LibraryService.isFreedoom`):
        /// bundled by an older build, copied out of its bundle (issue #562),
        /// or the 0.13.0 release the Get Freedoom tile downloads (#505),
        /// known by its content now that no build bundles it. Not an IWAD
        /// the player brought.
        var isFreedoom: Bool = false
        /// True for an IWAD the engine loads no other file with: the
        /// shareware episode (issue #581). The answer comes from the file's
        /// lumps, so it is handed in (`LibraryService.isSharewareEpisode`).
        var refusesMapSets: Bool = false

        /// An IWAD the player brought, as against the app's Freedoom.
        var isThePlayersOwn: Bool { !file.isBundled && !isFreedoom }
    }

    /// Same family only, and never an IWAD that refuses map sets (the
    /// shareware episode: a game paired with it could not start, so with no
    /// other base the map set is left unpaired); a base whose file is present
    /// beats one whose file is
    /// missing; then an IWAD the player brought beats Freedoom, however
    /// recently Freedoom was played (a map set is made for the commercial
    /// game's resources, and Freedoom is the stand-in for a player without
    /// it); among several of the player's, the most recently played, then by
    /// title. `.unknown` never pairs. Runs at import, and for a map set that
    /// was waiting for a base when one arrives
    /// (`LibraryService.pairWaitingMapSets`, #505); afterwards only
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
