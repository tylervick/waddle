import Foundation

/// A game whose base an import changed: `game` went from the base named
/// `from` to the one named `to`.
struct BaseSwitch: Equatable, Codable {
    let game: String
    let from: String
    let to: String
}

/// What an arriving IWAD did to the games on the app's Freedoom
/// (`LibraryService.switchMapSetsOffFreedoom`).
struct BaseSwitches: Equatable, Codable {
    /// Games that moved to the new base.
    var switched: [BaseSwitch] = []
    /// Games that would have moved but have saves, so they stay on `from`
    /// until the player changes the base on the game's page, which asks
    /// first. `to` is the base they would have moved to.
    var keptForSaves: [BaseSwitch] = []
    /// The game that would have moved but whose session was running
    /// (`LibraryService.gameInSession`). At most one.
    var keptForSession: [BaseSwitch] = []

    static func += (lhs: inout BaseSwitches, rhs: BaseSwitches) {
        lhs.switched += rhs.switched
        lhs.keptForSaves += rhs.keptForSaves
        lhs.keptForSession += rhs.keptForSession
    }
}

struct ImportOutcome: Equatable {
    var imported: [String] = []
    var duplicates: [String] = []
    var rejected: [String: String] = [:]
    /// Names registered as a base game (an IWAD, or a map set paired to one) —
    /// spec §3.5's "Added" outcome. Subsets of `imported`.
    var games: [String] = []
    /// Names registered as an add-on (never a game). Subset of `imported`.
    var addOns: [String] = []
    /// Names registered as a map set that had no base when the import ended
    /// (#569; `ImportService.settle(_:)`). Subset of `imported`.
    var unpaired: [String] = []
    /// A map set an import registered, and which of `games` and `unpaired`
    /// its name is in. What `ImportService.settle(_:)` reads the library
    /// for, so the two lists can be decided again once more has arrived.
    ///
    /// Two are equal when they say the same of the same name: `fileID` is a
    /// row's id in one library, and two libraries given the same files
    /// report equal outcomes.
    struct MapSet: Equatable {
        var name: String
        var fileID: UUID
        var unpaired: Bool

        static func == (lhs: MapSet, rhs: MapSet) -> Bool {
            lhs.name == rhs.name && lhs.unpaired == rhs.unpaired
        }
    }
    /// Every map set in `imported`, in the order registered.
    var mapSets: [MapSet] = []
    /// Games an imported IWAD took off the app's Freedoom
    /// (`LibraryService.switchMapSetsOffFreedoom`, issue #575). Not a subset
    /// of `imported`: these games were in the library already.
    var switched: [BaseSwitch] = []
    /// Games an imported IWAD would have taken off the app's Freedoom, left
    /// where they are because they have saves (`BaseSwitches.keptForSaves`).
    var keptForSaves: [BaseSwitch] = []
    /// The same, for the game that was being played
    /// (`BaseSwitches.keptForSession`).
    var keptForSession: [BaseSwitch] = []
    /// Lines for rejections the player can act on, each naming its file and
    /// saying why: "Import failed for big.zip: This zip unpacks to more than
    /// 1 GB, the import limit." Every one also has its entry in `rejected`.
    /// `ImportNotices.summary` shows the first and counts the rest.
    var explained: [String] = []
    /// SoundFonts copied into the SoundFont folder (#609), by name without
    /// extension. Kept apart from `imported`, which is the library's: a
    /// SoundFont is not a WAD, has no row, and must not be folded into a
    /// game's banner line or the usage count of WADs (review of PR #630).
    var soundFonts: [String] = []
    /// SoundFonts whose bytes were already in the folder.
    var soundFontDuplicates: [String] = []
    /// SoundFonts left in a zip because it held more than one zip adds
    /// (`ZipExtractor.maxSoundFontEntries`, or the total cap after its game
    /// files). Never a reason to refuse the zip (review of PR #630).
    var soundFontsSkipped = 0
    /// SoundFonts in a zip that would not unpack (review of PR #634):
    /// dropped, the zip's other files imported as usual.
    var soundFontsUnreadable = 0

    /// Records `name` as rejected for `reason`, and with `explained` also
    /// gives the banner a line that says so.
    mutating func reject(_ name: String, reason: String, explained: Bool = false) {
        rejected[name] = reason
        if explained { self.explained.append("Import failed for \(name): \(reason)") }
    }

