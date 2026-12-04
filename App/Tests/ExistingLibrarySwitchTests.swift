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

    /// A Loadout's day (1.0, 1.1), then the first launch of a build with
    /// games (1.2 on), then: before the player's IWAD, the day it was
    /// imported, and after.
    private let loadoutDays = Date(timeIntervalSince1970: 100_000)
    private let firstGameBuild = Date(timeIntervalSince1970: 500_000)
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
        // The app's Freedoom games were made at that first launch.
        for game in try service.games() where game.isBaseGame { game.createdAt = firstGameBuild }
        try service.saveChanges()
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
        let baseGame = Game.baseGame(for: wad)
        baseGame.createdAt = date ?? imported
        context.insert(baseGame)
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

    /// The pass asks the same test as import (`isSharewareEpisode`), which
    /// goes by the file's name before its lumps, as the engine does: a
    /// registered Doom stored as `doom1.wad`, in any case, is the shareware
    /// episode to the engine, so nothing is moved onto it (issue #581).
    func testNothingMovesOntoARegisteredDoomStoredUnderTheSharewareName() async throws {
        try ownIWAD("DOOM1.WAD", family: .doom1, lumps: ["E1M1", "E2M1", "E3M1"])
        let game = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        let freedoom = try freedoom(.doom1).id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertEqual(moved, BaseSwitches())
        XCTAssertTrue(passHasRun)
    }

    /// A Doom IWAD whose file is there but cannot be read, under a name that
    /// settles nothing, may be the shareware episode: the pass, like the
    /// switch at import, moves nothing onto it.
    func testNothingMovesOntoADoomIWADThatCannotBeRead() async throws {
        let unreadable = try ownIWAD("mydoom.wad", family: .doom1, present: false)
        try Data(repeating: 0xAB, count: 16).write(to: tmp.appendingPathComponent("mydoom.wad"))
        XCTAssertNil(service.isSharewareEpisode(unreadable))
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

    // MARK: Games that were Loadouts

    /// A Loadout was built by hand, base and all, and 1.2 or 1.3 made it a
    /// game with the Loadout's own date. The app paired nothing there, so
    /// it stays, though it was made before the player's IWAD.
    func testAGameThatWasALoadoutStays() async throws {
        let doom2 = try ownIWAD("doom2.wad")
        let loadout = try gameOnFreedoom("my sunlust", made: loadoutDays)
        let paired = try gameOnFreedoom("valiant", made: earlier)
        let freedoom = try freedoom().id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(loadout.baseID, freedoom)
        XCTAssertNil(loadout.basePairing)
        XCTAssertEqual(paired.baseID, doom2.id)
        XCTAssertEqual(moved.switched.map(\.game), ["valiant"])
        XCTAssertEqual(moved.keptForSaves, [])
    }

    /// The import switch has the same rule, by the same code: the player's
    /// first IWAD of the family arriving takes the games the app paired, and
    /// leaves the one that was a Loadout.
    func testAnArrivingIWADLeavesAGameThatWasALoadout() throws {
        let loadout = try gameOnFreedoom("my sunlust", made: loadoutDays)
        let paired = try gameOnFreedoom("valiant", made: earlier)
        let freedoom = try freedoom().id
        try makeWAD(magic: "IWAD", lumps: ["MAP01"]).write(to: tmp.appendingPathComponent("doom2.wad"))
        var bases = BaseSwitches()
        let doom2 = try service.registerImported(filename: "doom2.wad", sha1: UUID().uuidString,
                                                 kind: WADKind.iwad.rawValue, family: GameFamily.doom2.rawValue,
                                                 hasMaps: true, bases: &bases)

        XCTAssertEqual(loadout.baseID, freedoom)
        XCTAssertNil(loadout.basePairing)
        XCTAssertEqual(paired.baseID, doom2.id)
        XCTAssertEqual(bases.switched.map(\.game), ["valiant"])
        XCTAssertEqual(bases.keptForSaves, [])
    }

    /// Recorded as the app's choice, a game is the app's to move whatever
    /// its date: the date only reads a game with no record.
    func testAnArrivingIWADMovesAGameRecordedAsTheAppsWhateverItsDate() throws {
        let game = try gameOnFreedoom("sunlust", made: loadoutDays, pairing: .app)
        try makeWAD(magic: "IWAD", lumps: ["MAP01"]).write(to: tmp.appendingPathComponent("doom2.wad"))
        var bases = BaseSwitches()
        let doom2 = try service.registerImported(filename: "doom2.wad", sha1: UUID().uuidString,
                                                 kind: WADKind.iwad.rawValue, family: GameFamily.doom2.rawValue,
                                                 hasMaps: true, bases: &bases)
        XCTAssertEqual(game.baseID, doom2.id)
    }

    /// The marker is the oldest base game, whichever it is: an IWAD of the
    /// player's own from 1.0 became a base game at the same first launch.
    func testPairingBeganWhenTheOldestBaseGameWasMade() throws {
        try ownIWAD("doom2.wad", on: later)
        _ = try gameOnFreedoom("sunlust", made: loadoutDays)
        XCTAssertEqual(LibraryService.pairingBeganOnThisInstall(try service.games()), firstGameBuild)
        XCTAssertNil(LibraryService.pairingBeganOnThisInstall([]))
    }

    // MARK: A Freedoom the player imported

    /// Another Freedoom is not the game a map set was made for: nothing
    /// moves onto one. Known by the `FREEDOOM` lump every release carries.
    func testNothingMovesOntoAFreedoomThePlayerImported() async throws {
        try ownIWAD("freedoom2-0.12.wad", lumps: ["MAP01", "FREEDOOM"])
        let game = try gameOnFreedoom("sunlust", made: earlier)
        let freedoom = try freedoom().id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertEqual(moved, BaseSwitches())
    }

    /// A second row for the very file the app came with (early builds could
    /// leave one) is the same Freedoom, whatever its lumps say.
    func testNothingMovesOntoASecondRowOfTheAppsOwnFreedoom() async throws {
        let twin = try ownIWAD("freedoom2 2.wad")
        twin.sha1 = try freedoom().sha1
        try service.saveChanges()
        let game = try gameOnFreedoom("sunlust", made: earlier)
        let freedoom = try freedoom().id

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertEqual(moved, BaseSwitches())
    }

    func testARealIWADIsChosenOverAFreedoomThePlayerImported() async throws {
        let copy = try ownIWAD("a-freedoom2.wad", on: later, lumps: ["MAP01", "FREEDOOM"])
        try service.markPlayed(try XCTUnwrap(try service.game(id: copy.id)))
        let doom2 = try ownIWAD("doom2.wad")
        let game = try gameOnFreedoom("sunlust", made: earlier)

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(game.baseID, doom2.id)
        XCTAssertEqual(moved.switched, [BaseSwitch(game: "sunlust", from: "Freedoom Phase 2", to: "doom2")])
    }

    /// The import switch has the same rule: importing a Freedoom takes no
    /// game off the app's.
    func testImportingAFreedoomMovesNothing() throws {
        let game = try gameOnFreedoom("sunlust", made: earlier, pairing: .app)
        let freedoom = try freedoom().id
        try makeWAD(magic: "IWAD", lumps: ["MAP01", "FREEDOOM"])
            .write(to: tmp.appendingPathComponent("freedoom2-0.12.wad"))
        var bases = BaseSwitches()
        try service.registerImported(filename: "freedoom2-0.12.wad", sha1: UUID().uuidString,
                                     kind: WADKind.iwad.rawValue, family: GameFamily.doom2.rawValue,
                                     hasMaps: true, bases: &bases)

        XCTAssertEqual(game.baseID, freedoom)
        XCTAssertEqual(bases, BaseSwitches())
    }

    // MARK: The notice is owed until it has been shown

    private func relaunched() throws -> LibraryService {
        let again = LibraryService(context: context, store: WADStore(directory: tmp))
        again.bundledContentDirectory = try FreedoomFixture.directory()
        again.defaults = service.defaults
        return again
    }

    /// What the pass did is written down with the save, and stays written
    /// across a launch until it has been shown.
    func testWhatThePassDidIsOwedUntilItIsShown() async throws {
        try ownIWAD("doom.wad", family: .doom1)
        _ = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        let saved = try gameOnFreedoom("sigil2", family: .doom1, made: earlier)
        try writeSave(for: saved)

        let moved = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertEqual(service.unannouncedSwitches, moved)
        let nextLaunch = try relaunched()
        XCTAssertEqual(nextLaunch.unannouncedSwitches, moved, "the app was closed before the notice")
        let again = await nextLaunch.switchExistingMapSetsOffFreedoom()
        XCTAssertEqual(again, BaseSwitches())
        XCTAssertEqual(nextLaunch.unannouncedSwitches, moved, "a pass that has run adds nothing")

        nextLaunch.switchesWereAnnounced(moved)
        XCTAssertEqual(nextLaunch.unannouncedSwitches, BaseSwitches())
        XCTAssertEqual(try relaunched().unannouncedSwitches, BaseSwitches())
    }

    /// A pass that stops part way has still done what it saved, and the
    /// player is owed that; the retry adds the rest to it.
    func testAPassStoppedPartWayOwesWhatItSavedAndTheRetryAddsTheRest() async throws {
        try ownIWAD("doom2.wad")
        let count = LibraryService.switchChunkSize * 2
        for index in 0..<count { _ = try gameOnFreedoom("map\(index)", made: earlier) }
        struct SaveFailed: Error {}
        var saves = 0
        service.beforeSavingSwitches = {
            saves += 1
            if saves == 2 { throw SaveFailed() }
        }

        let first = await service.switchExistingMapSetsOffFreedoom()

        XCTAssertFalse(passHasRun)
        XCTAssertFalse(first.switched.isEmpty)
        XCTAssertLessThan(first.switched.count, count)
        XCTAssertEqual(service.unannouncedSwitches, first)

        let second = try await relaunched().switchExistingMapSetsOffFreedoom()
        XCTAssertTrue(passHasRun)
        XCTAssertEqual(first.switched.count + second.switched.count, count)
        XCTAssertEqual(service.unannouncedSwitches.switched, first.switched + second.switched,
                       "one notice for both launches' work")
    }

    func testTheNoticeNamesWhatStayedAndWhatMoved() async throws {
        try ownIWAD("doom.wad", family: .doom1)
        _ = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        let saved = try gameOnFreedoom("sigil2", family: .doom1, made: earlier)
        try writeSave(for: saved)
        _ = await service.switchExistingMapSetsOffFreedoom()
        let notices = ImportNotices()

        XCTAssertTrue(notices.announceSwitches(of: service, canBeSeen: true))

        XCTAssertEqual(notices.current,
            "sigil2 has saves, so it still uses Freedoom Phase 1. You can change its base on its page."
            + " · sigil now uses doom instead of Freedoom Phase 1. You can change it on its page.")
        XCTAssertNotEqual(service.unannouncedSwitches, BaseSwitches(), "up, but not yet seen")
    }

    /// An import's notice at the same launch (a file opened into the app, or
    /// one waiting in Documents) does not take its place. It comes after.
    func testAnImportAtTheSameLaunchDoesNotReplaceTheNotice() async throws {
        try ownIWAD("doom.wad", family: .doom1)
        _ = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        _ = await service.switchExistingMapSetsOffFreedoom()
        let notices = ImportNotices()
        let importer = ImportService(
            library: service, store: WADStore(directory: tmp), notices: notices,
            usage: UsageStore(directory: tmp.appendingPathComponent("Diagnostics", isDirectory: true)))
        notices.announceSwitches(of: service, canBeSeen: true)
        let dropped = tmp.appendingPathComponent("dropped", isDirectory: true)
        try FileManager.default.createDirectory(at: dropped, withIntermediateDirectories: true)
        let file = dropped.appendingPathComponent("valiant.wad")
        try makeWAD(magic: "PWAD", lumps: ["MAP01"]).write(to: file)

        await importer.importFiles(at: [file], from: .openIn)

        let ours = "sigil now uses doom instead of Freedoom Phase 1. You can change it on its page."
        XCTAssertEqual(notices.current, ours)
        // Tapped away: seen, forgotten, and the import's notice is up.
        notices.dismiss()
        XCTAssertEqual(service.unannouncedSwitches, BaseSwitches())
        XCTAssertEqual(notices.current, "Added valiant")
        XCTAssertFalse(notices.announceSwitches(of: service, canBeSeen: true), "shown once")
    }

    /// Not shown where it cannot be seen, and taken down unseen when the
    /// app leaves the foreground: it comes back, until it has had its time.
    func testTheNoticeWaitsForAMomentItCanBeSeen() async throws {
        try ownIWAD("doom.wad", family: .doom1)
        let game = try gameOnFreedoom("sigil", family: .doom1, made: earlier)
        let moved = await service.switchExistingMapSetsOffFreedoom()
        let notices = ImportNotices()

        XCTAssertFalse(notices.announceSwitches(of: service, canBeSeen: false), "in the background")
        service.gameInSession = game.id
        XCTAssertFalse(notices.announceSwitches(of: service, canBeSeen: true), "a game is over the shelf")
        service.gameInSession = nil
        XCTAssertNil(notices.current)

        XCTAssertTrue(notices.announceSwitches(of: service, canBeSeen: true))
        notices.withdrawHeld()
        XCTAssertNil(notices.current)
        XCTAssertEqual(service.unannouncedSwitches, moved, "withdrawn is not seen")

        notices.displayTime = { _ in .milliseconds(30) }
        XCTAssertTrue(notices.announceSwitches(of: service, canBeSeen: true))
        let deadline = ContinuousClock.now + .seconds(5)
        while notices.current != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(notices.current)
        XCTAssertEqual(service.unannouncedSwitches, BaseSwitches(), "up for its whole time is seen")
    }

    func testALibraryNothingWasDoneToHasNothingToAnnounce() async throws {
        _ = await service.switchExistingMapSetsOffFreedoom()
        let notices = ImportNotices()
        XCTAssertFalse(notices.announceSwitches(of: service, canBeSeen: true))
        XCTAssertNil(notices.current)
    }
}
