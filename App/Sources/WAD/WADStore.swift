import CryptoKit
import Foundation

struct StoredWAD: Equatable {
    let filename: String
    let sha1: String
    let isDuplicate: Bool
}

enum WADStoreError: Error, Equatable {
    case unreadable
    /// The volume has less room than the file plus the headroom asked for.
    case insufficientSpace
    /// The copied bytes do not hash to what the caller expected.
    case contentMismatch
}

/// Owns the on-disk WAD directory. Knows nothing about SwiftData; the
/// library layer keeps metadata and refers to files by `filename`.
struct WADStore {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    static var `default`: WADStore {
        WADStore(directory: URL.documentsDirectory.appendingPathComponent("WADs", isDirectory: true))
    }

    /// Untrusted names (zip entries, picker files) must never escape the
    /// store directory: keep only the basename and drop path tricks.
    private static func sanitized(_ name: String) -> String {
        let base = (name as NSString).lastPathComponent
            .replacingOccurrences(of: "\0", with: "")
        return (base.isEmpty || base == "." || base == "..") ? "unnamed.wad" : base
    }

    /// Convenience overload: hashes `source` itself (streamed) since the
    /// caller has no precomputed hash to hand in.
    func store(fileAt source: URL, preferredName: String) throws -> StoredWAD {
        try store(fileAt: source, preferredName: preferredName, precomputedSHA1: nil)
    }

    /// Copies `source` into the store under `preferredName` (uniquified on
    /// name collision). `precomputedSHA1`, when supplied, skips a second
    /// hash of content the caller already hashed (e.g. ImportService's
    /// hash-first dedupe check); otherwise the source is streamed through
    /// `sha1(ofFileAt:)`.
    ///
    /// Does NOT dedupe against existing store contents. Since Plan 2's
    /// hash-first fix, the library's sha1 index (a single indexed DB
    /// lookup) is the dedupe source of truth, checked by the caller before
    /// this is ever invoked for a genuine duplicate. Rescanning and
    /// rehashing every file already on disk here — as this used to do — was
    /// pure redundant I/O on the common path.
    ///
    /// `reserved` names count as taken even with no file on disk: a library
    /// row whose file is missing still owns its filename, and a new file
    /// stored under it would be read, restored over and deleted as that
    /// row's (issue #503). The store knows nothing about rows, so the caller
    /// passes them in (`LibraryService.claimedStoreFilenames`).
    func store(fileAt source: URL, preferredName: String,
              precomputedSHA1: String?, reserved: Set<String> = []) throws -> StoredWAD {
        guard FileManager.default.fileExists(atPath: source.path) else { throw WADStoreError.unreadable }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sha1 = try precomputedSHA1 ?? Self.sha1(ofFileAt: source)

        let preferredName = Self.sanitized(preferredName)

        // Resolve name collisions (same name, different content).
        var candidate = preferredName
        var counter = 2
        while FileManager.default.fileExists(atPath: url(forFilename: candidate).path)
                || reserved.contains(candidate) {
            let base = (preferredName as NSString).deletingPathExtension
            let ext = (preferredName as NSString).pathExtension
            candidate = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            counter += 1
        }
        try FileManager.default.copyItem(at: source, to: url(forFilename: candidate))
        return StoredWAD(filename: candidate, sha1: sha1, isDuplicate: false)
    }

    /// Prefix of the hidden file a verified copy is written to before it is
    /// renamed into place. Nothing else in the store starts with a dot.
    static let partialCopyPrefix = ".partial-"

