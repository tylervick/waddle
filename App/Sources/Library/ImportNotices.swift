import Foundation
import Observation

@MainActor
@Observable
final class ImportNotices {
    static let shared = ImportNotices()
    private(set) var current: String?
    private var dismissTask: Task<Void, Never>?
    /// Set while the notice that is up is one that must not be lost
    /// (`postHeld`): what to do once it has been shown.
    private var whenHeldIsSeen: (() -> Void)?
    /// The latest ordinary notice posted while a held one was up. It is
    /// shown when the held one goes.
    private var waiting: String?

    /// Injectable seam for tests only: production uses `displayTime(for:)`.
    var displayTime: (String) -> Duration = ImportNotices.displayTime(for:)

    /// Whether the notice that is up is a held one.
    var isHolding: Bool { whenHeldIsSeen != nil }

    func post(outcome: ImportOutcome, quarantines: Bool = false) {
        guard let text = Self.summary(of: outcome, quarantines: quarantines) else { return }
        post(message: text)
    }

    /// One-off notices that aren't import outcomes (e.g. an adoption summary),
    /// sharing the same banner and auto-dismiss behavior.
    ///
    /// While a held notice is up (`postHeld`) this one waits for it to go,
    /// and replaces any notice already waiting, as it would on screen.
    func post(message: String) {
        guard !isHolding else {
            waiting = message
            return
        }
        show(message)
    }

    /// A notice that must not be lost: of something the app did to the
    /// player's library unasked (issue #587). No other notice replaces it:
    /// one that is up when it arrives waits and comes back after it, and so
    /// does one posted while it is up. `whenSeen` runs once it has been up
    /// for its whole time or the player has tapped it away, and not if it is
    /// withdrawn first (`withdrawHeld`), so the caller can keep it to show
    /// again until then. Ignored while another held notice is up.
    func postHeld(message: String, whenSeen: @escaping () -> Void) {
        guard !isHolding else { return }
        if let current { waiting = current }
        whenHeldIsSeen = whenSeen
        show(message)
    }

    /// Takes a held notice down without counting it as shown: the app is
    /// leaving the foreground, or a game is starting over the shelf. Whatever
    /// was waiting behind it is shown.
    func withdrawHeld() {
        guard isHolding else { return }
        whenHeldIsSeen = nil
        finish()
    }

