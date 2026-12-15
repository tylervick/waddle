#if DEBUG
import Foundation

/// Where a Debug build keeps its feedback reports (issue 688): one folder
/// per report under `Diagnostics/Feedback/`, holding plain JSON, a PNG and
/// plain text, because the reports are read on a Mac after being copied off
/// the phone over the cable.
///
/// ```
/// Library/Application Support/Diagnostics/Feedback/
///   20261214T190307Z-3fa9/
///     report.json        always
///     screenshot.png     always
///     breadcrumbs.txt    only when the report includes the breadcrumbs
///     session-tail.log   only when the report includes the session log
/// ```
///
/// Not `Documents`: that is visible in Files and is the WAD adoption inbox.
///
/// `DiagnosticsExporter` copies by allowlist and has no entry for this
/// folder, so a report is never part of Export Diagnostics or the feedback
/// email. `FeedbackReportStoreTests` pins that; do not add one.
///
/// A value with no state of its own, so it can be used from any thread: the
/// PNG is encoded off the main thread and saved from there.
struct FeedbackReportStore: Sendable {
    static let folderName = "Feedback"
    static let reportFileName = "report.json"
    static let screenshotFileName = "screenshot.png"
    static let breadcrumbsFileName = "breadcrumbs.txt"
    static let sessionTailFileName = "session-tail.log"

    /// How much of each log a report carries.
    static let breadcrumbLineLimit = 40
    static let sessionLogLineLimit = 200

    /// The `Feedback` folder itself.
    let directory: URL

    init(diagnosticsDirectory: URL = DiagnosticsPaths.directory) {
        directory = diagnosticsDirectory.appendingPathComponent(Self.folderName,
                                                                isDirectory: true)
    }

    /// One report folder as the list sees it.
    struct Entry: Equatable, Identifiable, Sendable {
        /// The folder's name, `<UTC timestamp>-<4 hex>`.
        let id: String
        let folder: URL
        /// Nil when `report.json` is missing, does not parse, or has a
        /// higher schema than this build knows. Such a folder is still
        /// listed, and can still be deleted.
        let report: FeedbackReport?

        var isUnreadable: Bool { report == nil }
    }

    /// One report read in full. A file is nil when the report left it out.
    /// Files this build does not know (a later build's `markup.png`) are
    /// left alone and not reported.
    struct StoredReport: Equatable, Sendable {
        let id: String
        let folder: URL
        let report: FeedbackReport
        let screenshot: URL?
        let breadcrumbs: URL?
        let sessionTail: URL?
    }

    enum StoreError: Error, Equatable {
        /// Not the name of a report folder: empty, hidden, or a path.
        case invalidID(String)
        case notFound(String)
        /// The folder is there and its `report.json` is missing, damaged, or
        /// written with a higher schema than this build knows.
        case unreadable(String)
    }

    // MARK: Save

    /// Writes one report and returns its id.
    ///
    /// `breadcrumbs` and `sessionTail` are the text to keep, already cut to
    /// length (`breadcrumbTail`, `newestSessionLogTail`); nil leaves the
    /// file out. The folder is assembled under a hidden name and renamed
    /// into place, so a save that fails part-way never shows up in the list
    /// as a damaged report. A process that dies part-way leaves the hidden
    /// folder behind, so each save first sweeps the old ones.
    @discardableResult
    func save(_ report: FeedbackReport, screenshotPNG: Data,
              breadcrumbs: String? = nil, sessionTail: String? = nil) throws -> String {
        let fm = FileManager.default
        try DiagnosticsPaths.ensureExcludedDirectory(directory)
        sweepAbandonedStaging()

        var id = Self.newID(for: report.createdAt)
        while fm.fileExists(atPath: folder(for: id).path) {
            id = Self.newID(for: report.createdAt)
        }
        let staging = directory.appendingPathComponent(Self.stagingPrefix + id,
                                                       isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            try report.jsonData()
                .write(to: staging.appendingPathComponent(Self.reportFileName))
            try screenshotPNG
                .write(to: staging.appendingPathComponent(Self.screenshotFileName))
            if let breadcrumbs {
                try Data(breadcrumbs.utf8)
                    .write(to: staging.appendingPathComponent(Self.breadcrumbsFileName))
            }
            if let sessionTail {
                try Data(sessionTail.utf8)
                    .write(to: staging.appendingPathComponent(Self.sessionTailFileName))
            }
            try fm.moveItem(at: staging, to: folder(for: id))
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        return id
    }

    // MARK: List and read

    /// Every report folder, newest first. Never throws and never leaves one
    /// out for being damaged: a folder whose `report.json` does not parse is
    /// an entry with no report. Empty when nothing has been saved.
    ///
    /// A readable report is placed by its own creation time and an
    /// unreadable one by the timestamp in its folder's name.
    func list() -> [Entry] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return folders
            .filter { url in
                Self.isValidID(url.lastPathComponent)
                    && (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            }
            .map { url -> (entry: Entry, date: Date) in
                let id = url.lastPathComponent
                let report = try? Self.report(in: url)
                let date = report?.createdAt
                    ?? FeedbackReportDate.date(fromFolderStamp: String(id.prefix(16)))
                    ?? .distantPast
                return (Entry(id: id, folder: url, report: report), date)
            }
            .sorted { a, b in
                a.date != b.date ? a.date > b.date : a.entry.id > b.entry.id
            }
            .map(\.entry)
    }

    func read(id: String) throws -> StoredReport {
        let folder = try existingFolder(for: id)
        guard let report = try? Self.report(in: folder) else {
            throw StoreError.unreadable(id)
        }
        func file(_ name: String) -> URL? {
            let url = folder.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        return StoredReport(id: id, folder: folder, report: report,
                            screenshot: file(Self.screenshotFileName),
                            breadcrumbs: file(Self.breadcrumbsFileName),
                            sessionTail: file(Self.sessionTailFileName))
    }

    // MARK: Delete

    /// Removes one report's folder with everything in it, readable or not.
    func delete(id: String) throws {
        try FileManager.default.removeItem(at: existingFolder(for: id))
    }

    /// Removes every report, and anything else that has ended up in the
    /// `Feedback` folder. Nothing to remove is not an error.
    func deleteAll() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return }
        try fm.removeItem(at: directory)
    }