    /// Folds a per-candidate outcome into this aggregate. `imported` and
    /// `duplicates` simply append — every entry there already names a
    /// distinct stored file. `rejected` is keyed by the candidate's own
    /// filename, so two independent candidates (e.g. two different zips)
    /// can each reject an entry under the identical basename;
    /// `ImportNotices.summary(of:quarantines:)` counts `rejected` for its
    /// "N failed" banner, so silently overwriting on collision would
    /// undercount — uniquify the same way moveToImportFailed already does
    /// for on-disk name clashes.
    mutating func merge(_ other: ImportOutcome) {
        imported += other.imported
        duplicates += other.duplicates
        games += other.games
        addOns += other.addOns
        unpaired += other.unpaired
        mapSets += other.mapSets
        switched += other.switched
        keptForSaves += other.keptForSaves
        keptForSession += other.keptForSession
        explained += other.explained
        soundFonts += other.soundFonts
        soundFontDuplicates += other.soundFontDuplicates
        soundFontsSkipped += other.soundFontsSkipped
        soundFontsUnreadable += other.soundFontsUnreadable
        for (name, reason) in other.rejected {
            var candidate = name
            var counter = 2
            while rejected[candidate] != nil {
                let base = (name as NSString).deletingPathExtension
                let ext = (name as NSString).pathExtension
                candidate = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
                counter += 1
            }
            rejected[candidate] = reason
        }
    }
}

/// Result of the off-main parse+hash step for a candidate .wad, handed back
/// to the MainActor caller to decide rejection vs. store+register. Kept
/// deliberately tiny (Strings and a Bool only) so it crosses the
/// Task.detached boundary without any Sendable ceremony.
private enum WADCandidateResult {
    case rejected(String)
    case ready(kind: String, family: String, sha1: String, hasMaps: Bool)
}

/// The kinds of file the library takes, and the one definition of which
/// extensions name them (#499): the picker's content types
/// (`WADImport.contentTypes`), the adoption scan (`looseFiles(in:)`) and the
/// zip extractor (`ZipExtractor`) all read it from here, so they cannot drift
/// apart.
enum ImportFileType: Sendable, Equatable {
    case wad
    /// A DeHackEd patch, `.deh` or `.bex`. It has no header magic, so it is
    /// only ever recognised by name.
    case dehacked
    case zip
    /// A SoundFont, `.sf2` or `.sf3`, for the FluidSynth music device
    /// (#609). Taken by its name or its RIFF `sfbk` header, and imported
    /// only once the header is checked (`SoundFontStore.hasSoundFontHeader`).
    case soundFont

    /// Every accepted extension, lowercased, in the order the picker offers
    /// them.
    static let acceptedExtensions: [String] = ["wad", "deh", "bex", "zip", "sf2", "sf3"]

    /// What `ZipExtractor` takes out of a zip: everything but another zip.
    static let zipMemberExtensions: Set<String> =
        Set(acceptedExtensions.filter { ImportFileType(extension: $0) != .zip })

    /// Extensions of files that look like a type the library takes but are
    /// not one: a `.pk3` is a zip, but a GZDoom-style mod whose maps need
    /// the rest of the archive, so unpacking just its WADs would import a
    /// broken map set. A name that says one of these is never sniffed.
    /// Whether to support pk3 at all is the owner's later decision.
    static let refusedExtensions: Set<String> = ["pk3"]

    /// The reason a file named with a refused extension is rejected.
    static let refusedReason = "PK3 mods are not supported. Waddle takes .wad, .deh, .bex, .zip, .sf2 and .sf3 files."

    /// Whether `name` or `url` names a refused type.
    static func isRefused(url: URL, name: String) -> Bool {
        refusedExtensions.contains((name as NSString).pathExtension.lowercased())
            || refusedExtensions.contains(url.pathExtension.lowercased())
    }

    /// The type an extension names, or nil for one the library does not take.
    init?(extension ext: String) {
        switch ext.lowercased() {
        case "wad": self = .wad
        case "deh", "bex": self = .dehacked
        case "zip": self = .zip
        case "sf2", "sf3": self = .soundFont
        default: return nil
        }
    }

