import SwiftData
import XCTest
import ZIPFoundation
@testable import Waddle

/// Issue #609: `.sf2` and `.sf3` SoundFonts come in through every import
/// route, are taken by their RIFF `sfbk` header, and go to their own folder,
/// kept out of device backups, never to the WAD store or the library.
@MainActor
final class SoundFontImportTests: XCTestCase {
    var importer: ImportService!
    var library: LibraryService!
    var tmp: URL!
    var soundFontDir: URL!

    override func setUpWithError() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WADFile.self, Game.self, configurations: config)
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let store = WADStore(directory: tmp.appendingPathComponent("WADs", isDirectory: true))
        library = LibraryService(context: ModelContext(container), store: store)
        library.bundledContentDirectory = try FreedoomFixture.directory()
        importer = ImportService(library: library, store: store, notices: ImportNotices(),
                                 usage: UsageStore(directory: tmp.appendingPathComponent("Diagnostics")))
        soundFontDir = tmp.appendingPathComponent("SoundFonts", isDirectory: true)
        importer.soundFonts = SoundFontStore(directory: soundFontDir)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    /// A RIFF file of the given form type with `body` after the header. The
    /// importer checks only the header, so `sfbk` with any body is enough.
    static func riff(form: String, body: Data = Data(repeating: 7, count: 64)) -> Data {
        var data = Data("RIFF".utf8)
        let size = UInt32(4 + body.count)
        data.append(contentsOf: withUnsafeBytes(of: size.littleEndian) { Array($0) })
        data.append(contentsOf: Array(form.utf8))
        data.append(body)
        return data
    }

    private func write(_ name: String, _ data: Data) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func stored() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: soundFontDir.path)) ?? []).sorted()
    }

    func testAValidSF2AndSF3AreStoredInTheSoundFontFolderOnly() async throws {
        let sf2 = try write("Alpha.sf2", Self.riff(form: "sfbk"))
        let sf3 = try write("Beta.sf3", Self.riff(form: "sfbk", body: Data(repeating: 9, count: 80)))
        let outcome = await importer.importFiles(at: [sf2, sf3], from: .picker)
        XCTAssertEqual(outcome.imported.sorted(), ["Alpha", "Beta"])
        XCTAssertTrue(outcome.rejected.isEmpty, "\(outcome.rejected)")
        XCTAssertEqual(stored(), ["Alpha.sf2", "Beta.sf3"])
        XCTAssertTrue(try library.allWADs().isEmpty, "a SoundFont got a library row")
    }

    func testANameWithoutAnExtensionIsTakenByItsHeader() async throws {
        let url = tmp.appendingPathComponent("download")
        try Self.riff(form: "sfbk").write(to: url)
        let outcome = await importer.importFile(at: url, from: .link)
        XCTAssertEqual(outcome.imported, ["download"])
        XCTAssertEqual(stored(), ["download.sf2"])
    }

    /// The header is what decides, not the name: a `.sf2` that is not RIFF,
    /// and a RIFF file of another form (a WAVE) named `.sf2`, are refused.
    func testAFileNamedSF2WithoutASoundFontHeaderIsRefused() async throws {
        let notRIFF = try write("fake.sf2", Data("this is not a soundfont".utf8))
        let wave = try write("song.sf2", Self.riff(form: "WAVE"))
        let outcome = await importer.importFiles(at: [notRIFF, wave], from: .picker)
        XCTAssertTrue(outcome.imported.isEmpty)
        XCTAssertEqual(outcome.rejected["fake.sf2"], SoundFontStore.notASoundFontReason)
        XCTAssertEqual(outcome.rejected["song.sf2"], SoundFontStore.notASoundFontReason)
        XCTAssertEqual(stored(), [])
    }

    func testASoundFontOverTheCapIsRefusedNamingTheLimit() async throws {
        importer.maxSoundFontBytes = 32
        let url = try write("Huge.sf2", Self.riff(form: "sfbk"))
        let outcome = await importer.importFile(at: url, from: .picker)
        XCTAssertEqual(outcome.rejected["Huge.sf2"], "This SoundFont is larger than 32 bytes, the import limit.")
        XCTAssertEqual(stored(), [])
        XCTAssertEqual(SoundFontStore.oversizeReason(limit: SoundFontStore.maxBytes),
                       "This SoundFont is larger than 512 MB, the import limit.")
    }

    func testTheSameBytesAreADuplicateAndAnotherFileUnderTheSameNameIsMadeUnique() async throws {
        let first = try write("Alpha.sf2", Self.riff(form: "sfbk"))
        _ = await importer.importFile(at: first, from: .picker)
        let again = try write("Copy of Alpha.sf2", Self.riff(form: "sfbk"))
        let duplicate = await importer.importFile(at: again, from: .picker)
        XCTAssertEqual(duplicate.duplicates, ["Alpha"])
        XCTAssertTrue(duplicate.imported.isEmpty)
        let other = tmp.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let clash = other.appendingPathComponent("Alpha.sf2")
        try Self.riff(form: "sfbk", body: Data(repeating: 1, count: 64)).write(to: clash)
        let unique = await importer.importFile(at: clash, from: .picker)
        XCTAssertEqual(unique.imported, ["Alpha (2)"])
        XCTAssertEqual(stored(), ["Alpha (2).sf2", "Alpha.sf2"])
    }

    /// A zip with a SoundFont and a WAD imports each to its own store, and
    /// the SoundFont does not count towards the zip's game-file cap.
    func testAZipWithASoundFontAndAWADImportsEachToItsOwnStore() async throws {
        importer.maxZipGameEntries = 1
        let zipURL = tmp.appendingPathComponent("bundle.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        for (path, bytes) in [("music/Gamma.sf2", Self.riff(form: "sfbk")),
                              ("maps.wad", makeWAD(magic: "PWAD", lumps: ["MAP01"]))] {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count),
                                 provider: { pos, len in bytes.subdata(in: Int(pos)..<Int(pos) + len) })
        }
        let outcome = await importer.importFile(at: zipURL, from: .picker)
        XCTAssertEqual(outcome.imported.sorted(), ["Gamma", "maps"], "\(outcome.rejected)")
        XCTAssertEqual(stored(), ["Gamma.sf2"])
        XCTAssertEqual(try library.allWADs().map(\.filename), ["maps.wad"])
    }

    /// The folder is kept out of device backups, and `prepare()` puts the
    /// flag back when something has taken it off (a restore can).
    func testTheFolderIsExcludedFromBackupAndPrepareReappliesIt() throws {
        let store = SoundFontStore(directory: soundFontDir)
        try store.prepare()
        XCTAssertEqual(try soundFontDir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup,
                       true)
        var off = URLResourceValues()
        off.isExcludedFromBackup = false
        var dir = soundFontDir!
        try dir.setResourceValues(off)
        dir.removeAllCachedResourceValues()
        XCTAssertEqual(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, false)
        try store.prepare()
        dir.removeAllCachedResourceValues()
        XCTAssertEqual(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    /// A loose `.sf2` dropped into Documents through the Files app is
    /// adopted into the folder, and the loose copy goes.
    func testALooseSoundFontInDocumentsIsAdopted() async throws {
        let loose = URL.documentsDirectory.appendingPathComponent("Loose-\(UUID().uuidString.prefix(6)).sf2")
        try Self.riff(form: "sfbk", body: Data(UUID().uuidString.utf8)).write(to: loose)
        defer { try? FileManager.default.removeItem(at: loose) }
        let outcome = await importer.adoptLooseFiles()
        XCTAssertTrue(outcome.imported.contains((loose.lastPathComponent as NSString).deletingPathExtension),
                      "\(outcome.imported) \(outcome.rejected)")
        XCTAssertTrue(stored().contains(loose.lastPathComponent))
        XCTAssertFalse(FileManager.default.fileExists(atPath: loose.path), "the loose copy stayed")
    }

    /// A long multi-byte name is kept whole up to `ImportFilename`'s cap,
    /// which is within what woof.cfg carries (PR #620, round 2).
    func testALongMultiByteNameIsStoredWhole() async throws {
        let name = String(repeating: "音", count: 60) + ".sf2"   // 184 bytes
        let url = try write(name, Self.riff(form: "sfbk"))
        let outcome = await importer.importFile(at: url, from: .picker)
        XCTAssertEqual(outcome.imported, [(name as NSString).deletingPathExtension])
        XCTAssertEqual(stored(), [name])
    }
}
