#if DEBUG
import XCTest
import ZIPFoundation
@testable import Waddle

/// The Debug-only feedback report store (issue 688). Every report here is
/// built from literals: the model takes plain values, so nothing in this
/// file needs an engine, a window or a setting.
final class FeedbackReportStoreTests: XCTestCase {
    /// Stands in for `Library/Application Support/Diagnostics`.
    var diagnostics: URL!
    var store: FeedbackReportStore!

    override func setUpWithError() throws {
        diagnostics = FileManager.default.temporaryDirectory
            .appendingPathComponent("feedback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: diagnostics,
                                                withIntermediateDirectories: true)
        store = FeedbackReportStore(diagnosticsDirectory: diagnostics)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: diagnostics)
    }

    // MARK: Fixtures

    /// 2026-12-14 19:03:07 UTC.
    private let base = Date(timeIntervalSince1970: 1_797_274_987)

    /// Not a picture: the store keeps the bytes it is given.
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02])

    /// A report with every optional part present, so a field that fails to
    /// round-trip cannot hide behind a nil.
    private func sessionReport(note: String = "FIRE sits under my thumb",
                               at date: Date? = nil) -> FeedbackReport {
        FeedbackReport(
            note: note,
            createdAt: date ?? base,
            screen: .session(name: "Freedoom: Phase 2", gameState: "gs=level map=MAP01 lt=412"),
            window: FeedbackReport.Window(
                size: FeedbackReport.Size(width: 669, height: 951),
                orientation: .landscapeLeft,
                safeArea: FeedbackReport.Insets(top: 59, left: 0, bottom: 34, right: 0.5),
                hinge: FeedbackReport.Hinge(
                    pose: .partiallyOpen,
                    foldBand: FeedbackReport.FoldBand(x: 0, y: 455.5, width: 669, height: 40,
                                                      isActive: true)),
                engineState: "win=669x951 px=2007x2853"),
            touch: FeedbackReport.TouchSetup(
                scheme: "modern",
                layoutOffsets: ["fireButton": FeedbackReport.Offset(x: -12.5, y: 30)],
                layoutDiameters: ["useButton": 72],
                tuning: FeedbackReport.Tuning(turnSpeed: 1.25, stickDeadZone: 0.1,
                                              moveSensitivity: 0.9),
                weaponSelector: "ring",
                controlHints: true),
            build: FeedbackReport.Build(appVersion: "1.7 (6)", iosVersion: "Version 27.1",
                                        device: "iPhone19,1", commit: "abc1234+",
                                        branch: "main", builtAt: "2026-12-14 18:55"))
    }

    private func launcherReport(at date: Date) -> FeedbackReport {
        var report = sessionReport(note: "", at: date)
        report.screen = .launcher
        report.window.hinge = nil
        report.window.engineState = nil
        return report
    }

    private func names(in folder: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: Save and read

    func testASavedReportReadsBackEqual() throws {
        let report = sessionReport()
        let id = try store.save(report, screenshotPNG: png,
                                breadcrumbs: "a\nb\n", sessionTail: "engine says hi\n")

        let stored = try store.read(id: id)
        XCTAssertEqual(stored.report, report)
        XCTAssertEqual(stored.id, id)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(stored.screenshot)), png)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(stored.breadcrumbs), encoding: .utf8),
                       "a\nb\n")
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(stored.sessionTail), encoding: .utf8),
                       "engine says hi\n")
    }

    func testEveryKindOfScreenReadsBackEqual() throws {
        var editor = launcherReport(at: base)
        editor.screen = .layoutEditor
        for report in [sessionReport(), launcherReport(at: base), editor] {
            let id = try store.save(report, screenshotPNG: png)
            XCTAssertEqual(try store.read(id: id).report, report)
        }
    }

    func testAnEmptyNoteAndAnInstantBetweenMillisecondsReadBackEqual() throws {
        // A Date is a binary fraction of a second; the report keeps it to
        // the millisecond, and the model does that rounding when the report
        // is made, not when it is written, so equal still means equal.
        let report = sessionReport(note: "",
                                   at: Date(timeIntervalSince1970: 1_797_274_987.123_456))
        XCTAssertEqual(report.createdAt, Date(timeIntervalSince1970: 1_797_274_987.123))

        let id = try store.save(report, screenshotPNG: png)
        XCTAssertEqual(try store.read(id: id).report, report)
    }

    func testAReportFolderIsNamedForItsUTCTimeAndFourHexDigits() throws {
        let id = try store.save(sessionReport(), screenshotPNG: png)

        XCTAssertNotNil(id.wholeMatch(of: #/20261214T190307Z-[0-9a-f]{4}/#), id)
        XCTAssertEqual(store.directory,
                       diagnostics.appendingPathComponent("Feedback", isDirectory: true))
        XCTAssertTrue(exists(store.directory.appendingPathComponent(id)))
    }

    func testTheFeedbackFolderIsKeptOutOfBackup() throws {
        try store.save(sessionReport(), screenshotPNG: png)

        let values = try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true,
                       "reports must not leave the device in an iCloud backup")
    }

    func testReportJSONIsPlainAndCarriesItsSchema() throws {
        let id = try store.save(sessionReport(), screenshotPNG: png)
        let url = store.directory.appendingPathComponent(id)
            .appendingPathComponent("report.json")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: url)) as? [String: Any])

        XCTAssertEqual(object["schema"] as? Int, 1)
        XCTAssertEqual(object["note"] as? String, "FIRE sits under my thumb")
        XCTAssertEqual(object["createdAt"] as? String, "2026-12-14T19:03:07.000Z")
        XCTAssertEqual(Set(object.keys),
                       ["schema", "note", "createdAt", "screen", "window", "touch", "build"])

        let screen = try XCTUnwrap(object["screen"] as? [String: Any])
        XCTAssertEqual(screen["kind"] as? String, "session")
        XCTAssertEqual(screen["session"] as? String, "Freedoom: Phase 2")
        XCTAssertEqual(screen["gameState"] as? String, "gs=level map=MAP01 lt=412")

        let window = try XCTUnwrap(object["window"] as? [String: Any])
        XCTAssertEqual(window["orientation"] as? String, "landscapeLeft")
        XCTAssertEqual(window["engineState"] as? String, "win=669x951 px=2007x2853")
        XCTAssertEqual((window["size"] as? [String: Any])?["width"] as? Double, 669)
        XCTAssertEqual((window["safeArea"] as? [String: Any])?["top"] as? Double, 59)
        let hinge = try XCTUnwrap(window["hinge"] as? [String: Any])
        XCTAssertEqual(hinge["pose"] as? String, "partiallyOpen")
        XCTAssertEqual((hinge["foldBand"] as? [String: Any])?["y"] as? Double, 455.5)

        let touch = try XCTUnwrap(object["touch"] as? [String: Any])
        XCTAssertEqual(touch["scheme"] as? String, "modern")
        XCTAssertEqual(touch["weaponSelector"] as? String, "ring")
        XCTAssertEqual(touch["controlHints"] as? Bool, true)
        XCTAssertEqual((touch["tuning"] as? [String: Any])?["turnSpeed"] as? Double, 1.25)
        XCTAssertEqual(((touch["layoutOffsets"] as? [String: Any])?["fireButton"]
                        as? [String: Any])?["x"] as? Double, -12.5)
        XCTAssertEqual((touch["layoutDiameters"] as? [String: Any])?["useButton"] as? Double, 72)

        let build = try XCTUnwrap(object["build"] as? [String: Any])
        XCTAssertEqual(build["commit"] as? String, "abc1234+")
        XCTAssertEqual(build["branch"] as? String, "main")
        XCTAssertEqual(build["builtAt"] as? String, "2026-12-14 18:55")
        XCTAssertEqual(build["device"] as? String, "iPhone19,1")
    }

    func testALauncherReportHasNoHingeOrEngineKeys() throws {
        let id = try store.save(launcherReport(at: base), screenshotPNG: png)
        let url = store.directory.appendingPathComponent(id)
            .appendingPathComponent("report.json")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: url)) as? [String: Any])

        XCTAssertEqual(object["screen"] as? [String: String], ["kind": "launcher"])
        let window = try XCTUnwrap(object["window"] as? [String: Any])
        XCTAssertEqual(Set(window.keys), ["size", "orientation", "safeArea"])
    }

    // MARK: The log files

    func testTheLogFilesAreAbsentWhenTheReportLeavesThemOut() throws {
        let id = try store.save(sessionReport(), screenshotPNG: png)

        XCTAssertEqual(try names(in: store.directory.appendingPathComponent(id)),
                       ["report.json", "screenshot.png"])
        let stored = try store.read(id: id)
        XCTAssertNil(stored.breadcrumbs)
        XCTAssertNil(stored.sessionTail)
    }

    func testEachLogFileIsWrittenOnlyWhenItsTextIsGiven() throws {
        let crumbs = try store.save(sessionReport(), screenshotPNG: png, breadcrumbs: "a\n")
        let session = try store.save(sessionReport(), screenshotPNG: png, sessionTail: "b\n")

        XCTAssertEqual(try names(in: store.directory.appendingPathComponent(crumbs)),
                       ["report.json", "screenshot.png", "breadcrumbs.txt"])
        XCTAssertEqual(try names(in: store.directory.appendingPathComponent(session)),
                       ["report.json", "screenshot.png", "session-tail.log"])
    }

    func testBreadcrumbTailIsTheLastFortyLines() throws {
        let log = BreadcrumbLog(directory: diagnostics)
        for index in 0..<45 {
            log.record(.sessionBegin(name: "game \(index)"),
                       at: Date(timeIntervalSince1970: TimeInterval(index)))
        }

        let tail = try XCTUnwrap(FeedbackReportStore.breadcrumbTail(in: diagnostics))
        let lines = tail.split(separator: "\n")
        XCTAssertEqual(lines.count, 40)
        XCTAssertTrue(try XCTUnwrap(lines.first).hasSuffix("session begin: game 5"), tail)
        XCTAssertTrue(try XCTUnwrap(lines.last).hasSuffix("session begin: game 44"), tail)
        XCTAssertTrue(tail.hasSuffix("\n"))
    }

    func testBreadcrumbTailIsNilWithNoTrail() {
        XCTAssertNil(FeedbackReportStore.breadcrumbTail(in: diagnostics))
    }

    func testSessionLogTailIsTheLastTwoHundredLinesOfTheNewestLog() throws {
        let old = diagnostics.appendingPathComponent("session-old.log")
        let current = diagnostics.appendingPathComponent("session-current.log")
        try Data("from the session before\n".utf8).write(to: old)
        try Data((0..<250).map { "line \($0)\n" }.joined().utf8).write(to: current)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-600)], ofItemAtPath: old.path)

        let tail = try XCTUnwrap(FeedbackReportStore.newestSessionLogTail(in: diagnostics))
        let lines = tail.split(separator: "\n")
        XCTAssertEqual(lines.count, 200)
        XCTAssertEqual(lines.first, "line 50")
        XCTAssertEqual(lines.last, "line 249")
    }

    func testSessionLogTailIsNilWithNoLogAndWithAnEmptyOne() throws {
        XCTAssertNil(FeedbackReportStore.newestSessionLogTail(in: diagnostics))

        try Data().write(to: diagnostics.appendingPathComponent("session-empty.log"))
        XCTAssertNil(FeedbackReportStore.newestSessionLogTail(in: diagnostics))
    }

    func testTailKeepsBlankLinesAndAnUnfinishedLastLine() {
        XCTAssertEqual(FeedbackReportStore.tail(of: "a\n\nb\nc", lines: 3), "\nb\nc\n")
        XCTAssertEqual(FeedbackReportStore.tail(of: "a\nb\n", lines: 5), "a\nb\n")
        XCTAssertEqual(FeedbackReportStore.tail(of: "", lines: 5), "")
    }

    // MARK: List

    func testTheListIsNewestFirst() throws {
        // Saved out of order, and two of them inside one second, so neither
        // the order of saving nor the folder's name to the second decides.
        let middle = try store.save(launcherReport(at: base.addingTimeInterval(60)),
                                    screenshotPNG: png)
        let newest = try store.save(launcherReport(at: base.addingTimeInterval(60.5)),
                                    screenshotPNG: png)
        let oldest = try store.save(launcherReport(at: base), screenshotPNG: png)

        let list = store.list()
        XCTAssertEqual(list.map(\.id), [newest, middle, oldest])
        XCTAssertEqual(list.map { $0.report?.createdAt },
                       [base.addingTimeInterval(60.5), base.addingTimeInterval(60), base])
        XCTAssertFalse(list.contains(where: \.isUnreadable))
    }

    func testReportsInsideOneSecondAreOrderedByTheirOwnTime() throws {
        // Their folders share a timestamp and differ only in four random
        // hex digits, so an order taken from the names would be right for
        // all six about once in 720 runs.
        let offsets: [TimeInterval] = [0.3, 0.9, 0.1, 0.7, 0.5, 0.0]
        var idByOffset: [TimeInterval: String] = [:]
        for offset in offsets {
            idByOffset[offset] = try store.save(
                launcherReport(at: base.addingTimeInterval(offset)), screenshotPNG: png)
        }

        XCTAssertEqual(store.list().map(\.id),
                       offsets.sorted(by: >).map { idByOffset[$0] })
    }

    func testTheListIsEmptyBeforeAnythingIsSaved() {
        XCTAssertEqual(store.list(), [])
    }

    func testAFolderWithACorruptReportIsListedAsUnreadableAndCanBeDeleted() throws {
        let good = try store.save(launcherReport(at: base), screenshotPNG: png)
        let bad = try store.save(launcherReport(at: base.addingTimeInterval(60)),
                                 screenshotPNG: png)
        let badFolder = store.directory.appendingPathComponent(bad)
        try Data("{not json".utf8).write(to: badFolder.appendingPathComponent("report.json"))

        let list = store.list()
        XCTAssertEqual(list.map(\.id), [bad, good],
                       "a damaged report keeps its place, by the time in its folder's name")
        XCTAssertTrue(list[0].isUnreadable)
        XCTAssertNil(list[0].report)
        XCTAssertEqual(list[1].report, launcherReport(at: base),
                       "one damaged folder must not cost the list the others")
        XCTAssertThrowsError(try store.read(id: bad)) { error in
            XCTAssertEqual(error as? FeedbackReportStore.StoreError, .unreadable(bad))
        }

        try store.delete(id: bad)
        XCTAssertFalse(exists(badFolder))
        XCTAssertEqual(store.list().map(\.id), [good])
    }

    func testAFolderWithNoReportFileOrAnOddNameIsListedAsUnreadableAndCanBeDeleted() throws {
        let noReport = store.directory.appendingPathComponent("20261214T190307Z-0000")
        let oddName = store.directory.appendingPathComponent("not a report")
        for folder in [noReport, oddName] {
            try FileManager.default.createDirectory(at: folder,
                                                    withIntermediateDirectories: true)
        }
        // Valid JSON that is not a report is as unreadable as no JSON.
        try Data("{\"schema\": 1}".utf8)
            .write(to: oddName.appendingPathComponent("report.json"))

        XCTAssertEqual(store.list().map(\.id), ["20261214T190307Z-0000", "not a report"])
        XCTAssertTrue(store.list().allSatisfy(\.isUnreadable))

        try store.delete(id: "not a report")
        try store.delete(id: "20261214T190307Z-0000")
        XCTAssertEqual(store.list(), [])
    }

    func testTheListSkipsLooseFilesAndHiddenFolders() throws {
        let id = try store.save(launcherReport(at: base), screenshotPNG: png)
        try Data("x".utf8).write(to: store.directory.appendingPathComponent(".DS_Store"))
        try Data("x".utf8).write(to: store.directory.appendingPathComponent("stray.txt"))
        try FileManager.default.createDirectory(
            at: store.directory.appendingPathComponent(".staging-half-written"),
            withIntermediateDirectories: true)

        XCTAssertEqual(store.list().map(\.id), [id])
    }

    func testTheReaderIgnoresFilesAndKeysItDoesNotKnow() throws {
        let report = sessionReport()
        let id = try store.save(report, screenshotPNG: png)
        let folder = store.directory.appendingPathComponent(id)
        // What a later build adds: a file beside the others and keys in the JSON.
        try png.write(to: folder.appendingPathComponent("markup.png"))
        let reportURL = folder.appendingPathComponent("report.json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: reportURL)) as? [String: Any])
        object["markup"] = ["strokes": 3]
        try JSONSerialization.data(withJSONObject: object).write(to: reportURL)

        XCTAssertEqual(try store.read(id: id).report, report)
        XCTAssertEqual(store.list().map(\.report), [report])
    }

    func testAReportWithANewerSchemaIsListedAsUnreadableAndCanBeDeleted() throws {
        let newer = FeedbackReport.currentSchema + 1
        let id = try store.save(sessionReport(), screenshotPNG: png)
        let folder = store.directory.appendingPathComponent(id)
        let reportURL = folder.appendingPathComponent("report.json")
        // Every field is one this build could decode: only the number says
        // that they may not mean what they mean here.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: reportURL)) as? [String: Any])
        object["schema"] = newer
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: reportURL)

        XCTAssertThrowsError(try FeedbackReport(jsonData: data)) { error in
            XCTAssertEqual(error as? FeedbackReport.NewerSchema,
                           FeedbackReport.NewerSchema(schema: newer))
        }
        XCTAssertEqual(store.list().map(\.id), [id])
        XCTAssertEqual(store.list().map(\.isUnreadable), [true])
        XCTAssertThrowsError(try store.read(id: id)) { error in
            XCTAssertEqual(error as? FeedbackReportStore.StoreError, .unreadable(id))
        }

        try store.delete(id: id)
        XCTAssertFalse(exists(folder))
    }

    // MARK: Abandoned saves

    /// A staging folder as a process that died inside `save` leaves it,
    /// last touched `age` seconds ago.
    private func plantStagingFolder(_ name: String, age: TimeInterval) throws -> URL {
        let folder = store.directory.appendingPathComponent(".staging-" + name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appendingPathComponent("screenshot.png"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: folder.path)
        return folder
    }

    func testASaveRemovesAnOldStagingFolderAndLeavesAFreshOneAlone() throws {
        let old = try plantStagingFolder("20261214T190307Z-0001", age: 2 * 3600)
        let recent = try plantStagingFolder("20261214T190307Z-0002", age: 30 * 60)
        let fresh = try plantStagingFolder("20261214T190307Z-0003", age: 0)

        // Reports are never swept, however old their folder is.
        let first = try store.save(launcherReport(at: base), screenshotPNG: png)
        XCTAssertFalse(exists(old), "an abandoned save must not keep its screenshot for ever")
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-30 * 86400)],
            ofItemAtPath: store.directory.appendingPathComponent(first).path)
        let second = try store.save(launcherReport(at: base.addingTimeInterval(60)),
                                    screenshotPNG: png)

        XCTAssertTrue(exists(recent), "younger than the limit")
        XCTAssertEqual(try names(in: fresh), ["screenshot.png"],
                       "this could be a save in progress on another thread")
        XCTAssertEqual(store.list().map(\.id), [second, first])
    }

    func testConcurrentSavesDoNotSweepEachOther() throws {
        let old = try plantStagingFolder("20261214T190307Z-0001", age: 2 * 3600)
        let store = try XCTUnwrap(self.store)
        let png = self.png
        // One second apart, so no two of them draw from the same 65536 names.
        let reports = (0..<400).map { launcherReport(at: base.addingTimeInterval(TimeInterval($0))) }

        DispatchQueue.concurrentPerform(iterations: reports.count) { index in
            do {
                try store.save(reports[index], screenshotPNG: png)
            } catch {
                XCTFail("save \(index): \(error)")
            }
        }

        XCTAssertEqual(store.list().map(\.report), reports.reversed())
        XCTAssertFalse(exists(old))
        XCTAssertEqual(try names(in: store.directory).filter { $0.hasPrefix(".") }, [])
    }

    // MARK: Delete

    func testDeleteRemovesTheFolderAndOnlyThatOne() throws {
        let kept = try store.save(launcherReport(at: base), screenshotPNG: png)
        let gone = try store.save(sessionReport(at: base.addingTimeInterval(60)),
                                  screenshotPNG: png, breadcrumbs: "a\n", sessionTail: "b\n")

        try store.delete(id: gone)

        XCTAssertFalse(exists(store.directory.appendingPathComponent(gone)))
        XCTAssertTrue(exists(store.directory.appendingPathComponent(kept)))
        XCTAssertEqual(store.list().map(\.id), [kept])
        XCTAssertThrowsError(try store.read(id: gone)) { error in
            XCTAssertEqual(error as? FeedbackReportStore.StoreError, .notFound(gone))
        }
    }

    func testDeleteAllRemovesEveryReport() throws {
        let ids = try (0..<3).map {
            try store.save(launcherReport(at: base.addingTimeInterval(TimeInterval($0))),
                           screenshotPNG: png)
        }
        let unreadable = store.directory.appendingPathComponent("20261214T190307Z-0000")
        try FileManager.default.createDirectory(at: unreadable,
                                                withIntermediateDirectories: true)
        // Something outside the store, which delete-all must leave alone.
        let breadcrumbs = diagnostics.appendingPathComponent(BreadcrumbLog.fileName)
        BreadcrumbLog(directory: diagnostics).record(.appLaunch)

        try store.deleteAll()

        for id in ids {
            XCTAssertFalse(exists(store.directory.appendingPathComponent(id)), id)
        }
        XCTAssertFalse(exists(unreadable))
        XCTAssertEqual(store.list(), [])
        XCTAssertTrue(exists(breadcrumbs))

        // And the store still works afterwards.
        let again = try store.save(launcherReport(at: base), screenshotPNG: png)
        XCTAssertEqual(store.list().map(\.id), [again])
    }

    func testDeleteAllWithNothingSavedIsNotAnError() {
        XCTAssertNoThrow(try store.deleteAll())
    }

    func testAnIDThatIsAPathIsRefusedAndDeletesNothing() throws {
        let outside = diagnostics.appendingPathComponent("session-a.log")
        try Data("engine says hi".utf8).write(to: outside)
        try store.save(launcherReport(at: base), screenshotPNG: png)

        for id in ["../session-a.log", "..", ".", "", "a/b"] {
            XCTAssertThrowsError(try store.delete(id: id), id) { error in
                XCTAssertEqual(error as? FeedbackReportStore.StoreError, .invalidID(id))
            }
            XCTAssertThrowsError(try store.read(id: id), id)
        }
        XCTAssertTrue(exists(outside))
        XCTAssertEqual(store.list().count, 1)
    }

    func testDeletingAReportThatIsNotThereThrowsNotFound() {
        XCTAssertThrowsError(try store.delete(id: "20261214T190307Z-ffff")) { error in
            XCTAssertEqual(error as? FeedbackReportStore.StoreError,
                           .notFound("20261214T190307Z-ffff"))
        }
    }

    // MARK: Export Diagnostics leaves reports out

    func testExportDiagnosticsLeavesEveryFeedbackReportOut() throws {
        // A diagnostics directory holding one of everything the exporter
        // bundles, and a feedback report with every file a report can have.
        try Data("engine says hi".utf8)
            .write(to: diagnostics.appendingPathComponent("session-a.log"))
        try Data("{}".utf8)
            .write(to: diagnostics.appendingPathComponent("metrickit-2026-b.json"))
        BreadcrumbLog(directory: diagnostics).record(.appLaunch)
        let id = try store.save(sessionReport(), screenshotPNG: png,
                                breadcrumbs: "a\n", sessionTail: "b\n")
        XCTAssertEqual(try names(in: store.directory.appendingPathComponent(id)).count, 4)

        let zip = try DiagnosticsExporter.export(diagnosticsDirectory: diagnostics,
                                                 libraryLines: [])

        // Whole paths, not last components: a report copied in as a folder
        // would arrive as Feedback/<id>/report.json.
        let archive = try Archive(url: zip, accessMode: .read)
        let paths = Set(archive.map(\.path))
        XCTAssertEqual(paths,
                       ["info.txt", "session-a.log", "metrickit-2026-b.json",
                        BreadcrumbLog.fileName, UsageStore.fileName],
                       "feedback reports are not part of Export Diagnostics")
        for path in paths {
            XCTAssertFalse(path.contains(FeedbackReportStore.folderName), path)
            XCTAssertFalse(path.contains(id), path)
        }
        let leaked = Set(paths.map { ($0 as NSString).lastPathComponent })
            .intersection([FeedbackReportStore.reportFileName,
                           FeedbackReportStore.screenshotFileName,
                           FeedbackReportStore.breadcrumbsFileName,
                           FeedbackReportStore.sessionTailFileName])
        XCTAssertEqual(leaked, [])
    }

    // MARK: From the app's own types

    func testTouchSetupTakesTheAppsOwnTypesAsPlainValues() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -12.5, y: 30)
        overrides.setDiameter(72, for: .use)

        let setup = FeedbackReport.TouchSetup(
            scheme: .classic, overrides: overrides,
            tuning: TouchTuning(turnSpeed: 1.25, stickDeadZone: 0.1, moveSensitivity: 0.9),
            weaponSelector: .grid, controlHints: false)

        XCTAssertEqual(setup, FeedbackReport.TouchSetup(
            scheme: "classic",
            layoutOffsets: ["fireButton": FeedbackReport.Offset(x: -12.5, y: 30)],
            layoutDiameters: ["useButton": 72],
            tuning: FeedbackReport.Tuning(turnSpeed: 1.25, stickDeadZone: 0.1,
                                          moveSensitivity: 0.9),
            weaponSelector: "grid", controlHints: false))
    }

    /// A control drawn fainter is in the report, so that it shows what the
    /// tester saw (review of pull request 703); a report from before
    /// opacities still reads, as one with every control at full.
    func testTheTouchSetupRecordsEachControlsOpacity() throws {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides.setOpacity(0.5, for: .menu)
        overrides.setOpacity(0.4, for: .fire)
        let setup = FeedbackReport.TouchSetup(
            scheme: .modern, overrides: overrides,
            tuning: TouchTuning(turnSpeed: 1, stickDeadZone: 0.1, moveSensitivity: 1),
            weaponSelector: .grid, controlHints: true)
        XCTAssertEqual(setup.layoutOpacities, ["menuButton": 0.5, "fireButton": 0.4])

        let data = try JSONEncoder().encode(setup)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((object["layoutOpacities"] as? [String: Any])?["menuButton"] as? Double, 0.5)
        XCTAssertEqual(try JSONDecoder().decode(FeedbackReport.TouchSetup.self, from: data), setup)

        var older = object
        older.removeValue(forKey: "layoutOpacities")
        let read = try JSONDecoder().decode(FeedbackReport.TouchSetup.self,
                                            from: JSONSerialization.data(withJSONObject: older))
        XCTAssertNil(read.layoutOpacities)
        XCTAssertEqual(read.layoutDiameters, setup.layoutDiameters)

        let full = FeedbackReport.TouchSetup(
            scheme: .modern, overrides: .none,
            tuning: TouchTuning(turnSpeed: 1, stickDeadZone: 0.1, moveSensitivity: 1),
            weaponSelector: .grid, controlHints: true)
        XCTAssertNil(full.layoutOpacities, "every control at full")
    }

    func testCurrentTouchSetupReadsTheGivenDefaults() throws {
        let suite = "feedback-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(2.0, forKey: TouchTuning.turnSpeedKey)
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.menu] = CGPoint(x: 4, y: 8)
        var layouts = TouchOverlayLayoutSet()
        layouts.keepApart()
        layouts[.sideways] = overrides
        layouts.save(to: defaults)

        let setup = FeedbackReport.TouchSetup.current(shape: .sideways, defaults: defaults)
        XCTAssertEqual(FeedbackReport.TouchSetup.current(shape: .upright, defaults: defaults).layoutOffsets, [:],
                       "the report names the layout of another shape")

        XCTAssertEqual(setup.tuning.turnSpeed, 2.0)
        XCTAssertEqual(setup.layoutOffsets, ["menuButton": FeedbackReport.Offset(x: 4, y: 8)])
        XCTAssertEqual(setup.layoutDiameters, [:])
    }

    func testBuildAndFoldBandTakeTheAppsOwnTypes() {
        let build = FeedbackReport.Build(
            facts: DeviceFacts(appVersion: "1.7 (6)", iosVersion: "Version 27.1",
                               device: "iPhone19,1"),
            commit: "abc1234", branch: "main", builtAt: "2026-12-14 18:55")
        XCTAssertEqual(build.appVersion, "1.7 (6)")
        XCTAssertEqual(build.iosVersion, "Version 27.1")
        XCTAssertEqual(build.device, "iPhone19,1")
        XCTAssertEqual(FeedbackReport.Build.current.commit, BuildInfo.commit)
        XCTAssertEqual(FeedbackReport.Build.current.builtAt, BuildInfo.builtAt)

        let band = FeedbackReport.FoldBand(FoldDivision(
            frame: CGRect(x: 0, y: 455.5, width: 669, height: 40), isActive: false))
        XCTAssertEqual(band, FeedbackReport.FoldBand(x: 0, y: 455.5, width: 669, height: 40,
                                                     isActive: false))
        XCTAssertEqual(FeedbackReport.Size(CGSize(width: 402, height: 874)),
                       FeedbackReport.Size(width: 402, height: 874))
    }

    // MARK: Timestamps

    func testTimestampsRoundTripToTheMillisecond() throws {
        let date = Date(timeIntervalSince1970: 1_797_274_987.25)
        XCTAssertEqual(FeedbackReportDate.string(from: date), "2026-12-14T19:03:07.250Z")
        XCTAssertEqual(FeedbackReportDate.date(from: "2026-12-14T19:03:07.250Z"), date)
        XCTAssertEqual(FeedbackReportDate.folderStamp(from: date), "20261214T190307Z")
        XCTAssertEqual(FeedbackReportDate.date(fromFolderStamp: "20261214T190307Z"), base)

        // Every millisecond of a second comes back as itself: none is lost
        // to a formatter rounding a binary fraction the other way.
        for millisecond in 0..<1000 {
            let instant = base.addingTimeInterval(TimeInterval(millisecond) / 1000)
            let text = FeedbackReportDate.string(from: instant)
            XCTAssertTrue(text.hasSuffix(String(format: ".%03dZ", millisecond)), text)
            XCTAssertEqual(FeedbackReportDate.date(from: text),
                           FeedbackReportDate.toMillisecond(instant), text)
        }
    }

    func testATimestampThatIsNotOneIsRefused() {
        for text in ["", "2026-12-14", "2026-12-14T19:03:07Z", "2026-13-14T19:03:07.000Z",
                     "2026-12-14T19:03:07.000", "2026-12-14T19:03:07.000Zjunk",
                     "٢٠٢٦-12-14T19:03:07.000Z"] {
            XCTAssertNil(FeedbackReportDate.date(from: text), text)
        }
        XCTAssertNil(FeedbackReportDate.date(fromFolderStamp: "not a report"))
        XCTAssertNil(FeedbackReportDate.date(fromFolderStamp: "20261214T190307"))
    }
}
#endif