    /// The type a file's first bytes give away: `IWAD`/`PWAD` for a WAD,
    /// `PK\\x03\\x04` (a local file header) for a zip. Nil when they give
    /// away neither, including a file too short or unreadable.
    init?(sniffing url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 12), head.count >= 4 else { return nil }
        let bytes = [UInt8](head)
        switch Array(bytes[0..<4]) {
        case Array("IWAD".utf8), Array("PWAD".utf8): self = .wad
        case [0x50, 0x4B, 0x03, 0x04]: self = .zip
        case Array("RIFF".utf8) where bytes.count == 12 && Array(bytes[8..<12]) == Array("sfbk".utf8):
            self = .soundFont
        default: return nil
        }
    }

    /// The type of the file at `url`, imported under `name`: taken from
    /// `name`'s extension, then from the URL's, and only then from the
    /// content. A name or URL whose extension the library does not take
    /// (a download's "download" or ".tmp") says nothing either way. Nil when
    /// none of the three settles it.
    static func resolve(url: URL, name: String) -> ImportFileType? {
        if isRefused(url: url, name: name) { return nil }
        return ImportFileType(extension: (name as NSString).pathExtension)
            ?? ImportFileType(extension: url.pathExtension)
            ?? ImportFileType(sniffing: url)
    }

    /// `name`, with this type's extension added if it does not already carry
    /// one that names this type.
    func naming(_ name: String) -> String {
        if ImportFileType(extension: (name as NSString).pathExtension) == self { return name }
        switch self {
        case .wad: return name + ".wad"
        case .dehacked: return name + ".deh"
        case .zip: return name + ".zip"
        case .soundFont: return name + ".sf2"
        }
    }
}

/// Where a file reached the library from. Decides what the import does
/// besides importing: only adoption owns its files, so only adoption deletes
/// or quarantines them afterwards, and only its notice says so.
enum ImportRoute: Sendable, Equatable {
    /// The system file picker: the toolbar's Add, the welcome card's
    /// **Add Your Games**, and the add-hint tile.
    case picker
    /// "Open in Waddle" and the share sheet (`.onOpenURL`).
    case openIn
    /// Files dropped on the shelf: from Finder onto a Mac window, or from
    /// Files in an iPad's Split View (`WADDrop`, #481). The player still has
    /// the originals, so a rejected file is reported and left alone, as the
    /// picker leaves it.
    case drop
    /// A file downloaded from a link the player gave (`LinkImport`, #500).
    case link
    /// Loose files in Documents/ and Documents/Inbox/, swept on launch and
    /// on return to the foreground.
    case adoption

    var quarantinesRejects: Bool { self == .adoption }
}

/// One file for `ImportService.importFiles(_:from:)`. `suggestedFilename`
/// is the name its source gave it (a server's name for a download), used in
/// place of the URL's own, often temporary, name.
struct ImportRequest: Sendable, Equatable {
    var url: URL
    var suggestedFilename: String?

    init(url: URL, suggestedFilename: String? = nil) {
        self.url = url
        self.suggestedFilename = suggestedFilename
    }
}

/// A first-come, first-served turnstile on the MainActor: `enter()` returns
/// once every earlier caller has called `leave()`.
@MainActor
private final class ImportGate {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        guard busy else { busy = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }
}

@MainActor
final class ImportService {
    private let library: LibraryService
    private let store: WADStore
    private let notices: ImportNotices
    private let usage: UsageStore
    private let gate = ImportGate()

    /// Injectable seam for tests only: production always relies on
    /// ZipExtractor's own 512 MB default. Internal (not private) so
    /// ImportServiceTests can shrink it to exercise the oversize-rejection
    /// path without shipping a real 512 MB fixture.
    var maxZipEntryBytes: Int64 = ZipExtractor.maxEntryBytes

    /// Where SoundFonts go (#609), and the largest one taken. Injectable for
    /// tests only, like the zip caps: production uses the app's folder and
    /// `SoundFontStore.maxBytes`.
    var soundFonts = SoundFontStore()
    var maxSoundFontBytes: Int64 = SoundFontStore.maxBytes

    /// The reason recorded for a zip that held SoundFonts but no game files,
    /// when none of its SoundFonts could be added; the banner's SoundFont
    /// lines say why.
    static let soundFontsOnlyNotAddedReason = "None of the SoundFonts inside the zip could be added."

    /// Injectable seams for tests only, as `maxZipEntryBytes` is: the caps
    /// that refuse a whole zip (#516). Production always uses
    /// ZipExtractor's own defaults of 1 GiB, 64 game files and 10,000
    /// entries; tests shrink them so no fixture comes near those sizes.
    var maxZipTotalBytes: Int64 = ZipExtractor.maxTotalBytes
    var maxZipGameEntries: Int = ZipExtractor.maxGameEntries
    var maxZipEntries: Int = ZipExtractor.maxEntries
    var maxZipSoundFonts: Int = ZipExtractor.maxSoundFontEntries