    // MARK: The logs a report can carry

    /// The last 40 lines of `breadcrumbs.log`, or nil when there are none.
    static func breadcrumbTail(in diagnosticsDirectory: URL = DiagnosticsPaths.directory)
        -> String? {
        let lines = BreadcrumbLog.lines(in: diagnosticsDirectory)
        guard !lines.isEmpty else { return nil }
        return lines.suffix(breadcrumbLineLimit).joined(separator: "\n") + "\n"
    }

    /// The last 200 lines of the newest session log, or nil when there is no
    /// log or it is empty. During a session the newest log is that
    /// session's; on the launcher it is the last session's, and whoever
    /// takes the report decides whether that belongs in it.
    static func newestSessionLogTail(in diagnosticsDirectory: URL = DiagnosticsPaths.directory)
        -> String? {
        guard let newest = SessionLogCapture.sessionLogs(in: diagnosticsDirectory).last,
              let data = try? Data(contentsOf: newest), !data.isEmpty
        else { return nil }
        // The engine prints whatever a WAD holds, which need not be UTF-8.
        return tail(of: String(decoding: data, as: UTF8.self), lines: sessionLogLineLimit)
    }

    /// The last `limit` lines of `text`, each ending in a newline. Blank
    /// lines count: they are part of what the engine printed.
    static func tail(of text: String, lines limit: Int) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // Text that ends in a newline splits into one empty piece too many.
        if lines.last?.isEmpty == true { lines.removeLast() }
        guard !lines.isEmpty else { return "" }
        return lines.suffix(limit).joined(separator: "\n") + "\n"
    }

    // MARK: Private

    /// A folder being written. Hidden, so the list never shows it.
    private static let stagingPrefix = ".staging-"

    /// How long a staging folder must have been untouched before a save may
    /// remove it. A save takes well under a second, so an hour leaves one
    /// running on another thread alone with a wide margin.
    private static let stagingLifetime: TimeInterval = 3600

    /// Removes staging folders left by a process that died inside `save`.
    /// Nothing else would: the list hides them and `delete` refuses their
    /// name, while each may hold a screenshot of several megabytes.
    /// Best-effort, since clearing up must never cost the tester the report
    /// being saved.
    private func sweepAbandonedStaging() {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for entry in entries where entry.lastPathComponent.hasPrefix(Self.stagingPrefix) {
            guard let modified = (try? entry.resourceValues(
                forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                Date.now.timeIntervalSince(modified) > Self.stagingLifetime
            else { continue }
            try? fm.removeItem(at: entry)
        }
    }

    private static func newID(for date: Date) -> String {
        String(format: "%@-%04x", FeedbackReportDate.folderStamp(from: date),
               Int.random(in: 0...0xffff))
    }

    /// An id is one visible path component. Anything else could name a
    /// folder outside the store, which `delete` must never be talked into.
    private static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && !id.hasPrefix(".") && !id.contains("/")
    }

    private func folder(for id: String) -> URL {
        directory.appendingPathComponent(id, isDirectory: true)
    }

    private func existingFolder(for id: String) throws -> URL {
        guard Self.isValidID(id) else { throw StoreError.invalidID(id) }
        let url = folder(for: id)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else { throw StoreError.notFound(id) }
        return url
    }

    private static func report(in folder: URL) throws -> FeedbackReport {
        try FeedbackReport(jsonData: Data(
            contentsOf: folder.appendingPathComponent(reportFileName)))
    }
}
#endif