    private func show(_ message: String) {
        current = message
        dismissTask?.cancel()
        let time = displayTime(message)
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: time)
            if !Task.isCancelled { self?.finish() }
        }
    }

    /// The notice that is up has had its time, or was tapped or withdrawn.
    private func finish() {
        dismissTask?.cancel()
        current = nil
        let seen = whenHeldIsSeen
        whenHeldIsSeen = nil
        seen?()
        if let next = waiting {
            waiting = nil
            show(next)
        }
    }

    /// How long a notice stays up: 6 s, and longer for one that takes longer
    /// to read. A notice of games whose base an import changed is the only
    /// place that change is announced, and with several games it runs to a
    /// few hundred characters (issue #575). About 17 characters a second,
    /// which is what 6 s gave the notices of around 100 characters the banner
    /// was sized for, and never more than 20 s.
    nonisolated static func displayTime(for message: String) -> Duration {
        .seconds(min(20, max(6, (Double(message.count) / 17).rounded(.up))))
    }

    func dismiss() {
        finish()
    }

    /// How many games a sentence about changed bases names before it counts
    /// the rest. A library can hold hundreds of map sets, and a notice that
    /// named each one ran to 2,077 characters for 100 (issue #587), far past
    /// what its time on screen lets anyone read. Which games those are is on
    /// the Files screen, where each base lists the games that use it, and on
    /// each game's page.
    nonisolated static let gamesNamed = 3

    /// "A, B, C and 12 more".
    nonisolated static func listed(_ games: [String]) -> String {
        guard games.count > gamesNamed else { return games.joined(separator: ", ") }
        return games.prefix(gamesNamed).joined(separator: ", ") + " and \(games.count - gamesNamed) more"
    }

    // nonisolated: pure function over the outcome value, so the class-level
    // @MainActor isolation would only get in the way of synchronous callers
    // (XCTest methods are nonisolated under Swift 6).
    // `quarantines` should be true only for the adoption path
    // (ImportService.adoptLooseFiles), which actually moves rejects into
    // Import Failed; the picker and onOpenURL paths leave rejected files
    // where they were, so their banner shouldn't claim otherwise.
    nonisolated static func summary(of outcome: ImportOutcome, quarantines: Bool = false) -> String? {
        var parts: [String] = []
        if !outcome.games.isEmpty {
            parts.append("Added \(outcome.games.joined(separator: ", "))")
        }
        // Straight after the game that caused them, the sentences about games
        // whose base the app looked at. First the ones that ask something of
        // the player, so that no number of moved games pushes them down the
        // banner. The game in a session when the switch ran is not moved
        // under it. Each kept game once: two IWADs of one family in one
        // import each report the games they would have moved.
        var named: Set<[String]> = []
        for kept in outcome.keptForSession where named.insert([kept.game, kept.from]).inserted {
            parts.append("\(kept.game) was being played, so it still uses \(kept.from). "
                + "You can change its base on its page.")
        }
        // Games with saves are not moved for the player: the page asks first.
        var keptOn: [(base: String, games: [String])] = []
        for kept in outcome.keptForSaves where named.insert([kept.game, kept.from]).inserted {
            if let index = keptOn.firstIndex(where: { $0.base == kept.from }) {
                keptOn[index].games.append(kept.game)
            } else {
                keptOn.append((kept.from, [kept.game]))
            }
        }
        for group in keptOn {
            let names = listed(group.games)
            parts.append(group.games.count == 1
                ? "\(names) has saves, so it still uses \(group.base). You can change its base on its page."
                : "\(names) have saves, so they still use \(group.base). You can change their bases on their pages.")
        }
        // Then the games that moved, one sentence per pair of bases, in the
        // order the games moved.
        var movedPairs: [[BaseSwitch]] = []
        for moved in outcome.switched {
            if let index = movedPairs.firstIndex(where: { $0[0].from == moved.from && $0[0].to == moved.to }) {
                movedPairs[index].append(moved)
            } else {
                movedPairs.append([moved])
            }
        }
        for group in movedPairs {
            let names = listed(group.map(\.game))
            parts.append(group.count == 1
                ? "\(names) now uses \(group[0].to) instead of \(group[0].from). You can change it on its page."
                : "\(names) now use \(group[0].to) instead of \(group[0].from). You can change them on their pages.")
        }
        if !outcome.addOns.isEmpty {
            let names = outcome.addOns.joined(separator: ", ")
            parts.append(outcome.addOns.count == 1
                ? "Imported \(names) as an add-on. Attach it from any game's page."
                : "Imported \(names) as add-ons. Attach them from any game's page.")
        }
        if !outcome.unpaired.isEmpty {
            let names = outcome.unpaired.joined(separator: ", ")
            parts.append(outcome.unpaired.count == 1
                ? "No base game found for \(names). Choose one on its page."
                : "No base game found for \(names). Choose one on their pages.")
        }
        let categorized = Set(outcome.games + outcome.addOns + outcome.unpaired)
        let plain = outcome.imported.filter { !categorized.contains($0) }
        if !plain.isEmpty {
            parts.append("Imported \(plain.joined(separator: ", "))")
        }
        if !outcome.duplicates.isEmpty {
            parts.append("\(outcome.duplicates.count) already in library")
        }
        // SoundFonts (#609) have their own lines: they are not in the
        // library, and a name shared with a game must not hide one (review
        // of PR #630).
        if !outcome.soundFonts.isEmpty {
            let names = outcome.soundFonts.joined(separator: ", ")
            parts.append(outcome.soundFonts.count == 1 ? "Added SoundFont \(names)" : "Added SoundFonts \(names)")
        }
        if outcome.soundFontsSkipped > 0 {
            let count = outcome.soundFontsSkipped
            // Not "in the zip": the count is summed over every zip in one
            // import (review of PR #634).
            parts.append((count == 1 ? "1 SoundFont" : "\(count) SoundFonts")
                + " skipped: one zip adds at most \(ZipExtractor.maxSoundFontEntries),"
                + " within its \(ZipExtractor.describe(bytes: ZipExtractor.maxTotalBytes)) import limit")
        }
        if outcome.soundFontsUnreadable > 0 {
            let count = outcome.soundFontsUnreadable
            // "Unpacked", not "read": the count includes any failure to
            // write one out, a full disk among them (re-review of PR #634).
            parts.append(count == 1 ? "1 SoundFont in a zip could not be unpacked and was skipped"
                         : "\(count) SoundFonts in zips could not be unpacked and were skipped")
        }
        if !outcome.soundFontDuplicates.isEmpty {
            let count = outcome.soundFontDuplicates.count
            parts.append(count == 1 ? "1 SoundFont already added" : "\(count) SoundFonts already added")
        }
        if !outcome.rejected.isEmpty {
            let suffix = quarantines ? " (moved to Import Failed)" : ""
            // The first rejection the player can act on (a zip over an
            // import limit, a pk3) says why, as a failed link download does.
            // Only the first: one line per refused file would let a folder
            // of them cover the screen. Every other rejection is counted.
            if let first = outcome.explained.first {
                parts.append(quarantines ? first + " Moved to Import Failed." : first)
                let rest = outcome.rejected.count - 1
                if rest > 0 { parts.append("\(rest) more failed\(suffix)") }
            } else {
                parts.append("\(outcome.rejected.count) failed\(suffix)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension ImportNotices {
    /// Shows what the one-time pass over an existing library did
    /// (`LibraryService.switchExistingMapSetsOffFreedoom`, issue #587), if
    /// there is anything it has not shown yet and this is a moment it can be
    /// seen: `canBeSeen` is the app being in the foreground, and no game is
    /// running over the shelf, the pass is not still at work, and no held
    /// notice is up already. The library forgets it only once it has been
    /// shown (`postHeld`), so until then every launch, every return to the
    /// foreground and every session's end brings it back.
    @discardableResult
    func announceSwitches(of library: LibraryService, canBeSeen: Bool) -> Bool {
        guard canBeSeen, !isHolding, library.gameInSession == nil,
              !library.isSwitchingExistingMapSets else { return false }
        let done = library.unannouncedSwitches
        var outcome = ImportOutcome()
        outcome.switched = done.switched
        outcome.keptForSaves = done.keptForSaves
        outcome.keptForSession = done.keptForSession
        guard let text = Self.summary(of: outcome) else { return false }
        postHeld(message: text) { library.switchesWereAnnounced(done) }
        return true
    }
}

extension Notification.Name {
    static let libraryDidChange = Notification.Name("libraryDidChange")
    /// A game's engine session started or ended (`LibraryService.gameInSession`).
    static let gameSessionDidChange = Notification.Name("gameSessionDidChange")
}