    /// Reason recorded for every zip entry ZipExtractor skips for being
    /// over the size cap. Shared by both extraction paths and matched by
    /// name in adoptLooseFiles's keep/quarantine/delete decision below.
    /// Derived from the cap actually in effect so the user-facing number
    /// can never drift from the enforced limit.
    private var oversizeRejectionReason: String {
        "Entry exceeds the \(maxZipEntryBytes / (1024 * 1024)) MB import limit."
    }

    /// `notices` and `usage` default to the app's shared ones; tests hand
    /// in their own so an import there neither shows a banner nor counts.
    init(library: LibraryService, store: WADStore,
         notices: ImportNotices? = nil, usage: UsageStore? = nil) {
        self.library = library
        self.store = store
        self.notices = notices ?? .shared
        self.usage = usage ?? .shared
    }

    /// The one way into the library (#499). Every route — the picker, Open
    /// In, loose-file adoption, and whatever source comes next — hands its
    /// files here, and this does the whole sequence after an import:
    /// import, count it (`UsageStore.recordImport`), say what happened
    /// (`ImportNotices`), and tell the shelf and Files to refresh
    /// (`.libraryDidChange`). No call site repeats any of that.
    ///
    /// Parsing, hashing, unzipping and copying all run on detached tasks,
    /// so awaiting this never blocks the main thread; only the SwiftData
    /// lookups and writes hop back to the MainActor.
    ///
    /// Requests are taken one at a time, in order, and stop at the top of
    /// the next request once the calling task is cancelled (`Task.detached`
    /// does not inherit cancellation, so nothing else would stop them). A
    /// request that has started is left to finish, so its store write and
    /// its keep/quarantine/delete decision stay consistent; whatever is left
    /// is picked up by a later call. The outcome so far is still announced.
    @discardableResult
    func importFiles(_ requests: [ImportRequest], from route: ImportRoute) async -> ImportOutcome {
        var outcome = ImportOutcome()
        for request in requests {
            guard !Task.isCancelled else { break }
            await importRequest(request, from: route, into: &outcome)
        }
        settle(&outcome)
        usage.recordImport(outcome)
        notices.post(outcome: outcome, quarantines: route.quarantinesRejects)
        NotificationCenter.default.post(name: .libraryDidChange, object: nil)
        return outcome
    }

    /// One file, optionally with the name its source gave it (a download's
    /// server-supplied filename, say) when the URL's own name is a
    /// temporary one. See `importFiles(_:from:)`.
    @discardableResult
    func importFile(at url: URL, from route: ImportRoute,
                    suggestedFilename: String? = nil) async -> ImportOutcome {
        await importFiles([ImportRequest(url: url, suggestedFilename: suggestedFilename)], from: route)
    }

    /// Several files that carry their own names, as the picker returns them.
    /// See `importFiles(_:from:)`.
    @discardableResult
    func importFiles(at urls: [URL], from route: ImportRoute) async -> ImportOutcome {
        await importFiles(urls.map { ImportRequest(url: $0) }, from: route)
    }

    /// Adopts files users dropped into Documents via the Files app
    /// (UIFileSharingEnabled exposes it), plus files iOS copied into
    /// Documents/Inbox/ for a non-in-place "Open in Waddle" share/open.
    /// Call on launch/foreground. Runs off the launch path: see
    /// `importFiles(_:from:)`.
    @discardableResult
    func adoptLooseFiles() async -> ImportOutcome {
        let docs = URL.documentsDirectory
        var candidates = looseFiles(in: docs)
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
        if FileManager.default.fileExists(atPath: inbox.path) {
            candidates += looseFiles(in: inbox)
        }
        return await importFiles(candidates.map { ImportRequest(url: $0) }, from: .adoption)
    }

