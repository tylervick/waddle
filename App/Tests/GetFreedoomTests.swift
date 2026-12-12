import CryptoKit
import Foundation
import SwiftData
import XCTest
import ZIPFoundation
@testable import Waddle

/// The Get Freedoom tile (#552): when the shelf offers Freedoom, the pinned
/// release it downloads, and what the download leaves in the library.
/// Every download is answered by `StubURLProtocol`; nothing here touches
/// the network.
@MainActor
final class GetFreedoomTests: XCTestCase {
    var context: ModelContext!
    var library: LibraryService!
    var importer: ImportService!
    var notices: ImportNotices!
    var tmp: URL!
    var storeDir: URL!
    var downloadsDir: URL!
    var defaults: UserDefaults!
    var suiteName: String!

    override func setUpWithError() throws {
        StubURLProtocol.reset()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WADFile.self, Game.self, configurations: config)
        context = ModelContext(container)
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        storeDir = tmp.appendingPathComponent("WADs", isDirectory: true)
        downloadsDir = tmp.appendingPathComponent("LinkDownloads", isDirectory: true)
        let store = WADStore(directory: storeDir)
        library = LibraryService(context: context, store: store)
        suiteName = "GetFreedoomTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        library.defaults = defaults
        notices = ImportNotices()
        importer = ImportService(library: library, store: store, notices: notices,
                                 usage: UsageStore(directory: tmp.appendingPathComponent("Diagnostics",
                                                                                         isDirectory: true)))
    }

    override func tearDownWithError() throws {
        StubURLProtocol.reset()
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: Helpers

    private func linkImport() -> LinkImport {
        var downloader = LinkDownloader()
        downloader.directory = downloadsDir
        downloader.makeConfiguration = { StubURLProtocol.configuration() }
        return LinkImport(importer: importer, downloader: downloader, notices: notices)
    }

    private var link: String { FreedoomRelease.url.absoluteString }

    /// The tile's model on a stubbed downloader. `sha256` is the pin: the
    /// release's own by default, or the stand-in zip's.
    private func getFreedoom(sha256: String = FreedoomRelease.sha256,
                             link model: LinkImport? = nil) -> GetFreedoom {
        GetFreedoom(link: model ?? linkImport(), library: library, url: FreedoomRelease.url, sha256: sha256)
    }

    /// Taps **Get** and waits for the download to end.
    private func get(_ model: GetFreedoom) async {
        let finished = expectation(description: "the download ended")
        XCTAssertTrue(model.get { finished.fulfill() }, "Get did not start")
        await fulfillment(of: [finished], timeout: 30)
    }

    private func storedFiles() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: storeDir.path)) ?? []
    }

    private func downloadedFiles() -> [String] {
        guard let walker = FileManager.default.enumerator(at: downloadsDir,
                                                          includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }
        return walker.compactMap { item -> String? in
            guard let url = item as? URL,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else { return nil }
            return url.lastPathComponent
        }
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func shipWithoutFreedoom() throws {
        let empty = tmp.appendingPathComponent("NoBundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        library.bundledContentDirectory = empty
    }

    /// The real Freedoom 0.13.0 WADs: the subject is those exact bytes
    /// (their hashes are the rule's and the catalog's), which
    /// `FreedoomFixture`'s stand-ins cannot match.
    private func shippedFreedoom(_ filename: String) throws -> Data {
        try Data(contentsOf: FreedoomFixture.shippedRelease.appendingPathComponent(filename),
                 options: .mappedIfSafe)
    }

    /// A zip laid out as the release is: the WADs in a `freedoom-0.13.0/`
    /// folder beside documents the import ignores.
    private func freedoomLikeZip() throws -> Data {
        try zip([
            ("freedoom-0.13.0/COPYING.txt", Data("BSD".utf8)),
            ("freedoom-0.13.0/freedoom1.wad", try shippedFreedoom("freedoom1.wad")),
            ("freedoom-0.13.0/freedoom2.wad", try shippedFreedoom("freedoom2.wad")),
        ])
    }

    private func zip(_ members: [(String, Data)]) throws -> Data {
        let zipURL = tmp.appendingPathComponent(UUID().uuidString + ".zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        for (path, data) in members {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count),
                                 provider: { pos, size in data.subdata(in: Int(pos)..<Int(pos) + size) })
        }
        let data = try Data(contentsOf: zipURL)
        try FileManager.default.removeItem(at: zipURL)
        return data
    }

    private func serve(_ body: Data, type: String = "application/zip") {
        StubURLProtocol.set(.respond(status: 200, headers: ["Content-Type": type], body: body), for: link)
    }

    /// A library row with Freedoom's hash for `file`, present or not.
    private func row(_ file: String) -> WADFile {
        WADFile(filename: file, displayName: file, kindRaw: WADKind.iwad.rawValue,
                sha1: LibraryService.shippedFreedoomSHA1[file]!,
                gameFamilyRaw: GameFamily.doom2.rawValue, isBundled: false, hasMaps: true)
    }

    // MARK: The release

    /// Spelled out, not read back: the link is the release the owner chose
    /// (#502), and the hash is the one its signed `freedoom-0.13.0-CHECKSUM`
    /// lists for the zip.
    func testTheReleaseIsThePinnedFreedoom0130Zip() {
        XCTAssertEqual(FreedoomRelease.url.absoluteString,
                       "https://github.com/freedoom/freedoom/releases/download/v0.13.0/freedoom-0.13.0.zip")
        XCTAssertEqual(FreedoomRelease.sha256,
                       "3f9b264f3e3ce503b4fb7f6bdcb1f419d93c7b546f4df3e874dd878db9688f59")
        XCTAssertEqual(FreedoomRelease.byteCount, 24_143_781)
    }

    /// The size the tile shows before the tap comes from `byteCount`, in
    /// `ByteCountFormatter`'s file style, not from hard-coded text.
    func testTheTileShowsTheSizeFromTheByteCount() {
        XCTAssertEqual(FreedoomRelease.sizeText,
                       ByteCountFormatter.string(fromByteCount: FreedoomRelease.byteCount, countStyle: .file))
        XCTAssertEqual(FreedoomRelease.sizeText, "24.1 MB")
    }

    /// The rule's hashes are the ones the app has always bundled, and the
    /// catalog titles both.
    func testTheReleasesWADsAreTheBundledFreedoom() {
        XCTAssertEqual(FreedoomRelease.wadSHA1s, Set(LibraryService.shippedFreedoomSHA1.values))
        XCTAssertEqual(Set(FreedoomRelease.wadSHA1s.compactMap(IWADCatalog.title(forSHA1:))),
                       ["Freedoom Phase 1", "Freedoom Phase 2"])
    }

    // MARK: When the tile shows

    func testOfferedWhenTheLibraryHasNoFreedoomAtAll() {
        XCTAssertTrue(Shelf.offersFreedoom(files: []) { _ in true })
    }

    func testNotOfferedWhenBothArePresent() {
        XCTAssertFalse(Shelf.offersFreedoom(files: [row("freedoom1.wad"), row("freedoom2.wad")]) { _ in true })
    }

    /// One of the two deleted in Files, which takes its row with it. Since
    /// #505 Freedoom is deletable like any file, and the tile is its way
    /// back (owner's decision, 2026-11-28), so it is offered for either one.
    /// Until #505 this was "deliberate, nothing is offered"
    /// (`testNotOfferedWhenOneIsPresent`), when only a downloaded Freedoom
    /// could be deleted at all.
    func testOfferedWhenOneOfTheTwoIsNotInTheLibrary() {
        XCTAssertTrue(Shelf.offersFreedoom(files: [row("freedoom1.wad")]) { _ in true })
        XCTAssertTrue(Shelf.offersFreedoom(files: [row("freedoom2.wad")]) { _ in true })
        XCTAssertFalse(Shelf.offersFreedoom(files: [row("freedoom1.wad")], isPresent: { _ in true }, tileHidden: true),
                       "a player who wants only one phase hides the tile")
    }

    /// Two rows of one phase (an install from before rows carried hashes,
    /// which also imported its own copy) are not both phases.
    func testTwoRowsOfOnePhaseAreNotBothPhases() {
        XCTAssertTrue(Shelf.offersFreedoom(files: [row("freedoom1.wad"), row("freedoom1.wad")]) { _ in true })
    }

    /// One row present, the other still in the library without its file
    /// (#562: half an install copied out of the bundle before #505, or a copy
    /// deleted in the Files app). That row's tile cannot play and the row
    /// cannot be deleted, so the tile offers the download that restores it.
    func testOfferedWhenOneRowHasLostItsFile() {
        let one = row("freedoom1.wad")
        let other = row("freedoom2.wad")
        XCTAssertTrue(Shelf.offersFreedoom(files: [one, other]) { $0 === one })
        XCTAssertTrue(Shelf.offersFreedoom(files: [one, other]) { $0 === other })
    }

    /// Rows whose files have gone (released from a bundle that no longer
    /// ships them) do not count: Freedoom is offered, and the download
    /// repairs the rows (`testTheDownloadRestoresReleasedRowsUnderTheirIDs`).
    func testOfferedWhenTheRowsAreThereButTheirFilesAreNot() {
        XCTAssertTrue(Shelf.offersFreedoom(files: [row("freedoom1.wad"), row("freedoom2.wad")]) { _ in false })
    }

    /// Other files, the player's own games, do not stop the offer.
    func testOfferedBesideThePlayersOwnGames() {
        let doom2 = WADFile(filename: "DOOM2.WAD", displayName: "DOOM II", kindRaw: WADKind.iwad.rawValue,
                            sha1: "7ec7652fcfce8ddc6e801839291f0e28ef1f5ae7",
                            gameFamilyRaw: GameFamily.doom2.rawValue, isBundled: false, hasMaps: true)
        XCTAssertTrue(Shelf.offersFreedoom(files: [doom2]) { _ in true })
    }

    /// Through the library, while Freedoom is bundled, as it is today:
    /// never offered.
    func testNotOfferedWhileFreedoomIsBundled() throws {
        library.bundledContentDirectory = FreedoomFixture.shippedRelease
        try library.seedBundledContentIfNeeded()
        XCTAssertEqual(try library.allWADs().count, 2, "the test host should bundle both Freedoom WADs")
        XCTAssertFalse(try library.offersFreedoom())
    }

    /// A Freedoom the player removed from the shelf is still there: Hidden
    /// Games brings it back, so the tile does not offer a second copy.
    func testNotOfferedWhenFreedoomIsHiddenFromTheShelf() throws {
        library.bundledContentDirectory = FreedoomFixture.shippedRelease
        try library.seedBundledContentIfNeeded()
        for game in try library.games() { try library.hide(game) }
        XCTAssertTrue(try library.shelfGames().isEmpty)
        XCTAssertFalse(try library.offersFreedoom())
    }

    /// An existing install after #505: its bundled rows are released,
    /// their files gone. Offered.
    func testOfferedWhenBundledRowsAreReleased() throws {
        library.bundledContentDirectory = FreedoomFixture.shippedRelease
        try library.seedBundledContentIfNeeded()
        try shipWithoutFreedoom()
        try library.seedBundledContentIfNeeded()
        XCTAssertEqual(try library.allWADs().count, 2, "released rows stay in the library")
        XCTAssertTrue(try library.offersFreedoom())
    }

    /// A new install after #505: nothing is registered. Offered.
    func testOfferedOnANewInstallWithoutTheBundle() throws {
        try shipWithoutFreedoom()
        try library.seedBundledContentIfNeeded()
        XCTAssertTrue(try library.offersFreedoom())
    }

    /// A player who deleted both imported copies gets the tile back.
    func testOfferedAgainOnceBothImportedCopiesAreDeleted() async throws {
        try shipWithoutFreedoom()
        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))
        XCTAssertFalse(try library.offersFreedoom())

        for wad in try library.allWADs() { try library.deleteWAD(wad) }
        XCTAssertTrue(try library.offersFreedoom())
    }

    // MARK: The pin

    /// The pin accepts exactly its bytes: the right zip imports, and the
    /// same zip with one byte of its WAD flipped is refused, says why, and
    /// leaves the library and the disk as they were. The flipped zip is
    /// still a valid zip of a valid WAD (the byte pads a lump's name), and
    /// imports when nothing is pinned, so only the pin refuses it.
    func testThePinAcceptsTheRightBytesAndRefusesOneFlippedByte() async throws {
        let wad = makeWAD(magic: "PWAD", lumps: ["MAP01", "THINGS"])
        var flippedWAD = wad
        flippedWAD[flippedWAD.count - 1] ^= 0x01   // the padding after "THINGS"
        let good = try zip([("pinned/pinned.wad", wad)])
        let flipped = try zip([("pinned/pinned.wad", flippedWAD)])
        XCTAssertNotEqual(good, flipped)

        serve(flipped)
        let refused = getFreedoom(sha256: Self.sha256(good))
        await get(refused)
        XCTAssertEqual(refused.state, .offered(failure: "File didn't match"))
        XCTAssertEqual(notices.current, GetFreedoom.bannerMessage(for: .checksumMismatch))
        XCTAssertTrue(try library.allWADs().isEmpty, "a mismatched file reached the library")
        XCTAssertEqual(storedFiles(), [])
        XCTAssertEqual(downloadedFiles(), [], "the refused download was left on disk")

        serve(good)
        let accepted = getFreedoom(sha256: Self.sha256(good))
        await get(accepted)
        XCTAssertEqual(accepted.state, .offered(failure: nil))
        XCTAssertEqual(try library.allWADs().count, 1)

        // Unpinned, the flipped bytes are an ordinary valid WAD.
        let other = "https://files.example/unpinned.zip"
        StubURLProtocol.set(.respond(status: 200, headers: ["Content-Type": "application/zip"],
                                     body: flipped), for: other)
        let unpinned = await linkImport().run(URL(string: other)!)
        XCTAssertEqual(unpinned?.imported.count, 1, "the flipped zip is a good one, unpinned")
    }

    /// The tile pins the release's own hash: a body that is not the release
    /// is refused even when it is a perfectly good Freedoom zip.
    func testTheTilePinsTheReleasesHash() async throws {
        serve(try freedoomLikeZip())
        let model = getFreedoom()
        await get(model)
        XCTAssertEqual(model.link.lastFailure, .checksumMismatch)
        XCTAssertTrue(try library.allWADs().isEmpty)
    }

    // MARK: Failures

    /// Offline and a server error each leave the library and the disk as
    /// they were, keep the tile offering with a short reason, and put the
    /// full reason in the banner.
    func testOfflineAndA503LeaveTheLibraryUnchanged() async throws {
        let model = getFreedoom()
        StubURLProtocol.set(.fail(URLError(.notConnectedToInternet)), for: link)
        await get(model)
        XCTAssertEqual(model.state, .offered(failure: "You're offline"))
        XCTAssertEqual(notices.current, GetFreedoom.bannerMessage(for: .offline))

        StubURLProtocol.set(.respond(status: 503, headers: ["Content-Type": "text/html"],
                                     body: Data("<html>busy</html>".utf8)), for: link)
        await get(model)
        XCTAssertEqual(model.state, .offered(failure: "Download failed"))
        XCTAssertEqual(notices.current, GetFreedoom.bannerMessage(for: .httpStatus(503)))

        XCTAssertTrue(try library.allWADs().isEmpty)
        XCTAssertEqual(storedFiles(), [])
        XCTAssertEqual(downloadedFiles(), [])
        XCTAssertEqual(StubURLProtocol.requestedURLs, [link, link], "each tap is one request, and only a tap")
    }

    /// A cancel goes back to **Get** with nothing said and nothing left.
    func testCancelGoesBackToGetSilentlyWithNothingOnDisk() async throws {
        StubURLProtocol.set(.stall(headers: ["Content-Type": "application/zip",
                                             "Content-Length": "\(FreedoomRelease.byteCount)"],
                                   firstChunk: Data(repeating: 0x50, count: 4096)), for: link)
        let model = getFreedoom()
        let finished = expectation(description: "the download ended")
        XCTAssertTrue(model.get { finished.fulfill() })
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if case .downloading(let received, _) = model.state, received > 0 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard case .downloading(let received, let expected) = model.state else {
            return XCTFail("never showed progress: \(model.state)")
        }
        XCTAssertEqual(received, 4096)
        XCTAssertEqual(expected, FreedoomRelease.byteCount)

        model.cancel()
        await fulfillment(of: [finished], timeout: 10)
        XCTAssertEqual(model.state, .offered(failure: nil))
        XCTAssertNil(notices.current, "a cancel says nothing")
        // #555's Cancel ends the queue at once; the cancelled download
        // removes its partial file as it winds down, a moment later.
        let cleared = Date().addingTimeInterval(10)
        while !downloadedFiles().isEmpty, Date() < cleared {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(downloadedFiles(), [], "the cancelled download was left on disk")
        XCTAssertTrue(try library.allWADs().isEmpty)
    }

    /// One link download at a time: a pasted link's download blocks
    /// **Get**, and the tile's blocks a pasted link.
    func testOneLinkDownloadAtATime() async throws {
        let pasted = "https://files.example/big.wad"
        StubURLProtocol.set(.stall(headers: ["Content-Type": "application/octet-stream"],
                                   firstChunk: Data(repeating: 0x50, count: 16)), for: pasted)
        StubURLProtocol.set(.stall(headers: ["Content-Type": "application/zip"],
                                   firstChunk: Data(repeating: 0x50, count: 16)), for: link)
        let shared = linkImport()
        let model = getFreedoom(link: shared)

        let pastedEnded = expectation(description: "the pasted download ended")
        XCTAssertTrue(shared.start(pasted) { pastedEnded.fulfill() })
        XCTAssertTrue(model.isBlocked)
        XCTAssertEqual(model.state, .offered(failure: nil), "the pasted link's progress is not the tile's")
        XCTAssertFalse(model.get(), "Get started beside a pasted link's download")
        model.cancel()
        XCTAssertTrue(shared.isBusy, "the tile's Cancel stopped someone else's download")
        shared.cancel()
        await fulfillment(of: [pastedEnded], timeout: 10)

        let tileEnded = expectation(description: "the tile's download ended")
        XCTAssertTrue(model.get { tileEnded.fulfill() })
        XCTAssertFalse(model.isBlocked)
        XCTAssertFalse(shared.start(pasted), "a pasted link started beside the tile's download")
        model.cancel()
        await fulfillment(of: [tileEnded], timeout: 10)
    }

    /// #567: with a link's download running, a game that needs Freedoom is
    /// not offered a **Get** that could start nothing. The player is told
    /// that it waits, in the tile's words; and an offer already up when the
    /// link's download began turns into the same notice when accepted,
    /// instead of closing as if the tap had worked. Once the queue is free
    /// the offer is made, and accepting it starts the download.
    func testAGameNeedingFreedoomIsToldToWaitWhileALinkDownloads() async throws {
        try hideThenRelease([])
        library.hideGetFreedoom()
        let phase1 = try XCTUnwrap(try library.games().first { $0.name == "Freedoom Phase 1" })
        let pasted = "https://files.example/big.wad"
        StubURLProtocol.set(.stall(headers: ["Content-Type": "application/octet-stream"],
                                   firstChunk: Data(repeating: 0x50, count: 16)), for: pasted)
        StubURLProtocol.set(.stall(headers: ["Content-Type": "application/zip"],
                                   firstChunk: Data(repeating: 0x50, count: 16)), for: link)
        let shared = linkImport()
        let model = getFreedoom(link: shared)

        // The offer is up, and then a link's download starts under it.
        model.prompt(for: phase1)
        XCTAssertEqual(model.prompt, .offer(phase1))
        let pastedEnded = expectation(description: "the pasted download ended")
        XCTAssertTrue(shared.start(pasted) { pastedEnded.fulfill() })
        XCTAssertFalse(model.acceptOffer(), "Get started beside a pasted link's download")
        XCTAssertEqual(model.prompt, .waiting(phase1), "accepting the offer did nothing, and said nothing")
        XCTAssertTrue(library.isGetFreedoomHidden, "the tile came back for a download that did not start")
        // The offer's alert closes a moment after Get has run. That closes
        // the offer, which is already gone, and not the notice in its place
        // (review of pull request 656: it did, and Get again said nothing).
        model.offerClosed()
        XCTAssertEqual(model.prompt, .waiting(phase1), "the offer closing took the notice with it")
        model.noticeClosed()
        XCTAssertNil(model.prompt)

        // A try at the game now is answered with the wait, not the offer.
        model.prompt(for: phase1)
        XCTAssertEqual(model.prompt, .waiting(phase1), "Get was offered while it could start nothing")
        XCTAssertFalse(model.acceptOffer(), "the wait is not an offer to accept")
        XCTAssertEqual(model.prompt, .waiting(phase1))
        XCTAssertEqual(GetFreedoom.waitingMessage(for: phase1),
                       "Freedoom Phase 1 needs Freedoom, which is not on this device. Getting it waits for the download from a link to finish.")
        XCTAssertEqual(shared.current?.absoluteString, pasted, "the link's download was disturbed")
        XCTAssertFalse(StubURLProtocol.requestedURLs.contains(link), "Freedoom was fetched beside the link")
        model.noticeClosed()
        XCTAssertNil(model.prompt)

        shared.cancel()
        await fulfillment(of: [pastedEnded], timeout: 10)

        // The queue is free: the offer, and Get starts the tile's download.
        model.prompt(for: phase1)
        XCTAssertEqual(model.prompt, .offer(phase1))
        model.noticeClosed()
        XCTAssertEqual(model.prompt, .offer(phase1), "the notice closing took the offer with it")
        model.offerClosed()
        XCTAssertNil(model.prompt, "Cancel left the offer up")
        model.prompt(for: phase1)
        let tileEnded = expectation(description: "the tile's download ended")
        XCTAssertTrue(model.acceptOffer { tileEnded.fulfill() }, "Get did not start on a free queue")
        XCTAssertNil(model.prompt)
        XCTAssertTrue(model.ownsDownload)
        XCTAssertFalse(library.isGetFreedoomHidden, "the download has no tile to show it")
        // While it runs there is nothing more to offer.
        model.prompt(for: phase1)
        XCTAssertNil(model.prompt)
        model.cancel()
        await fulfillment(of: [tileEnded], timeout: 10)
    }

    /// A link dropped while the tile downloads waits in #555's queue
    /// behind it, never beside it; the tile's Cancel is the queue's, so it
    /// drops that link too, and the dropped link is never fetched.
    func testADroppedLinkQueuesBehindTheTileAndItsCancelIsTheQueues() async throws {
        let dropped = URL(string: "https://files.example/dropped.wad")!
        StubURLProtocol.set(.stall(headers: ["Content-Type": "application/zip"],
                                   firstChunk: Data(repeating: 0x50, count: 16)), for: link)
        let shared = linkImport()
        let model = getFreedoom(link: shared)
        let tileEnded = expectation(description: "the tile's download ended")
        XCTAssertTrue(model.get { tileEnded.fulfill() })
        shared.enqueue([dropped])
        XCTAssertEqual(shared.current, FreedoomRelease.url, "the dropped link started beside the tile's")
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if case .downloading = model.state, shared.position != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(shared.position, LinkImport.Position(index: 1, count: 2))
        XCTAssertEqual(shared.current, FreedoomRelease.url)

        model.cancel()
        await fulfillment(of: [tileEnded], timeout: 10)
        XCTAssertFalse(shared.isBusy)
        XCTAssertEqual(model.state, .offered(failure: nil))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(StubURLProtocol.requestedURLs.contains(dropped.absoluteString))
    }

    /// A link dropped while the tile downloads makes the batch one told as
    /// a whole; the tile's checksum failure keeps its own words in it, and
    /// never names the release a link the player followed.
    func testATileFailureKeepsItsWordsInADropsBatch() async throws {
        var flipped = makeWAD(magic: "PWAD", lumps: ["MAP01", "THINGS"])
        flipped[flipped.count - 1] ^= 0x01
        serve(try zip([("pinned/pinned.wad", flipped)]))
        let dropped = "https://files.example/dropped.wad"
        StubURLProtocol.set(.respond(status: 200, headers: ["Content-Type": "application/octet-stream"],
                                     body: makeWAD(magic: "PWAD", lumps: ["MAP01", "THINGS"])), for: dropped)
        let shared = linkImport()
        let model = getFreedoom(sha256: Self.sha256(Data("not the zip".utf8)), link: shared)
        let queueEnded = expectation(description: "the queue emptied")
        XCTAssertTrue(model.get())
        shared.enqueue([URL(string: dropped)!]) { queueEnded.fulfill() }
        await fulfillment(of: [queueEnded], timeout: 30)

        let notice = try XCTUnwrap(notices.current)
        XCTAssertTrue(notice.contains(GetFreedoom.bannerMessage(for: .checksumMismatch)), notice)
        XCTAssertFalse(notice.localizedCaseInsensitiveContains("link"), notice)
        XCTAssertFalse(notice.contains("freedoom-0.13.0.zip"), notice)
        XCTAssertEqual(model.state, .offered(failure: "File didn't match"))
    }

    /// The release's own link pasted into From a Link… is an ordinary,
    /// unpinned download: the tile does not show it as its own, Get waits
    /// for it, and the tile's Cancel and Hide leave it alone. Once the games
    /// arrive, Freedoom is there, so the tile simply goes.
    func testAPastedReleaseLinkIsAnOrdinaryLinkDownload() async throws {
        try shipWithoutFreedoom()
        StubURLProtocol.set(.stall(headers: ["Content-Type": "application/zip"],
                                   firstChunk: Data(repeating: 0x50, count: 16)), for: link)
        let shared = linkImport()
        let model = getFreedoom(link: shared)
        let pastedEnded = expectation(description: "the pasted download ended")
        XCTAssertTrue(shared.start(link) { pastedEnded.fulfill() })
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if case .downloading(let received, _) = shared.phase, received > 0 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(shared.current, FreedoomRelease.url)
        XCTAssertFalse(model.ownsDownload)
        XCTAssertTrue(model.isBlocked)
        XCTAssertEqual(model.state, .offered(failure: nil), "the tile showed a pasted download as its own")
        model.cancel()
        XCTAssertTrue(shared.isBusy, "the tile's Cancel stopped a pasted download")
        shared.cancel()
        await fulfillment(of: [pastedEnded], timeout: 10)

        serve(try freedoomLikeZip())
        let arrived = expectation(description: "the pasted download arrived")
        XCTAssertTrue(shared.start(link) { arrived.fulfill() })
        await fulfillment(of: [arrived], timeout: 30)
        XCTAssertEqual(Set(try library.shelfGames().map(\.name)), ["Freedoom Phase 1", "Freedoom Phase 2"])
        XCTAssertFalse(try library.offersFreedoom(), "Freedoom is here, so the tile goes")
    }

    // MARK: Success

    /// With nothing bundled (a build after #505), the release's zip brings
    /// both games to the shelf under their names, each with its base game,
    /// and the tile goes. Phase 1 keeps the name the UI tests' identifier
    /// is built from.
    func testADownloadedFreedoomArrivesAsBothTitledGames() async throws {
        try shipWithoutFreedoom()
        try library.seedBundledContentIfNeeded()
        let zip = try freedoomLikeZip()
        serve(zip)
        let model = getFreedoom(sha256: Self.sha256(zip))
        await get(model)

        XCTAssertNil(model.link.lastFailure)
        XCTAssertEqual(model.state, .offered(failure: nil))
        let byFile = Dictionary(uniqueKeysWithValues: try library.allWADs().map { ($0.filename, $0) })
        XCTAssertEqual(byFile["freedoom1.wad"]?.displayName, "Freedoom Phase 1")
        XCTAssertEqual(byFile["freedoom2.wad"]?.displayName, "Freedoom Phase 2")
        let games = try library.shelfGames()
        XCTAssertTrue(games.allSatisfy(\.isBaseGame))
        XCTAssertEqual(Set(games.map(\.name)), ["Freedoom Phase 1", "Freedoom Phase 2"])
        XCTAssertFalse(try library.offersFreedoom(), "the tile stayed after Freedoom arrived")
        XCTAssertEqual(notices.current, "Added freedoom1, freedoom2", "the ordinary import banner")
    }

    /// A failure's reason clears once a download arrives.
    func testASuccessClearsTheLastFailure() async throws {
        try shipWithoutFreedoom()
        let zip = try freedoomLikeZip()
        let model = getFreedoom(sha256: Self.sha256(zip))
        StubURLProtocol.set(.fail(URLError(.notConnectedToInternet)), for: link)
        await get(model)
        XCTAssertEqual(model.state, .offered(failure: "You're offline"))

        serve(zip)
        await get(model)
        XCTAssertEqual(model.state, .offered(failure: nil))
    }

    /// An install seeded with bundled rows, then the bundle emptied (#503):
    /// the download restores the rows under their old ids, so each game
    /// keeps its saves.
    func testTheDownloadRestoresReleasedRowsUnderTheirIDs() async throws {
        library.bundledContentDirectory = FreedoomFixture.shippedRelease
        try library.seedBundledContentIfNeeded()
        let before = Dictionary(uniqueKeysWithValues: try library.allWADs().map { ($0.sha1, $0.id) })
        let phase1 = try XCTUnwrap(before[LibraryService.shippedFreedoomSHA1["freedoom1.wad"]!])
        let saves = LibraryService.savesDirectory(forGameID: phase1)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: saves) }
        try Data("save".utf8).write(to: saves.appendingPathComponent("woofsav0.dsg"))

        try shipWithoutFreedoom()
        try library.seedBundledContentIfNeeded()
        XCTAssertTrue(try library.offersFreedoom())

        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))

        let after = Dictionary(uniqueKeysWithValues: try library.allWADs().map { ($0.sha1, $0.id) })
        XCTAssertEqual(after, before, "a row was re-created under a fresh id")
        XCTAssertEqual(Set(try library.games().map(\.id)), Set(before.values))
        XCTAssertEqual(try library.game(id: phase1)?.name, "Freedoom Phase 1")
        XCTAssertEqual(library.saveSlots(forKey: phase1).map(\.id), ["woofsav0.dsg"])
        for wad in try library.allWADs() { XCTAssertEqual(library.fileStatus(for: wad), .imported) }
        XCTAssertFalse(try library.offersFreedoom())
    }

    // MARK: Half an install copied out of the bundle (#562)

    /// Copies the bundled Freedoom into the store as a launch does, with
    /// room for `files` of the two only, then empties the bundle (#505).
    private func copyThenRelease(roomFor files: Int) async throws {
        library.bundledContentDirectory = FreedoomFixture.shippedRelease
        let asked = AskCounter()
        library.availableCapacity = { _ in asked.next() < files ? 1 << 40 : 0 }
        try library.seedBundledContentIfNeeded()
        await library.copyBundledFreedoomIntoLibrary()
        try shipWithoutFreedoom()
        try library.seedBundledContentIfNeeded()
    }

    private func wad(_ file: String) throws -> WADFile {
        try XCTUnwrap(try library.allWADs().first { $0.sha1 == LibraryService.shippedFreedoomSHA1[file] }, file)
    }

    /// Phase 1 copied, Phase 2 not, then the bundle goes: Phase 2's row has
    /// no file. The tile is offered, and its download brings Phase 2 back
    /// under its own id with its saves, leaves Phase 1 as it was (still
    /// hidden by the player), and adds no row.
    func testAHalfCopiedInstallIsOfferedAndTheDownloadRestoresTheMissingPhase() async throws {
        library.bundledContentDirectory = FreedoomFixture.shippedRelease
        try library.seedBundledContentIfNeeded()
        let phase1 = try wad("freedoom1.wad"), phase2 = try wad("freedoom2.wad")
        try library.hide(try XCTUnwrap(try library.game(id: phase1.id)))
        let saves = LibraryService.savesDirectory(forGameID: phase2.id)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: saves) }
        try Data("save".utf8).write(to: saves.appendingPathComponent("woofsav0.dsg"))

        try await copyThenRelease(roomFor: 1)
        XCTAssertNotEqual(library.fileStatus(for: phase1), .missing, "precondition: Phase 1 copied")
        XCTAssertEqual(library.fileStatus(for: phase2), .missing, "precondition: Phase 2 released")
        XCTAssertTrue(try library.offersFreedoom(), "a Freedoom row with no file must be offered back")
        let phase1File = phase1.filename

        let zip = try freedoomLikeZip()
        serve(zip)
        let model = getFreedoom(sha256: Self.sha256(zip))
        let heard = Heard()
        model.announce = { heard.lines.append($0) }
        await get(model)

        XCTAssertEqual(heard.lines.last, "Freedoom added: Freedoom Phase 2.", "only what came back is announced")
        XCTAssertEqual(Set(try library.allWADs().map(\.id)), [phase1.id, phase2.id], "no row added or replaced")
        XCTAssertNotEqual(library.fileStatus(for: phase2), .missing)
        XCTAssertEqual(library.saveSlots(forKey: phase2.id).map(\.id), ["woofsav0.dsg"])
        XCTAssertFalse(try XCTUnwrap(try library.game(id: phase2.id)).isHidden)
        XCTAssertEqual(phase1.filename, phase1File, "Phase 1 was there already and is left alone")
        XCTAssertTrue(try XCTUnwrap(try library.game(id: phase1.id)).isHidden,
                      "a game the player hid, whose file never went, stays hidden")
        XCTAssertFalse(try library.offersFreedoom())
    }

    /// A copy deleted in the Files app once the bundle no longer carries
    /// it: its row stays, without its file, and the tile is the in-app way
    /// to get the file back under that row, saves and all. (The row could
    /// also be deleted now, as any import's can, but that loses its saves.)
    func testACopyDeletedInTheFilesAppAfterTheBundleIsGoneIsOfferedAndRestored() async throws {
        try await copyThenRelease(roomFor: 2)
        let phase1 = try wad("freedoom1.wad")
        XCTAssertFalse(try library.offersFreedoom(), "precondition: both copied")
        try FileManager.default.removeItem(at: library.fileURL(for: phase1))
        XCTAssertTrue(try library.offersFreedoom())

        let zip = try freedoomLikeZip()
        serve(zip)
        let model = getFreedoom(sha256: Self.sha256(zip))
        let heard = Heard()
        model.announce = { heard.lines.append($0) }
        await get(model)

        XCTAssertEqual(heard.lines.last, "Freedoom added: Freedoom Phase 1.",
                       "Phase 2, on the shelf all along, did not arrive and is not announced")

        XCTAssertEqual(try wad("freedoom1.wad").id, phase1.id)
        XCTAssertNotEqual(library.fileStatus(for: phase1), .missing)
        XCTAssertEqual(try library.allWADs().count, 2)
        XCTAssertFalse(try library.offersFreedoom())
    }

    /// The zip arrives, but the missing file cannot be stored (here, the
    /// store refuses writes, as a full disk would). The file already there
    /// is a duplicate, which is no success: the tile shows a failure, VoiceOver
    /// hears it, and the tile stays for the next tap.
    func testAHalfCopiedInstallWhoseMissingFileCannotBeStoredShowsAFailure() async throws {
        try await copyThenRelease(roomFor: 1)
        let phase2 = try wad("freedoom2.wad")
        XCTAssertEqual(library.fileStatus(for: phase2), .missing, "precondition")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: storeDir.path)
        addTeardownBlock { [storeDir] in
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: storeDir!.path)
        }

        let zip = try freedoomLikeZip()
        serve(zip)
        let model = getFreedoom(sha256: Self.sha256(zip))
        let heard = Heard()
        model.announce = { heard.lines.append($0) }
        await get(model)

        XCTAssertEqual(library.fileStatus(for: phase2), .missing, "precondition: the store refused it")
        XCTAssertEqual(model.state, .offered(failure: "Couldn't add it"))
        XCTAssertEqual(heard.lines.last, "Freedoom could not be added.")
        XCTAssertTrue(try library.offersFreedoom())
    }

    /// Two rows with one Freedoom hash (an install from before rows carried
    /// real hashes, where the player also imported the same file): one
    /// present, one released without its file. The download restores the
    /// missing one, not "already in your library" against the other.
    func testWithTwoRowsOfOneHashTheDownloadRestoresTheMissingOne() async throws {
        try shipWithoutFreedoom()
        let sha1 = LibraryService.shippedFreedoomSHA1["freedoom2.wad"]!
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        try shippedFreedoom("freedoom2.wad").write(to: storeDir.appendingPathComponent("freedoom2.wad"))
        let present = try library.registerImported(filename: "freedoom2.wad", sha1: sha1,
                                                   kind: WADKind.iwad.rawValue, family: GameFamily.doom2.rawValue)
        let missing = try library.registerImported(filename: "freedoom2-old.wad", sha1: sha1,
                                                   kind: WADKind.iwad.rawValue, family: GameFamily.doom2.rawValue)
        XCTAssertEqual(library.fileStatus(for: missing), .missing, "precondition")
        XCTAssertTrue(try library.offersFreedoom())

        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))

        XCTAssertNotEqual(library.fileStatus(for: missing), .missing, "the missing row must be the one restored")
        XCTAssertEqual(library.fileStatus(for: present), .imported)
        XCTAssertNotEqual(missing.filename, present.filename)
        XCTAssertFalse(try library.offersFreedoom())
    }

    // MARK: A Freedoom the player hid

    /// Seeds the bundled rows, hides `hidden` of the two games, then empties
    /// the bundle: the state #505 leaves a player who had hidden Freedoom.
    private func hideThenRelease(_ hidden: Set<String>) throws {
        library.bundledContentDirectory = FreedoomFixture.shippedRelease
        try library.seedBundledContentIfNeeded()
        for game in try library.games() where hidden.contains(game.name) { try library.hide(game) }
        try shipWithoutFreedoom()
        try library.seedBundledContentIfNeeded()
    }

    /// Hidden and released: no Freedoom file is there, so the tile offers
    /// it; hiding never decides the offer. Get then brings both games back
    /// to the shelf, rather than restoring them hidden, which would take
    /// the tile away and add nothing.
    func testAHiddenFreedoomWhoseRowsAreReleasedIsOfferedAndGetPutsItBackOnTheShelf() async throws {
        try hideThenRelease(["Freedoom Phase 1", "Freedoom Phase 2"])
        XCTAssertTrue(try library.shelfGames().isEmpty)
        XCTAssertTrue(try library.offersFreedoom(), "a hidden row whose file is gone took the offer away")

        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))

        XCTAssertEqual(Set(try library.shelfGames().map(\.name)), ["Freedoom Phase 1", "Freedoom Phase 2"])
        XCTAssertEqual(try library.hiddenGames().map(\.name), [])
        XCTAssertFalse(try library.offersFreedoom())
    }

    /// One hidden, both released: offered, and both arrive on the shelf.
    func testOneHiddenGameComesBackWithTheOtherAfterGet() async throws {
        try hideThenRelease(["Freedoom Phase 2"])
        XCTAssertTrue(try library.offersFreedoom())
        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))
        XCTAssertEqual(Set(try library.shelfGames().map(\.name)), ["Freedoom Phase 1", "Freedoom Phase 2"])
    }

    /// Both released, one hidden, and a download that brings one file and
    /// not the other (here the zip holds only Phase 1; a disk that fills
    /// after the first file ends the same way). The game that did arrive is
    /// put on the shelf although the tap as a whole failed: before #505 a
    /// failure skipped that step, and the restored game stayed in Hidden
    /// Games behind a tile that said only "Couldn't add it".
    func testADownloadThatBringsOneFileOfTwoStillShowsItsHiddenGame() async throws {
        try hideThenRelease(["Freedoom Phase 1"])
        let zip = try zip([("freedoom-0.13.0/freedoom1.wad", try shippedFreedoom("freedoom1.wad"))])
        serve(zip)
        let model = getFreedoom(sha256: Self.sha256(zip))
        let heard = Heard()
        model.announce = { heard.lines.append($0) }
        await get(model)

        XCTAssertEqual(try library.shelfGames().map(\.name).sorted(), ["Freedoom Phase 1", "Freedoom Phase 2"],
                       "the game whose file arrived was left hidden")
        XCTAssertEqual(try library.hiddenGames().map(\.name), [])
        XCTAssertEqual(model.state, .offered(failure: "Couldn't add it"), "Phase 2 is still missing")
        XCTAssertEqual(heard.lines.last, "Freedoom could not be added.")
        XCTAssertTrue(try library.offersFreedoom())
    }

    /// One phase deleted in Files (#505: Freedoom is deletable now, and a
    /// delete takes the row, the game and its saves). The tile offers it
    /// back; the download adds it as a new game, reports the other as
    /// already there, and leaves that one exactly as it was: same row, and
    /// still hidden if the player hid it.
    func testOnePhaseDeletedInFilesIsOfferedAndTheDownloadAddsOnlyThatOne() async throws {
        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))
        XCTAssertFalse(try library.offersFreedoom(), "precondition: both downloaded")
        let phase1 = try wad("freedoom1.wad"), phase2 = try wad("freedoom2.wad")
        let deletedID = phase2.id
        try library.hide(try XCTUnwrap(try library.game(id: phase1.id)))

        try library.deleteWAD(phase2)
        XCTAssertNil(try library.game(id: deletedID))
        XCTAssertTrue(try library.offersFreedoom(), "a deleted phase has no way back")

        let model = getFreedoom(sha256: Self.sha256(zip))
        let heard = Heard()
        model.announce = { heard.lines.append($0) }
        await get(model)

        XCTAssertEqual(heard.lines.last, "Freedoom added: Freedoom Phase 2.")
        XCTAssertEqual(model.state, .offered(failure: nil))
        XCTAssertEqual(try library.allWADs().count, 2)
        XCTAssertEqual(try wad("freedoom1.wad").id, phase1.id, "the phase that was there was replaced")
        XCTAssertTrue(try XCTUnwrap(try library.game(id: phase1.id)).isHidden,
                      "a game the player hid, whose file never went, stays hidden")
        XCTAssertEqual(try library.shelfGames().map(\.name), ["Freedoom Phase 2"])
        XCTAssertEqual(library.fileStatus(for: try wad("freedoom2.wad")), .imported)
        XCTAssertFalse(try library.offersFreedoom())
    }

    /// A new install, in the order the welcome card invites: a megawad
    /// first (it has no base to pair with), then Get. The download pairs it
    /// with the Freedoom of its family, as an import after Get would have
    /// (#505's review: it used to stay "Needs a base game").
    func testAMapSetImportedBeforeGetIsPairedByTheDownload() async throws {
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        try makeWAD(magic: "PWAD", lumps: ["MAP01", "THINGS"]).write(to: storeDir.appendingPathComponent("mega.wad"))
        let mega = try library.registerImported(filename: "mega.wad", sha1: "mega", kind: WADKind.pwad.rawValue,
                                                family: GameFamily.doom2.rawValue, hasMaps: true)
        let megaGame = try XCTUnwrap(try library.games().first { $0.fileIDs == [mega.id] })
        XCTAssertNil(megaGame.baseID, "precondition: imported with no base in the library")

        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))

        XCTAssertEqual(megaGame.baseID, try wad("freedoom2.wad").id)
        XCTAssertNil(try library.launchBlocker(for: megaGame))
        XCTAssertNoThrow(try GameLauncher.prepare(megaGame, library: library))
    }

    /// The games of a player who skipped the release that copied Freedoom
    /// out of the bundle cannot start (their files are gone), wait on the
    /// download, and after it start again, with their saves, under the same
    /// ids.
    func testReleasedGamesNeedTheDownloadAndPlayAfterIt() async throws {
        try hideThenRelease([])
        let phase1 = try XCTUnwrap(try library.games().first { $0.name == "Freedoom Phase 1" })
        XCTAssertEqual(try library.launchBlocker(for: phase1), .needsFreedoom)
        XCTAssertThrowsError(try GameLauncher.prepare(phase1, library: library))
        XCTAssertNil(phase1.lastPlayed)

        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))

        XCTAssertNil(try library.launchBlocker(for: phase1))
        let plan = try GameLauncher.prepare(phase1, library: library)
        XCTAssertTrue(plan.arguments.contains(LibraryService.savesDirectory(forGameID: phase1.id).path),
                      "the game plays from the saves it had")
    }

    /// What the shelf draws for a released game (its "Needs download"
    /// badge, its art) is read from the files, and has to be read again
    /// when the tile's download lands: the library's `filesRevision` moves,
    /// and `.libraryDidChange` is posted, which is what the shelf and the
    /// game's page reload on. Before #505's second review the shelf reloaded
    /// and its tiles did not, and a tile kept its badge through a session.
    func testTheDownloadLandingTellsTheShelfToReadTheFilesAgain() async throws {
        try hideThenRelease([])
        let phase1 = try XCTUnwrap(try library.games().first { $0.name == "Freedoom Phase 1" })
        XCTAssertTrue(library.needsFreedoomDownload(phase1))
        let before = library.filesRevision
        let posted = expectation(forNotification: .libraryDidChange, object: nil)

        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))

        await fulfillment(of: [posted], timeout: 5)
        XCTAssertNotEqual(library.filesRevision, before, "the tile's art would not be read again")
        XCTAssertFalse(library.needsFreedoomDownload(phase1))
    }

    /// Only the tile's Get asks for Freedoom. The same zip from **From a
    /// Link…** restores the rows and leaves the player's hiding alone, as
    /// any import of a file they already had does; Hidden Games brings
    /// them back.
    func testAPastedLinkRestoresHiddenGamesStillHidden() async throws {
        try hideThenRelease(["Freedoom Phase 1", "Freedoom Phase 2"])
        let zip = try freedoomLikeZip()
        let other = "https://files.example/freedoom.zip"
        StubURLProtocol.set(.respond(status: 200, headers: ["Content-Type": "application/zip"], body: zip),
                            for: other)
        _ = await linkImport().run(URL(string: other)!)
        XCTAssertEqual(Set(try library.hiddenGames().map(\.name)), ["Freedoom Phase 1", "Freedoom Phase 2"])
        XCTAssertFalse(try library.offersFreedoom(), "Freedoom is there, in Hidden Games")
    }

    /// A game of the player's own built on Freedoom keeps the state they
    /// gave it: Get puts back only Freedoom's two base games.
    func testGetLeavesAHiddenGameBuiltOnFreedoomHidden() async throws {
        try hideThenRelease([])
        let phase1 = try XCTUnwrap(try library.games().first { $0.name == "Freedoom Phase 1" })
        let mod = try library.duplicate(phase1)
        try library.hide(mod)
        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))
        XCTAssertTrue(try XCTUnwrap(try library.game(id: mod.id)).isHidden)
    }

    // MARK: What the player is told

    /// The tile's banner never talks about a link: the player tapped Get.
    func testTheTilesFailureNoticesNameNoLink() {
        let errors: [LinkDownloadError] = [.notALink, .insecure, .offline, .unreachable, .httpStatus(404),
                                           .httpStatus(503), .tooLarge(limit: 1), .webPage,
                                           .refusedType("pk3"), .notAGameFile, .checksumMismatch,
                                           .failed("The network connection was lost.")]
        for error in errors {
            let message = GetFreedoom.bannerMessage(for: error)
            XCTAssertFalse(message.localizedCaseInsensitiveContains("link"), "\(error): \(message)")
            XCTAssertTrue(message.hasPrefix("Freedoom was not"), "\(error): \(message)")
        }
    }

    /// VoiceOver hears the download start and the games it added.
    func testVoiceOverHearsTheStartAndTheGamesAdded() async throws {
        try shipWithoutFreedoom()
        let zip = try freedoomLikeZip()
        serve(zip)
        let model = getFreedoom(sha256: Self.sha256(zip))
        let heard = Heard()
        model.announce = { heard.lines.append($0) }
        await get(model)
        XCTAssertEqual(heard.lines, ["Downloading Freedoom, 24.1 MB.",
                               "Freedoom added: Freedoom Phase 1 and Freedoom Phase 2."])
    }

    /// VoiceOver hears a failure with its reason, and a cancel.
    func testVoiceOverHearsAFailureWithItsReasonAndACancel() async throws {
        let model = getFreedoom()
        let heard = Heard()
        model.announce = { heard.lines.append($0) }
        StubURLProtocol.set(.fail(URLError(.notConnectedToInternet)), for: link)
        await get(model)
        XCTAssertEqual(heard.lines, ["Downloading Freedoom, 24.1 MB.", GetFreedoom.bannerMessage(for: .offline)])

        heard.lines = []
        StubURLProtocol.set(.stall(headers: ["Content-Type": "application/zip"],
                                   firstChunk: Data(repeating: 0x50, count: 16)), for: link)
        let finished = expectation(description: "the download ended")
        XCTAssertTrue(model.get { finished.fulfill() })
        model.cancel()
        await fulfillment(of: [finished], timeout: 10)
        XCTAssertEqual(heard.lines, ["Downloading Freedoom, 24.1 MB.", "Download cancelled."])
    }

    /// A failure that is not the network's (here the downloads folder
    /// cannot be made, because a file stands where it goes) is a failure:
    /// a banner and an announcement with its reason, never "Download
    /// cancelled." in silence.
    func testAFailureBeforeTheDownloadStartsIsSaidWithItsReason() async throws {
        let blocker = tmp.appendingPathComponent("blocker")
        try Data("a file, not a folder".utf8).write(to: blocker)
        var downloader = LinkDownloader()
        downloader.directory = blocker.appendingPathComponent("LinkDownloads", isDirectory: true)
        downloader.makeConfiguration = { StubURLProtocol.configuration() }
        let model = GetFreedoom(link: LinkImport(importer: importer, downloader: downloader, notices: notices),
                                library: library)
        let heard = Heard()
        model.announce = { heard.lines.append($0) }

        await get(model)

        guard case .failed(let description)? = model.link.lastFailure else {
            return XCTFail("not a failure: \(String(describing: model.link.lastFailure))")
        }
        XCTAssertFalse(description.isEmpty)
        XCTAssertEqual(model.state, .offered(failure: "Download failed"))
        XCTAssertEqual(notices.current, GetFreedoom.bannerMessage(for: .failed(description)))
        XCTAssertEqual(heard.lines, ["Downloading Freedoom, 24.1 MB.",
                                     GetFreedoom.bannerMessage(for: .failed(description))])
        XCTAssertEqual(StubURLProtocol.requestedURLs, [], "nothing was fetched")
    }

    /// The tile reads its name, that it is free and its size, whether or
    /// not the title line is drawn.
    func testTheTilesLabelReadsTheNameThatItIsFreeAndItsSize() {
        XCTAssertEqual(GetFreedoomTile.accessibilityLabel(for: .offered(failure: nil)), "Freedoom, free, 24.1 MB")
        XCTAssertEqual(GetFreedoomTile.accessibilityLabel(for: .offered(failure: "You're offline")),
                       "Freedoom, free, 24.1 MB")
        XCTAssertEqual(GetFreedoomTile.accessibilityLabel(for: .downloading(received: 10_150_000,
                                                                            expected: FreedoomRelease.byteCount)),
                       "Freedoom, downloading, 10.2 MB of 24.1 MB")
        XCTAssertEqual(GetFreedoomTile.accessibilityLabel(for: .importing), "Freedoom, adding to your library")
    }

    // MARK: Hide from Shelf on the tile

    /// Hidden, and no Freedoom: no tile, and Hidden Games lists it.
    func testAHiddenTileIsNotOfferedAndHiddenGamesListsIt() throws {
        try shipWithoutFreedoom()
        XCTAssertTrue(try library.offersFreedoom())
        library.hideGetFreedoom()
        XCTAssertFalse(try library.offersFreedoom())
        XCTAssertTrue(try library.hiddenGamesListsGetFreedoom())
        XCTAssertFalse(Shelf.offersFreedoom(files: [], isPresent: { _ in false }, tileHidden: true))
    }

    /// Restore in Hidden Games brings it back.
    func testRestoringTheTileBringsItBack() throws {
        try shipWithoutFreedoom()
        library.hideGetFreedoom()
        library.restoreGetFreedoom()
        XCTAssertTrue(try library.offersFreedoom())
        XCTAssertFalse(try library.hiddenGamesListsGetFreedoom())
    }

    /// The choice is kept across launches: a new library on the same
    /// defaults still has the tile hidden.
    func testTheChoiceSurvivesARelaunch() throws {
        try shipWithoutFreedoom()
        library.hideGetFreedoom()
        let relaunched = LibraryService(context: context, store: WADStore(directory: storeDir))
        relaunched.defaults = defaults
        relaunched.bundledContentDirectory = library.bundledContentDirectory
        XCTAssertTrue(relaunched.isGetFreedoomHidden)
        XCTAssertFalse(try relaunched.offersFreedoom())
    }

    /// A fresh install has hidden nothing.
    func testAFreshInstallOffersTheTile() throws {
        try shipWithoutFreedoom()
        XCTAssertFalse(library.isGetFreedoomHidden)
        XCTAssertNil(defaults.object(forKey: LibraryService.getFreedoomHiddenKey))
        XCTAssertTrue(try library.offersFreedoom())
    }

    /// Hiding the tile hides only the offer. A Freedoom the player then
    /// brings another way, from a link here, is on the shelf as any import
    /// is, and Hidden Games does not list the tile while Freedoom is there.
    func testHidingTheTileHidesNoFreedoomThatArrivesAnotherWay() async throws {
        try shipWithoutFreedoom()
        library.hideGetFreedoom()
        let zip = try freedoomLikeZip()
        let other = "https://files.example/freedoom.zip"
        StubURLProtocol.set(.respond(status: 200, headers: ["Content-Type": "application/zip"], body: zip),
                            for: other)
        _ = await linkImport().run(URL(string: other)!)
        XCTAssertEqual(Set(try library.shelfGames().map(\.name)), ["Freedoom Phase 1", "Freedoom Phase 2"])
        XCTAssertEqual(try library.hiddenGames().map(\.name), [])
        XCTAssertFalse(try library.hiddenGamesListsGetFreedoom(), "Restore would bring back nothing")
    }

    /// With the last round's rule: a Freedoom the player hid, whose rows
    /// are released, is offered unless the tile is hidden too. Then Hidden
    /// Games lists the tile beside the two games; restoring the tile offers
    /// Get, and Get puts both games back on the shelf.
    func testAHiddenTileAndAHiddenReleasedFreedoom() async throws {
        try hideThenRelease(["Freedoom Phase 1", "Freedoom Phase 2"])
        library.hideGetFreedoom()
        XCTAssertFalse(try library.offersFreedoom())
        XCTAssertTrue(try library.hiddenGamesListsGetFreedoom())
        XCTAssertEqual(try library.hiddenGames().count, 2)

        library.restoreGetFreedoom()
        XCTAssertTrue(try library.offersFreedoom())
        let zip = try freedoomLikeZip()
        serve(zip)
        await get(getFreedoom(sha256: Self.sha256(zip)))
        XCTAssertEqual(Set(try library.shelfGames().map(\.name)), ["Freedoom Phase 1", "Freedoom Phase 2"])
        XCTAssertFalse(try library.offersFreedoom())
    }

}

/// What a test heard VoiceOver told.
@MainActor
private final class Heard {
    var lines: [String] = []
}

/// Counts calls from a `@Sendable` closure.
private final class AskCounter: @unchecked Sendable {
    private var value = 0
    private let lock = NSLock()
    func next() -> Int {
        lock.lock(); defer { lock.unlock() }
        defer { value += 1 }
        return value
    }
}
