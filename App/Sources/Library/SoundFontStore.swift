import Foundation

/// The player's SoundFonts on disk (issue #609): `.sf2` and `.sf3` files in
/// `SoundFontFolder.url`, the one folder the engine lists them from (#608).
/// They are not game files: no library row, no shelf tile, no pairing. The
/// folder is the record, and the Files screen (#610) lists it.
///
/// Kept out of device backups (the owner's decision of 2026-12-05): a
/// SoundFont can be 150 MB, and a restore leaves the folder empty, so
/// #608's fallback plays SONiVOX and its notice names the missing file
/// until the player imports it again.
struct SoundFontStore: Sendable {
    let directory: URL
    /// The most SoundFonts the folder holds (review of PR #630). Each
    /// import's duplicate check stats every file there, and the engine
    /// lists each one as a device; 256 is far beyond any real collection.
    /// Injectable for tests.
    var maxFiles: Int = SoundFontStore.maxFiles

    static let maxFiles = 256

    init(directory: URL = SoundFontFolder.url) {
        self.directory = directory
    }

    enum StoreError: Error, Equatable {
        /// The folder already holds `maxFiles` SoundFonts.
        case full(limit: Int)
    }

    static func fullReason(limit: Int) -> String {
        "Waddle already holds \(limit) SoundFonts, the limit. Delete some first."
    }

    /// Files over this are refused, the same cap as a zip entry. Dynamic
    /// sample loading (#608) keeps memory near what a song uses; #612 may
    /// lower this if a device misses its memory budget.
    static let maxBytes: Int64 = ZipExtractor.maxEntryBytes

    /// The reason a file over `limit` is refused, naming the limit.
    static func oversizeReason(limit: Int64) -> String {
        "This SoundFont is larger than \(ZipExtractor.describe(bytes: limit)), the import limit."
    }

    static let notASoundFontReason = "Not a SoundFont (no RIFF sfbk header)."

    /// Whether the file starts like a SoundFont 2: `RIFF`, a size, then the
    /// form type `sfbk`. SF3 files are SoundFont 2 files with Vorbis samples
    /// and carry the same header; a DLS (`DLS `) or a WAVE does not pass.
    static func hasSoundFontHeader(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 12), head.count == 12 else { return false }
        let bytes = [UInt8](head)
        return Array(bytes[0..<4]) == Array("RIFF".utf8) && Array(bytes[8..<12]) == Array("sfbk".utf8)
    }

    /// Creates the folder if needed and (re)applies its backup exclusion.
    /// Excluding the directory excludes everything in it. Run at every
    /// launch, not only at creation: a restore or a move to a new device
    /// can drop the flag.
    ///
    /// Also removes any `.partial-*` file an interrupted copy left (review of
    /// PR #630): up to 512 MB of dead weight, and a truncated file the engine
    /// would otherwise offer as a device.
    func prepare() throws {
        try DiagnosticsPaths.ensureExcludedDirectory(directory)
        WADStore(directory: directory).removePartialCopies()
    }

    /// The SoundFont files in the folder, by name.
    func filenames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }

    /// One SoundFont in the folder, for the Files screen (#610).
    struct Entry: Equatable, Identifiable {
        let filename: String
        let size: Int64
        var id: String { filename }
    }

    /// Every SoundFont in the folder with its size, sorted by name.
    func entries() -> [Entry] {
        filenames().map { name in
            let path = directory.appendingPathComponent(name).path
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?
                .int64Value ?? 0
            return Entry(filename: name, size: size)
        }
    }

    /// Removes one SoundFont from the folder. A name is only ever a file in
    /// it: path components are dropped.
    func delete(filename: String) throws {
        let name = (filename as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else { return }
        try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    enum Stored: Equatable {
        /// Copied in under this name.
        case imported(String)
        /// The same bytes are already in the folder, under this name.
        case duplicate(String)
    }

    /// Copies `source` into the folder under `preferredName`, made unique on
    /// a clash (`Name (2).sf2`, as the WAD store does), unless a file with
    /// the same bytes is there already. `sha1` is the source's.
    func store(fileAt source: URL, preferredName: String, sha1: String) throws -> Stored {
        try DiagnosticsPaths.ensureExcludedDirectory(directory)
        let fm = FileManager.default
        let size = (try fm.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.int64Value
        for name in filenames() {
            let existing = directory.appendingPathComponent(name)
            let existingSize = (try? fm.attributesOfItem(atPath: existing.path)[.size] as? NSNumber)?
                .int64Value
            // Only a file of the same size can hold the same bytes; hashing
            // every SoundFont on each import would read hundreds of MB.
            if existingSize == size, (try? WADStore.sha1(ofFileAt: existing)) == sha1 {
                return .duplicate(name)
            }
        }
        if filenames().count >= maxFiles { throw StoreError.full(limit: maxFiles) }
        let name = try WADStore(directory: directory).storeVerifiedCopy(
            of: source, preferredName: preferredName, expectedSHA1: sha1, reserved: [],
            headroom: 0, availableCapacity: { _ in nil })
        return .imported(name)
    }
}