    private func importRequest(_ request: ImportRequest, from route: ImportRoute,
                               into outcome: inout ImportOutcome) async {
        // One request at a time across every caller, not just within one
        // call: the find-copy-register sequence below awaits in the middle,
        // and two routes importing the same bytes at once (an Open In whose
        // Inbox copy the foreground adoption scan also lists) would both
        // miss the sha1 index and register the file twice.
        await gate.enter()
        defer { gate.leave() }

        let url = request.url
        // Open In hands over Documents/Inbox copies, which the adoption scan
        // also lists. If adoption got there first it imported the file,
        // announced it and removed the original, so there is nothing left
        // to import or to report a failure about.
        if route != .adoption, isAdoptionTerritory(url),
           !FileManager.default.fileExists(atPath: url.path) {
            return
        }

        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let name = request.suggestedFilename ?? url.lastPathComponent
        guard route.quarantinesRejects else {
            await importOneAsync(url: url, name: name, into: &outcome)
            return
        }
        // A single candidate (e.g. a zip) can fan out into many inner
        // importOneAsync calls, each recording its own imported/
        // duplicate/rejected entry under its own inner filename — not
        // the candidate's. Give each candidate a fresh LOCAL outcome so
        // the keep/quarantine/delete decision below reads only what
        // THIS candidate contributed. (An earlier version diffed a
        // shared outcome's dictionary keys before/after instead; that
        // broke when two candidates rejected an entry under the exact
        // same basename — e.g. two zips each dropping an oversize
        // "SAME.wad" — because the second candidate's rejection landed
        // on an already-present key and the diff saw nothing "new".)
        var local = ImportOutcome()
        await importOneAsync(url: url, name: name, into: &local)
        if local.rejected.isEmpty {
            // Nothing about this candidate failed (a clean import, a
            // pure duplicate, or both) — the content now lives in the
            // store (or already did); the loose original is redundant.
            try? FileManager.default.removeItem(at: url)
        } else {
            // This candidate contributed at least one rejection — a
            // fully-corrupt file, an empty zip, or a zip that imported
            // something valid alongside an oversize/corrupt entry.
            // Don't destroy a file the user can't explain a failure
            // for; move it somewhere visible/recoverable in the Files
            // app instead, so the scan doesn't re-report it forever.
            // (An oversize entry in particular is legitimate content
            // that only missed the cut on size — deleting the zip
            // would destroy its only surviving copy.)
            moveToImportFailed(url)
        }
        outcome.merge(local)
    }

    /// Documents/ and Documents/Inbox/: the two directories adoptLooseFiles
    /// scans.
    private func isAdoptionTerritory(_ url: URL) -> Bool {
        let docs = URL.documentsDirectory.standardizedFileURL
        let parent = url.standardizedFileURL.deletingLastPathComponent()
        return parent == docs || parent == docs.appendingPathComponent("Inbox", isDirectory: true)
    }

