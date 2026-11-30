import SwiftData
import XCTest
@testable import Waddle

/// The one-time pass over a library an earlier build left with map sets on
/// the app's Freedoom beside an IWAD of the player's own
/// (`LibraryService.switchExistingMapSetsOffFreedoom`, issue #587; spec §4.1).
///
/// Each library here is built from rows, not by importing: an import on this
/// build would do the switch itself (issue #575), and the libraries the pass
/// is for were made by builds that did not.
@MainActor
final class ExistingLibrarySwitchTests: XCTestCase {
    var service: LibraryService!
    var context: ModelContext!
    var tmp: URL!
    var defaultsName: String!

    /// Before the player's IWAD, the day it was imported, and after.
    private let earlier = Date(timeIntervalSince1970: 1_000_000)
    private let imported = Date(timeIntervalSince1970: 2_000_000)
    private let later = Date(timeIntervalSince1970: 3_000_000)

    override func setUp() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WADFile.self, Game.self, configurations: config)
        context = ModelContext(container)
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        service = LibraryService(context: context, store: WADStore(directory: tmp))
        service.bundledContentDirectory = try FreedoomFixture.directory()
        // Its own defaults: the pass's flag must not be the test host's.
        defaultsName = "ExistingLibrarySwitchTests-\(UUID().uuidString)"
        service.defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        try service.seedBundledContentIfNeeded()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tmp)
        UserDefaults().removePersistentDomain(forName: defaultsName)
    }

    // MARK: Helpers

    private func freedoom(_ family: GameFamily = .doom2) throws -> WADFile {
        let name = family == .doom1 ? "freedoom1.wad" : "freedoom2.wad"
        return try XCTUnwrap(try service.allWADs().first { $0.filename == name })
    }

    /// An IWAD of the player's own as an earlier build left it: a row, its
    /// base game and, unless `present` is false, its file. `lumps` default to
    /// an IWAD the engine loads a map set with.
    @discardableResult
    private func ownIWAD(_ name: String, family: GameFamily = .doom2, on date: Date? = nil,
                         lumps: [String]? = nil, present: Bool = true) throws -> WADFile {
        let wad = WADFile(filename: name, displayName: (name as NSString).deletingPathExtension,
                          kindRaw: WADKind.iwad.rawValue, sha1: UUID().uuidString,
                          gameFamilyRaw: family.rawValue, importDate: date ?? imported, hasMaps: true)
        context.insert(wad)
        context.insert(Game.baseGame(for: wad))
        try context.save()
        if present {
            let lumps = lumps ?? (family == .doom1 ? ["E1M1", "E2M1", "E3M1"] : ["MAP01"])
            try makeWAD(magic: "IWAD", lumps: lumps).write(to: tmp.appendingPathComponent(name))
        }
        return wad
    }

    /// A map set's game on the app's Freedoom, made on `date` with `pairing`
    /// recorded. No record is what every game from before issue #575 has.
    private func gameOnFreedoom(_ name: String, family: GameFamily = .doom2, made date: Date,
                                pairing: BasePairing? = nil) throws -> Game {
        let map = WADFile(filename: "\(name).wad", displayName: name, kindRaw: WADKind.pwad.rawValue,
                          sha1: UUID().uuidString, gameFamilyRaw: family.rawValue, hasMaps: true)
        context.insert(map)
        let game = Game(name: name, baseID: try freedoom(family).id, fileIDs: [map.id],
                        createdAt: date, basePairing: pairing)
        context.insert(game)
        try context.save()
        return game
    }

    private func writeSave(for game: Game) throws {
        let dir = LibraryService.savesDirectory(forGameID: game.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        try Data("save".utf8).write(to: dir.appendingPathComponent("woofsav0.dsg"))
    }

    private var passHasRun: Bool {
        service.defaults.bool(forKey: LibraryService.didSwitchExistingMapSetsKey)
    }

    // MARK: What moves

    /// The reported library: the map set came first and was put on Freedoom,
    /// the player's IWAD came second, and the build of the day left it there.
    func testAGameMadeBeforeThePlayersIWADMovesAndIsNamed() async throws {
        let doom = try ownIWAD("doom.wad", family: .doom1)
        let sigil = try gameOnFreedoom("sigil", family: .doom1, made: earlier)

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(sigil.baseID, doom.id)
        XCTAssertEqual(sigil.basePairing, .app, "the app's choice, recorded from here on")
        XCTAssertEqual(moved.switched, [BaseSwitch(game: "sigil", from: "Freedoom Phase 1", to: "doom")])
        XCTAssertEqual(moved.keptForSaves, [])
        XCTAssertEqual(try service.game(id: sigil.id)?.baseID, doom.id, "and saved")
        XCTAssertTrue(passHasRun)
    }

    func testEveryFamilyIsGoneThroughInOnePass() async throws {
        let doom = try ownIWAD("doom.wad", family: .doom1)
        let doom2 = try ownIWAD("doom2.wad", family: .doom2)
        let sigil = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        let sunlust = try gameOnFreedoom("sunlust", family: .doom2, made: earlier)
        let valiant = try gameOnFreedoom("valiant", family: .doom2, made: earlier)

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(sigil.baseID, doom.id)
        XCTAssertEqual(sunlust.baseID, doom2.id)
        XCTAssertEqual(valiant.baseID, doom2.id)
        XCTAssertEqual(Set(moved.switched.map(\.game)), ["sigil", "sunlust", "valiant"])
    }

    /// A game the app paired on this build and could not move then (it had
    /// saves, say, and has none now) is the app's to move whenever it was made.
    func testAGameRecordedAsTheAppsChoiceMovesWheneverItWasMade() async throws {
        let doom2 = try ownIWAD("doom2.wad")
        let game = try gameOnFreedoom("sunlust", made: later, pairing: .app)

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, doom2.id)
        XCTAssertEqual(moved.switched.map(\.game), ["sunlust"])
    }

    /// The base is the one import would choose today: among several IWADs of
    /// the player's, the one played most recently.
    func testTheNewBaseIsTheOneImportWouldChoose() async throws {
        try ownIWAD("doom2.wad")
        let tnt = try ownIWAD("tnt.wad", on: later)
        try service.markPlayed(try XCTUnwrap(try service.game(id: tnt.id)))
        let game = try gameOnFreedoom("sunlust", made: earlier)

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, tnt.id)
        XCTAssertEqual(moved.switched, [BaseSwitch(game: "sunlust", from: "Freedoom Phase 2", to: "tnt")])
    }

    /// The pass takes a few games at a time, so that a large library does
    /// not hold the main thread. Every chunk gets the same rules, and one
    /// report is made of all of them.
    func testALibraryOfSeveralChunksIsGoneThroughToTheEnd() async throws {
        let doom2 = try ownIWAD("doom2.wad")
        let count = LibraryService.switchChunkSize * 3 + 5
        var games: [Game] = []
        for index in 0..<count {
            games.append(try gameOnFreedoom("map\(index)", made: earlier))
        }
        // One game with saves in every ten, so every chunk has some of each.
        let saved = Set(stride(from: 0, to: count, by: 10))
        for index in saved { try writeSave(for: games[index]) }
        let freedoom = try freedoom().id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        for (index, game) in games.enumerated() {
            XCTAssertEqual(game.baseID, saved.contains(index) ? freedoom : doom2.id, "map\(index)")
        }
        XCTAssertEqual(Set(moved.switched.map(\.game)),
                       Set((0..<count).filter { !saved.contains($0) }.map { "map\($0)" }))
        XCTAssertEqual(Set(moved.keptForSaves.map(\.game)), Set(saved.map { "map\($0)" }))
        XCTAssertEqual(moved.switched.count + moved.keptForSaves.count, count, "each game once")
        XCTAssertTrue(passHasRun)
    }

    // MARK: What stays

    /// Made when the player's IWAD was already there, import paired it with
    /// that IWAD. On Freedoom now, it was put there by hand.
    func testAGameMadeAfterThePlayersIWADStaysAndIsNotNamed() async throws {
        try ownIWAD("doom2.wad")
        let game = try gameOnFreedoom("sunlust", made: later)
        let freedoom = try freedoom().id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertNil(game.basePairing, "left as it was found")
        XCTAssertEqual(moved, BaseSwitches())
        XCTAssertTrue(passHasRun, "a pass that moved nothing has still run")
    }

    /// The first of their IWADs is the one that counts, and a row counts
    /// whether or not its file is still there: Freedoom may have been chosen
    /// over an IWAD that has since lost its file.
    func testAGameMadeAfterAnIWADWhoseFileHasGoneStays() async throws {
        try ownIWAD("doom2.wad", on: earlier, present: false)
        try ownIWAD("tnt.wad", on: later)
        let game = try gameOnFreedoom("sunlust", made: imported)
        let freedoom = try freedoom().id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertEqual(moved, BaseSwitches())
    }

    func testAGameRecordedAsThePlayersChoiceStays() async throws {
        try ownIWAD("doom2.wad")
        let game = try gameOnFreedoom("sunlust", made: earlier, pairing: .player)
        let freedoom = try freedoom().id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertEqual(game.basePairing, .player)
        XCTAssertEqual(moved, BaseSwitches())
    }

    func testAGameWithSavesStaysAndIsNamedAsKept() async throws {
        let doom2 = try ownIWAD("doom2.wad")
        let saved = try gameOnFreedoom("sunlust", made: earlier)
        let fresh = try gameOnFreedoom("valiant", made: earlier)
        let freedoom = try freedoom().id
        try writeSave(for: saved)

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(saved.baseID, freedoom)
        XCTAssertNil(saved.basePairing, "left as it was found")
        XCTAssertEqual(fresh.baseID, doom2.id)
        XCTAssertEqual(moved.keptForSaves, [BaseSwitch(game: "sunlust", from: "Freedoom Phase 2", to: "doom2")])
        XCTAssertEqual(moved.switched, [BaseSwitch(game: "valiant", from: "Freedoom Phase 2", to: "doom2")])
    }

    func testTheGameBeingPlayedStaysAndIsNamedApart() async throws {
        try ownIWAD("doom2.wad")
        let playing = try gameOnFreedoom("sunlust", made: earlier)
        let freedoom = try freedoom().id
        service.gameInSession = playing.id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(playing.baseID, freedoom)
        XCTAssertEqual(moved.keptForSession, [BaseSwitch(game: "sunlust", from: "Freedoom Phase 2", to: "doom2")])
        XCTAssertEqual(moved.switched, [])
    }

    /// The engine ends a session that loads another file with the shareware
    /// episode, so it is never the base a game is moved to.
    func testNothingMovesOntoTheSharewareEpisode() async throws {
        try ownIWAD("doom1.wad", family: .doom1, lumps: ["E1M1", "E1M2"])
        let game = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        let freedoom = try freedoom(.doom1).id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertEqual(moved, BaseSwitches())
    }

    /// With the registered game beside it, that is the base, never shareware.
    func testTheRegisteredGameIsChosenOverTheSharewareEpisode() async throws {
        try ownIWAD("a-shareware.wad", family: .doom1, lumps: ["E1M1", "E1M2"])
        let doom = try ownIWAD("doom.wad", family: .doom1)
        let game = try gameOnFreedoom("sigil", family: .doom1, made: earlier)

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, doom.id)
        XCTAssertEqual(moved.switched, [BaseSwitch(game: "sigil", from: "Freedoom Phase 1", to: "doom")])
    }

    /// An IWAD of the player's whose file has gone cannot be played on.
    func testNothingMovesOntoAnIWADWhoseFileHasGone() async throws {
        try ownIWAD("doom2.wad", present: false)
        let game = try gameOnFreedoom("sunlust", made: earlier)
        let freedoom = try freedoom().id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertEqual(moved, BaseSwitches())
    }

    func testAGameOfTheOtherFamilyAGameOnAnImportedBaseAndTheBaseGamesAreUntouched() async throws {
        let doom2 = try ownIWAD("doom2.wad")
        // The other family, with no IWAD of the player's in it.
        let sigil = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        // On an imported base already: a second IWAD does not take it.
        try ownIWAD("tnt.wad", on: later)
        let onDoom2 = try gameOnFreedoom("sunlust", made: earlier)
        onDoom2.baseID = doom2.id
        try service.saveChanges()
        let freedoom1 = try freedoom(.doom1), freedoom2 = try freedoom()

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(sigil.baseID, freedoom1.id)
        XCTAssertEqual(onDoom2.baseID, doom2.id)
        XCTAssertEqual(try service.game(id: freedoom1.id)?.baseID, freedoom1.id, "a base game is its IWAD")
        XCTAssertEqual(try service.game(id: freedoom2.id)?.baseID, freedoom2.id)
        XCTAssertEqual(moved, BaseSwitches())
    }

    func testALibraryWithNoIWADOfThePlayersOwnMovesNothing() async throws {
        let game = try gameOnFreedoom("sunlust", made: earlier)
        let freedoom = try freedoom().id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertEqual(moved, BaseSwitches())
        XCTAssertTrue(passHasRun)
    }

    // MARK: Once

    /// Once and never again: a library a first pass would have changed is
    /// left alone by a second, and so is a game the first one kept.
    func testASecondPassDoesNothing() async throws {
        let doom2 = try ownIWAD("doom2.wad")
        let saved = try gameOnFreedoom("sunlust", made: earlier)
        try writeSave(for: saved)
        let first = await service.switchExistingMapSetsOffFreedoom()
        XCTAssertEqual(first.keptForSaves.map(\.game), ["sunlust"])

        // The kept game loses its saves, and another game turns up in the
        // state the pass is for. Neither is the pass's any more.
        try FileManager.default.removeItem(at: LibraryService.savesDirectory(forGameID: saved.id))
        let another = try gameOnFreedoom("valiant", made: earlier)
        let freedoom = try freedoom().id

        let second = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(second, BaseSwitches())
        XCTAssertEqual(saved.baseID, freedoom)
        XCTAssertEqual(another.baseID, freedoom)
        _ = doom2
    }

    /// A new install is marked before the pass can run (`WaddleApp`), so a
    /// library it builds later is never the pass's.
    func testANewInstallIsNeverPassedOver() async throws {
        service.skipSwitchingExistingMapSets()
        let first = await service.switchExistingMapSetsOffFreedoom()
        XCTAssertEqual(first, BaseSwitches())

        try ownIWAD("doom2.wad")
        let game = try gameOnFreedoom("sunlust", made: earlier)
        let freedoom = try freedoom().id

        let second = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(second, BaseSwitches())
        XCTAssertEqual(game.baseID, freedoom)
    }

    /// Saved and announced, or it did not happen: a pass whose save fails
    /// reports nothing, leaves every game as it was, and is tried again.
    func testAPassThatCannotBeSavedLeavesEveryGameAsItWasAndIsTriedAgain() async throws {
        let doom2 = try ownIWAD("doom2.wad")
        let first = try gameOnFreedoom("sunlust", made: earlier)
        let second = try gameOnFreedoom("valiant", made: earlier)
        let freedoom = try freedoom().id
        struct SaveFailed: Error {}
        service.beforeSavingSwitches = { throw SaveFailed() }

        let failed = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(failed, BaseSwitches())
        try service.saveChanges()
        for game in [first, second] {
            XCTAssertEqual(game.baseID, freedoom)
            XCTAssertNil(game.basePairing)
            XCTAssertEqual(try service.game(id: game.id)?.baseID, freedoom)
        }
        XCTAssertFalse(passHasRun, "nothing was done, so the next launch tries again")

        service.beforeSavingSwitches = nil
        let retried = await service.switchExistingMapSetsOffFreedoom()
        XCTAssertEqual(Set(retried.switched.map(\.game)), ["sunlust", "valiant"])
        XCTAssertEqual(first.baseID, doom2.id)
        XCTAssertTrue(passHasRun)
    }

    // MARK: The notice

    /// What the pass did is said by the launch's adoption, in the sentences
    /// an import uses, whether or not that adoption imports anything.
    func testTheLaunchNoticeNamesWhatMovedAndWhatStayed() async throws {
        try ownIWAD("doom.wad", family: .doom1)
        _ = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        let saved = try gameOnFreedoom("sigil2", family: .doom1, made: earlier)
        try writeSave(for: saved)
        let moved = await service.switchExistingMapSetsOffFreedoom()

        let notices = ImportNotices()
        let importer = ImportService(
            library: service, store: WADStore(directory: tmp), notices: notices,
            usage: UsageStore(directory: tmp.appendingPathComponent("Diagnostics", isDirectory: true)))
        let outcome = await importer.importFiles([], from: .adoption, alsoReporting: moved)

        XCTAssertEqual(outcome.switched, moved.switched)
        XCTAssertEqual(notices.current,
            "sigil now uses doom instead of Freedoom Phase 1. You can change it on its page."
            + " · sigil2 has saves, so it still uses Freedoom Phase 1. You can change its base on its page.")
    }

    /// With something imported at the same launch, one notice says both.
    func testTheLaunchNoticeCarriesAnImportOfTheSameLaunch() async throws {
        try ownIWAD("doom.wad", family: .doom1)
        _ = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        let moved = await service.switchExistingMapSetsOffFreedoom()

        let notices = ImportNotices()
        let importer = ImportService(
            library: service, store: WADStore(directory: tmp), notices: notices,
            usage: UsageStore(directory: tmp.appendingPathComponent("Diagnostics", isDirectory: true)))
        let dropped = tmp.appendingPathComponent("dropped", isDirectory: true)
        try FileManager.default.createDirectory(at: dropped, withIntermediateDirectories: true)
        let file = dropped.appendingPathComponent("valiant.wad")
        try makeWAD(magic: "PWAD", lumps: ["MAP01"]).write(to: file)
        await importer.importFiles([ImportRequest(url: file)], from: .picker, alsoReporting: moved)

        XCTAssertEqual(notices.current,
            "Added valiant · sigil now uses doom instead of Freedoom Phase 1. You can change it on its page.")
    }

    /// An adoption with nothing to report says nothing, as before.
    func testAnAdoptionWithNothingToReportPostsNoNotice() async throws {
        let notices = ImportNotices()
        let importer = ImportService(
            library: service, store: WADStore(directory: tmp), notices: notices,
            usage: UsageStore(directory: tmp.appendingPathComponent("Diagnostics", isDirectory: true)))
        await importer.importFiles([], from: .adoption, alsoReporting: BaseSwitches())
        XCTAssertNil(notices.current)
    }
}
