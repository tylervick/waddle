import Foundation
import SwiftData
import XCTest
@testable import Waddle

/// What a build that bundles no Freedoom (issue #505) does with a Freedoom
/// that is in the library as an ordinary imported file: downloaded from the
/// Get Freedoom tile, or copied out of an older build's bundle (#562). The
/// owner decided on 2026-11-28 that it is "an ordinary deletable game"; these
/// pin each consequence of that as it was decided in #505's pull request,
/// rather than as it fell out.
///
/// Nothing here reads a bundle: the service's `bundledContentDirectory` is
/// its default, a folder no build carries, as in production. A Freedoom row
/// carries the release's SHA-1 over a stand-in file, which is all the library
/// goes by (`LibraryService.isFreedoom`).
@MainActor
final class UnbundledFreedoomTests: XCTestCase {
    var library: LibraryService!
    var store: WADStore!
    var tmp: URL!
    var defaults: UserDefaults!
    var suiteName: String!

    override func setUpWithError() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WADFile.self, Game.self, configurations: config)
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnbundledFreedoomTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        store = WADStore(directory: tmp.appendingPathComponent("WADs", isDirectory: true))
        try FileManager.default.createDirectory(at: store.url(forFilename: "x").deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        library = LibraryService(context: ModelContext(container), store: store)
        suiteName = "UnbundledFreedoomTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        library.defaults = defaults
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: Helpers

    /// An IWAD row over a stand-in file, registered as an import is. A Doom
    /// one carries `E3M1`, as the registered game and Freedoom Phase 1 do:
    /// without it the engine, and `LibraryService.refusesMapSets`, take the
    /// file for the shareware episode, which loads no map set (`shareware`).
    @discardableResult
    private func addIWAD(_ filename: String, sha1: String, family: GameFamily,
                         shareware: Bool = false) throws -> WADFile {
        let maps = family == .doom1 ? (shareware ? ["E1M1"] : ["E1M1", "E3M1"]) : ["MAP01"]
        try makeWAD(magic: "IWAD", lumps: maps + [filename.uppercased().prefix(8).description])
            .write(to: store.url(forFilename: filename))
        return try library.registerImported(filename: filename, sha1: sha1, kind: WADKind.iwad.rawValue,
                                            family: family.rawValue, hasMaps: true)
    }

    /// Freedoom as the Get Freedoom tile leaves it: `file`'s release hash,
    /// titled by `IWADCatalog`.
    @discardableResult
    private func addFreedoom(_ file: String, storedAs filename: String? = nil) throws -> WADFile {
        try addIWAD(filename ?? file, sha1: try XCTUnwrap(LibraryService.shippedFreedoomSHA1[file]),
                    family: file == "freedoom1.wad" ? .doom1 : .doom2)
    }

    private func game(of wad: WADFile) throws -> Game {
        try XCTUnwrap(try library.game(id: wad.id), "\(wad.filename) has no base game")
    }

    @discardableResult
    private func writeSaves(_ count: Int, for game: Game) throws -> URL {
        let dir = LibraryService.savesDirectory(forGameID: game.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        for n in 0..<count { try Data("save".utf8).write(to: dir.appendingPathComponent("woofsav\(n).dsg")) }
        return dir
    }

    // MARK: An ordinary file

    /// Titled Freedoom, labelled Imported, not the app's, and deletable with
    /// its game: exactly what any imported IWAD is.
    func testADownloadedFreedoomIsAnOrdinaryImportedFile() throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        try addFreedoom("freedoom2.wad")

        XCTAssertEqual(phase1.displayName, "Freedoom Phase 1")
        XCTAssertFalse(phase1.isBundled)
        XCTAssertFalse(library.cameWithTheApp(phase1), "nothing comes with an app that bundles nothing")
        XCTAssertEqual(library.fileStatus(for: phase1), .imported)
        XCTAssertTrue(library.isFreedoom(phase1))
        XCTAssertEqual(library.freedoomEntry(of: phase1), "freedoom1.wad")

        try library.deleteWAD(phase1)

        XCTAssertEqual(try library.allWADs().map(\.displayName), ["Freedoom Phase 2"])
        XCTAssertEqual(try library.games().map(\.name), ["Freedoom Phase 2"])
        XCTAssertTrue(try library.offersFreedoom(), "the tile is how a deleted phase comes back")
    }

    /// What is Freedoom goes by content, not by the name it is stored under,
    /// and a file that merely has Freedoom's name is not it.
    func testFreedoomIsKnownByItsContentNotItsFilename() throws {
        let renamed = try addFreedoom("freedoom2.wad", storedAs: "freedoom2 (2).wad")
        let impostor = try addIWAD("freedoom1.wad", sha1: "0000000000000000000000000000000000000000", family: .doom1)

        XCTAssertEqual(library.freedoomEntry(of: renamed), "freedoom2.wad")
        XCTAssertFalse(library.isFreedoom(impostor), "another Freedoom release, or anything named like it, is the player's own")
        XCTAssertNil(library.freedoomEntry(of: impostor))
    }

    // MARK: The welcome card (factory state)

    /// A new install: nothing in the library, and the card is up over the
    /// Get Freedoom tile.
    func testAnEmptyLibraryIsFactoryState() throws {
        XCTAssertTrue(try library.isFactoryState())
        XCTAssertTrue(try library.offersFreedoom())
    }

    /// Getting Freedoom does not take the card away: nothing in the library
    /// is the player's own yet. So the card also survives, for a player who
    /// never played, the update that removed the bundle.
    func testFreedoomAloneUnplayedIsStillFactoryState() throws {
        try addFreedoom("freedoom1.wad")
        XCTAssertTrue(try library.isFactoryState(), "one phase alone (the other deleted) is still only Freedoom")
        try addFreedoom("freedoom2.wad")
        XCTAssertTrue(try library.isFactoryState())
    }

    func testASaveEndsFactoryState() throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        try writeSaves(1, for: try game(of: phase1))
        XCTAssertFalse(try library.isFactoryState())
    }

    func testAFileOfThePlayersOwnEndsFactoryState() throws {
        try addFreedoom("freedoom1.wad")
        try addIWAD("DOOM.WAD", sha1: "1111111111111111111111111111111111111111", family: .doom1)
        XCTAssertFalse(try library.isFactoryState())
    }

    func testAGameOfThePlayersOwnOnFreedoomEndsFactoryState() throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        try library.duplicate(try game(of: phase1))
        XCTAssertFalse(try library.isFactoryState())
    }

    /// The card's line points at what is under it.
    func testTheWelcomeCardPointsAtWhatIsUnderIt() {
        XCTAssertEqual(Shelf.welcomeDescription(offersFreedoom: true, shelfHasGames: false),
                       "Bring your own WADs, or get Freedoom below. It's free.")
        XCTAssertEqual(Shelf.welcomeDescription(offersFreedoom: true, shelfHasGames: true),
                       "Bring your own WADs, or get Freedoom below. It's free.",
                       "one phase here and the tile beside it: the tile is what there is to get")
        XCTAssertEqual(Shelf.welcomeDescription(offersFreedoom: false, shelfHasGames: true),
                       "Bring your own WADs, or start with the Freedoom games below.")
        XCTAssertEqual(Shelf.welcomeDescription(offersFreedoom: false, shelfHasGames: false),
                       "Bring your own WADs to start playing.",
                       "the tile hidden, or the games: nothing below to point at")
    }

    /// The card was laid out around its original line; no other may be longer.
    func testNoWelcomeLineIsLongerThanTheOneTheCardWasSizedFor() {
        let sized = Shelf.welcomeDescription(offersFreedoom: false, shelfHasGames: true)
        for line in [Shelf.welcomeDescription(offersFreedoom: true, shelfHasGames: false),
                     Shelf.welcomeDescription(offersFreedoom: false, shelfHasGames: false)] {
            XCTAssertLessThanOrEqual(line.count, sized.count, line)
        }
    }

    // MARK: Pairing a map set

    /// The player's own IWAD beats Freedoom however recently Freedoom was
    /// played, as it did while Freedoom was bundled. Left to `isBundled`, a
    /// downloaded Freedoom would have competed by last played and won here.
    func testAPlayersOwnIWADStillBeatsAPlayedFreedoom() throws {
        let freedoom = try addFreedoom("freedoom2.wad")
        let doom2 = try addIWAD("DOOM2.WAD", sha1: "2222222222222222222222222222222222222222", family: .doom2)
        try library.markPlayed(try game(of: freedoom))

        XCTAssertEqual(try library.pairBase(forFamily: .doom2)?.id, doom2.id)
    }

    func testFreedoomPairsWhenItIsTheFamilysOnlyBase() throws {
        let freedoom = try addFreedoom("freedoom2.wad")
        try addIWAD("DOOM.WAD", sha1: "1111111111111111111111111111111111111111", family: .doom1)
        XCTAssertEqual(try library.pairBase(forFamily: .doom2)?.id, freedoom.id)
    }

    /// With no base of its family at all (a new install before Get
    /// Freedoom), a map set arrives unpaired, as it does for any missing
    /// family; nothing is invented for it.
    func testWithNoBaseAMapSetHasNothingToPairWith() throws {
        XCTAssertNil(try library.pairBase(forFamily: .doom2))
    }

    func testThePureRuleReadsTheFreedoomFlag() {
        func iwad(_ name: String) -> WADFile {
            WADFile(filename: name, displayName: name, kindRaw: WADKind.iwad.rawValue, sha1: name,
                    gameFamilyRaw: GameFamily.doom2.rawValue, isBundled: false, hasMaps: true)
        }
        let freedoom = iwad("freedoom2.wad"), doom2 = iwad("doom2.wad")
        let chosen = Pairing.chooseBase(forFamily: .doom2, among: [
            .init(file: freedoom, lastPlayed: Date(), isFreedoom: true), .init(file: doom2, lastPlayed: nil),
        ])
        XCTAssertEqual(chosen?.id, doom2.id)
        let unflagged = Pairing.chooseBase(forFamily: .doom2, among: [
            .init(file: freedoom, lastPlayed: Date()), .init(file: doom2, lastPlayed: nil),
        ])
        XCTAssertEqual(unflagged?.id, freedoom.id, "without the flag two imported IWADs compete by last played")
    }

    // MARK: A base that arrives after its map sets

    @discardableResult
    private func addMapSet(_ filename: String, family: GameFamily) throws -> WADFile {
        try makeWAD(magic: "PWAD", lumps: [family == .doom1 ? "E1M1" : "MAP01"])
            .write(to: store.url(forFilename: filename))
        return try library.registerImported(filename: filename, sha1: "pwad-" + filename,
                                            kind: WADKind.pwad.rawValue, family: family.rawValue, hasMaps: true)
    }

    private func mapSetGame(_ wad: WADFile) throws -> Game {
        try XCTUnwrap(try library.games().first { $0.fileIDs == [wad.id] }, "\(wad.filename) has no game")
    }

    /// The order a new install allows since #505: the welcome card's button
    /// imports a megawad before there is any base, and Freedoom comes
    /// second. The megawad pairs when its base arrives, instead of staying
    /// "Needs a base game" for good.
    func testAMapSetImportedFirstPairsWhenItsBaseArrives() throws {
        let scythe = try addMapSet("SCYTHE.WAD", family: .doom2)
        let episode = try addMapSet("ep1.wad", family: .doom1)
        XCTAssertNil(try mapSetGame(scythe).baseID, "precondition: nothing to pair with yet")

        let phase2 = try addFreedoom("freedoom2.wad")

        XCTAssertEqual(try mapSetGame(scythe).baseID, phase2.id)
        XCTAssertEqual(try mapSetGame(scythe).basePairing, .app,
                       "the app chose it, as import does, so it stays the app's to change (#575)")
        XCTAssertNil(try mapSetGame(episode).baseID, "a Doom II base does not fit a Doom map set")
        XCTAssertNil(try mapSetGame(episode).basePairing)
        XCTAssertNil(try library.launchBlocker(for: try mapSetGame(scythe)))

        let phase1 = try addFreedoom("freedoom1.wad")
        XCTAssertEqual(try mapSetGame(episode).baseID, phase1.id)
    }

    /// A base the player chose on the game's page is never changed, by
    /// this rule or by #575's: not even when the base the rules would
    /// prefer (the player's own IWAD over Freedoom) arrives later.
    func testABaseThatArrivesChangesNoExistingPairing() throws {
        let phase2 = try addFreedoom("freedoom2.wad")
        let other = try addIWAD("tnt.wad", sha1: "4444444444444444444444444444444444444444", family: .doom2)
        let scythe = try addMapSet("SCYTHE.WAD", family: .doom2)
        let chosen = try mapSetGame(scythe)
        XCTAssertEqual(chosen.baseID, other.id, "precondition: import paired it with the player's IWAD")
        try library.setBase(chosen, baseID: phase2.id)   // the player's own choice

        try addIWAD("DOOM2.WAD", sha1: "2222222222222222222222222222222222222222", family: .doom2)

        XCTAssertEqual(try mapSetGame(scythe).baseID, phase2.id)
    }

    /// Never onto the shareware episode, which ends a session on any other
    /// file ("You cannot -file with the shareware version"): #575's rule for
    /// a game it moves, and this rule's for a game that was waiting. With
    /// only that in the family the map set goes on waiting, and is paired
    /// when a base that can load it arrives.
    func testAWaitingMapSetIsNeverPairedWithTheSharewareEpisode() throws {
        let episode = try addMapSet("ep1.wad", family: .doom1)
        let shareware = try addIWAD("DOOM1.WAD", sha1: "6666666666666666666666666666666666666666",
                                    family: .doom1, shareware: true)
        XCTAssertTrue(library.refusesMapSets(shareware), "precondition: the stand-in reads as shareware")
        XCTAssertNil(try mapSetGame(episode).baseID, "paired with a base that cannot load it")

        let phase1 = try addFreedoom("freedoom1.wad")
        XCTAssertFalse(library.refusesMapSets(phase1), "precondition: Freedoom Phase 1 loads map sets")
        XCTAssertEqual(try mapSetGame(episode).baseID, phase1.id,
                       "the player's shareware IWAD was preferred over a base that can load the map set")
    }

    // MARK: #575's switch, on a Freedoom known only by its content

    /// #575 moves a map set off the app's Freedoom when the player's own
    /// IWAD of the family arrives. "The app's Freedoom" is, since #505, a
    /// row known by its content alone: downloaded by the Get Freedoom tile,
    /// or released from an older build's bundle. No build has a bundled or
    /// copied row any more, which is what #575's own tests use, so if the
    /// two changes were joined wrongly (`Pairing.Candidate.isThePlayersOwn`
    /// reading the old flag) every one of them would still pass.
    func testAMapSetOnADownloadedFreedoomMovesToThePlayersOwnBaseWhenItArrives() throws {
        let phase2 = try addFreedoom("freedoom2.wad")
        let scythe = try addMapSet("SCYTHE.WAD", family: .doom2)
        XCTAssertEqual(try mapSetGame(scythe).baseID, phase2.id, "precondition: import paired it with Freedoom")
        XCTAssertEqual(try mapSetGame(scythe).basePairing, .app)

        let doom2 = try addIWAD("DOOM2.WAD", sha1: "2222222222222222222222222222222222222222", family: .doom2)

        XCTAssertEqual(try mapSetGame(scythe).baseID, doom2.id, "a downloaded Freedoom was taken for the player's own IWAD")
        XCTAssertEqual(try game(of: phase2).baseID, phase2.id, "Freedoom's own game is untouched")
    }

    /// The same for a map set that was waiting when Freedoom arrived: it is
    /// paired with Freedoom then, by the app, and moves like any other when
    /// the player's own IWAD comes. The two rules meet on one game here, in
    /// two imports, and never in one.
    func testAMapSetThatWaitedForFreedoomStillMovesToThePlayersOwnBaseLater() throws {
        let scythe = try addMapSet("SCYTHE.WAD", family: .doom2)
        let phase2 = try addFreedoom("freedoom2.wad")
        XCTAssertEqual(try mapSetGame(scythe).baseID, phase2.id)

        let doom2 = try addIWAD("DOOM2.WAD", sha1: "2222222222222222222222222222222222222222", family: .doom2)
        XCTAssertEqual(try mapSetGame(scythe).baseID, doom2.id)
        XCTAssertEqual(try mapSetGame(scythe).basePairing, .app)
    }

    /// A game with saves stays on the Freedoom they were made on (#575: a
    /// save is tied to its IWAD's tables), also when that Freedoom is a
    /// downloaded one.
    func testAMapSetWithSavesStaysOnADownloadedFreedoom() throws {
        let phase2 = try addFreedoom("freedoom2.wad")
        let scythe = try addMapSet("SCYTHE.WAD", family: .doom2)
        try writeSaves(1, for: try mapSetGame(scythe))

        try addIWAD("DOOM2.WAD", sha1: "2222222222222222222222222222222222222222", family: .doom2)

        XCTAssertEqual(try mapSetGame(scythe).baseID, phase2.id)
    }

    /// With several bases of the family there when the wait ends, the
    /// choice is the one an import made now would get (`pairBase`).
    func testAWaitingMapSetPairsByTheRuleImportUses() throws {
        let scythe = try addMapSet("SCYTHE.WAD", family: .doom2)
        try addIWAD("ep.wad", sha1: "5555555555555555555555555555555555555555", family: .doom1)
        XCTAssertNil(try mapSetGame(scythe).baseID)
        let doom2 = try addIWAD("DOOM2.WAD", sha1: "2222222222222222222222222222222222222222", family: .doom2)
        XCTAssertEqual(try mapSetGame(scythe).baseID, doom2.id)
    }

    // MARK: A Freedoom game whose file is not on this device

    /// The library of a player who updated straight from a build that
    /// bundled Freedoom: rows, games and saves, no files. Each game is
    /// waiting on the Get Freedoom download, and so is a game of the
    /// player's built on one; nothing about it is "a missing file" the
    /// player has to find.
    func testAGameWhoseFreedoomFileIsGoneNeedsTheDownload() throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        let phase2 = try addFreedoom("freedoom2.wad")
        let scythe = try addMapSet("SCYTHE.WAD", family: .doom2)
        XCTAssertNil(try library.launchBlocker(for: try game(of: phase1)))

        try FileManager.default.removeItem(at: library.fileURL(for: phase1))
        try FileManager.default.removeItem(at: library.fileURL(for: phase2))

        XCTAssertEqual(try library.launchBlocker(for: try game(of: phase1)), .needsFreedoom)
        XCTAssertEqual(try library.launchBlocker(for: try mapSetGame(scythe)), .needsFreedoom,
                       "a map set on Freedoom waits on the same download")
        XCTAssertTrue(library.needsFreedoomDownload(try game(of: phase2)))
        XCTAssertTrue(try library.offersFreedoom(), "the tile that brings them back is on the shelf")
        XCTAssertThrowsError(try GameLauncher.prepare(try game(of: phase1), library: library))
        XCTAssertNil(try game(of: phase1).lastPlayed, "a game that could not start was stamped as played")
    }

    /// Any other missing file is the player's to bring back: no download is
    /// offered for it, also when Freedoom is missing beside it.
    func testAnyOtherMissingFileIsNotTheDownloads() throws {
        let phase2 = try addFreedoom("freedoom2.wad")
        let doom = try addIWAD("DOOM.WAD", sha1: "1111111111111111111111111111111111111111", family: .doom1)
        let scythe = try addMapSet("SCYTHE.WAD", family: .doom2)

        try FileManager.default.removeItem(at: library.fileURL(for: doom))
        XCTAssertEqual(try library.launchBlocker(for: try game(of: doom)), .missingFile)
        XCTAssertFalse(library.needsFreedoomDownload(try game(of: doom)))

        try FileManager.default.removeItem(at: library.fileURL(for: scythe))
        try FileManager.default.removeItem(at: library.fileURL(for: phase2))
        XCTAssertEqual(try library.launchBlocker(for: try mapSetGame(scythe)), .missingFile,
                       "the download would not make this game playable")

        let dangling = try library.createGame(name: "Gone", baseID: UUID(), fileIDs: [])
        XCTAssertEqual(try library.launchBlocker(for: dangling), .missingFile)
        let unpaired = try library.createGame(name: "Unpaired", baseID: nil, fileIDs: [])
        XCTAssertNil(try library.launchBlocker(for: unpaired), "no base is the page's business, not a missing file")
    }

    /// The tile says what it is waiting for, with the size, before any tap.
    func testTheWaitingTileSaysItNeedsADownloadAndHowBig() throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        let game = try game(of: phase1)
        XCTAssertEqual(PlayableTileView.needsDownloadBadge, "Needs download · 24.1 MB")
        XCTAssertEqual(TileAccessibility.label(for: game, needsFreedoomDownload: true),
                       "Freedoom Phase 1, needs a download, 24.1 MB")
        XCTAssertEqual(TileAccessibility.label(for: game), "Freedoom Phase 1")
        XCTAssertEqual(ShelfView.freedoomOfferMessage(for: game),
                       "Freedoom Phase 1 needs Freedoom, which is not on this device. It is a free 24.1 MB download, and your saves are kept.")
    }

    // MARK: What is drawn follows the files (#505's second review)

    /// The shelf and a game's page hand their tiles and art what they drew
    /// from the files, and reload it when `.libraryDidChange` is posted,
    /// with `filesRevision` as the "read the files again" input. So the
    /// number has to move whenever a file behind a row arrives or goes:
    /// when the download's import repairs a row, when a file is imported,
    /// when one is deleted. (The tile kept "Needs download" after the
    /// download landed because nothing told it the files had changed.)
    func testTheFilesRevisionMovesWhenAFileArrivesOrGoes() throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        let game = try game(of: phase1)
        try FileManager.default.removeItem(at: library.fileURL(for: phase1))
        XCTAssertTrue(library.needsFreedoomDownload(game))

        var seen = library.filesRevision
        func moved(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertNotEqual(library.filesRevision, seen, what, file: file, line: line)
            seen = library.filesRevision
        }

        // The download's import repairs the row (`ImportService` restores a
        // row whose file had gone through `repairFilename`).
        try makeWAD(magic: "IWAD", lumps: ["E1M1"]).write(to: store.url(forFilename: "freedoom1.wad"))
        try library.repairFilename(of: phase1, to: "freedoom1.wad", hasMaps: true)
        moved("a file that came back moved nothing: the tile would keep its badge")
        XCTAssertFalse(library.needsFreedoomDownload(game))

        let phase2 = try addFreedoom("freedoom2.wad")
        moved("a new file moved nothing")

        try library.deleteWAD(phase2)
        moved("a deleted file moved nothing")

        _ = library.needsFreedoomDownload(game)
        _ = library.fileStatus(for: phase1)
        XCTAssertEqual(library.filesRevision, seen, "asking moves nothing")
    }

    /// The reverse direction, from outside the app: a file removed in the
    /// Files app while Waddle runs. The store's folder is watched, so
    /// `filesRevision` moves and `.libraryDidChange` is posted, with nobody
    /// in the app having done anything.
    func testAFileRemovedOutsideTheAppIsNoticedWhileItRuns() async throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        let game = try game(of: phase1)
        library.startWatchingStore()
        let before = library.filesRevision
        let posted = expectation(forNotification: .libraryDidChange, object: nil)
        XCTAssertFalse(library.needsFreedoomDownload(game))

        try FileManager.default.removeItem(at: library.fileURL(for: phase1))   // not through the library

        await fulfillment(of: [posted], timeout: 10)
        XCTAssertNotEqual(library.filesRevision, before, "the watch saw the change but moved nothing")
        XCTAssertTrue(library.needsFreedoomDownload(game), "the tile now needs the download")

        // And put back, as the Files app's undo, or a restore, would.
        let again = library.filesRevision
        let postedAgain = expectation(forNotification: .libraryDidChange, object: nil)
        try makeWAD(magic: "IWAD", lumps: ["E1M1"]).write(to: library.fileURL(for: phase1))
        await fulfillment(of: [postedAgain], timeout: 10)
        XCTAssertNotEqual(library.filesRevision, again)
        XCTAssertFalse(library.needsFreedoomDownload(game))
    }

    /// A change made while the app was suspended raises no event; the app
    /// says so itself when it returns to the foreground.
    func testComingBackToTheForegroundRechecksTheFiles() async throws {
        let before = library.filesRevision
        let posted = expectation(forNotification: .libraryDidChange, object: nil)
        library.storeMayHaveChangedOnDisk()
        library.storeMayHaveChangedOnDisk()   // a burst is one change
        await fulfillment(of: [posted], timeout: 10)
        XCTAssertEqual(library.filesRevision, before + 1)
    }

    // MARK: Usage buckets

    /// A downloaded Freedoom's sessions count as Freedoom's, under whatever
    /// name the file is stored, so the About screen's counts do not move to
    /// "Imported games" at the update. A game built on it, or another IWAD,
    /// is the player's.
    func testADownloadedFreedoomCountsInItsOwnBucket() throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        let phase2 = try addFreedoom("freedoom2.wad", storedAs: "freedoom2 (2).wad")
        let doom = try addIWAD("DOOM.WAD", sha1: "1111111111111111111111111111111111111111", family: .doom1)

        XCTAssertEqual(UsageGameBucket.of(try game(of: phase1), in: library), .freedoomPhase1)
        XCTAssertEqual(UsageGameBucket.of(try game(of: phase2), in: library), .freedoomPhase2)
        XCTAssertEqual(UsageGameBucket.of(try game(of: doom), in: library), .imported)
        let mapSet = try library.createGame(name: "Mine", baseID: phase2.id, fileIDs: [UUID()])
        XCTAssertEqual(UsageGameBucket.of(mapSet, in: library), .imported)
    }

    // MARK: Order

    /// Freedoom is listed with the player's files, by name, in the base
    /// picker and in Files: it no longer leads either (it led as "what came
    /// with the app", and nothing does now).
    func testFreedoomIsOrderedByNameWithEverythingElse() throws {
        try addFreedoom("freedoom2.wad")
        try addFreedoom("freedoom1.wad")
        try addIWAD("DOOM2.WAD", sha1: "2222222222222222222222222222222222222222", family: .doom2)
        try addIWAD("zeta.wad", sha1: "3333333333333333333333333333333333333333", family: .doom2)

        XCTAssertEqual(try library.baseGames().map(\.displayName),
                       ["DOOM2", "Freedoom Phase 1", "Freedoom Phase 2", "zeta"])
        XCTAssertEqual(try library.fileGroups().first?.wads.map(\.filename),
                       ["DOOM2.WAD", "freedoom1.wad", "freedoom2.wad", "zeta.wad"])
    }

    // MARK: Files asks before a delete that takes saves

    /// Files deletes on one swipe. A base game's file takes its game and
    /// that game's saves with it, so the swipe asks first when there are
    /// saves to lose. That is every base game's rule, and Freedoom, the game
    /// most players have saves in, is under it since it became deletable.
    func testDeletingABaseGameWithSavesIsWhatFilesAsksAbout() throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        let phase2 = try addFreedoom("freedoom2.wad")
        let doom = try addIWAD("DOOM.WAD", sha1: "1111111111111111111111111111111111111111", family: .doom1)
        try writeSaves(3, for: try game(of: phase1))
        try writeSaves(1, for: try game(of: doom))

        XCTAssertEqual(FilesView.savesLost(deleting: [phase1], from: library),
                       [.init(game: "Freedoom Phase 1", saves: 3)])
        XCTAssertEqual(FilesView.savesLost(deleting: [phase2], from: library), [],
                       "nothing saved, nothing to ask: the delete goes ahead as it always has")
        XCTAssertEqual(FilesView.savesLost(deleting: [phase1, phase2, doom], from: library),
                       [.init(game: "Freedoom Phase 1", saves: 3), .init(game: "DOOM", saves: 1)])
    }

    /// A file another game loads is refused by the delete itself ("File in
    /// use"), saves untouched, so there is nothing to confirm.
    func testAFileInUseIsNotAskedAbout() throws {
        let phase2 = try addFreedoom("freedoom2.wad")
        try writeSaves(2, for: try game(of: phase2))
        try library.createGame(name: "Mine", baseID: phase2.id, fileIDs: [])

        XCTAssertEqual(FilesView.savesLost(deleting: [phase2], from: library), [])
        XCTAssertThrowsError(try library.deleteWAD(phase2))
        XCTAssertEqual(library.saveSlots(forKey: phase2.id).count, 2)
    }

    /// Until the player answers, nothing is deleted: `savesLost` only reads.
    func testAskingDeletesNothing() throws {
        let phase1 = try addFreedoom("freedoom1.wad")
        let saves = try writeSaves(2, for: try game(of: phase1))

        _ = FilesView.savesLost(deleting: [phase1], from: library)

        XCTAssertNotNil(try library.wad(id: phase1.id))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: saves.path).count, 2)

        XCTAssertEqual(FilesView.deleting([phase1], from: library, blocked: []), [], "confirmed: it deletes")
        XCTAssertNil(try library.wad(id: phase1.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: saves.path), "the saves go with the game")
    }

    func testTheConfirmationNamesTheGameAndCountsItsSaves() {
        let one = FilesView.confirmation(for: [.init(game: "Freedoom Phase 1", saves: 1)])
        XCTAssertEqual(one.title, "Delete Freedoom Phase 1?")
        XCTAssertEqual(one.message, "Its 1 save will be deleted too. This can't be undone.")

        let three = FilesView.confirmation(for: [.init(game: "Freedoom Phase 1", saves: 3)])
        XCTAssertEqual(three.message, "Its 3 saves will be deleted too. This can't be undone.")

        let both = FilesView.confirmation(for: [.init(game: "Freedoom Phase 1", saves: 3),
                                                .init(game: "DOOM", saves: 1)])
        XCTAssertEqual(both.title, "Delete 2 games?")
        XCTAssertEqual(both.message,
                       "Freedoom Phase 1 — 3 saves\nDOOM — 1 save\nTheir saves will be deleted too. This can't be undone.")
    }
}
