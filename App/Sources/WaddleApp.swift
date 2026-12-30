import MetricKit
import SwiftData
import SwiftUI

@main
struct WaddleApp: App {
    /// Nil in exactly one process: Xcode's preview host — see `init`.
    let container: ModelContainer?
    let library: LibraryService?
    let importer: ImportService?
    @Environment(\.scenePhase) private var scenePhase
    @State private var isAdopting = false
    @State private var adoptionQueued = false
    @State private var foregroundReturn = ForegroundReturn()

    init() {
        // The canvas boots this app only as a host for #Preview content; its
        // own scene is never what renders there. Creating the real
        // ModelContainer on that boot path crashes the host outright on
        // current tooling — 2026-08-21 produced six crash reports in one
        // evening, every one a SwiftData assertion under `App.main()` via
        // XOJITExecutor (Xcode 26.2, iOS 26.3.1 simruntime), and a crashing
        // host loops instead of rendering anything. So under previews the app
        // opens no store, subscribes nothing, and records no breadcrumbs;
        // previews build their own in-memory fixtures (`ShelfPreviews.swift`)
        // inside the preview bodies, which is the path that has never crashed.
        // The env var is set by Xcode for every preview host process and by
        // nothing else; the gate compiles away outside DEBUG regardless.
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            container = nil
            library = nil
            importer = nil
            return
        }
        // Test-only seam: lets a UI test's teardown end a running engine
        // session before the app is terminated (issue #646).
        EngineSession.installTestSessionControl()
        #endif
        do {
            let container = try ModelContainer(for: WADFile.self, Game.self)
            let context = ModelContext(container)
            let store = WADStore.default

            // Test-only seam (same WADDLE_* family as WADDLE_AUTOQUIT_SECONDS
            // and WADDLE_TOUCH_SCHEME): wipes persisted state so UITests that
            // create data (games, saves) start from a clean slate instead
            // of accumulating across runs/devices. Never set in production.
            // Must run before the Freedoom seam below, which fills the fresh
            // store.
            #if DEBUG
            if ProcessInfo.processInfo.environment["WADDLE_RESET_STORE"] != nil {
                try? context.delete(model: WADFile.self)
                try? context.delete(model: Game.self)
                try? context.save()
                try? FileManager.default.removeItem(at: URL.documentsDirectory.appendingPathComponent("WADs", isDirectory: true))
                try? FileManager.default.removeItem(at: URL.documentsDirectory.appendingPathComponent("Saves", isDirectory: true))
                // Clear both migration flags too, so the reset seam yields a
                // genuinely pre-migration slate rather than one that skips
                // the seeder's game-creation because a flag survived the wipe.
                UserDefaults.standard.removeObject(forKey: LibraryService.didMigrateToGamesKey)
                UserDefaults.standard.removeObject(forKey: LibraryService.didAdoptOrphanMapSetsKey)
                // And the layout editor's button positions (issue #115), so
                // a UITest that drags a button cannot leave it moved for the
                // rest of the suite.
                TouchOverlayLayoutSet.reset()
                // And the touch scheme, so a reset launch is a new install
                // to `settleStoredScheme` below and starts on the default,
                // whatever an earlier build or test left in this simulator.
                UserDefaults.standard.removeObject(forKey: TouchControlScheme.userDefaultsKey)
                // And the Get Freedoom tile's Hide from Shelf (#552), so a
                // reset launch offers it as a new install does.
                UserDefaults.standard.removeObject(forKey: LibraryService.getFreedoomHiddenKey)
                // And the record of Freedoom rows copied out of the bundle
                // (issue #562): the rows it names are gone with the store.
                UserDefaults.standard.removeObject(forKey: LibraryService.providedFreedoomKey)
                // And the one-time pass over an existing library (issue
                // #587), so a reset launch settles it as a new install does.
                UserDefaults.standard.removeObject(forKey: LibraryService.didSwitchExistingMapSetsKey)
                UserDefaults.standard.removeObject(forKey: LibraryService.unannouncedSwitchesKey)
                // And the player's SoundFonts (#609).
                try? FileManager.default.removeItem(at: SoundFontFolder.url)
            }
            #endif

            // The SoundFont folder's backup exclusion, re-applied at every
            // launch: a restore or a move to a new device can drop it (#609).
            try? SoundFontStore().prepare()

            // The Show Minimap switch is parked (issue #777): a `minimap 1`
            // it saved is set back once, before any session reads it.
            EngineConfig().switchOffParkedMinimapOnce()

            #if DEBUG
            // Test-only (#610): the Files screen's SoundFonts at launch, from
            // a folder in the UI-test runner (the same seam EngineSession
            // applies before each session), and the engine's saved device.
            let env = ProcessInfo.processInfo.environment
            if let source = env["WADDLE_TEST_SOUNDFONT_DIR"] {
                EngineSession.mirrorTestSoundFonts(from: URL(fileURLWithPath: source))
            }
            if let device = env["WADDLE_TEST_SAVED_MIDI_PLAYER"] {
                try? EngineConfig().setMidiPlayer(device)
            }
            #endif

            let library = LibraryService(context: context, store: store)
            // After the reset above, which removes the folder it watches.
            library.startWatchingStore()
            let importer = ImportService(library: library, store: store)
            // Before the migration and the seeder, which fill the library on
            // every launch: asked after them, a new install would look like
            // an existing one.
            let isExistingInstall = try library.isExistingInstall()
            TouchControlScheme.settleStoredScheme(isExistingInstall: isExistingInstall)
            // A new install has nothing an earlier build paired, so the
            // one-time pass (`runLaunchPass`, issue #587) never runs on it.
            if !isExistingInstall { library.skipSwitchingExistingMapSets() }
            // The migration and the seeder are interchangeable for bundled
            // rows — see each method's doc comment: both build the same
            // `Game.baseGame(for:)` under the same guard. The order that is
            // load-bearing is seed before adopt.
            try library.migrateToGames()
            // Test-only seam (issue #504), same WADDLE_* family as the reset
            // above: WADDLE_TEST_FREEDOOM_DIR is a directory holding
            // freedoom1.wad and freedoom2.wad (the UI-test runner's own
            // copies), installed as imported files with their base games *in
            // place of* the seeder, so a UI test plays Freedoom, which the app
            // bundle no longer carries (#505), without downloading it: a
            // launch with the seam is a player who tapped Get Freedoom. A
            // launch without it runs the seeder, which registers nothing and
            // only releases rows an older build left bundled (#503): with
            // WADDLE_RESET_STORE that is a new install, whose shelf offers
            // the Get Freedoom tile. After the reset, so its wipe of
            // Documents/WADs cannot undo it; before adoption, like the seeder,
            // so the bases exist to pair with. Never set in production, and
            // compiled out of Release.
            #if DEBUG
            if let testFreedoom = ProcessInfo.processInfo.environment["WADDLE_TEST_FREEDOOM_DIR"] {
                do {
                    try library.installFreedoomForTest(from: URL(fileURLWithPath: testFreedoom))
                } catch {
                    fatalError("WADDLE_TEST_FREEDOOM_DIR=\(testFreedoom): \(error)")
                }
                // Test-only seam (#505's review), with the one above: the
                // Freedoom just installed loses its files and keeps its
                // rows, games and saves, which is what a player who updated
                // straight from a build that bundled Freedoom has. For one
                // launch; a later launch with the seam above restores them.
                if ProcessInfo.processInfo.environment["WADDLE_TEST_FREEDOOM_FILES_MISSING"] == "1" {
                    try? library.removeFreedoomFilesForTest()
                    // ...and gets them back this many seconds later, while
                    // the shelf is up, as a download that lands does.
                    if let seconds = ProcessInfo.processInfo
                        .environment["WADDLE_TEST_FREEDOOM_FILES_RETURN_AFTER"].flatMap(TimeInterval.init) {
                        library.returnFreedoomFilesForTest(from: URL(fileURLWithPath: testFreedoom),
                                                           after: seconds)
                    }
                }
                // Test-only seam: a game that loads a file the library does
                // not have, to reach the "a file is missing" alert.
                if ProcessInfo.processInfo.environment["WADDLE_TEST_BROKEN_GAME"] == "1" {
                    try? library.addBrokenGameForTest()
                }
            } else {
                try library.seedBundledContentIfNeeded()
            }
            #else
            try library.seedBundledContentIfNeeded()
            #endif
            // After the seeder, so bundled bases exist to pair with.
            try library.adoptOrphanMapSets()

            // Test-only seam, same WADDLE_* family as the reset above. Gives
            // the most-recently-played item a save so the shelf's Continue
            // hero renders, which App Store capture needs and cannot otherwise
            // get: Woof writes its autosave only from `G_DoWorldDone`
            // (`Engine/woof/src/g_game.c:2002`) — level *completion*, not level
            // start — and `-warp` enters through `G_InitNew`, which does not
            // autosave at all. A capture session warps in, never finishes the
            // level, and so leaves `Documents/Saves/<id>/` empty; the shot then
            // has no hero, which is exactly what the 2026-08-15 capture
            // produced. Never set in production.
            #if DEBUG
            if ProcessInfo.processInfo.environment["WADDLE_SEED_CONTINUE_SAVE"] != nil {
                try? library.seedContinueSaveForCapture()
            }
            // Test-only seam (issue #429): WADDLE_TEST_SEED_SAVE_FOR names a
            // game to give one save, so a UI test can reach the game page's
            // change-with-saves warning on a game that has a base to change.
            // Same WADDLE_* family as the seams around it; never set in
            // production.
            if let name = ProcessInfo.processInfo.environment["WADDLE_TEST_SEED_SAVE_FOR"] {
                try? library.seedSaveForTest(gameNamed: name)
            }
            // Test-only seam: WADDLE_TEST_FILL_SHELF is a number of copies of
            // Freedoom Phase 1 to add, after which every game gets one save,
            // so a UI test can tap any tile in a shelf of several rows to its
            // actions (`ShelfActionAnchorTests`). Same WADDLE_* family as the
            // seams around it; never set in production.
            if let copies = ProcessInfo.processInfo.environment["WADDLE_TEST_FILL_SHELF"].flatMap(Int.init) {
                try? library.fillShelfForTest(copies: copies)
            }
            // Test-only seam (issue #535): WADDLE_TEST_HERO names a game to
            // give a save and mark played, so it is the Continue hero; after
            // WADDLE_TEST_FILL_SHELF, so it can name one of its copies. Same
            // WADDLE_* family as the seams around it; never set in production.
            if let name = ProcessInfo.processInfo.environment["WADDLE_TEST_HERO"] {
                try? library.seedHeroForTest(gameNamed: name)
            }
            // Test-only seam (issue #339): WADDLE_TEST_SUSPEND_SAVE is a save
            // file, raw-deflate compressed and base64 encoded (a 1.3 save is
            // 171 KB; the launch environment is not the place for that), to
            // install as Freedoom Phase 1's suspend save before the shelf is
            // built. Same WADDLE_* family as the seams above; never set in
            // production.
            if let encoded = ProcessInfo.processInfo.environment["WADDLE_TEST_SUSPEND_SAVE"],
               let compressed = Data(base64Encoded: encoded),
               let bytes = try? (compressed as NSData).decompressed(using: .zlib) as Data {
                try? library.seedSuspendSaveForTest(bytes)
            }
            // Test-only seam (issue #513): WADDLE_TEST_LOOSE_FILE is a file's
            // bytes, base64 encoded, written into Documents under the name
            // WADDLE_TEST_LOOSE_FILE_NAME before the launch's adoption pass,
            // exactly where a Files-app drop (or Scripts/provision-test-wads.sh)
            // puts one. It lets a UI test bring its own small synthetic WAD
            // rather than depend on a fixture provisioned by hand. Same
            // WADDLE_* family as the seams above; never set in production.
            if let encoded = ProcessInfo.processInfo.environment["WADDLE_TEST_LOOSE_FILE"],
               let name = ProcessInfo.processInfo.environment["WADDLE_TEST_LOOSE_FILE_NAME"],
               let bytes = Data(base64Encoded: encoded) {
                let leaf = URL(fileURLWithPath: name).lastPathComponent
                try? bytes.write(to: URL.documentsDirectory.appendingPathComponent(leaf))
            }
            #endif

            self.container = container
            self.library = library
            self.importer = importer
        } catch {
            fatalError("SwiftData container failed: \(error)")
        }
        #if DEBUG
        // Test-only seam (issue #750): a crash payload planted in the store,
        // before anything reads it.
        CrashReportTestSeams.apply()
        #endif
        MXMetricManager.shared.add(DiagnosticsMetricSubscriber.shared)
        // Last line of init on purpose: it is the first breadcrumb of this
        // launch, and a trail that begins after a failed setup would be
        // describing a process that never got this far.
        BreadcrumbLog.shared.record(.appLaunch)
        UsageStore.shared.recordLaunch(version: UsageStore.currentAppVersion())
    }

    var body: some Scene {
        WindowGroup {
            // `SceneBuilder` cannot branch, so the preview-host split lives
            // here and `.modelContainer` rides the root view instead of the
            // scene — same environment, one window either way.
            if let container, let library, let importer {
                ContentView(library: library, importer: importer)
                    .task {
                        #if DEBUG
                        FeedbackCapture.shared.start(library: library)
                        #endif
                        await runLaunchPass()
                        #if DEBUG || WADDLE_PROFILE_HARNESS
                        ProfileHarness.adoptionFinished = true
                        NotificationCenter.default.post(name: ProfileHarness.adoptionDidFinish, object: nil)
                        #endif
                    }
                    // Issue #562 copied the bundled Freedoom into the
                    // library here. No build bundles it since #505, so this
                    // now only removes a partial file left by a copy that
                    // was killed on the last launch of a build that did. A
                    // second window's call returns at once.
                    .task { await library.copyBundledFreedoomIntoLibrary() }
                    .onChange(of: scenePhase) { oldPhase, newPhase in
                        BreadcrumbLog.shared.record(
                            .scenePhase(from: Self.phaseName(oldPhase),
                                        to: Self.phaseName(newPhase)))
                        // What the one-time pass did (issue #587) is owed
                        // to the player until it has been on screen: off
                        // when the app leaves the foreground, back when it
                        // returns.
                        if newPhase == .active {
                            ImportNotices.shared.announceSwitches(of: library, canBeSeen: true)
                        } else {
                            ImportNotices.shared.withdrawHeld()
                        }
                        // Not `oldPhase == .background`: the way back passes
                        // through `.inactive` (`ForegroundReturn`).
                        guard foregroundReturn.isReturn(to: newPhase) else { return }
                        // Files removed or put back while the app was away,
                        // which no event reported while it was suspended:
                        // everything drawn from the files reads them again.
                        //
                        // Not an adoption pass. One has been written here
                        // since July and never ran (the guard above was
                        // `oldPhase == .background`), and adoption cannot yet
                        // tell a file still being copied in from a finished
                        // one: it would move the first to Import Failed, or
                        // store a truncated SoundFont and delete the
                        // original. Issue #661 is that; until then a file
                        // dropped into Documents is adopted at launch, as
                        // it always was.
                        library.storeMayHaveChangedOnDisk()
                    }
                    // The same when a game starts over the shelf, and ends.
                    .onReceive(NotificationCenter.default.publisher(for: .gameSessionDidChange)) { _ in
                        if library.gameInSession == nil {
                            ImportNotices.shared.announceSwitches(of: library, canBeSeen: Self.isInTheForeground)
                        } else {
                            ImportNotices.shared.withdrawHeld()
                        }
                    }
                    .onOpenURL { url in
                        Task { await importer.importFile(at: url, from: .openIn) }
                    }
                    .modelContainer(container)
            } else {
                // The preview host's scene, which the canvas never shows —
                // it renders the #Preview content in its place.
                Color.black.ignoresSafeArea()
            }
        }
    }

    /// ScenePhase has no textual form worth leaning on, so the three cases
    /// are spelled out here: the breadcrumb wording is what a human reads six
    /// weeks later, and it must not shift under an SDK update.
    private static func phaseName(_ phase: ScenePhase) -> String {
        switch phase {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }

    /// One adoption pass: sweep loose files from Documents/Inbox into the
    /// store, surface the outcome, and nudge the shelf and Files to refresh
    /// (adoption can finish after they first rendered). Guarded so a launch
    /// pass and a foreground pass can't interleave store writes.
    // An overlapping trigger queues a trailing pass instead of being
    // dropped: a file dropped into Documents after the in-flight pass
    // listed the directory is caught by the re-run, so every trigger is
    // still followed by a scan + refresh.
    @MainActor
    private func runAdoption() async {
        guard let importer else { return }
        guard !isAdopting else { adoptionQueued = true; return }
        isAdopting = true
        defer { isAdopting = false }
        repeat {
            adoptionQueued = false
            await importer.adoptLooseFiles()
        } while adoptionQueued
    }

    /// Asked of UIKit, not of `scenePhase`: an `App`'s copy of that can be a
    /// launch old by the time an awaited pass returns.
    @MainActor
    private static var isInTheForeground: Bool { UIApplication.shared.applicationState == .active }

    /// What a launch does once the first frame is up: the one-time pass over
    /// a library an earlier build left with map sets on the app's Freedoom
    /// beside the player's own IWAD (issue #587), then the launch's adoption
    /// pass. What the pass did, at this launch or at one that ended before
    /// the player was shown it, goes up as a notice that no other replaces
    /// (`ImportNotices.announceSwitches`); the adoption's own notice waits
    /// behind it. If the app is not in the foreground yet, the change of
    /// scene phase brings it up (`onChange` above). On every launch after the first with this
    /// build, and on a new install, the pass reads one flag and returns. A
    /// second window's call returns at once too.
    @MainActor
    private func runLaunchPass() async {
        if let library {
            let moved = await library.switchExistingMapSetsOffFreedoom()
            ImportNotices.shared.announceSwitches(of: library, canBeSeen: Self.isInTheForeground)
            // The shelf drew before the pass: its tiles' art follows the base.
            if !moved.switched.isEmpty {
                NotificationCenter.default.post(name: .libraryDidChange, object: nil)
            }
        }
        await runAdoption()
    }
}