    /// Copies `source` into the store and returns the name it is stored
    /// under, so that a crash at any point leaves either nothing under that
    /// name or exactly the expected bytes (issue #562).
    ///
    /// The bytes go to a hidden partial file first, hashed as they are
    /// written, and are renamed into place only once they hash to
    /// `expectedSHA1`. The rename refuses to replace a file. Any partial file
    /// an earlier, interrupted copy left is removed first. A file already
    /// under a free name that hashes to `expectedSHA1` is an earlier copy that
    /// finished without its row being updated, and is returned as it is.
    ///
    /// Names in `reserved` are never used (`LibraryService
    /// .claimedStoreFilenames`), nor is a name holding other bytes. Throws
    /// `.insufficientSpace`, having written nothing, when `availableCapacity`
    /// reports less room than the file plus `headroom` (nil: unknown, so the
    /// copy is tried). `progress` is called after each chunk, with the bytes
    /// written so far; a throw from it ends the copy as a failed write does.
    func storeVerifiedCopy(of source: URL, preferredName: String, expectedSHA1: String,
                           reserved: Set<String>, headroom: Int64,
                           availableCapacity: (URL) -> Int64?,
                           progress: (Int64) throws -> Void = { _ in }) throws -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { throw WADStoreError.unreadable }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        removePartialCopies()

        let preferred = Self.sanitized(preferredName)
        var candidate = preferred
        var counter = 2
        while true {
            if !reserved.contains(candidate) {
                let target = url(forFilename: candidate)
                if !fm.fileExists(atPath: target.path) { break }
                if (try? Self.sha1(ofFileAt: target)) == expectedSHA1 { return candidate }
            }
            let base = (preferred as NSString).deletingPathExtension
            let ext = (preferred as NSString).pathExtension
            candidate = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            counter += 1
        }

        let size = (try fm.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.int64Value ?? 0
        if let available = availableCapacity(directory), available < size + headroom {
            throw WADStoreError.insufficientSpace
        }
        let partial = directory.appendingPathComponent(Self.partialCopyPrefix + candidate)
        do {
            let digest = try Self.copyHashing(from: source, to: partial, progress: progress)
            guard digest == expectedSHA1 else { throw WADStoreError.contentMismatch }
            try fm.moveItem(at: partial, to: url(forFilename: candidate))
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
        return candidate
    }

    /// Removes every partial file an interrupted `storeVerifiedCopy` left.
    func removePartialCopies() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix(Self.partialCopyPrefix) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Streams `source` into a new file at `destination`, flushed to disk,
    /// and returns the SHA-1 of what was written.
    private static func copyHashing(from source: URL, to destination: URL,
                                    progress: (Int64) throws -> Void) throws -> String {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw WADStoreError.unreadable
        }
        let reader = try FileHandle(forReadingFrom: source)
        defer { try? reader.close() }
        let writer = try FileHandle(forWritingTo: destination)
        defer { try? writer.close() }
        var hasher = Insecure.SHA1()
        var written: Int64 = 0
        while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
            try writer.write(contentsOf: chunk)
            written += Int64(chunk.count)
            try progress(written)
        }
        try writer.synchronize()
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func url(forFilename filename: String) -> URL {
        directory.appendingPathComponent(Self.sanitized(filename))
    }

    func delete(filename: String) throws {
        try FileManager.default.removeItem(at: url(forFilename: filename))
    }

    static func sha1(of data: Data) -> String {
        Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Streamed SHA-1 over 1MB chunks — avoids loading the whole file into
    /// memory just to hash it (matters for large WADs; Eviternity II is
    /// ~293MB).
    static func sha1(ofFileAt url: URL) throws -> String {
        // InputStream(url:) doesn't reliably fail to construct/open for a
        // missing file on iOS/Simulator: hasBytesAvailable can read true
        // speculatively and the first read() returns 0 (EOF) rather than -1
        // (error), so the loop below would silently finalize the hash of
        // zero bytes instead of throwing. Check existence up front instead
        // of trusting the stream's own error signaling for this case.
        guard FileManager.default.fileExists(atPath: url.path),
              let stream = InputStream(url: url) else { throw WADStoreError.unreadable }
        stream.open()
        defer { stream.close() }
        var hasher = Insecure.SHA1()
        let bufferSize = 1 << 20
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read < 0 { throw WADStoreError.unreadable }
            if read == 0 { break }
            hasher.update(data: Data(buffer[0..<read]))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
