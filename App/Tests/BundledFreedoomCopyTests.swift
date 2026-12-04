import SwiftData
import XCTest
@testable import Waddle

/// Issue #562: a launch copies the bundled Freedoom into the library, so a
/// later build without it (#505) leaves the player's games and saves as they
/// are. Each test is a sequence of launches: `launch()` is what `WaddleApp`
/// runs, the seeder in `init` and then the copy from the scene's `.task`.
@MainActor
final class BundledFreedoomCopyTests: XCTestCase {
    var service: LibraryService!
    var context: ModelContext!
    var tmp: URL!
    var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WADFile.self, Game.self, configurations: config)
        context = ModelContext(container)
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        suiteName = "BundledFreedoomCopyTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        service = makeService()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tmp)
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// A service over the same store, files and defaults, as each launch of
    /// the app makes its own.
    private func makeService(bundle: URL? = nil) -> LibraryService {
        let service = LibraryService(context: context, store: WADStore(directory: tmp))
        service.bundledContentDirectory = bundle ?? (try! FreedoomFixture.directory())
        service.defaults = defaults
        service.availableCapacity = { _ in 1 << 40 }
        return service
    }

    @discardableResult
    private func launch() async throws -> [String] {
        try service.seedBundledContentIfNeeded()
        return await service.copyBundledFreedoomIntoLibrary()
    }

    /// The next launch is a build without the bundled files (#505).
    private func launchWithoutTheBundle() throws {
        let empty = tmp.appendingPathComponent("EmptyGameData-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let capacity = service.availableCapacity
        service = makeService(bundle: empty)
        service.availableCapacity = capacity
        try service.seedBundledContentIfNeeded()
    }

    private func row(_ filename: String) throws -> WADFile {
        try XCTUnwrap(try service.allWADs().first { $0.displayName == (filename == "freedoom1.wad"
            ? "Freedoom Phase 1" : "Freedoom Phase 2") }, filename)
    }

    private func writeSave(forGameID id: UUID) throws -> URL {
        let dir = LibraryService.savesDirectory(forGameID: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        try Data("save".utf8).write(to: dir.appendingPathComponent("woofsav0.dsg"))
        return dir
    }

    /// What the player has, row by row and game by game: everything the copy
    /// must keep. The filename and bundled flag are left out, which the copy
    /// is meant to change.
    private func playerState() throws -> [String] {
        try service.allWADs().map { "\($0.id) \($0.displayName) \($0.sha1) \($0.kindRaw) \($0.hasMaps)" }.sorted()
            + service.games().map {
                "\($0.id) \($0.name) hidden=\($0.isHidden) base=\(String(describing: $0.baseID)) "
                    + "played=\(String(describing: $0.lastPlayed)) saves=\(service.saveSlots(forKey: $0.id).map(\.id))"
            }.sorted()
    }

    private func storeContents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: tmp.path)
            .filter { !$0.hasPrefix("EmptyGameData-") }.sorted()
    }

    private func assertCopied(_ filename: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let wad = try row(filename)
        XCTAssertFalse(wad.isBundled, "\(filename) still reads from the bundle", file: file, line: line)
        XCTAssertEqual(service.fileURL(for: wad).deletingLastPathComponent().standardizedFileURL,
                       tmp.standardizedFileURL, "\(filename) does not name a store file", file: file, line: line)
        XCTAssertEqual(try WADStore.sha1(ofFileAt: service.fileURL(for: wad)), wad.sha1,
                       "\(filename)'s stored copy is not its bytes", file: file, line: line)
        XCTAssertTrue(service.cameWithTheApp(wad), file: file, line: line)
    }

    // MARK: A real IWAD arriving (issue #575)

    /// Every other switch test gets Freedoom from the seeder, as a bundled
    /// row. This is the row every updated install has: copied into the
    /// store, not bundled, and the app's Freedoom all the same. If "the
    /// player's own IWAD" were ever read from `isBundled` alone, a copied
    /// Freedoom would count as theirs and nothing would move.
    func testAMapSetOnTheCopiedFreedoomMovesToAnImportedBase() async throws {
        try await launch()
        let freedoom = try row("freedoom2.wad")
        XCTAssertFalse(freedoom.isBundled, "precondition: the copied row")
        let map = try service.registerImported(filename: "sunlust.wad", sha1: "s", kind: WADKind.pwad.rawValue,
                                               family: GameFamily.doom2.rawValue, hasMaps: true)
        let game = try XCTUnwrap(try service.gamesUsing(fileID: map.id).first)
        XCTAssertEqual(game.baseID, freedoom.id)

        try Data(repeating: 0xAB, count: 16).write(to: tmp.appendingPathComponent("doom2.wad"))
        var bases = BaseSwitches()
        let doom2 = try service.registerImported(filename: "doom2.wad", sha1: "d", kind: WADKind.iwad.rawValue,
                                                 family: GameFamily.doom2.rawValue, hasMaps: true, bases: &bases)
        XCTAssertEqual(game.baseID, doom2.id)
        XCTAssertEqual(bases.switched, [BaseSwitch(game: "sunlust", from: "Freedoom Phase 2", to: "doom2")])
    }

    // MARK: Which installs

    func testAFreshInstallCopiesBothFilesUnderTheSameRows() async throws {
        try service.seedBundledContentIfNeeded()
        let before = try playerState()
        XCTAssertTrue(try service.allWADs().allSatisfy(\.isBundled), "precondition: seeded as bundled")

        let copied = await service.copyBundledFreedoomIntoLibrary()

        XCTAssertEqual(copied, ["freedoom1.wad", "freedoom2.wad"])
        try assertCopied("freedoom1.wad")
        try assertCopied("freedoom2.wad")
        XCTAssertEqual(try row("freedoom1.wad").filename, "freedoom1.wad")
        XCTAssertEqual(try row("freedoom2.wad").filename, "freedoom2.wad")
        XCTAssertEqual(try playerState(), before, "ids, names, hashes and games must not change")
        XCTAssertEqual(try storeContents(), ["freedoom1.wad", "freedoom2.wad"])
    }

    /// An install from an earlier build: seeded rows, the migration flag, and
    /// a file of the player's own, which the copy must leave alone.
    func testAnExistingInstallThatNeverTouchedFreedoomIsCopied() async throws {
        try service.migrateToGames(defaults: defaults)
        try service.seedBundledContentIfNeeded()
        try Data(repeating: 0xAB, count: 32).write(to: tmp.appendingPathComponent("DOOM2.WAD"))
        let mine = try service.registerImported(filename: "DOOM2.WAD", sha1: "player-doom2",
                                                kind: WADKind.iwad.rawValue, family: GameFamily.doom2.rawValue)
        let before = try playerState()

        try await launch()

        try assertCopied("freedoom1.wad")
        try assertCopied("freedoom2.wad")
        XCTAssertEqual(try playerState(), before)
        XCTAssertEqual(mine.filename, "DOOM2.WAD")
        XCTAssertFalse(service.cameWithTheApp(mine), "the player's own IWAD did not come with the app")
    }

    func testAnInstallWithSavesKeepsThemUnderTheSameGame() async throws {
        try service.seedBundledContentIfNeeded()
        let phase1 = try row("freedoom1.wad")
        let game = try XCTUnwrap(try service.game(id: phase1.id))
        try service.markPlayed(game, at: Date(timeIntervalSince1970: 1_700_000_000))
        let saves = try writeSave(forGameID: phase1.id)
        let before = try playerState()

        try await launch()

        try assertCopied("freedoom1.wad")
        XCTAssertEqual(try playerState(), before)
        XCTAssertEqual(service.saveSlots(forKey: phase1.id).map(\.id), ["woofsav0.dsg"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: saves.path))
    }

    /// Copied too, silently: unhiding must still work after #505.
    func testAHiddenFreedoomIsCopiedAndStaysHidden() async throws {
        try service.seedBundledContentIfNeeded()
        let phase2 = try row("freedoom2.wad")
        try service.hide(try XCTUnwrap(try service.game(id: phase2.id)))

        try await launch()

        try assertCopied("freedoom2.wad")
        XCTAssertEqual(try service.hiddenGames().map(\.id), [phase2.id])
        XCTAssertFalse(try service.shelfGames().contains { $0.id == phase2.id })
    }

    /// Seeded before a1dc675a: the seeder re-hashes the placeholder while the
    /// file ships, and the copy is then checked against the real hash.
    func testAnOldPlaceholderHashInstallIsCopiedWithItsRealHash() async throws {
        try service.seedBundledContentIfNeeded()
        let real = try row("freedoom1.wad").sha1
        try row("freedoom1.wad").sha1 = "bundled:freedoom1.wad"
        try service.saveChanges()

        try await launch()

        try assertCopied("freedoom1.wad")
        XCTAssertEqual(try row("freedoom1.wad").sha1, real)
    }

    /// The copy never trusts a placeholder: it has nothing to check the bytes
    /// against. Only reachable if the seeder had not run first.
    func testAPlaceholderRowIsNotCopiedBeforeItIsRehashed() async throws {
        try service.seedBundledContentIfNeeded()
        try row("freedoom1.wad").sha1 = "bundled:freedoom1.wad"
        try service.saveChanges()

        let copied = await service.copyBundledFreedoomIntoLibrary()

        XCTAssertEqual(copied, ["freedoom2.wad"])
        XCTAssertTrue(try row("freedoom1.wad").isBundled)
    }

    // MARK: A second launch

    func testASecondLaunchChangesNothingAndAddsNoRow() async throws {
        try await launch()
        func snapshot() throws -> [String] {
            try service.allWADs().map { "\($0.id) \($0.filename) \($0.isBundled)" }.sorted() + playerState()
        }
        let once = try snapshot()

        let copied = try await launch()

        XCTAssertEqual(copied, [], "nothing left to copy")
        XCTAssertEqual(try snapshot(), once)
        XCTAssertEqual(try service.allWADs().count, 2, "the seeder must not add a bundled row beside a copy")
        XCTAssertEqual(try service.games().count, 2)
        XCTAssertEqual(try storeContents(), ["freedoom1.wad", "freedoom2.wad"])
    }

    /// The record of copied rows outlives a store it no longer describes (a
    /// unit test's in-memory store beside the test host's own record). It
    /// must not stop that store being seeded.
    func testARecordNamingNoRowHereDoesNotStopSeeding() throws {
        defaults.set([UUID().uuidString: "freedoom1.wad"], forKey: LibraryService.providedFreedoomKey)

        try service.seedBundledContentIfNeeded()

        XCTAssertEqual(try service.allWADs().filter(\.isBundled).count, 2)
    }

    // MARK: Interrupted copies

    func testACopyThatFailsPartWayLeavesNothingAndIsRetriedNextLaunch() async throws {
        try service.seedBundledContentIfNeeded()
        service.bundledCopyProgress = { _ in throw CocoaError(.fileWriteOutOfSpace) }

        let copied = await service.copyBundledFreedoomIntoLibrary()

        XCTAssertEqual(copied, [])
        XCTAssertTrue(try service.allWADs().allSatisfy(\.isBundled), "a row must never name a partial file")
        XCTAssertEqual(try storeContents(), [], "no partial file may be left, under any name")

        service.bundledCopyProgress = { _ in }
        try await launch()
        try assertCopied("freedoom1.wad")
        try assertCopied("freedoom2.wad")
    }

    /// The app killed mid-copy leaves its partial file behind. It is named
    /// for a name this launch does not copy to (an earlier copy named apart,
    /// as `freedoom1 (2).wad` is when another file holds the name), so only
    /// the clean-up removes it: a partial under this launch's own name would
    /// be overwritten and renamed away by the copy itself.
    func testAPartialFileFromAKilledCopyIsRemovedAndTheCopyRedone() async throws {
        try service.seedBundledContentIfNeeded()
        let partial = tmp.appendingPathComponent(WADStore.partialCopyPrefix + "freedoom1 (2).wad")
        try Data(repeating: 0x11, count: 100).write(to: partial)

        try await launch()

        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        try assertCopied("freedoom1.wad")
        XCTAssertEqual(try storeContents(), ["freedoom1.wad", "freedoom2.wad"])
    }

    /// The app killed after the rename, before the row was saved: the right
    /// bytes are under the name already, and are adopted, not copied again
    /// beside themselves.
    func testAFinishedCopyWhoseRowWasNotUpdatedIsAdopted() async throws {
        try service.seedBundledContentIfNeeded()
        try FileManager.default.copyItem(at: try FreedoomFixture.directory().appendingPathComponent("freedoom1.wad"),
                                         to: tmp.appendingPathComponent("freedoom1.wad"))

        try await launch()

        try assertCopied("freedoom1.wad")
        XCTAssertEqual(try row("freedoom1.wad").filename, "freedoom1.wad")
        XCTAssertEqual(try storeContents(), ["freedoom1.wad", "freedoom2.wad"])
    }

    /// Someone else's bytes under the name are never replaced.
    func testADifferentFileUnderTheNameIsKeptAndTheCopyNamedApart() async throws {
        try service.seedBundledContentIfNeeded()
        let other = Data(repeating: 0xCD, count: 64)
        try other.write(to: tmp.appendingPathComponent("freedoom1.wad"))

        try await launch()

        try assertCopied("freedoom1.wad")
        XCTAssertEqual(try row("freedoom1.wad").filename, "freedoom1 (2).wad")
        XCTAssertEqual(try Data(contentsOf: tmp.appendingPathComponent("freedoom1.wad")), other)
        XCTAssertEqual(UsageGameBucket.of(try XCTUnwrap(try service.game(id: row("freedoom1.wad").id)), in: service),
                       .freedoomPhase1, "the bucket goes by the file it came as, not its stored name")
    }

    func testBytesThatDoNotMatchTheRowsHashAreNotAdopted() async throws {
        try service.seedBundledContentIfNeeded()
        try row("freedoom1.wad").sha1 = "0000000000000000000000000000000000000000"
        try service.saveChanges()

        let copied = await service.copyBundledFreedoomIntoLibrary()

        XCTAssertEqual(copied, ["freedoom2.wad"])
        XCTAssertTrue(try row("freedoom1.wad").isBundled)
        XCTAssertEqual(try storeContents(), ["freedoom2.wad"])
    }

    /// Killed mid-copy on the last launch of a build that shipped the files,
    /// then updated to one that does not (#505): the partial file must
    /// still go, though no copy is made to remove it.
    func testAPartialFileIsRemovedOnceTheBundleIsGone() async throws {
        try service.seedBundledContentIfNeeded()
        let partial = tmp.appendingPathComponent(WADStore.partialCopyPrefix + "freedoom2.wad")
        try Data(repeating: 0x11, count: 100).write(to: partial)

        try launchWithoutTheBundle()
        let copied = await service.copyBundledFreedoomIntoLibrary()

        XCTAssertEqual(copied, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
    }

    /// A copied row whose file was deleted is being copied again when an
    /// import of the same file repairs it under a name of its own. The copy
    /// must not take the row back, nor leave a file no row names.
    func testAnImportRepairingTheRowDuringARecopyLeavesNoFileWithoutARow() async throws {
        try await launch()
        let phase1 = try row("freedoom1.wad")
        try FileManager.default.removeItem(at: service.fileURL(for: phase1))

        let copying = expectation(description: "the copy is writing")
        let release = DispatchSemaphore(value: 0)
        service.bundledCopyProgress = { _ in
            copying.fulfill()
            release.wait()
        }
        let library = service!
        let recopy = Task { await library.copyBundledFreedoomIntoLibrary() }
        await fulfillment(of: [copying], timeout: 10)
        // What `ImportService` does for the same bytes meanwhile: the row's
        // file is missing, so the import stores its own copy and repoints it.
        try FileManager.default.copyItem(at: try FreedoomFixture.directory().appendingPathComponent("freedoom1.wad"),
                                         to: tmp.appendingPathComponent("freedoom1 (2).wad"))
        try service.repairFilename(of: phase1, to: "freedoom1 (2).wad", hasMaps: true)
        release.signal()
        let copied = await recopy.value

        XCTAssertEqual(copied, [])
        XCTAssertEqual(try row("freedoom1.wad").filename, "freedoom1 (2).wad", "the import's repair stands")
        XCTAssertEqual(try storeContents(), ["freedoom1 (2).wad", "freedoom2.wad"],
                       "the copy that lost the race must not stay behind with no row")
    }

    // MARK: Disk space

    func testWithoutRoomNothingIsWrittenAndTheNextLaunchCopies() async throws {
        try service.seedBundledContentIfNeeded()
        // One byte short of room for the smaller of the two, so neither fits.
        let size = try XCTUnwrap(try ["freedoom1.wad", "freedoom2.wad"]
            .compactMap { service.fileSize(for: try row($0)) }.min())
        service.availableCapacity = { _ in size + LibraryService.copyHeadroomBytes - 1 }

        let copied = await service.copyBundledFreedoomIntoLibrary()

        XCTAssertEqual(copied, [])
        XCTAssertTrue(try service.allWADs().allSatisfy(\.isBundled))
        XCTAssertEqual(try storeContents(), [])

        service.availableCapacity = { _ in 1 << 40 }
        try await launch()
        try assertCopied("freedoom1.wad")
        try assertCopied("freedoom2.wad")
    }

    /// Room for one file: Phase 1 is copied, Phase 2 waits for a later launch.
    func testRoomForOneFileCopiesItAndLeavesTheOtherForLater() async throws {
        try service.seedBundledContentIfNeeded()
        let asked = Counter()
        service.availableCapacity = { _ in asked.next() == 0 ? 1 << 40 : 0 }

        let copied = await service.copyBundledFreedoomIntoLibrary()

        XCTAssertEqual(copied, ["freedoom1.wad"])
        try assertCopied("freedoom1.wad")
        XCTAssertTrue(try row("freedoom2.wad").isBundled)

        service.availableCapacity = { _ in 1 << 40 }
        let later = try await launch()
        XCTAssertEqual(later, ["freedoom2.wad"])
        try assertCopied("freedoom2.wad")
        XCTAssertEqual(try service.allWADs().count, 2)
    }

    // MARK: Out of band

    /// Deleted in the Files app: copied again while the bundle carries it.
    func testACopyDeletedOutOfBandIsCopiedAgainUnderTheSameRow() async throws {
        try await launch()
        let phase1 = try row("freedoom1.wad")
        try FileManager.default.removeItem(at: service.fileURL(for: phase1))
        XCTAssertEqual(service.fileStatus(for: phase1), .missing, "precondition")

        let again = try await launch()
        XCTAssertEqual(again, ["freedoom1.wad"])

        XCTAssertEqual(try row("freedoom1.wad").id, phase1.id)
        try assertCopied("freedoom1.wad")
        XCTAssertEqual(try service.allWADs().count, 2)
    }

    // MARK: Nothing the player sees changes

    func testACopiedRowIsStillTheAppsEverywhereThePlayerLooks() async throws {
        try await launch()
        let phase1 = try row("freedoom1.wad")

        XCTAssertEqual(service.fileStatus(for: phase1), .bundled, "Files still reads \"Bundled\"")
        XCTAssertTrue(try service.isFactoryState(), "the welcome card must not go")
        XCTAssertThrowsError(try service.deleteWAD(phase1)) {
            XCTAssertEqual($0 as? LibraryError, .wadIsBundled)
        }
        XCTAssertNotNil(try service.wad(id: phase1.id))
        XCTAssertEqual(UsageGameBucket.of(try XCTUnwrap(try service.game(id: phase1.id)), in: service),
                       .freedoomPhase1)

        let mine = try service.registerImported(filename: "ADOOM.WAD", sha1: "player-adoom",
                                                kind: WADKind.iwad.rawValue, family: GameFamily.doom2.rawValue)
        XCTAssertEqual(try service.baseGames().map(\.displayName),
                       ["Freedoom Phase 1", "Freedoom Phase 2", "ADOOM"], "the app's base games first")
        XCTAssertFalse(try service.isFactoryState())
        try Data(repeating: 0xAB, count: 16).write(to: tmp.appendingPathComponent("ADOOM.WAD"))
        try service.markPlayed(try XCTUnwrap(try service.game(id: try row("freedoom2.wad").id)))
        XCTAssertEqual(try service.pairBase(forFamily: .doom2)?.id, mine.id,
                       "the player's own IWAD still beats a played Freedoom")
    }

    // MARK: Then the bundle goes (#505)

    func testRemovingTheBundleAfterTheCopyLeavesEverythingAsItWas() async throws {
        try service.seedBundledContentIfNeeded()
        let phase1 = try row("freedoom1.wad")
        _ = try writeSave(forGameID: phase1.id)
        try service.hide(try XCTUnwrap(try service.game(id: try row("freedoom2.wad").id)))
        try await launch()
        let before = try service.allWADs().map { "\($0.id) \($0.filename) \($0.isBundled)" }.sorted() + playerState()

        try launchWithoutTheBundle()

        XCTAssertEqual(try service.allWADs().map { "\($0.id) \($0.filename) \($0.isBundled)" }.sorted() + playerState(),
                       before, "no row released, re-created or added")
        for wad in try service.allWADs() {
            XCTAssertEqual(service.fileStatus(for: wad), .imported, "\(wad.displayName) must still be playable")
        }
        XCTAssertEqual(service.saveSlots(forKey: phase1.id).map(\.id), ["woofsav0.dsg"])
        XCTAssertEqual(try service.games().count, 2)
    }

    /// The owner's decision of 2026-11-28: once the bundle no longer carries
    /// the file (#505), the copy is an ordinary import for everyone, the same
    /// as a Freedoom the tile restored for a player who skipped the copy. It
    /// reads "Imported" and can be deleted, with its game and saves, as any
    /// imported IWAD can. While the bundle carries the file, the same row is
    /// the app's and cannot be deleted.
    ///
    /// On Freedoom's own bytes, because what #505 keeps for it goes by
    /// content (`LibraryService.isFreedoom`): unplayed, it is still factory
    /// state, so the welcome card does not vanish at the update, and its
    /// sessions still count as Freedoom's. (Until #505 this test ran on the
    /// stand-in and pinned the opposite of both: "not factory state" and
    /// the `imported` bucket.)
    func testOnceTheBundleIsGoneTheCopyIsAnOrdinaryDeletableImport() async throws {
        service = makeService(bundle: FreedoomFixture.shippedRelease)
        try await launch()
        let phase1 = try XCTUnwrap(try service.allWADs().first {
            $0.sha1 == LibraryService.shippedFreedoomSHA1["freedoom1.wad"]
        }, "the real Freedoom is not staged, so this test checks nothing")
        XCTAssertThrowsError(try service.deleteWAD(phase1), "with the bundle, the copy is the app's") {
            XCTAssertEqual($0 as? LibraryError, .wadIsBundled)
        }

        try launchWithoutTheBundle()

        XCTAssertFalse(service.cameWithTheApp(phase1))
        XCTAssertEqual(service.fileStatus(for: phase1), .imported)
        XCTAssertTrue(try service.isFactoryState(), "a player who never played keeps the welcome card at the update")
        XCTAssertEqual(UsageGameBucket.of(try XCTUnwrap(try service.game(id: phase1.id)), in: service),
                       .freedoomPhase1, "a player's Freedoom sessions stay in Freedoom's bucket")
        let saves = try writeSave(forGameID: phase1.id)
        XCTAssertFalse(try service.isFactoryState(), "a save ends factory state, as it always did")
        let file = service.fileURL(for: phase1)

        try service.deleteWAD(phase1)

        XCTAssertNil(try service.wad(id: phase1.id))
        XCTAssertNil(try service.game(id: phase1.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: saves.path))
        try service.seedBundledContentIfNeeded()
        XCTAssertEqual(try service.allWADs().map(\.displayName), ["Freedoom Phase 2"], "nothing comes back on its own")
        XCTAssertTrue(try service.offersFreedoom(), "the tile is the way back for the phase that was deleted")
    }

    /// The same on Freedoom 0.13.0's own bytes, the only ones the Get
    /// Freedoom tile's rule knows: after the copy and then #505, no tile.
    /// Without the copy, the same removal does offer it.
    func testRemovingTheRealBundleAfterTheCopyOffersNoGetFreedoomTile() async throws {
        for file in ["freedoom1.wad", "freedoom2.wad"] {
            let url = FreedoomFixture.shippedRelease.appendingPathComponent(file)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path),
                          "\(file) is not staged in App/Resources/GameData/, so this test checks nothing")
        }
        service = makeService(bundle: FreedoomFixture.shippedRelease)
        try await launch()
        let ids = Set(try service.allWADs().map(\.id))
        XCTAssertEqual(ids.count, 2)

        try launchWithoutTheBundle()

        XCTAssertEqual(Set(try service.allWADs().map(\.id)), ids)
        XCTAssertFalse(try service.offersFreedoom(), "the copy is Freedoom, so the tile must stay away")
        XCTAssertTrue(try service.allWADs().allSatisfy { service.fileStatus(for: $0) != .missing })
    }

    func testWithoutTheCopyRemovingTheRealBundleOffersTheTile() throws {
        service = makeService(bundle: FreedoomFixture.shippedRelease)
        try service.seedBundledContentIfNeeded()

        try launchWithoutTheBundle()

        XCTAssertTrue(try service.offersFreedoom(), "the contrast the copy exists to avoid")
    }
}

/// Counts calls from a `@Sendable` closure.
private final class Counter: @unchecked Sendable {
    private var value = 0
    private let lock = NSLock()
    func next() -> Int {
        lock.lock(); defer { lock.unlock() }
        defer { value += 1 }
        return value
    }
}
