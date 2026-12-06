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
    var notices: ImportNotices!

    override func setUpWithError() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WADFile.self, Game.self, configurations: config)
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let store = WADStore(directory: tmp.appendingPathComponent("WADs", isDirectory: true))
        library = LibraryService(context: ModelContext(container), store: store)
        library.bundledContentDirectory = try FreedoomFixture.directory()
        notices = ImportNotices()
        importer = ImportService(library: library, store: store, notices: notices,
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
        XCTAssertEqual(outcome.soundFonts.sorted(), ["Alpha", "Beta"])
        // Not the library's `imported`, which the WAD usage count reads
        // (review of PR #630).
        XCTAssertEqual(outcome.imported, [])
        XCTAssertTrue(outcome.rejected.isEmpty, "\(outcome.rejected)")
        XCTAssertEqual(stored(), ["Alpha.sf2", "Beta.sf3"])
        XCTAssertTrue(try library.allWADs().isEmpty, "a SoundFont got a library row")
    }

    func testANameWithoutAnExtensionIsTakenByItsHeader() async throws {
        let url = tmp.appendingPathComponent("download")
        try Self.riff(form: "sfbk").write(to: url)
        let outcome = await importer.importFile(at: url, from: .link)
        XCTAssertEqual(outcome.soundFonts, ["download"])
        XCTAssertEqual(stored(), ["download.sf2"])
    }

    /// The header is what decides, not the name: a `.sf2` that is not RIFF,
    /// and a RIFF file of another form (a WAVE) named `.sf2`, are refused.
    func testAFileNamedSF2WithoutASoundFontHeaderIsRefused() async throws {
        let notRIFF = try write("fake.sf2", Data("this is not a soundfont".utf8))
        let wave = try write("song.sf2", Self.riff(form: "WAVE"))
        let outcome = await importer.importFiles(at: [notRIFF, wave], from: .picker)
        XCTAssertTrue(outcome.soundFonts.isEmpty)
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
        XCTAssertEqual(duplicate.soundFontDuplicates, ["Alpha"])
        XCTAssertTrue(duplicate.soundFonts.isEmpty)
        // Not "already in library": SoundFonts are not in it (review of PR #630).
        XCTAssertEqual(ImportNotices.summary(of: duplicate), "1 SoundFont already added")
        let other = tmp.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let clash = other.appendingPathComponent("Alpha.sf2")
        try Self.riff(form: "sfbk", body: Data(repeating: 1, count: 64)).write(to: clash)
        let unique = await importer.importFile(at: clash, from: .picker)
        XCTAssertEqual(unique.soundFonts, ["Alpha (2)"])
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
        XCTAssertEqual(outcome.soundFonts, ["Gamma"], "\(outcome.rejected)")
        XCTAssertEqual(outcome.imported, ["maps"], "\(outcome.rejected)")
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
        XCTAssertTrue(outcome.soundFonts.contains((loose.lastPathComponent as NSString).deletingPathExtension),
                      "\(outcome.soundFonts) \(outcome.rejected)")
        XCTAssertTrue(stored().contains(loose.lastPathComponent))
        XCTAssertFalse(FileManager.default.fileExists(atPath: loose.path), "the loose copy stayed")
    }

    /// A long multi-byte name is kept whole up to `ImportFilename`'s cap,
    /// which is within what woof.cfg carries (PR #620, round 2).
    func testALongMultiByteNameIsStoredWhole() async throws {
        let name = String(repeating: "音", count: 60) + ".sf2"   // 184 bytes
        let url = try write(name, Self.riff(form: "sfbk"))
        let outcome = await importer.importFile(at: url, from: .picker)
        XCTAssertEqual(outcome.soundFonts, [(name as NSString).deletingPathExtension])
        XCTAssertEqual(stored(), [name])
    }

    /// Past the cap, the name is cut on a character boundary to at most 200
    /// bytes, keeping `.sf2` (review of PR #630: the 184-byte case never
    /// reached the cut).
    func testANameOverTheCapIsCutWholeCharactersKeepingTheExtension() async throws {
        let name = String(repeating: "音", count: 70) + ".sf2"   // 214 bytes
        let url = try write(name, Self.riff(form: "sfbk"))
        _ = await importer.importFile(at: url, from: .picker)
        let names = stored()
        XCTAssertEqual(names.count, 1)
        let kept = try XCTUnwrap(names.first)
        XCTAssertLessThanOrEqual(kept.utf8.count, ImportFilename.maxBytes)
        XCTAssertTrue(kept.hasSuffix(".sf2"), kept)
        XCTAssertTrue(name.hasPrefix((kept as NSString).deletingPathExtension), kept)
        XCTAssertGreaterThan(kept.utf8.count, 190, "cut far more than needed: \(kept.utf8.count) bytes")
    }

    // MARK: - Review of PR #630

    /// A zip's SoundFonts past the cap are skipped and counted, never a reason
    /// to refuse it: its game files import as they did before SoundFonts were
    /// taken at all (reviews of PR #630).
    func testAZipWithManySoundFontsStillImportsItsGameFilesAndSkipsTheExtra() async throws {
        importer.maxZipSoundFonts = 2
        let zipURL = tmp.appendingPathComponent("pack.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        var members: [(String, Data)] = [("maps.wad", makeWAD(magic: "PWAD", lumps: ["MAP01"]))]
        for i in 0..<3 { members.append(("f\(i).sf2", Self.riff(form: "sfbk", body: Data("font \(i)".utf8)))) }
        for (path, bytes) in members {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count),
                                 provider: { pos, len in bytes.subdata(in: Int(pos)..<Int(pos) + len) })
        }
        let outcome = await importer.importFile(at: zipURL, from: .picker)
        XCTAssertTrue(outcome.rejected.isEmpty, "\(outcome.rejected)")
        XCTAssertEqual(outcome.imported, ["maps"])
        XCTAssertEqual(outcome.soundFonts, ["f0", "f1"])
        XCTAssertEqual(outcome.soundFontsSkipped, 1)
        XCTAssertEqual(stored(), ["f0.sf2", "f1.sf2"])
        let text = try XCTUnwrap(ImportNotices.summary(of: outcome))
        XCTAssertTrue(text.contains("1 SoundFont skipped: one zip adds at most 16, within its 1 GB import limit"),
                      text)
    }

    /// SoundFonts never take the game files' share of the zip's total cap: a
    /// zip whose game files fit imports them, and a SoundFont that would pass
    /// the cap is skipped rather than refusing the zip.
    func testASoundFontNeverPushesAZipOverItsTotalCap() async throws {
        let wad = makeWAD(magic: "PWAD", lumps: ["MAP01"])
        let font = Self.riff(form: "sfbk", body: Data(repeating: 3, count: 256))
        importer.maxZipTotalBytes = Int64(wad.count + font.count - 1)
        let zipURL = tmp.appendingPathComponent("mod.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        for (path, bytes) in [("music.sf2", font), ("maps.wad", wad)] {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count),
                                 provider: { pos, len in bytes.subdata(in: Int(pos)..<Int(pos) + len) })
        }
        let outcome = await importer.importFile(at: zipURL, from: .picker)
        XCTAssertTrue(outcome.rejected.isEmpty, "\(outcome.rejected)")
        XCTAssertEqual(outcome.imported, ["maps"])
        XCTAssertEqual(outcome.soundFontsSkipped, 1)
        XCTAssertEqual(stored(), [])
    }

    /// A hostile zip of many tiny SoundFonts extracts no more than the cap.
    func testAZipOfManySoundFontsExtractsNoMoreThanTheCap() throws {
        let zipURL = tmp.appendingPathComponent("flood.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        for i in 0..<40 {
            let bytes = Self.riff(form: "sfbk", body: Data("tiny \(i)".utf8))
            try archive.addEntry(with: "t\(i).sf2", type: .file, uncompressedSize: Int64(bytes.count),
                                 provider: { pos, len in bytes.subdata(in: Int(pos)..<Int(pos) + len) })
        }
        let result = try ZipExtractor.extractGameFiles(from: zipURL)
        defer { try? FileManager.default.removeItem(at: result.dir) }
        XCTAssertEqual(result.files.count, ZipExtractor.maxSoundFontEntries)
        XCTAssertEqual(result.skippedSoundFonts, 40 - ZipExtractor.maxSoundFontEntries)
    }

    /// Finding 1: the folder holds at most `maxFiles` SoundFonts.
    func testAFullFolderRefusesAnotherSoundFont() async throws {
        importer.soundFonts.maxFiles = 1
        _ = await importer.importFile(at: try write("A.sf2", Self.riff(form: "sfbk")), from: .picker)
        let outcome = await importer.importFile(
            at: try write("B.sf2", Self.riff(form: "sfbk", body: Data("other".utf8))), from: .picker)
        XCTAssertEqual(outcome.rejected["B.sf2"], SoundFontStore.fullReason(limit: 1))
        XCTAssertEqual(stored(), ["A.sf2"])
    }

    /// Finding 2: `prepare()`, run at every launch, sweeps the partial file
    /// an interrupted copy left.
    func testPrepareRemovesAnInterruptedCopy() throws {
        try FileManager.default.createDirectory(at: soundFontDir, withIntermediateDirectories: true)
        let partial = soundFontDir.appendingPathComponent(WADStore.partialCopyPrefix + "Big.sf2")
        try Data(repeating: 1, count: 128).write(to: partial)
        try SoundFontStore(directory: soundFontDir).prepare()
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
    }

    /// Finding 3: a game and a SoundFont with the same base name in one
    /// import are both announced.
    func testASoundFontNamedLikeAGameIsStillAnnounced() async throws {
        let zipURL = tmp.appendingPathComponent("doom.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        for (path, bytes) in [("Doom.sf2", Self.riff(form: "sfbk")),
                              ("Doom.wad", makeWAD(magic: "PWAD", lumps: ["MAP01"]))] {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count),
                                 provider: { pos, len in bytes.subdata(in: Int(pos)..<Int(pos) + len) })
        }
        let outcome = await importer.importFile(at: zipURL, from: .picker)
        let text = try XCTUnwrap(ImportNotices.summary(of: outcome))
        XCTAssertTrue(text.contains("Added SoundFont Doom"), text)
    }

    // MARK: - Review of PR #634

    /// A zip with a WAD and one SoundFont, whose SoundFont entry `patch`
    /// damages in both its local and central headers.
    private func zipWithDamagedSoundFont(withWAD: Bool = true,
                                         _ patch: (inout [UInt8], _ local: Int, _ central: Int) -> Void) throws -> URL {
        let url = tmp.appendingPathComponent("damaged.zip")
        let archive = try Archive(url: url, accessMode: .create)
        let wad = makeWAD(magic: "PWAD", lumps: ["MAP01"])
        let font = Self.riff(form: "sfbk", body: Data(repeating: 5, count: 900))
        if withWAD {
            try archive.addEntry(with: "maps.wad", type: .file, uncompressedSize: Int64(wad.count),
                                 compressionMethod: .deflate,
                                 provider: { pos, len in wad.subdata(in: Int(pos)..<Int(pos) + len) })
        }
        try archive.addEntry(with: "bad.sf2", type: .file, uncompressedSize: Int64(font.count),
                             provider: { pos, len in font.subdata(in: Int(pos)..<Int(pos) + len) })
        var bytes = [UInt8](try Data(contentsOf: url))
        let name = Array("bad.sf2".utf8)
        func find(_ signature: [UInt8], nameAt: Int) -> Int? {
            var i = 0
            while i + nameAt + name.count <= bytes.count {
                if Array(bytes[i..<i + 4]) == signature, Array(bytes[i + nameAt..<i + nameAt + name.count]) == name {
                    return i
                }
                i += 1
            }
            return nil
        }
        let local = try XCTUnwrap(find([0x50, 0x4B, 0x03, 0x04], nameAt: 30))
        let central = try XCTUnwrap(find([0x50, 0x4B, 0x01, 0x02], nameAt: 46))
        patch(&bytes, local, central)
        try Data(bytes).write(to: url)
        return url
    }

    /// A taken SoundFont stored with a compression method ZIPFoundation does
    /// not read (bzip2, 12) is dropped and said so; the WAD beside it imports
    /// as it did before SoundFonts were taken from zips at all.
    func testASoundFontThatWillNotUnpackDoesNotCostTheZipItsWAD() async throws {
        let url = try zipWithDamagedSoundFont { bytes, local, central in
            bytes[local + 8] = 12; bytes[local + 9] = 0
            bytes[central + 10] = 12; bytes[central + 11] = 0
        }
        let outcome = await importer.importFile(at: url, from: .picker)
        XCTAssertTrue(outcome.rejected.isEmpty, "\(outcome.rejected)")
        XCTAssertEqual(outcome.imported, ["maps"])
        XCTAssertEqual(outcome.soundFontsUnreadable, 1)
        XCTAssertEqual(stored(), [])
        let text = try XCTUnwrap(ImportNotices.summary(of: outcome))
        XCTAssertTrue(text.contains("1 SoundFont in a zip could not be unpacked and was skipped"), text)
    }

    /// The same for a SoundFont whose headers understate its size, which
    /// unpacks past what they declare (`Refusal.sizeMismatch`).
    func testASoundFontThatUnpacksPastItsHeaderDoesNotCostTheZipItsWAD() async throws {
        let url = try zipWithDamagedSoundFont { bytes, local, central in
            for offset in [local + 22, central + 24] {   // uncompressed size, little-endian
                bytes[offset] = 100; bytes[offset + 1] = 0; bytes[offset + 2] = 0; bytes[offset + 3] = 0
            }
        }
        let outcome = await importer.importFile(at: url, from: .picker)
        XCTAssertTrue(outcome.rejected.isEmpty, "\(outcome.rejected)")
        XCTAssertEqual(outcome.imported, ["maps"])
        XCTAssertEqual(outcome.soundFontsUnreadable, 1)
        XCTAssertEqual(stored(), [])
    }

    /// The skipped count is summed over every zip in one import, so the line
    /// does not say "in the zip".
    func testTheSkippedLineDoesNotSpeakOfOneZip() throws {
        var outcome = ImportOutcome()
        outcome.soundFontsSkipped = 4
        let text = try XCTUnwrap(ImportNotices.summary(of: outcome))
        XCTAssertEqual(text, "4 SoundFonts skipped: one zip adds at most 16, within its 1 GB import limit")
    }

    // MARK: - Re-review of PR #634

    /// A zip holding nothing but a SoundFont that will not unpack is kept as
    /// a failure (adoption must not delete its only copy), but its reason
    /// speaks of the SoundFont, not of missing WAD or DEH files.
    func testAZipOfOnlyABadSoundFontIsNotCalledEmpty() async throws {
        let url = try zipWithDamagedSoundFont(withWAD: false) { bytes, local, central in
            bytes[local + 8] = 12; bytes[local + 9] = 0
            bytes[central + 10] = 12; bytes[central + 11] = 0
        }
        let outcome = await importer.importFile(at: url, from: .picker)
        XCTAssertEqual(outcome.rejected, ["damaged.zip": ImportService.soundFontsOnlyNotAddedReason])
        XCTAssertEqual(outcome.soundFontsUnreadable, 1)
        XCTAssertFalse(ImportService.soundFontsOnlyNotAddedReason.contains("WAD"))
    }

    /// The line covers any failure to unpack, a full disk included, so it
    /// does not claim the SoundFont was unreadable.
    func testTheUnpackLineCoversEveryFailure() throws {
        var outcome = ImportOutcome()
        outcome.soundFontsUnreadable = 2
        XCTAssertEqual(ImportNotices.summary(of: outcome),
                       "2 SoundFonts in zips could not be unpacked and were skipped")
    }
}
