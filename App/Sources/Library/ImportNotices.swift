import Foundation
import Observation

@MainActor
@Observable
final class ImportNotices {
    static let shared = ImportNotices()
    private(set) var current: String?
    private var dismissTask: Task<Void, Never>?

    func post(outcome: ImportOutcome, quarantines: Bool = false) {
        guard let text = Self.summary(of: outcome, quarantines: quarantines) else { return }
        post(message: text)
    }

    /// One-off notices that aren't import outcomes (e.g. an adoption summary),
    /// sharing the same banner and auto-dismiss behavior.
    func post(message: String) {
        current = message
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: Self.displayTime(for: message))
            if !Task.isCancelled { self?.current = nil }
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
        dismissTask?.cancel()
        current = nil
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
        // Straight after the game that caused it, one sentence per pair of
        // bases, in the order the games moved.
        var movedPairs: [[BaseSwitch]] = []
        for moved in outcome.switched {
            if let index = movedPairs.firstIndex(where: { $0[0].from == moved.from && $0[0].to == moved.to }) {
                movedPairs[index].append(moved)
            } else {
                movedPairs.append([moved])
            }
        }
        for group in movedPairs {
            let names = group.map(\.game).joined(separator: ", ")
            parts.append(group.count == 1
                ? "\(names) now uses \(group[0].to) instead of \(group[0].from). You can change it on its page."
                : "\(names) now use \(group[0].to) instead of \(group[0].from). You can change them on their pages.")
        }
        // The game in a session when the import ran is not moved under it.
        // Each kept game once: two IWADs of one family in one import each
        // report the games they would have moved.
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
            let names = group.games.joined(separator: ", ")
            parts.append(group.games.count == 1
                ? "\(names) has saves, so it still uses \(group.base). You can change its base on its page."
                : "\(names) have saves, so they still use \(group.base). You can change their bases on their pages.")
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

extension Notification.Name {
    static let libraryDidChange = Notification.Name("libraryDidChange")
}