    private func looseFiles(in directory: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey])) ?? [])
            .filter { ImportFileType(extension: $0.pathExtension) != nil }
    }

    /// Moves a loose file that failed import into Documents/Import Failed/,
    /// uniquifying on name collision the same way WADStore does.
    private func moveToImportFailed(_ url: URL) {
        let failedDir = URL.documentsDirectory.appendingPathComponent("Import Failed", isDirectory: true)
        try? FileManager.default.createDirectory(at: failedDir, withIntermediateDirectories: true)

        let name = url.lastPathComponent
        var candidate = name
        var counter = 2
        while FileManager.default.fileExists(atPath: failedDir.appendingPathComponent(candidate).path) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            candidate = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            counter += 1
        }
        try? FileManager.default.moveItem(at: url, to: failedDir.appendingPathComponent(candidate))
    }

    /// Which of spec §3.5's three outcomes a freshly registered file is. For
    /// a map set this is only what is true so far: a base registered later
    /// in the same import can pair it (`LibraryService.pairWaitingMapSets`),
    /// so it is also noted in `mapSets` for `settle(_:)` to decide again.
    private func categorize(_ wad: WADFile, as name: String, into outcome: inout ImportOutcome) {
        switch wad.role {
        case .base:
            outcome.games.append(name)
        case .mapSet:
            let unpaired = isUnpaired(mapSetID: wad.id)
            if unpaired { outcome.unpaired.append(name) } else { outcome.games.append(name) }
            outcome.mapSets.append(ImportOutcome.MapSet(name: name, fileID: wad.id, unpaired: unpaired))
        case .addOn:
            outcome.addOns.append(name)
        }
    }

    /// Whether the map set's game has no base, as the library is now.
    private func isUnpaired(mapSetID: UUID) -> Bool {
        guard let game = (try? library.gamesUsing(fileID: mapSetID))?.first else { return false }
        return game.baseID == nil
    }

    /// Decides each map set's outcome from the library as it is now (#569),
    /// whatever order the files were registered in: a map set registered
    /// before a base of its family was unpaired then and is a game now.
    /// Only a map set whose state changed moves, and only out of the list
    /// its own record says it is in, so a name it shares with another entry
    /// (an IWAD "doom2.WAD" beside a map set "doom2.wad") moves nothing of
    /// that entry's. `games` and `unpaired` keep the order of `imported`.
    ///
    /// `importFiles` does this for its own outcome. Internal for
    /// `settleMerged(_:)` and for tests.
    func settle(_ outcome: inout ImportOutcome) {
        var moved = false
        for index in outcome.mapSets.indices {
            let mapSet = outcome.mapSets[index]
            let unpaired = isUnpaired(mapSetID: mapSet.fileID)
            guard unpaired != mapSet.unpaired else { continue }
            let from = mapSet.unpaired ? \ImportOutcome.unpaired : \ImportOutcome.games
            let to = unpaired ? \ImportOutcome.unpaired : \ImportOutcome.games
            if let listed = outcome[keyPath: from].firstIndex(of: mapSet.name) {
                outcome[keyPath: from].remove(at: listed)
                outcome[keyPath: to].append(mapSet.name)
                moved = true
            }
            outcome.mapSets[index].unpaired = unpaired
        }
        guard moved else { return }
        let position = Dictionary(outcome.imported.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        func inImportOrder(_ names: [String]) -> [String] {
            names.enumerated().sorted {
                (position[$0.element] ?? .max, $0.offset) < (position[$1.element] ?? .max, $1.offset)
            }.map(\.element)
        }
        outcome.games = inImportOrder(outcome.games)
        outcome.unpaired = inImportOrder(outcome.unpaired)
    }

    /// Settles an outcome merged from several imports, each already counted
    /// and settled on its own (`LinkImport`'s batch of links, #569): a base
    /// one link brought pairs a map set an earlier link left waiting, which
    /// that link's own outcome could not know. The usage count of games is
    /// corrected by what changed, so the batch counts as one import would.
    func settleMerged(_ outcome: inout ImportOutcome) {
        let counted = outcome.games.count
        settle(&outcome)
        usage.recordGamesSettled(outcome.games.count - counted)
    }

    // MARK: The import path

    /// Imports one file under `name` — its own filename, or the one its
    /// source suggested. Dispatches on the type `ImportFileType.resolve`
    /// settles from the name, the URL, then the content.
    private func importOneAsync(url: URL, name: String, into outcome: inout ImportOutcome) async {
        // Every route's name, and every zip member's, is made safe here
        // before it is stored, shown or used as a key.
        let name = ImportFilename.sanitized(name)
        let type = await Task.detached {
            ImportFileType.resolve(url: url, name: name)
        }.value
        guard let type else {
            if ImportFileType.isRefused(url: url, name: name) {
                outcome.reject(name, reason: ImportFileType.refusedReason, explained: true)
            } else {
                outcome.rejected[name] = "Unsupported file type."
            }
            return
        }
        switch type {
        case .zip:
            // A file that says it is a zip is taken as one; one recognised
            // only by its content might be a pk3 under an extensionless
            // name, and is refused if it is laid out like one.
            let namedZip = ImportFileType(extension: (name as NSString).pathExtension) == .zip
                || ImportFileType(extension: url.pathExtension) == .zip
            do {
                let limits = ZipExtractor.Limits(entryBytes: maxZipEntryBytes, totalBytes: maxZipTotalBytes,
                                                 gameEntries: maxZipGameEntries, entries: maxZipEntries,
                                                 soundFonts: maxZipSoundFonts)
                let extraction = try await Task.detached {
                    try ZipExtractor.extractGameFiles(from: url, limits: limits,
                                                      refusingPK3Layout: !namedZip)
                }.value
                defer { try? FileManager.default.removeItem(at: extraction.dir) }
                // Record every oversize entry unconditionally — not just
                // when it's the only thing in the zip. A zip that also
                // contains a valid file must not lose all record of the
                // entry it dropped: without this, the adopt path sees a
                // clean import and deletes the zip, destroying the
                // oversized content's only copy.
                for oversizeName in extraction.skippedOversize {
                    outcome.rejected[oversizeName] = oversizeRejectionReason
                }
                outcome.soundFontsSkipped += extraction.skippedSoundFonts
                outcome.soundFontsUnreadable += extraction.unreadableSoundFonts
                if extraction.files.isEmpty {
                    if extraction.skippedOversize.isEmpty {
                        // Only a file that calls itself a zip is reported as
                        // an empty one. Something recognised as a zip by its
                        // header alone and holding no game files (a .docx
                        // handed over through the zip document type, say) is
                        // not a game download at all, so it keeps the
                        // rejection it had before content sniffing.
                        // A zip that held only SoundFonts, none of which
                        // could be added, is still recorded as failed, so
                        // adoption keeps its only copy, but not as empty
                        // (re-review of PR #634).
                        let heldSoundFonts = extraction.skippedSoundFonts + extraction.unreadableSoundFonts > 0
                        outcome.rejected[name] = heldSoundFonts
                            ? Self.soundFontsOnlyNotAddedReason
                            : namedZip
                            ? "No WAD or DEH files inside the zip."
                            : "Unsupported file type."
                    }
                    return
                }
                for file in extraction.files {
                    await importOneAsync(url: file.url, name: file.name, into: &outcome)
                }
            } catch let refusal as ZipExtractor.Refusal {
                // A whole archive refused by a cap or as a pk3: the player
                // can act on why, so the banner says it.
                outcome.reject(name, reason: refusal.reason, explained: true)
            } catch {
                outcome.rejected[name] = "Could not read zip archive."
            }
        case .soundFont:
            await importSoundFont(url: url, name: ImportFileType.soundFont.naming(name), into: &outcome)
        case .dehacked:
            // A patch is only ever recognised by name, so if the suggested
            // name does not say .deh/.bex the URL did: keep its extension,
            // which the store, the Files screen and the engine go by.
            let name = ImportFileType(extension: (name as NSString).pathExtension) == .dehacked
                ? name : name + "." + url.pathExtension.lowercased()
            // No parsing needed for these — just a readability check +
            // hash, so there's no reason to load the bytes into memory at
            // all; hash straight off disk via the streamed hasher.
            let sha1: String? = await Task.detached {
                try? WADStore.sha1(ofFileAt: url)
            }.value
            guard let sha1 else {
                outcome.rejected[name] = "File could not be read."
                return
            }
            await storeAndRegisterAsync(url: url, name: name, kind: WADKind.deh.rawValue,
                                        family: GameFamily.unknown.rawValue, sha1: sha1,
                                        hasMaps: false, into: &outcome)
        case .wad:
            // A WAD recognised by its header under a name that does not say
            // so (a download's "download") is stored as a .wad: the store,
            // the Files screen and the engine all go by the extension.
            let name = ImportFileType.wad.naming(name)
            // WADParser.parse addresses the whole file (it slices into the
            // lump directory by offset), but it only ever touches two small
            // ranges: the 12-byte header, then numLumps * 16 bytes at
            // dirOffset. .mappedIfSafe serves that from the page cache
            // instead of holding the file resident — a 293MB WAD like
            // Eviternity II would otherwise be one 293MB allocation, and on
            // iOS that is a jetsam risk, not just a slow read. The parse and
            // the hash still happen inside this detached task, off Main, and
            // hashing from the same mapping we parsed (rather than a second
            // streamed pass) keeps this to a single pass over the file.
            //
            // .mappedIfSafe is a request: Foundation declines where it judges
            // mapping unsafe, and behaviour is then exactly what it was
            // before — the floor is the status quo.
            let result = await Task.detached { () -> WADCandidateResult in
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                    return .rejected("File could not be read.")
                }
                do {
                    let parsed = try WADParser.parse(data)
                    let hasMaps = WADParser.mapFormat(of: parsed.lumpNames) != .none
                    return .ready(kind: parsed.kind.rawValue,
                                 family: WADParser.gameFamily(of: parsed.lumpNames).rawValue,
                                 sha1: WADStore.sha1(of: data), hasMaps: hasMaps)
                } catch WADParseError.badMagic {
                    return .rejected("Not a WAD file (bad header magic).")
                } catch WADParseError.tooSmall {
                    return .rejected("File is truncated (smaller than a WAD header).")
                } catch {
                    return .rejected("WAD directory is corrupt.")
                }
            }.value
            switch result {
            case .rejected(let reason):
                outcome.rejected[name] = reason
            case .ready(let kind, let family, let sha1, let hasMaps):
                await storeAndRegisterAsync(url: url, name: name, kind: kind, family: family,
                                            sha1: sha1, hasMaps: hasMaps, into: &outcome)
            }
        }
    }

    private func storeAndRegisterAsync(url: URL, name: String, kind: String, family: String,
                                       sha1: String, hasMaps: Bool,
                                       into outcome: inout ImportOutcome) async {
        // Check the library's sha1 index before touching the store: a single
        // indexed DB lookup on Main, before ever touching the (potentially
        // huge) file again for a copy.
        if let existing = try? library.wadToImportInto(sha1: sha1) {
            if FileManager.default.fileExists(atPath: library.fileURL(for: existing).path) {
                outcome.duplicates.append((name as NSString).deletingPathExtension)
                return
            }
            // The DB row is legit but its backing file vanished from disk
            // (deleted out-of-band, or a bundled file the app no longer
            // ships — issue #503) — restore it under a fresh store filename
            // and repoint the row, under its own id, rather than reporting a
            // duplicate that doesn't actually exist anywhere.
            do {
                let stored = try await copyIntoStore(url: url, name: name, sha1: sha1,
                                                     reserved: library.claimedStoreFilenames(excluding: existing))
                let bases = try library.repairFilename(of: existing, to: stored.filename, hasMaps: hasMaps)
                outcome.switched += bases.switched
                outcome.keptForSaves += bases.keptForSaves
                outcome.keptForSession += bases.keptForSession
                let displayName = (stored.filename as NSString).deletingPathExtension
                outcome.imported.append(displayName)
                // A restored map set never got a tile if it arrived with no
                // game of its own — adopt it now, same as a fresh import.
                if existing.role == .mapSet, (try? library.gamesUsing(fileID: existing.id))?.isEmpty == true {
                    try? library.adoptMapSet(existing)
                }
                categorize(existing, as: displayName, into: &outcome)
            } catch {
                outcome.rejected[name] = "Could not copy file into the library."
            }
            return
        }
        do {
            let stored = try await copyIntoStore(url: url, name: name, sha1: sha1,
                                                 reserved: library.claimedStoreFilenames())
            var bases = BaseSwitches()
            let wad = try library.registerImported(filename: stored.filename, sha1: stored.sha1,
                                                    kind: kind, family: family, hasMaps: hasMaps,
                                                    bases: &bases)
            outcome.switched += bases.switched
            outcome.keptForSaves += bases.keptForSaves
            outcome.keptForSession += bases.keptForSession
            let displayName = (stored.filename as NSString).deletingPathExtension
            outcome.imported.append(displayName)
            categorize(wad, as: displayName, into: &outcome)
        } catch {
            outcome.rejected[name] = "Could not copy file into the library."
        }
    }

    /// A SoundFont goes to its own folder, not the WAD store, and gets no
    /// library row (#609). It is taken only with a SoundFont header, whatever
    /// its name says, and only up to the size cap.
    private func importSoundFont(url: URL, name: String, into outcome: inout ImportOutcome) async {
        let store = soundFonts
        let cap = maxSoundFontBytes
        enum Result { case rejected(String), stored(SoundFontStore.Stored), failed, full(Int) }
        let result = await Task.detached { () -> Result in
            guard SoundFontStore.hasSoundFontHeader(url) else {
                return .rejected(SoundFontStore.notASoundFontReason)
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?
                .int64Value ?? 0
            guard size <= cap else { return .rejected(SoundFontStore.oversizeReason(limit: cap)) }
            guard let sha1 = try? WADStore.sha1(ofFileAt: url) else { return .failed }
            do {
                return .stored(try store.store(fileAt: url, preferredName: name, sha1: sha1))
            } catch SoundFontStore.StoreError.full(let limit) {
                return .full(limit)
            } catch {
                return .failed
            }
        }.value
        switch result {
        case .rejected(let reason):
            outcome.reject(name, reason: reason, explained: true)
        case .failed:
            outcome.rejected[name] = "Could not copy the SoundFont into Waddle."
        case .stored(.imported(let stored)):
            outcome.soundFonts.append((stored as NSString).deletingPathExtension)
        case .stored(.duplicate(let existing)):
            outcome.soundFontDuplicates.append((existing as NSString).deletingPathExtension)
        case .full(let limit):
            outcome.reject(name, reason: SoundFontStore.fullReason(limit: limit), explained: true)
        }
    }

    /// The actual disk copy, off-main. WADStore is a value type with no
    /// shared state, so a local copy of it is safe to hand into a detached
    /// task (capturing `self`, the MainActor-isolated ImportService,
    /// wouldn't be).
    private func copyIntoStore(url: URL, name: String, sha1: String,
                               reserved: Set<String>) async throws -> StoredWAD {
        let store = self.store
        return try await Task.detached {
            try store.store(fileAt: url, preferredName: name, precomputedSHA1: sha1, reserved: reserved)
        }.value
    }
}
