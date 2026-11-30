import Foundation
import OSLog
import SwiftData

enum LibraryError: Error, Equatable {
    /// The file is loaded by these games (spec §4.4) — remove it from them first.
    case wadInUse([String])
    /// Base games are hidden, never deleted (spec §4.4).
    case cannotDeleteBaseGame
    /// Bundled files are never deletable (spec §4.4): they live in the signed
    /// app bundle, and deleting the row would orphan its base game's saves —
    /// the seeder would simply re-create both under a fresh id. Their copies
    /// in the store are not deletable either while the bundle carries the
    /// file (issue #562,
    /// `LibraryService.cameWithTheApp`).
    case wadIsBundled
    /// A base game *is* its IWAD; its base cannot change (spec §3.2).
    case baseGameIsLocked
}

/// Where a library file's bytes live, from the Library tab's point of view:
/// shipped read-only in the app bundle, imported into Documents/WADs/, or a
/// DB row whose backing file has vanished from disk (deleted out-of-band).
enum LibraryFileStatus: Equatable {
    case bundled
    case imported
    case missing
}

/// One Files-screen section: every file of one role, display-ordered (spec §3.4).
struct FileGroup: Identifiable {
    let role: FileRole
    let title: String
    let wads: [WADFile]
    var id: String { title }
}

@MainActor
final class LibraryService {
    private let context: ModelContext
    private let store: WADStore

    /// Moves whenever a file behind some row may have arrived or gone.
    ///
    /// Whether a row's file is there is not in the model: it is a question
    /// asked of the file system (`fileStatus`), which SwiftUI cannot see
    /// change. A view that drew from the answer inside its own body (a
    /// tile's "Needs download" badge, its title art) kept its first answer:
    /// after the Get Freedoom download landed, the tile still said it needed
    /// one (#505's second review). So what is drawn from the files is handed
    /// to those views as inputs by a parent that reloads on
    /// `.libraryDidChange`, and this number is the input that says "read the
    /// files again" (`TitleArtView`). See
    /// `docs/learnings/swiftui-does-not-see-the-file-system.md` for why it is
    /// not an Observation dependency inside the views.
    private(set) var filesRevision = 0

    /// Says that a file behind some row may have arrived or gone. Called by
    /// everything here that stores, repoints, releases or deletes a file,
    /// and by the store folder's watch for changes made outside the app.
    /// Whoever calls it also sees to `.libraryDidChange` being posted.
    func filesChanged() { filesRevision &+= 1 }

    // MARK: Changes made outside the app

    private var storeWatch: DispatchSourceFileSystemObject?
    private var storeChangePending = false

    /// Watches the WAD store's folder, so a file removed or put back by
    /// something other than this app while it runs (the Files app beside it
    /// on an iPad, or behind it) is seen when it happens: `filesRevision` moves and
    /// `.libraryDidChange` is posted, as for a change the app made. Started
    /// once, by `WaddleApp`; a test starts its own. Changes while the app was
    /// suspended are covered by `storeMayHaveChangedOnDisk()` on its return.
    func startWatchingStore() {
        storeWatch?.cancel()
        storeWatch = nil
        let directory = store.directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // The folder itself went (a reset, or the player deleted it):
                // this descriptor is dead, so watch whatever takes its place.
                let folderGone = !source.data.isDisjoint(with: [.delete, .rename])
                self.storeMayHaveChangedOnDisk()
                if folderGone { self.startWatchingStore() }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        storeWatch = source
    }

