import SwiftData
import SwiftUI
import XCTest
@testable import Waddle

/// A game deleted while its art is on screen (issue #575's review, after
/// #574). The art views are keyed on the game's base, so a deletion restarts
/// their load, and the load must not read the game the store has let go of.
///
/// Over a store on disk, as the app's is. Measured 2026-11-29 on the iOS 27.0
/// simulator: with the guard in `WADArtwork.candidates` removed, the read of
/// the deleted game here did not trap, so the trap #574 met is not something
/// these tests can provoke. `testADeletedGameHasNoArtToLookFor` is what fails
/// without the guard; the on-screen test shows the path runs and ends.
@MainActor
final class ArtOfADeletedGameTests: XCTestCase {
    private var tmp: URL!
    private var service: LibraryService!
    private var window: UIWindow?

    override func setUp() async throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let container = try ModelContainer(
            for: WADFile.self, Game.self,
            configurations: ModelConfiguration(url: tmp.appendingPathComponent("library.store")))
        service = LibraryService(context: ModelContext(container),
                                 store: WADStore(directory: tmp.appendingPathComponent("WADs", isDirectory: true)))
        service.bundledContentDirectory = try FreedoomFixture.directory()
        try service.seedBundledContentIfNeeded()
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        // The store is closed before its file goes: SQLite reports a file
        // unlinked while open as a client bug.
        service = nil
        try? FileManager.default.removeItem(at: tmp)
    }

    /// A map set's game on Freedoom Phase 2: a base and a file to read.
    private func mapSetGame() throws -> Game {
        let map = try service.registerImported(filename: "sunlust.wad", sha1: UUID().uuidString,
                                               kind: WADKind.pwad.rawValue, family: GameFamily.doom2.rawValue,
                                               hasMaps: true)
        return try XCTUnwrap(try service.gamesUsing(fileID: map.id).first)
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testADeletedGameHasNoArtToLookFor() throws {
        let game = try mapSetGame()
        XCTAssertNotNil(WADArtwork.candidates(for: game, library: service))
        try service.deleteGame(game)
        XCTAssertTrue(game.isGone)
        XCTAssertNil(WADArtwork.candidates(for: game, library: service))
    }

    /// Both art views drawn, the tile's and the page's backdrop; the game is
    /// deleted under them and they are drawn again, which restarts their
    /// loads. Reaching the end is the assertion.
    func testDeletingAGameWhileItsArtIsOnScreenDoesNotReadIt() throws {
        let game = try mapSetGame()
        let library = try XCTUnwrap(service)
        final class Redraw: ObservableObject { @Published var count = 0 }
        let redraw = Redraw()
        struct Host: View {
            let game: Game
            let library: LibraryService
            @ObservedObject var redraw: Redraw
            var body: some View {
                VStack {
                    TitleArtView(game: game, library: library)
                    ArtBackdropView(game: game, library: library)
                    Text("\(redraw.count)")
                }
            }
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        self.window = window
        window.rootViewController = UIHostingController(
            rootView: Host(game: game, library: library, redraw: redraw))
        window.makeKeyAndVisible()
        spin(0.5)

        try service.deleteGame(game)
        XCTAssertTrue(game.isGone)
        // Drawn again with the game gone: the key changes, the load restarts.
        redraw.count += 1
        spin(0.5)
        redraw.count += 1
        spin(0.5)
    }
}
