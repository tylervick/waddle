import SwiftData
import XCTest
@testable import Waddle

/// The models as they were stored before `Game.basePairingRaw` (issue #575),
/// under the same entity names, so a store written with them is the store of
/// a player updating from an older build.
private enum BeforeBasePairing {
    @Model
    final class WADFile {
        @Attribute(.unique) var id: UUID
        var filename: String
        var displayName: String
        var kindRaw: String
        var sha1: String
        var gameFamilyRaw: String
        var isBundled: Bool
        var importDate: Date
        var hasMaps: Bool = false

        init(id: UUID, filename: String, displayName: String, kindRaw: String, sha1: String,
             gameFamilyRaw: String, isBundled: Bool, importDate: Date, hasMaps: Bool) {
            self.id = id
            self.filename = filename
            self.displayName = displayName
            self.kindRaw = kindRaw
            self.sha1 = sha1
            self.gameFamilyRaw = gameFamilyRaw
            self.isBundled = isBundled
            self.importDate = importDate
            self.hasMaps = hasMaps
        }
    }

    @Model
    final class Game {
        @Attribute(.unique) var id: UUID
        var name: String
        var baseID: UUID?
        var fileIDs: [UUID]
        var complevel: String?
        var schemeOverrideRaw: String?
        var isHidden: Bool
        var lastPlayed: Date?
        var createdAt: Date
        var isBaseGame: Bool

        init(id: UUID, name: String, baseID: UUID?, fileIDs: [UUID]) {
            self.id = id
            self.name = name
            self.baseID = baseID
            self.fileIDs = fileIDs
            self.isHidden = false
            self.createdAt = .now
            self.isBaseGame = false
        }
    }
}

/// A library saved by a build without `Game.basePairingRaw` opens in this
/// one with every row intact, and its games read as "not recorded", which is
/// what `Pairing.switchesOffFreedoom` gives its cautious reading to.
@MainActor
final class BasePairingStoreMigrationTests: XCTestCase {
    func testAStoreFromBeforeTheFieldOpensWithItsGamesAndNoRecordedChoice() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("library.store")
        let gameID = UUID(), baseID = UUID(), mapID = UUID()

        do {
            let container = try ModelContainer(
                for: BeforeBasePairing.WADFile.self, BeforeBasePairing.Game.self,
                configurations: ModelConfiguration(url: url))
            let context = ModelContext(container)
            context.insert(BeforeBasePairing.WADFile(
                id: mapID, filename: "sigil.wad", displayName: "sigil", kindRaw: WADKind.pwad.rawValue,
                sha1: "s", gameFamilyRaw: GameFamily.doom1.rawValue, isBundled: false,
                importDate: .now, hasMaps: true))
            context.insert(BeforeBasePairing.Game(id: gameID, name: "sigil", baseID: baseID, fileIDs: [mapID]))
            try context.save()
        }

        let container = try ModelContainer(for: WADFile.self, Game.self,
                                           configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)
        let games = try context.fetch(FetchDescriptor<Game>())
        XCTAssertEqual(games.map(\.id), [gameID])
        XCTAssertEqual(games.first?.baseID, baseID)
        XCTAssertEqual(games.first?.fileIDs, [mapID])
        XCTAssertNil(games.first?.basePairingRaw)
        XCTAssertNil(games.first?.basePairing)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WADFile>()).map(\.id), [mapID])

        // And the new field is written and read back in the migrated store.
        games.first?.basePairing = .player
        try context.save()
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<Game>()).first?.basePairing, .player)
    }
}