    /// A change to the store that the app did not make, or may not have
    /// seen: moves `filesRevision` and posts `.libraryDidChange`, once for a burst
    /// (an import writes, renames and removes in the folder within a moment).
    func storeMayHaveChangedOnDisk() {
        guard !storeChangePending else { return }
        storeChangePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.storeChangePending = false
                self.filesChanged()
                NotificationCenter.default.post(name: .libraryDidChange, object: nil)
            }
        }
    }

    /// Resolves an imported file's content SHA-1 to a published game title, or
    /// nil when the content isn't a recognized commercial IWAD.
    ///
    /// Injectable seam for tests only: production always resolves against the
    /// shipped `IWADCatalog`. The repository ships no commercial WAD content
    /// (and never will), so this is the only way a test can drive the *import
    /// path* end-to-end for a recognized file — it registers a synthetic
    /// fixture's own hash and imports that. Same pattern, and the same reason,
    /// as `ImportService.maxZipEntryBytes`.
    var recognizedTitle: (String) -> String? = IWADCatalog.title(forSHA1:)

    /// The directory the bundled base games shipped in: the app bundle's
    /// `GameData/`. No build carries it since issue #505, so in production
    /// this names a folder that is not there: the seeder registers nothing,
    /// releases any row an older build left bundled, and
    /// `copyBundledFreedoomIntoLibrary()` has nothing to copy.
    ///
    /// Injectable seam for tests only. Pointing it at a directory that holds
    /// the files is how a test stands in for a build that still shipped
    /// Freedoom (every build up to #562's release), which is where an
    /// updating player's rows come from. Same pattern as `recognizedTitle`
    /// and `ImportService.maxZipEntryBytes`.
    var bundledContentDirectory: URL = Bundle.main.resourceURL!
        .appendingPathComponent("GameData", isDirectory: true)

    init(context: ModelContext, store: WADStore) {
        self.context = context
        self.store = store
    }

    // MARK: Seeding

    /// The two Freedoom IWADs: on-disk name, shelf title, family. Shared by
    /// the seeder and the DEBUG-only `installFreedoomForTest(from:)`.
    static let freedoomIWADs: [(file: String, title: String, family: GameFamily)] = [
        ("freedoom1.wad", "Freedoom Phase 1", .doom1),
        ("freedoom2.wad", "Freedoom Phase 2", .doom2),
    ]

    /// **Since issue #505 no build bundles Freedoom, so in a shipped app this
    /// registers nothing: all it does is release, every launch, any row an
    /// older build left bundled (`releaseFromBundle`), for a player who
    /// skipped the release that copied the files out (#562).** The rest is
    /// what it does when `bundledContentDirectory` holds the files, which
    /// only a test's stand-in for those older builds does now.
    ///
    /// Registers the bundled Freedoom IWADs (read-only, live in the bundle's
    /// GameData/) and their base games. Safe to call every launch: each row
    /// stores its real content SHA-1 (so imports of byte-identical files dedupe
    /// against it), but the hash is computed only the one time the row is
    /// created — steady-state launches skip straight past the existence checks
    /// and never re-hash the ~30MB bundle files.
    ///
    /// A bundled file is registered only if the bundle actually carries it,
    /// so a build that ships without Freedoom launches a fresh install to an
    /// empty shelf instead of throwing out of `WaddleApp.init` (issue #503).
    /// An existing install whose bundled row has lost its file is released
    /// from the bundle instead (`releaseFromBundle`): the row, its id, its base
    /// game and that game's saves all stay, and it reads as missing until the
    /// player imports the same bytes again. This runs every launch, not once,
    /// because App Store players skip versions
    /// (`docs/learnings/schema-drop-cannot-wait-for-skipped-versions.md`);
    /// a released row is no longer bundled, so the next launch passes it by.
    ///
    /// The base game is created only when no `Game` with the IWAD's id exists,
    /// hidden or not (spec §4.5). A hidden game still exists, so the player's
    /// "Remove from Shelf" survives every launch and no second game with a
    /// fresh id — and an empty saves directory — is ever made for it. Pinned by
    /// `GameServiceTests.testSeederLeavesAHiddenBaseGameAlone`.
    ///
    /// A file that `copyBundledFreedoomIntoLibrary()` has copied into the
    /// store (issue #562) is never registered as bundled again: its row is an
    /// imported one by then, which the filename-and-flag lookup does not find,
    /// so without that guard the next launch would add a second row (two
    /// Freedoom Phase 1 tiles, one with no saves) beside the copy.
    ///
    /// Order relative to `migrateToGames()` is immaterial for bundled rows:
    /// both build the same `Game.baseGame(for:)` under the same "no existing
    /// game with this id" guard, so whichever runs first makes the base game
    /// and the other is a no-op. The order that does matter is this seeder
    /// before `adoptOrphanMapSets` — bundled bases must exist to pair with.
    func seedBundledContentIfNeeded() throws {
        for entry in Self.freedoomIWADs {
            let bundleURL = bundledURL(forFilename: entry.file)
            let isShipped = FileManager.default.fileExists(atPath: bundleURL.path)
            let wad: WADFile
            if let existing = try wadByFilename(entry.file, bundled: true) {
                wad = existing
                wad.hasMaps = true   // IWADs carry maps; upgraded installs must match fresh ones.
                if !isShipped {
                    try releaseFromBundle(wad)
                } else if wad.sha1.hasPrefix(Self.legacyBundledSHA1Prefix) {
                    // Seeded before rows carried real hashes (see
                    // `legacyBundledSHA1Prefix`). Hashed once, here, the same
                    // one-time cost a fresh install pays at its first launch;
                    // every later launch skips it.
                    wad.sha1 = try WADStore.sha1(ofFileAt: bundleURL)
                }
            } else if isShipped, !(try hasCopiedRow(for: entry.file)) {
                // Not once this entry has been copied into the library
                // (issue #562): its row is imported now, so the lookup above
                // misses it, and a bundled row here would be a second one.
                wad = WADFile(filename: entry.file, displayName: entry.title,
                              kindRaw: WADKind.iwad.rawValue,
                              sha1: try WADStore.sha1(ofFileAt: bundleURL),
                              gameFamilyRaw: entry.family.rawValue, isBundled: true, hasMaps: true)
                context.insert(wad)
            } else {
                continue
            }
            if try game(id: wad.id) == nil {
                context.insert(Game.baseGame(for: wad))
            }
        }
        try context.save()
    }

    /// Turns a bundled row whose file the bundle no longer carries into an
    /// imported row with no stored file, in place (issue #503). Everything
    /// keyed on the row survives — its id (and so its base game and
    /// `Saves/<id>/`), display name, `sha1`, and the game's hidden state — and
    /// `fileStatus` reports it `.missing`, so importing byte-identical content
    /// takes `ImportService`'s repair path and restores it under the same id.
    ///
    /// Its filename is kept unless another row already claims that store
    /// name, or the store holds a *different* file by it. In both cases the
    /// row would take over someone else's file: content matching the row's
    /// hash cannot have been imported (it deduped against the bundled row),
    /// so any file there is someone else's. The row then takes a name
    /// nothing uses, and the repair repoints it. From here on the row keeps
    /// its name reserved (`claimedStoreFilenames`), so a later import of a
    /// different file by the same name is stored under a name of its own.
    ///
    /// A row seeded by a build from before a1dc675a (2026-08-12; TestFlight
    /// build 210 and earlier) and never launched under a later build that
    /// still shipped the files carries a placeholder instead of a hash, which
    /// no import could ever match. Every build that shipped the files shipped
    /// Freedoom 0.13.0 (`Scripts/fetch-freedoom.sh`'s pin has not moved since
    /// it was added on 2026-07-15), so the placeholder stands for known
    /// bytes, and the row takes their hash (`shippedFreedoomSHA1`).
    private func releaseFromBundle(_ wad: WADFile) throws {
        wad.isBundled = false
        if wad.sha1.hasPrefix(Self.legacyBundledSHA1Prefix),
           let shipped = Self.shippedFreedoomSHA1[wad.filename] {
            wad.sha1 = shipped
        }
        let claimed = try claimedStoreFilenames(excluding: wad)
        let base = (wad.filename as NSString).deletingPathExtension
        let ext = (wad.filename as NSString).pathExtension
        var candidate = wad.filename
        var counter = 2
        func isTaken(_ name: String) -> Bool {
            if claimed.contains(name) { return true }
            let url = store.url(forFilename: name)
            return FileManager.default.fileExists(atPath: url.path)
                && (try? WADStore.sha1(ofFileAt: url)) != wad.sha1
        }
        while isTaken(candidate) {
            candidate = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            counter += 1
        }
        wad.filename = candidate
        filesChanged()
    }

    /// Store filenames that library rows own, whether or not the file is on
    /// disk right now — what `WADStore.store` must not hand to a new file
    /// (its `reserved`). `excluding` leaves out the row a repair is about to
    /// repoint, so it may take its own old name back. Bundled rows name
    /// files in the app bundle, not the store, so they claim nothing.
    func claimedStoreFilenames(excluding wad: WADFile? = nil) throws -> Set<String> {
        Set(try allWADs().filter { !$0.isBundled && $0.id != wad?.id }.map(\.filename))
    }

    /// The pseudo-hash builds before a1dc675a (2026-08-12) stamped on bundled
    /// rows: `bundled:<filename>`. The seeder never re-hashed an existing
    /// row, so installs first seeded by those builds still carry it.
    static let legacyBundledSHA1Prefix = "bundled:"

    /// SHA-1 of the Freedoom 0.13.0 IWADs, the only Freedoom release any
    /// build has bundled. Historical, not "whatever ships now": it says what
    /// a legacy placeholder row's bytes were, so it must not follow a later
    /// Freedoom bump. Used only to release such a row (`releaseFromBundle`).
    static let shippedFreedoomSHA1: [String: String] = [
        "freedoom1.wad": "97bb88094a51457a8dcad98c58be22a2d0fa9a37",
        "freedoom2.wad": "975f781e6d801c0a23e3caa33f70493efe68a880",
    ]

    // MARK: Copying the bundled Freedoom into the library (issue #562)

    /// `UserDefaults` key for the rows `copyBundledFreedoomIntoLibrary()` has
    /// turned from bundled into imported: row id (`uuidString`) → the bundled
    /// file it came as (`freedoomIWADs`' `file`). Written before the row is
    /// saved, so a crash in between leaves a bundled row that is copied again,
    /// never a copied row the seeder does not know about. `WaddleApp` clears
    /// it under `WADDLE_RESET_STORE`. A Freedoom the player downloads or
    /// imports is never in it.
    static let providedFreedoomKey = "providedFreedoomRows"

    /// Room a copy leaves on the volume, beyond the file itself. Below that,
    /// the row stays bundled and a later launch tries again: a player's disk
    /// is not worth filling for a file the bundle still carries.
    nonisolated static let copyHeadroomBytes: Int64 = 100 * 1024 * 1024

    /// Injectable seam for tests only, as `bundledContentDirectory` is:
    /// production asks the volume.
    var availableCapacity: @Sendable (URL) -> Int64? = LibraryService.importantUsageCapacity(at:)

    /// Injectable seam for tests only: called off the main thread after each
    /// chunk a copy writes, with the bytes written so far. A test throws from
    /// it to interrupt a copy part way, as a full disk or a killed app would.
    var bundledCopyProgress: @Sendable (Int64) throws -> Void = { _ in }

    private var isCopyingBundledFreedoom = false

    private static let log = Logger(subsystem: "com.tylervick.waddle", category: "FreedoomCopy")

    private var providedFreedoom: [String: String] {
        defaults.dictionary(forKey: Self.providedFreedoomKey) as? [String: String] ?? [:]
    }

    /// Whether `wad` came with the app: bundled, or the copy of a bundled
    /// file that `copyBundledFreedoomIntoLibrary()` made **while the bundle
    /// still carries that file**. Everything that treated a bundled Freedoom
    /// as the app's rather than the player's reads this, not `isBundled`, so
    /// the copy changes nothing the player sees: factory state, the base
    /// picker's and Files' order, pairing, the usage buckets, the Files label
    /// and the delete rule. `isBundled` itself now says only where the bytes
    /// are read from.
    ///
    /// Once a build no longer carries the file (#505), a copied row is an
    /// ordinary import, the same as a Freedoom restored by the Get Freedoom
    /// tile for a player who skipped the copy (owner's decision, 2026-11-28):
    /// deletable, labelled Imported, and counted as the player's. That needs
    /// no migration, so no player can miss it, and no row is ever left
    /// undeletable without a file.
    func cameWithTheApp(_ wad: WADFile) -> Bool {
        bundledEntry(of: wad) != nil
    }

    /// The bundled file a row that came with the app came as, or nil for a
    /// row that did not (`cameWithTheApp`). Unlike its `filename`, this does
    /// not change when a copy has to be stored under another name.
    func bundledEntry(of wad: WADFile) -> String? {
        if wad.isBundled { return wad.filename }
        guard let entry = providedFreedoom[wad.id.uuidString],
              FileManager.default.fileExists(atPath: bundledURL(forFilename: entry).path) else { return nil }
        return entry
    }

    /// Which of the two Freedoom files (`freedoomIWADs`' `file`) a row is,
    /// or nil for anything else: a row that came with the app
    /// (`bundledEntry`), or one holding the Freedoom 0.13.0 bytes the Get
    /// Freedoom tile downloads, whatever its store name and however it got
    /// here (copied out of an older build's bundle, downloaded, or imported
    /// by hand). The content says so, not a flag, so it holds in a build
    /// that bundles nothing (#505).
    ///
    /// This is "the Freedoom the app offers", as opposed to a game the
    /// player brought. It decides only what should not change when Freedoom
    /// left the bundle: the welcome card (`isFactoryState`), which base a new
    /// map set pairs with (`pairBase`), and the usage buckets. It does not
    /// make the file the app's to keep: that is `cameWithTheApp`, and
    /// without a bundle a Freedoom is deletable and reads Imported like any
    /// other file (owner's decision, 2026-11-28).
    func freedoomEntry(of wad: WADFile) -> String? {
        if let entry = bundledEntry(of: wad) { return entry }
        let sha1 = wad.sha1.lowercased()
        return Self.shippedFreedoomSHA1.first { $0.value == sha1 }?.key
    }

    func isFreedoom(_ wad: WADFile) -> Bool { freedoomEntry(of: wad) != nil }

    /// Whether a row copied from `entry` is still in the library. Keyed on
    /// rows, not on the record alone: the record outlives a store it no
    /// longer describes (a unit test's in-memory store beside the test host's
    /// own record), and must not stop that store being seeded.
    private func hasCopiedRow(for entry: String) throws -> Bool {
        for (id, copied) in providedFreedoom where copied == entry {
            if let uuid = UUID(uuidString: id), try wad(id: uuid) != nil { return true }
        }
        return false
    }

    /// **Since issue #505 the bundle carries no file, so in a shipped app
    /// this only removes a partial file left by a copy that was killed on
    /// the last launch of a build that did, and copies nothing.** It is kept,
    /// with its tests, as the record of how the rows of a player updating
    /// from #562's release came to be what they are.
    ///
    /// Copies each bundled Freedoom file the bundle carries into the WAD
    /// store, and makes its row an ordinary imported row naming the copy,
    /// under the same id, so its base game, saves, hidden state, name and hash
    /// carry on (issue #562). A later build without the files (#505) then
    /// finds no bundled row to release, and the player keeps Freedoom with no
    /// download.
    ///
    /// Runs every launch, after the seeder, and never on the main thread: the
    /// copy and its hash run detached, and only the row update comes back. One
    /// file at a time, each on its own: Phase 1 done, Phase 2 to do is a state
    /// a launch can end in. A file is skipped, its row left bundled for a
    /// later launch, when the volume lacks room for it plus
    /// `copyHeadroomBytes`, or when the copy fails part way
    /// (`WADStore.storeVerifiedCopy`, which never leaves a partial file under
    /// a real name). A copied row whose stored file has gone (deleted in the
    /// Files app) is copied again while the bundle still carries it.
    ///
    /// Returns the bundled files copied by this call.
    @discardableResult
    func copyBundledFreedoomIntoLibrary() async -> [String] {
        guard !isCopyingBundledFreedoom else { return [] }
        isCopyingBundledFreedoom = true
        defer { isCopyingBundledFreedoom = false }
        // Before anything that needs the bundle: a copy killed on the last
        // launch of a build that still shipped the files leaves a partial
        // file, and a later build without them never reaches
        // `storeVerifiedCopy`, which would otherwise be the one to remove it.
        let store = self.store
        await Task.detached { store.removePartialCopies() }.value
        var copied: [String] = []
        for entry in Self.freedoomIWADs {
            do {
                if try await copyIntoLibrary(entry.file) { copied.append(entry.file) }
            } catch {
                Self.log.error("Copying \(entry.file, privacy: .public) into the library failed; it stays bundled: \(String(describing: error), privacy: .public)")
            }
        }
        if !copied.isEmpty {
            NotificationCenter.default.post(name: .libraryDidChange, object: nil)
        }
        return copied
    }

    /// The row a copy of `entry` is for: its bundled row, else a copied row
    /// whose stored file has gone.
    private func rowToCopy(_ entry: String) throws -> WADFile? {
        if let bundled = try wadByFilename(entry, bundled: true) { return bundled }
        for (id, copied) in providedFreedoom where copied == entry {
            guard let uuid = UUID(uuidString: id), let wad = try wad(id: uuid) else { continue }
            if !wad.isBundled, !FileManager.default.fileExists(atPath: fileURL(for: wad).path) { return wad }
        }
        return nil
    }

    private func copyIntoLibrary(_ entry: String) async throws -> Bool {
        let source = bundledURL(forFilename: entry)
        guard FileManager.default.fileExists(atPath: source.path),
              let wad = try rowToCopy(entry),
              // The seeder re-hashes a placeholder while the file ships, so
              // this holds by now; the copy must be checked against real bytes.
              !wad.sha1.hasPrefix(Self.legacyBundledSHA1Prefix) else { return false }
        let id = wad.id, sha1 = wad.sha1, filenameBefore = wad.filename
        let preferredName = wad.isBundled ? entry : wad.filename
        let reserved = try claimedStoreFilenames(excluding: wad)
        let store = self.store, capacity = availableCapacity, progress = bundledCopyProgress
        let headroom = Self.copyHeadroomBytes
        let filename = try await Task.detached {
            try store.storeVerifiedCopy(of: source, preferredName: preferredName, expectedSHA1: sha1,
                                        reserved: reserved, headroom: headroom,
                                        availableCapacity: capacity, progress: progress)
        }.value
        // The row may have changed while the copy ran off the main actor:
        // gone, given other bytes, or (a copied row whose file had gone)
        // repaired by an import of the same file, which stored it under a
        // name of its own. Then the copy is not needed, and is removed
        // unless a row names it, rather than left with no row.
        guard let row = try self.wad(id: id), row.sha1 == sha1,
              row.isBundled || (providedFreedoom[id.uuidString] == entry && row.filename == filenameBefore)
        else {
            if !(try claimedStoreFilenames().contains(filename)) { try? store.delete(filename: filename) }
            return false
        }
        var record = providedFreedoom
        record[id.uuidString] = entry
        defaults.set(record, forKey: Self.providedFreedoomKey)
        row.filename = filename
        row.isBundled = false
        row.hasMaps = true
        try context.save()
        filesChanged()
        return true
    }

    /// What the volume holding `url` has free for something the player needs.
    nonisolated static func importantUsageCapacity(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// `UserDefaults` keys for the one-time launch-order migration steps (see
    /// `WaddleApp`, which also clears both under `WADDLE_RESET_STORE`).
    static let didMigrateToGamesKey = "didMigrateToGames"
    static let didAdoptOrphanMapSetsKey = "didAdoptOrphanMapSets"

    /// Whether an earlier launch of any build has run on this install. Asked
    /// before this launch's migration and seeding, which would otherwise
    /// answer it for every install. Every build since 2026-07-16 seeds the
    /// bundled Freedoom rows at its first launch, and every build since
    /// 2026-09-17 sets `didMigrateToGamesKey`; either one surviving says the
    /// app has run here before. Used to settle the touch scheme
    /// (`TouchControlScheme.settleStoredScheme`).
    func isExistingInstall(defaults: UserDefaults = .standard) throws -> Bool {
        if defaults.bool(forKey: Self.didMigrateToGamesKey) { return true }
        if try context.fetchCount(FetchDescriptor<WADFile>()) > 0 { return true }
        return try context.fetchCount(FetchDescriptor<Game>()) > 0
    }

    /// One-time migration onto `Game` (spec §5). Every IWAD row without a game
    /// becomes its base game **under the IWAD's id**, so `Documents/Saves/<id>/`
    /// stays where the pre-`Game` build left it; present PWADs are re-parsed
    /// to fill `hasMaps`. Runs at most once per install.
    ///
    /// Plan 4 dropped the `Loadout` table and `WADFile`'s moved fields, so a
    /// device coming straight from a pre-`Game` build gets base games with
    /// default flags and no migrated presets — the accepted window recorded in
    /// spec §5 and `docs/learnings/schema-drop-cannot-wait-for-skipped-versions.md`.
    func migrateToGames(defaults: UserDefaults = .standard) throws {
        let flagKey = Self.didMigrateToGamesKey
        guard !defaults.bool(forKey: flagKey) else { return }
        for wad in try allWADs() where wad.kindRaw == WADKind.iwad.rawValue {
            guard try game(id: wad.id) == nil else { continue }
            context.insert(Game.baseGame(for: wad))
        }
        for wad in try allWADs() where wad.kindRaw == WADKind.pwad.rawValue {
            guard let data = try? Data(contentsOf: fileURL(for: wad), options: .mappedIfSafe),
                  let parsed = try? WADParser.parse(data) else { continue }
            wad.hasMaps = WADParser.mapFormat(of: parsed.lumpNames) != .none
        }
        try context.save()
        defaults.set(true, forKey: flagKey)
    }

    // MARK: Queries

    /// Every installed IWAD — the ones that came with the app first, then by title. This is the base
    /// picker's list (spec §3.2); whether the IWAD's own game is hidden is a
    /// shelf matter and does not remove it from here.
    func baseGames() throws -> [WADFile] {
        try allWADs()
            .filter { $0.kindRaw == WADKind.iwad.rawValue }
            .sorted { (cameWithTheApp($0) ? 0 : 1, $0.displayName) < (cameWithTheApp($1) ? 0 : 1, $1.displayName) }
    }

    // MARK: Games

    /// Every game, most recently played first, then newest created. Backs the
    /// Manage inventory and the diagnostics dump — the shelf reads
    /// `shelfGames()`.
    func games() throws -> [Game] {
        try context.fetch(FetchDescriptor<Game>()).sorted {
            ($0.lastPlayed ?? $0.createdAt) > ($1.lastPlayed ?? $1.createdAt)
        }
    }

    /// Everything the shelf shows, unordered by shelf rules (`Shelf.ordered`
    /// does that): every game minus hidden ones. "A hidden game never reaches
    /// the shelf" is a property of this one call.
    func shelfGames() throws -> [Game] {
        try games().filter { !$0.isHidden }
    }

    /// Everything the player took off the shelf, for the Restore list.
    func hiddenGames() throws -> [Game] {
        try games().filter(\.isHidden)
    }

    func game(id: UUID) throws -> Game? {
        var descriptor = FetchDescriptor<Game>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Games that load `fileID` as their base or in their file list. An IWAD's
    /// own base game is included — `deleteWAD` is the one caller that has to
    /// set it aside.
    func gamesUsing(fileID: UUID) throws -> [Game] {
        try context.fetch(FetchDescriptor<Game>()).filter {
            $0.baseID == fileID || $0.fileIDs.contains(fileID)
        }
    }

    /// Games that have been played, most-recent-first, capped.
    func recentlyPlayed(limit: Int) throws -> [Game] {
        try games()
            .filter { $0.lastPlayed != nil }
            .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
            .prefix(limit)
            .map { $0 }
    }

    /// True while nothing in the library is the player's own: no file but
    /// the Freedoom the app offers (`isFreedoom`: none yet, downloaded from
    /// the Get Freedoom tile, or copied out of an older build's bundle), no
    /// game but those files' base games, and nothing saved anywhere (launcher
    /// spec §4, amended for #505). The welcome card shows for exactly as long.
    /// A new install is in it with an empty library, and stays in it after
    /// Get Freedoom until the player saves or brings something of their own;
    /// a player who never touched the bundled Freedoom is still in it after
    /// the update that removed the bundle.
    ///
    /// It asks the *whole* library, not `shelfGames()`: a mod arriving by
    /// share sheet is not (yet) a game and a hidden game is not on the shelf,
    /// but both mean somebody's own things are in here. "Any save" means any
    /// file in any game's saves directory, not a *resumable* one — that
    /// stricter question is the Continue hero's
    /// (`GameLauncher.continuableSlot`).
    func isFactoryState() throws -> Bool {
        let wads = try allWADs()
        guard wads.allSatisfy(isFreedoom) else { return false }
        let games = try games()
        guard !games.contains(where: { !$0.isBaseGame }) else { return false }
        return !games.contains { !saveSlots(forKey: $0.id).isEmpty }
    }

    /// Puts on the shelf the Freedoom games a download from the Get Freedoom
    /// tile brought (#552): the base game of every Freedoom 0.13.0 row whose
    /// file is there now and was not when the player tapped Get
    /// (`presentBefore`, from `presentFreedoomIDs()` at the tap). A player
    /// who tapped Get asked for Freedoom, so a game they had hidden before
    /// its file went comes back with the file rather than arrive hidden,
    /// which would add nothing they can see.
    ///
    /// A Freedoom game whose file was there all along is left as it is: one
    /// the player hid stays hidden when the tap was for the other phase
    /// (#562's half-copied install, or one phase deleted in Files). Only the
    /// two base games; a game of the player's built on Freedoom keeps its
    /// state. Returns the games whose files arrived, shown or not before.
    @discardableResult
    func showFreedoomOnShelf(arrivedSince presentBefore: Set<UUID>) throws -> [Game] {
        var arrived: [Game] = []
        for wad in try allWADs()
        where FreedoomRelease.wadSHA1s.contains(wad.sha1.lowercased()) && fileStatus(for: wad) != .missing
            && !presentBefore.contains(wad.id) {
            guard let game = try game(id: wad.id), game.isBaseGame else { continue }
            game.isHidden = false
            arrived.append(game)
        }
        try context.save()
        return arrived
    }

    /// The Freedoom 0.13.0 rows whose files are there: taken when the player
    /// taps Get, so that what the download brought can be told from what was
    /// already here (`showFreedoomOnShelf(arrivedSince:)`).
    func presentFreedoomIDs() throws -> Set<UUID> {
        Set(try allWADs().filter {
            FreedoomRelease.wadSHA1s.contains($0.sha1.lowercased()) && fileStatus(for: $0) != .missing
        }.map(\.id))
    }

    /// Why `game` cannot start a session, or nil when every file it loads is
    /// on disk. An unpaired game (no base) is not this function's: it has
    /// nothing missing, and the shelf opens its page instead.
    func launchBlocker(for game: Game) throws -> LaunchBlocker? {
        var needsFreedoom = false
        for id in [game.baseID].compactMap({ $0 }) + game.fileIDs {
            guard let wad = try wad(id: id) else { return .missingFile }
            guard fileStatus(for: wad) == .missing else { continue }
            guard FreedoomRelease.wadSHA1s.contains(wad.sha1.lowercased()) else { return .missingFile }
            needsFreedoom = true
        }
        return needsFreedoom ? .needsFreedoom : nil
    }

    /// Whether `game` is waiting on the Get Freedoom download
    /// (`LaunchBlocker.needsFreedoom`): what its tile says and its tap offers.
    func needsFreedoomDownload(_ game: Game) -> Bool {
        (try? launchBlocker(for: game)) == .needsFreedoom
    }

    /// Pairs the map sets that have been waiting for a base of `base`'s
    /// family, now that one is here (#505's review). Pairing used to run
    /// once, at import, which was enough while Freedoom was bundled: there
    /// was always a Doom and a Doom II base. On a new install a player can
    /// now import a megawad first and get Freedoom second, and the megawad
    /// stayed "Needs a base game" for good.
    ///
    /// Only a game with no base at all whose map set is of this family. The
    /// base is the one import would pick today (`Pairing.chooseBase`) among
    /// the IWADs whose file is here and that can load a map set
    /// (`refusesMapSets`): never the shareware episode, which ends a session
    /// on any other file, so with only that in the family the game goes on
    /// waiting. The choice is recorded as the app's (`BasePairing.app`), as
    /// import records its own, so that it stays the app's to change.
    ///
    /// This and `switchMapSetsOffFreedoom` (#575) never act on the same game
    /// for one arriving base. This one takes games with no base; that one
    /// takes games on the app's Freedoom, and only when the base that
    /// arrived is the player's own, in which case a game paired here is on
    /// the player's IWAD already. A game paired here with Freedoom is moved
    /// by that rule later, like any other, if the player's own IWAD arrives.
    /// The rule's other limits do not arise for a game with no base: it
    /// cannot have been started, so it has no saves and is not in session,
    /// and the page's picker cannot clear a base, so "no base" is never the
    /// player's choice.
    func pairWaitingMapSets(nowThatThereIs base: WADFile) throws {
        let family = base.gameFamily
        guard base.role == .base, family != .unknown else { return }
        // Decided once, and only when a game is waiting: it reads a file.
        var decided: WADFile??
        func newBase() throws -> WADFile? {
            if let decided { return decided }
            let able = try pairingCandidates().filter { $0.fileIsPresent && !refusesMapSets($0.file) }
            let chosen = Pairing.chooseBase(forFamily: family, among: able)
            decided = .some(chosen)
            return chosen
        }
        for game in try games() where game.baseID == nil && !game.isBaseGame {
            let mapSet = try game.fileIDs.lazy.compactMap { try self.wad(id: $0) }.first { $0.role == .mapSet }
            guard let mapSet, mapSet.gameFamily == family, let chosen = try newBase() else { continue }
            game.baseID = chosen.id
            game.basePairing = .app
        }
        try context.save()
    }

    /// The Freedoom 0.13.0 rows whose files are missing: what a download
    /// from the Get Freedoom tile restores under their own ids.
    func missingFreedoomIDs() throws -> Set<UUID> {
        Set(try allWADs().filter {
            FreedoomRelease.wadSHA1s.contains($0.sha1.lowercased()) && fileStatus(for: $0) == .missing
        }.map(\.id))
    }

    /// Whether Freedoom is incomplete here, whatever the tile's hidden
    /// state: `Shelf.freedoomIsMissing` is the rule.
    func freedoomIsMissing() throws -> Bool {
        Shelf.freedoomIsMissing(files: try allWADs()) { fileStatus(for: $0) != .missing }
    }

    /// Whether the shelf shows the Get Freedoom tile (#552);
    /// `Shelf.offersFreedoom` is the rule.
    func offersFreedoom() throws -> Bool {
        Shelf.offersFreedoom(files: try allWADs(), isPresent: { fileStatus(for: $0) != .missing },
                             tileHidden: isGetFreedoomHidden)
    }

    // MARK: The Get Freedoom tile, hidden

    /// Where the player's Hide from Shelf on the Get Freedoom tile is kept,
    /// across launches. `WaddleApp` clears it under `WADDLE_RESET_STORE`.
    static let getFreedoomHiddenKey = "getFreedoomTileHidden"

    /// Injectable seam for tests only, as `bundledContentDirectory` is:
    /// production keeps the tile's hidden state in the standard defaults.
    var defaults: UserDefaults = .standard

    /// Whether the player took the Get Freedoom tile off the shelf.
    var isGetFreedoomHidden: Bool { defaults.bool(forKey: Self.getFreedoomHiddenKey) }

    /// Takes the Get Freedoom tile off the shelf. A flag only, like hiding
    /// a game: no Freedoom game is hidden or deleted, so one that arrives
    /// another way (a link, a drop) is on the shelf as any import is.
    func hideGetFreedoom() {
        defaults.set(true, forKey: Self.getFreedoomHiddenKey)
    }

    /// Puts the Get Freedoom tile back, from Hidden Games.
    func restoreGetFreedoom() {
        defaults.removeObject(forKey: Self.getFreedoomHiddenKey)
    }

    /// Whether Hidden Games lists the tile: hidden, and with no Freedoom
    /// here, so that Restore brings it back where the player can see it.
    func hiddenGamesListsGetFreedoom() throws -> Bool {
        guard isGetFreedoomHidden else { return false }
        return try freedoomIsMissing()
    }

    func allWADs() throws -> [WADFile] {
        try context.fetch(FetchDescriptor<WADFile>(
            sortBy: [SortDescriptor(\.importDate, order: .reverse)]))
    }

    func wad(id: UUID) throws -> WADFile? {
        var descriptor = FetchDescriptor<WADFile>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// The row an import of content with `sha1` belongs to: one whose file
    /// is missing if there is one, so the import restores it, else any.
    /// Usually there is one row per hash. Installs from before rows carried
    /// real hashes (TestFlight build 210 and earlier) can hold two, a
    /// bundled one and the player's own import of the same file; once the
    /// bundled one is released (#503), `findWAD`'s arbitrary pick could be the
    /// present one, and the import would report a duplicate and leave the
    /// missing one, and the Get Freedoom tile, for good (#562's re-review).
    func wadToImportInto(sha1: String) throws -> WADFile? {
        let rows = try context.fetch(FetchDescriptor<WADFile>(predicate: #Predicate { $0.sha1 == sha1 }))
        return rows.first { fileStatus(for: $0) == .missing } ?? rows.first
    }

    func findWAD(sha1: String) throws -> WADFile? {
        var descriptor = FetchDescriptor<WADFile>(predicate: #Predicate { $0.sha1 == sha1 })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func wadByFilename(_ filename: String, bundled: Bool) throws -> WADFile? {
        var descriptor = FetchDescriptor<WADFile>(
            predicate: #Predicate { $0.filename == filename && $0.isBundled == bundled })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// The Files screen's inventory: every registered file grouped by role in
    /// fixed order (Base games / Map sets / Add-ons), empty groups omitted,
    /// each sorted with what came with the app first, then by filename. Patches sit with add-ons:
    /// neither is playable on its own (spec §2.1).
    func fileGroups() throws -> [FileGroup] {
        let all = try allWADs()
        let sections: [(FileRole, String)] = [(.base, "Base games"), (.mapSet, "Map sets"), (.addOn, "Add-ons")]
        return sections.compactMap { role, title in
            let members = all
                .filter { $0.role == role }
                .sorted { (cameWithTheApp($0) ? 0 : 1, $0.filename.lowercased())
                        < (cameWithTheApp($1) ? 0 : 1, $1.filename.lowercased()) }
            return members.isEmpty ? nil : FileGroup(role: role, title: title, wads: members)
        }
    }

    /// `.bundled` for a file that came with the app (`cameWithTheApp`),
    /// whether it is read from the bundle or from the copy issue #562 made of
    /// it: to the player it is the same file, and still not theirs to delete.
    /// No shipped build has such a file since #505, where every file that is
    /// there, Freedoom included, is `.imported`.
    func fileStatus(for wad: WADFile) -> LibraryFileStatus {
        guard FileManager.default.fileExists(atPath: fileURL(for: wad).path) else { return .missing }
        return cameWithTheApp(wad) ? .bundled : .imported
    }

    /// On-disk size of the file backing `wad`; nil when the file is missing.
    func fileSize(for wad: WADFile) -> Int64? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL(for: wad).path)
        return (attrs?[.size] as? NSNumber)?.int64Value
    }

    // MARK: Mutations

    @discardableResult
    func registerImported(filename: String, sha1: String, kind: String,
                          family: String, hasMaps: Bool = false) throws -> WADFile {
        var bases = BaseSwitches()
        return try registerImported(filename: filename, sha1: sha1, kind: kind, family: family,
                                    hasMaps: hasMaps, bases: &bases)
    }

    /// As above, and adds to `bases` what the new file did to the games on
    /// the app's Freedoom (`switchMapSetsOffFreedoom`), for the import notice.
    @discardableResult
    func registerImported(filename: String, sha1: String, kind: String,
                          family: String, hasMaps: Bool = false,
                          bases: inout BaseSwitches) throws -> WADFile {
        // Content-derived title first, filename only as a fallback: a
        // recognized commercial IWAD is titled by what it *is*, so renaming
        // doom2.wad before importing it cannot change what the shelf calls it.
        // Anything unrecognized — every PWAD, every mod — keeps the filename
        // behaviour this line has always had.
        let wad = WADFile(filename: filename,
                          displayName: recognizedTitle(sha1)
                              ?? (filename as NSString).deletingPathExtension,
                          kindRaw: kind, sha1: sha1, gameFamilyRaw: family, hasMaps: hasMaps)
        context.insert(wad)
        filesChanged()
        // An IWAD is a game the moment it arrives (spec §2.1). A map set is a
        // game the moment it arrives too (spec §3.5, §4.1), paired on arrival; an
        // add-on never is.
        switch wad.role {
        case .base:
            context.insert(Game.baseGame(for: wad))
            try context.save()
            // The file is registered whatever becomes of these two: a failure
            // here must not be reported as a failed import. Map sets that had
            // no base first (#505), then those on the app's Freedoom (#575);
            // the two never act on the same game (see `pairWaitingMapSets`).
            try? pairWaitingMapSets(nowThatThereIs: wad)
            bases += (try? switchMapSetsOffFreedoom(nowThatThereIs: wad)) ?? BaseSwitches()
        case .mapSet:
            try adoptMapSet(wad)
        case .addOn:
            break
        }
        try context.save()
        return wad
    }

    /// Points an existing row at a freshly re-stored file, for when the row's
    /// backing file went missing from disk (e.g. deleted out-of-band) and a
    /// re-import restored the content under a new store filename — and
    /// records what the re-parsed file carries, since the row may predate
    /// `hasMaps` or have been migrated while the file was missing.
    ///
    /// Returns what the restored file did to the games on the app's Freedoom
    /// (`switchMapSetsOffFreedoom`): a base that has its file again is a
    /// base that has arrived.
    @discardableResult
    func repairFilename(of wad: WADFile, to filename: String, hasMaps: Bool) throws -> BaseSwitches {
        wad.filename = filename
        // The restored bytes now live in the store, so the row is imported
        // even if it was bundled (issue #503); left bundled, `fileURL` would
        // keep pointing into the app bundle.
        wad.isBundled = false
        wad.hasMaps = hasMaps
        try context.save()
        filesChanged()
        try? pairWaitingMapSets(nowThatThereIs: wad)
        return (try? switchMapSetsOffFreedoom(nowThatThereIs: wad, restored: true)) ?? BaseSwitches()
    }

    /// Persists in-place mutations made directly to fetched/created model
    /// instances (e.g. editing a Game's fields, or bumping lastPlayed) —
    /// those mutations aren't saved on their own; SwiftData's autosave is not
    /// immediate/guaranteed at the point callers need it.
    func saveChanges() throws {
        try context.save()
    }

    @discardableResult
    func createGame(name: String, baseID: UUID?, fileIDs: [UUID],
                    complevel: String? = nil) throws -> Game {
        let game = Game(name: name, baseID: baseID, fileIDs: fileIDs, complevel: complevel)
        context.insert(game)
        try context.save()
        return game
    }

    /// The IWAD a new map set of `family` pairs with — see `Pairing.chooseBase`.
    func pairBase(forFamily family: GameFamily) throws -> WADFile? {
        Pairing.chooseBase(forFamily: family, among: try pairingCandidates())
    }

    /// Every installed IWAD as `Pairing` sees it.
    private func pairingCandidates() throws -> [Pairing.Candidate] {
        try baseGames().map { iwad in
            Pairing.Candidate(file: iwad, lastPlayed: try game(id: iwad.id)?.lastPlayed,
                              fileIsPresent: fileStatus(for: iwad) != .missing,
                              isFreedoom: isFreedoom(iwad))
        }
    }

    /// Moves map sets off the app's Freedoom now that `arrived`, an IWAD of
    /// the player's own, is here (spec §4.1; issue #575, the owner's decision
    /// of 2026-11-29), and returns what it did so the import notice can say so.
    ///
    /// A game moves when all of these hold: it is not a base game; its base
    /// is the app's Freedoom, of the family of `arrived`; its map set is of
    /// that family; `Pairing.switchesOffFreedoom` allows it, which is where a
    /// base the player chose by hand is kept; and it has no saves. The new
    /// base is the one import would pick for the map set today
    /// (`Pairing.chooseBase`) among the IWADs that can load a map set
    /// (`refusesMapSets`), which is `arrived` unless the player has several
    /// of the family.
    ///
    /// A game with saves stays where it is and is reported as kept. A save
    /// stores each sector's flats and each wall's textures as numbers in the
    /// tables of the IWAD it was made on (`kf_file.c`, "floorpic",
    /// "toptexture"), and the engine's check on load (`G_Signature`) reads
    /// only the map's own lumps, so under another IWAD the save loads with
    /// no question and the wrong surfaces. The game's page asks before such
    /// a change (`GamePage.warnsBeforeApplying`); this must not go round it.
    /// The game whose session is running (`gameInSession`) stays too, and is
    /// reported apart: it may have no save yet and write one before it ends.
    ///
    /// `restored` is true when `arrived` is a row that was already in the
    /// library and has its file back: the player then had that IWAD before.
    func switchMapSetsOffFreedoom(nowThatThereIs arrived: WADFile, restored: Bool = false) throws -> BaseSwitches {
        let family = arrived.gameFamily
        guard arrived.role == .base, family != .unknown else { return BaseSwitches() }
        let candidates = try pairingCandidates()
        func candidate(_ id: UUID?) -> Pairing.Candidate? { candidates.first { $0.file.id == id } }
        guard let arrivedCandidate = candidate(arrived.id),
              arrivedCandidate.isThePlayersOwn, arrivedCandidate.fileIsPresent
        else { return BaseSwitches() }
        // Rows, not files on disk: an IWAD of theirs whose file has gone
        // missing was still theirs to choose Freedoom over.
        let playerHadOwnBase = restored || candidates.contains {
            $0.file.id != arrived.id && $0.file.gameFamily == family && $0.isThePlayersOwn
        }
        // Decided once, and only when a game is about to move: it reads a file.
        var decidedBase: WADFile??
        func newBase() -> WADFile? {
            if let decidedBase { return decidedBase }
            let able = candidates.filter { $0.isThePlayersOwn && $0.fileIsPresent && !refusesMapSets($0.file) }
            let chosen = Pairing.chooseBase(forFamily: family, among: able)
            decidedBase = .some(chosen)
            return chosen
        }
        // Everything that can fail is read before anything is changed, so a
        // failure here leaves every game as it was.
        var result = BaseSwitches()
        var moves: [(game: Game, oldBase: UUID?, oldPairing: BasePairing?, newBase: UUID)] = []
        for game in try games() where !game.isBaseGame {
            guard let oldBase = candidate(game.baseID), !oldBase.isThePlayersOwn,
                  oldBase.file.gameFamily == family,
                  Pairing.switchesOffFreedoom(pairing: game.basePairing,
                                              playerHadOwnBaseOfFamily: playerHadOwnBase)
            else { continue }
            let mapSet = try game.fileIDs.lazy.compactMap { try self.wad(id: $0) }.first { $0.role == .mapSet }
            guard let mapSet, mapSet.gameFamily == family, let newBase = newBase() else { continue }
            let change = BaseSwitch(game: game.name, from: oldBase.file.displayName, to: newBase.displayName)
            // The game being played: the engine has its old base loaded, and
            // a save it writes from here on carries that base's numbers.
            guard game.id != gameInSession else {
                result.keptForSession.append(change)
                continue
            }
            guard saveSlots(forKey: game.id).isEmpty else {
                result.keptForSaves.append(change)
                continue
            }
            moves.append((game, game.baseID, game.basePairing, newBase.id))
            result.switched.append(change)
        }
        for move in moves {
            move.game.baseID = move.newBase
            move.game.basePairing = .app
        }
        // A switch is saved and announced, or it did not happen: if the save
        // fails, the games go back to what they were, so that no later save
        // can persist a move nobody was told about.
        do {
            try beforeSavingSwitches?()
            try context.save()
        } catch {
            for move in moves {
                move.game.baseID = move.oldBase
                move.game.basePairing = move.oldPairing
            }
            throw error
        }
        return result
    }

    /// The game whose engine session is running, if one is. `ShelfView` sets
    /// it around the session; `switchMapSetsOffFreedoom` leaves that game's
    /// base alone. An import can run meanwhile: adoption runs whenever the
    /// app returns from the background, and Open In at any time.
    var gameInSession: UUID?

    /// Test-only: runs just before a switch is saved, so a test can make
    /// that save fail. Never set by the app.
    var beforeSavingSwitches: (() throws -> Void)?

    /// Whether the engine refuses to load any other file with `iwad`: the
    /// shareware episode, which it knows as a Doom IWAD with neither `E3M1`
    /// nor `E4M1` (`CheckIWAD` in `d_main.c`) and ends a session on with "You
    /// cannot -file with the shareware version." A map set must never be
    /// moved onto one. A file that cannot be read counts as refusing: the
    /// game then stays on the Freedoom it plays on.
    func refusesMapSets(_ iwad: WADFile) -> Bool {
        guard iwad.gameFamily == .doom1 else { return false }
        guard let data = try? Data(contentsOf: fileURL(for: iwad), options: .mappedIfSafe),
              let parsed = try? WADParser.parse(data) else { return true }
        return !parsed.lumpNames.contains { $0.uppercased() == "E3M1" || $0.uppercased() == "E4M1" }
    }

    /// Turns a map-set file into its own game, paired on arrival (spec §3.5, §4.1).
    /// The one construction shared by every site that adopts a map set: fresh
    /// import (`registerImported`), the one-time sweep (`adoptOrphanMapSets`),
    /// and `ImportService` restoring a row whose backing file had vanished.
    @discardableResult
    func adoptMapSet(_ wad: WADFile) throws -> Game {
        let base = try pairBase(forFamily: wad.gameFamily)
        let game = Game(name: wad.displayName, baseID: base?.id, fileIDs: [wad.id],
                        basePairing: base == nil ? nil : .app)
        context.insert(game)
        try context.save()
        return game
    }

    /// One-time sweep (spec §5, amended for plan 3): map sets imported before
    /// pairing existed have a row but no tile. Each non-bundled map set used by
    /// no game gets a paired game, exactly as if it had just been imported.
    /// Runs after the seeder so bundled bases are available to pair with, and
    /// once only — a game the player later deletes is not resurrected.
    func adoptOrphanMapSets(defaults: UserDefaults = .standard) throws {
        guard !defaults.bool(forKey: Self.didAdoptOrphanMapSetsKey) else { return }
        for wad in try allWADs() where wad.role == .mapSet && !wad.isBundled {
            guard try gamesUsing(fileID: wad.id).isEmpty else { continue }
            try adoptMapSet(wad)
        }
        defaults.set(true, forKey: Self.didAdoptOrphanMapSetsKey)
    }

    /// Deletes a game and its saves (spec §4.3). Base games are hidden, never
    /// deleted (spec §4.4). Whether to also delete the game's files is the
    /// caller's decision (`deleteWAD`), made with the "used by" answer in hand.
    func deleteGame(_ game: Game) throws {
        guard !game.isBaseGame else { throw LibraryError.cannotDeleteBaseGame }
        try? FileManager.default.removeItem(at: Self.savesDirectory(forGameID: game.id))
        context.delete(game)
        try context.save()
    }

    /// Off the shelf without destroying anything: the row, its files and its
    /// saves all stay put. Reversible with `restore(_:)`.
    func hide(_ game: Game) throws {
        game.isHidden = true
        try context.save()
    }

    func restore(_ game: Game) throws {
        game.isHidden = false
        try context.save()
    }

    /// Date is injectable for deterministic tests.
    func markPlayed(_ game: Game, at date: Date = .now) throws {
        game.lastPlayed = date
        try context.save()
    }

    /// Sets (or clears, with `nil`) a game's touch-layout override.
    func setSchemeOverride(_ raw: String?, for game: Game) throws {
        game.schemeOverrideRaw = raw
        try context.save()
    }

    // MARK: Edits in place (spec §3.2)

    func rename(_ game: Game, to name: String) throws {
        game.name = name
        try context.save()
    }

    /// Changes which IWAD a game loads. A base game is its IWAD, so its base is
    /// locked (spec §3.2).
    func setBase(_ game: Game, baseID: UUID?) throws {
        guard !game.isBaseGame else { throw LibraryError.baseGameIsLocked }
        game.baseID = baseID
        // The player's choice from here on, so no later import changes it.
        game.basePairing = .player
        try context.save()
    }

    /// Replaces the game's non-base files, in load order.
    func setFiles(_ game: Game, fileIDs: [UUID]) throws {
        game.fileIDs = fileIDs
        try context.save()
    }

    func setComplevel(_ game: Game, _ complevel: String?) throws {
        game.complevel = complevel
        try context.save()
    }

    /// A copy of `game` under a new id (so it starts with no saves), named
    /// "<name> copy", visible, never played, never a base game — with `edit`
    /// applied to the copy and the original left exactly as it was. This is
    /// both the footer's Duplicate and the change-with-saves sheet's Duplicate
    /// Instead (spec §3.2).
    @discardableResult
    func duplicate(_ game: Game, applying edit: GameEdit? = nil) throws -> Game {
        var baseID = game.baseID
        var fileIDs = game.fileIDs
        // The copy's base is as much the app's or the player's choice as the
        // original's, unless this copy is how the player chose another.
        var pairing = game.basePairing
        switch edit {
        case .base(let id)?:
            baseID = id
            pairing = .player
        case .files(let ids)?: fileIDs = ids
        case nil: break
        }
        let copy = Game(name: GamePage.duplicateName(for: game.name), baseID: baseID,
                        fileIDs: fileIDs, complevel: game.complevel,
                        schemeOverrideRaw: game.schemeOverrideRaw, basePairing: pairing)
        context.insert(copy)
        try context.save()
        return copy
    }

    /// The map-set files Delete Game may offer to remove with the game (spec
    /// §4.4): non-bundled, loaded by this game, and by no other. Add-ons are
    /// never offered.
    func deletableMapSets(of game: Game) throws -> [WADFile] {
        try game.fileIDs
            .compactMap { try wad(id: $0) }
            .filter { $0.role == .mapSet && !$0.isBundled }
            .filter { file in try gamesUsing(fileID: file.id).allSatisfy { $0.id == game.id } }
    }

    /// Deletes a file (spec §4.4). Bundled files are never deletable, nor
    /// is a bundled file's copy in the store while the bundle still carries
    /// it (issue #562; `cameWithTheApp`) — Files deletes without asking, and
    /// an IWAD takes its saves along. Once the bundle no longer carries it,
    /// the copy is an ordinary import and deletable as one. The
    /// row stays, since removing it would orphan its base game's saves (the
    /// seeder would just re-create both under a fresh id). Otherwise blocked
    /// while any game *other than the IWAD's own base game* loads it — that
    /// carve-out is what makes an imported IWAD deletable at all. Deleting an
    /// IWAD takes its base game and that game's saves with it.
    func deleteWAD(_ wad: WADFile) throws {
        guard !cameWithTheApp(wad) else { throw LibraryError.wadIsBundled }
        let blockers = try gamesUsing(fileID: wad.id)
            .filter { $0.id != wad.id }
        if !blockers.isEmpty {
            throw LibraryError.wadInUse(blockers.map(\.name))
        }
        if let own = try game(id: wad.id), own.isBaseGame {
            try? FileManager.default.removeItem(at: Self.savesDirectory(forGameID: own.id))
            context.delete(own)
        }
        // Another row naming the same store file (data from before store
        // names were reserved, issue #503) keeps it: deleting this row must
        // never take that row's file.
        if !wad.isBundled, !(try claimedStoreFilenames(excluding: wad).contains(wad.filename)) {
            try? store.delete(filename: wad.filename)
        }
        context.delete(wad)
        try context.save()
        filesChanged()
    }

    // MARK: Saves

    /// A single visible save file in a game's saves directory (see
    /// `savesDirectory(forGameID:)`); `id` is the filename.
    struct SaveSlot: Identifiable, Equatable {
        let id: String
        let modified: Date
    }

    /// Lists the save files for a game's id, newest-modified first. Empty
    /// (not throwing) if the directory is missing or unreadable -- a brand
    /// new item simply has no saves yet.
    func saveSlots(forKey id: UUID) -> [SaveSlot] {
        let dir = Self.savesDirectory(forGameID: id)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return [] }
        return files
            .compactMap { url -> SaveSlot? in
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                      let modified = values.contentModificationDate else { return nil }
                return SaveSlot(id: url.lastPathComponent, modified: modified)
            }
            .sorted { $0.modified > $1.modified }
    }

    /// Deletes one save file for a game's id. Best-effort -- a missing file
    /// is not an error.
    func deleteSave(_ slot: SaveSlot, forKey id: UUID) {
        try? FileManager.default.removeItem(
            at: Self.savesDirectory(forGameID: id).appendingPathComponent(slot.id))
    }

    // MARK: Paths

    func fileURL(for wad: WADFile) -> URL {
        if wad.isBundled {
            return bundledURL(forFilename: wad.filename)
        }
        return store.url(forFilename: wad.filename)
    }

    private func bundledURL(forFilename filename: String) -> URL {
        bundledContentDirectory.appendingPathComponent(filename)
    }

    #if DEBUG
    /// Test-only: installs Freedoom Phase 1 and Phase 2 as **imported** IWADs,
    /// each with its base game, copying the bytes from `directory` (which
    /// holds `freedoom1.wad` and `freedoom2.wad`) into the WAD store exactly
    /// as an import would. Driven by `WADDLE_TEST_FREEDOOM_DIR` (see
    /// `WaddleApp`), which runs it in place of `seedBundledContentIfNeeded()`,
    /// so a UI test plays Freedoom without downloading it
    /// (issue #504; since #505 the app bundle has no copy).
    ///
    /// The title is Freedoom's own, not the file name an ordinary import
    /// would give it, so the tiles keep the identifiers every UI test
    /// taps: `playFreedoom1` and `game-Freedoom Phase 2`.
    ///
    /// Safe to run every launch, with or without `WADDLE_RESET_STORE`. Rows
    /// already holding the content are reused, and collapsed to one. An
    /// earlier launch *without* the seam runs the bundled seeder, which
    /// registers a bundled row beside the imported one (the seeder matches by
    /// filename and bundled flag, not by content), and two rows mean two
    /// `playFreedoom1` tiles. So the row kept is an imported one whose file is
    /// present if there is one, else any; it is made imported, pointed at a
    /// fresh copy if its file has gone, and every other row with the same
    /// content is deleted with its base game. A missing source file throws.
    func installFreedoomForTest(from directory: URL) throws {
        for entry in Self.freedoomIWADs {
            let source = directory.appendingPathComponent(entry.file)
            let sha1 = try WADStore.sha1(ofFileAt: source)
            let rows = try context.fetch(FetchDescriptor<WADFile>(predicate: #Predicate { $0.sha1 == sha1 }))
            let present = { (wad: WADFile) in
                !wad.isBundled && FileManager.default.fileExists(atPath: self.fileURL(for: wad).path)
            }
            // Names other rows own stay theirs (`claimedStoreFilenames`, issue
            // #503); this content's own rows may take theirs back.
            let reserved = Set(try allWADs().filter { !$0.isBundled && $0.sha1 != sha1 }.map(\.filename))
            let wad: WADFile
            if let keep = rows.first(where: present) ?? rows.first {
                wad = keep
                if !present(keep) {
                    let stored = try store.store(fileAt: source, preferredName: entry.file,
                                                 precomputedSHA1: sha1, reserved: reserved)
                    keep.filename = stored.filename
                    keep.isBundled = false
                    keep.hasMaps = true
                }
                for extra in rows where extra.id != keep.id {
                    if let game = try game(id: extra.id) { context.delete(game) }
                    context.delete(extra)
                }
            } else {
                let stored = try store.store(fileAt: source, preferredName: entry.file,
                                             precomputedSHA1: sha1, reserved: reserved)
                wad = WADFile(filename: stored.filename, displayName: entry.title,
                              kindRaw: WADKind.iwad.rawValue, sha1: sha1,
                              gameFamilyRaw: entry.family.rawValue, isBundled: false, hasMaps: true)
                context.insert(wad)
            }
            if try game(id: wad.id) == nil {
                context.insert(Game.baseGame(for: wad))
            }
            try context.save()
            try pairWaitingMapSets(nowThatThereIs: wad)
        }
        try context.save()
        filesChanged()
    }

    /// Test-only: adds a game named "Broken" on Freedoom Phase 2 that
    /// loads a file the library has no row for, which is what a game looks
    /// like when a file of the player's own has gone. It cannot start, and
    /// no download brings the file back (`LaunchBlocker.missingFile`).
    /// Driven by `WADDLE_TEST_BROKEN_GAME` (see `WaddleApp`); no-op without
    /// Freedoom Phase 2, or when the game is already there.
    func addBrokenGameForTest() throws {
        guard try !games().contains(where: { $0.name == "Broken" }),
              let base = try allWADs().first(where: { freedoomEntry(of: $0) == "freedoom2.wad" })
        else { return }
        try createGame(name: "Broken", baseID: base.id, fileIDs: [UUID()])
    }

    /// Test-only: puts the Freedoom files back behind their rows after
    /// `seconds`, from `directory`, as the Get Freedoom download does when
    /// it lands (through the store, then the rows). A UI test with no
    /// network uses it to watch what is drawn follow the files arriving
    /// while the shelf is up. Driven by `WADDLE_TEST_FREEDOOM_FILES_RETURN_AFTER`.
    func returnFreedoomFilesForTest(from directory: URL, after seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                try? self?.installFreedoomForTest(from: directory)
                NotificationCenter.default.post(name: .libraryDidChange, object: nil)
            }
        }
    }

    /// Test-only: removes the stored Freedoom files and keeps their rows,
    /// games and saves, which is the library of a player who updated
    /// straight from a build that bundled Freedoom (the seeder releases
    /// their rows, #503) or whose copies were deleted in the Files app.
    /// Driven by `WADDLE_TEST_FREEDOOM_FILES_MISSING` (see `WaddleApp`).
    func removeFreedoomFilesForTest() throws {
        for wad in try allWADs()
        where !wad.isBundled && FreedoomRelease.wadSHA1s.contains(wad.sha1.lowercased()) {
            try? FileManager.default.removeItem(at: fileURL(for: wad))
        }
        filesChanged()
    }
    #endif

    #if DEBUG
    /// Test-only: gives the most-recently-played item a save file so the
    /// shelf's Continue hero renders, for App Store screenshot capture.
    /// Driven by `WADDLE_SEED_CONTINUE_SAVE` (see `WaddleApp`).
    ///
    /// **This writes a marker, not a loadable savegame**, and that is a
    /// deliberate limit rather than an oversight. Only the engine can produce a
    /// real `.dsg`, and it writes one solely on level completion
    /// (`Engine/woof/src/g_game.c:2002`), which a warped capture session never
    /// reaches. What the hero actually depends on is
    /// `EngineSaveSlot.newestLoadGameArgument`, which resolves a slot from the
    /// *filename* alone — so `autosave.dsg` is enough to render the hero, and
    /// tapping Continue on this seeded state would not resume anything.
    ///
    /// The capture test asserts the hero is present after setting this, so if
    /// that filename-based check ever becomes content-aware, the capture fails
    /// loudly instead of quietly losing the hero from the marketing shot.
    ///
    /// No-ops when the item already has a save: a real one must always win.
    func seedContinueSaveForCapture() throws {
        guard let item = try recentlyPlayed(limit: 1).first else { return }
        guard saveSlots(forKey: item.id).isEmpty else { return }
        let dir = Self.savesDirectory(forGameID: item.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent(EngineSaveSlot.autoSaveFilename))
    }

    /// Test-only seam (issue #429): gives the game of this name one save, an
    /// empty autosave, which is all the game page counts. No-op when there
    /// is no such game.
    func seedSaveForTest(gameNamed name: String) throws {
        guard let game = try games().first(where: { $0.name == name }) else { return }
        let dir = Self.savesDirectory(forGameID: game.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent(EngineSaveSlot.autoSaveFilename))
    }

    /// Test-only seam (issue #535): gives the game named `name` one save and
    /// marks it played now, so it is the Continue hero. With a copy, that is
    /// a hero whose long-press menu has Delete, which Freedoom Phase 1's
    /// (`seedSuspendSaveForTest`) does not: a base game is hidden, not
    /// deleted.
    func seedHeroForTest(gameNamed name: String) throws {
        guard let game = try games().first(where: { $0.name == name }) else { return }
        try seedSaveForTest(gameNamed: name)
        try markPlayed(game)
    }

    /// Test-only seam (the popover anchor issue): adds `copies` copies of
    /// Freedoom Phase 1, named "Shelf <n>", then gives every game on the
    /// shelf one save, so a UI test has a shelf of several rows in which
    /// every tile taps to its Continue / New Game / Details actions. Copies
    /// already present are not made again. No-op without Freedoom Phase 1.
    func fillShelfForTest(copies: Int) throws {
        let all = try games()
        guard let source = all.first(where: { $0.isBaseGame && $0.name == "Freedoom Phase 1" })
        else { return }
        let names = Set(all.map(\.name))
        for n in 1...max(copies, 1) where !names.contains("Shelf \(n)") {
            let copy = try duplicate(source)
            copy.name = "Shelf \(n)"
            try context.save()
        }
        for game in try games() where saveSlots(forKey: game.id).isEmpty {
            let dir = Self.savesDirectory(forGameID: game.id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data().write(to: dir.appendingPathComponent(EngineSaveSlot.autoSaveFilename))
        }
    }

    /// Test-only seam (issue #339): installs `bytes` as Freedoom Phase 1's
    /// suspend save and marks that game played, so the shelf offers Continue
    /// on it and tapping the hero launches `-loadgame 254` against exactly
    /// this file. `LegacySaveLoadTests` hands it a save written by Waddle 1.3,
    /// which is how a player's upgrade is reproduced without a 1.3 build.
    /// Freedoom Phase 1 is bundled, or imported by `installFreedoomForTest`.
    func seedSuspendSaveForTest(_ bytes: Data) throws {
        guard let wad = try wadByFilename("freedoom1.wad", bundled: true)
                ?? wadByFilename("freedoom1.wad", bundled: false),
              let game = try game(id: wad.id) else { return }
        let dir = Self.savesDirectory(forGameID: game.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try bytes.write(to: dir.appendingPathComponent(EngineSaveSlot.suspendSaveFilename))
        try markPlayed(game)
    }
    #endif

    nonisolated static func savesDirectory(forGameID id: UUID) -> URL {
        URL.documentsDirectory
            .appendingPathComponent("Saves", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }
}
