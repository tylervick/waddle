#if DEBUG
import XCTest
@testable import Waddle

/// The screenshot trigger and its banner (issue #690), by posting the
/// notification iOS posts, and the note sheet Add Note opens (issue #691).
/// The banner is the real one, in the test host's window scene, and its
/// buttons are pressed the way a touch presses them. The sheet and the
/// engine are stand-ins that record what they were asked to do.
@MainActor
final class FeedbackCaptureTests: XCTestCase {
    private var diagnostics: URL!
    private var store: FeedbackReportStore!
    private var defaults: UserDefaults!
    private var suite: String!
    private let center = NotificationCenter()
    private var clock = ContinuousClock.now
    private var snapshots = 0
    private var capture: FeedbackCapture!
    private var sheet: RecordingSheet!
    private var engine: FeedbackGamePause.EngineState?
    private var pausePresses = 0
    private let logReads = Counter()

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }

    override func setUp() async throws {
        let id = UUID().uuidString
        suite = "feedback-capture-\(id)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        diagnostics = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        store = FeedbackReportStore(diagnosticsDirectory: diagnostics)
        makeCapture()
    }

    override func tearDown() async throws {
        capture.banner.hide()
        capture = nil
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: diagnostics)
    }

    private func makeCapture(offerDuration: TimeInterval = 60) {
        sheet = RecordingSheet()
        capture = FeedbackCapture(
            defaults: defaults, center: center, store: store,
            banner: FeedbackBanner(offerDuration: offerDuration),
            now: { [unowned self] in clock },
            takeSnapshot: { [unowned self] _ in
                snapshots += 1
                return Self.snapshot(number: snapshots)
            },
            sheet: sheet,
            pause: FeedbackGamePause(read: { [unowned self] in engine },
                                     pressPause: { [unowned self] in pausePresses += 1 },
                                     pollInterval: nil),
            logTails: { [logReads] in
                logReads.add()
                return FeedbackLogTails(breadcrumbs: "crumb\n", sessionTail: "tail\n")
            })
    }

    /// Stands in for the sheet's window: keeps what it was handed, and Save
    /// and Cancel are called the way the sheet's buttons call them.
    final class RecordingSheet: FeedbackSheetPresenting {
        private(set) var draft: FeedbackDraft?
        private(set) var presented = 0
        private(set) var dismissed = 0
        private var save: (@MainActor () -> Void)?
        private var cancel: (@MainActor () -> Void)?

        var isUp: Bool { presented > dismissed }

        func present(_ draft: FeedbackDraft, save: @escaping @MainActor () -> Void,
                     cancel: @escaping @MainActor () -> Void) {
            self.draft = draft
            self.save = save
            self.cancel = cancel
            presented += 1
        }

        func dismiss() { dismissed += 1 }

        func tapSave() { save?() }
        func tapCancel() { cancel?() }
    }

    /// Told apart by the window width in the report.
    private static func snapshot(number: Int) -> FeedbackSnapshot {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        return FeedbackSnapshot(
            report: FeedbackReport(
                note: "", createdAt: Date(timeIntervalSince1970: 1_797_274_987 + Double(number)),
                screen: .launcher,
                window: FeedbackReport.Window(
                    size: FeedbackReport.Size(width: Double(number), height: 874), orientation: .portrait,
                    safeArea: FeedbackReport.Insets(top: 62, left: 0, bottom: 34, right: 0)),
                touch: .current(shape: .upright), build: .current),
            image: image)
    }

    private func switchOn(_ on: Bool = true) {
        defaults.set(on, forKey: FeedbackCapture.userDefaultsKey)
        capture.settingDidChange()
    }

    /// One screenshot as a phone reports it: the notification twice, back
    /// to back. The clock then moves on past the second delivery.
    private func takeScreenshot(deliveries: Int = 2) {
        for _ in 0..<deliveries {
            center.post(name: UIApplication.userDidTakeScreenshotNotification, object: UIApplication.shared)
            clock += .milliseconds(1)
        }
        clock += .seconds(1)
    }

    private var bannerWindows: [FeedbackBannerWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).compactMap { $0 as? FeedbackBannerWindow }.filter { !$0.isHidden }
    }

    private func find(_ identifier: String) -> UIView? {
        func search(_ view: UIView) -> UIView? {
            if view.accessibilityIdentifier == identifier { return view }
            return view.subviews.lazy.compactMap(search).first
        }
        return capture.banner.window?.rootViewController?.view.flatMap(search)
    }

    private var bannerText: String? { (find("feedbackBannerText") as? UILabel)?.text }

    private func press(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) throws {
        try XCTUnwrap(find(identifier) as? UIButton, "no \(identifier)", file: file, line: line)
            .sendActions(for: .primaryActionTriggered)
    }

    private func wait(_ what: String, timeout: TimeInterval = 10, until condition: () -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    // MARK: The switch

    func testWithTheSwitchOffNothingIsCapturedAndNoBannerIsShown() {
        capture.settingDidChange()
        takeScreenshot()
        XCTAssertEqual(snapshots, 0, "captured with Feedback Capture off")
        XCTAssertTrue(bannerWindows.isEmpty, "a banner came up with Feedback Capture off")
    }

    func testSwitchingOffStopsObservingAndTakesTheBannerDown() {
        switchOn()
        takeScreenshot()
        XCTAssertEqual(bannerWindows.count, 1)
        switchOn(false)
        XCTAssertTrue(bannerWindows.isEmpty)
        takeScreenshot()
        XCTAssertEqual(snapshots, 1, "still observing after the switch went off")
    }

    func testSwitchingOnTwiceObservesOnce() {
        switchOn()
        switchOn()
        takeScreenshot(deliveries: 1)
        XCTAssertEqual(snapshots, 1)
    }

    // MARK: The banner and the sheet

    func testAScreenshotShowsTheBannerAndAddNoteOpensTheSheetOnThatCapture() throws {
        switchOn()
        takeScreenshot()
        XCTAssertEqual(bannerWindows.count, 1)
        XCTAssertEqual(bannerText, "Screenshot taken")
        XCTAssertEqual((find("feedbackAddButton") as? UIButton)?.configuration?.title, "Add Note")
        XCTAssertFalse(sheet.isUp, "the sheet opened before Add Note")

        try press("feedbackAddButton")
        XCTAssertTrue(bannerWindows.isEmpty, "the banner stayed up over the sheet")
        XCTAssertTrue(sheet.isUp, "Add Note opened no sheet")
        XCTAssertEqual(sheet.draft?.snapshot.report, Self.snapshot(number: 1).report)
        XCTAssertEqual(sheet.draft?.note, "")
        XCTAssertEqual(sheet.draft?.includesLogTail, true, "the log tail starts switched on")
        XCTAssertEqual(store.list(), [], "a report exists before Save")
    }

    func testSaveWritesTheReportWithTheNoteAndSaysSo() async throws {
        switchOn()
        takeScreenshot()
        try press("feedbackAddButton")
        let draft = try XCTUnwrap(sheet.draft)
        draft.note = "  The fire button sits on the fold.\nSecond line\n "
        sheet.tapSave()
        XCTAssertFalse(sheet.isUp, "Save left the sheet up")
        XCTAssertNil(capture.draft)

        await wait("Save never said it saved") { self.bannerText == "Saved report" }
        XCTAssertEqual(store.list().count, 1)
        let saved = try store.read(id: XCTUnwrap(store.list().first).id)
        XCTAssertEqual(saved.report.note, "The fire button sits on the fold.\nSecond line")
        var expected = Self.snapshot(number: 1).report
        expected.note = saved.report.note
        XCTAssertEqual(saved.report, expected)
        XCTAssertNotNil(UIImage(contentsOfFile: try XCTUnwrap(saved.screenshot).path))
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(saved.breadcrumbs), encoding: .utf8), "crumb\n")
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(saved.sessionTail), encoding: .utf8), "tail\n")
        XCTAssertEqual(capture.reports.entries.map(\.id), store.list().map(\.id),
                       "the list in Settings was not read again")

        await wait("\"Saved report\" never went away") { self.bannerWindows.isEmpty }
        XCTAssertEqual(store.list().count, 1)
    }

    /// Issue #691: switching the log tail off leaves both log files out.
    func testWithTheLogTailOffTheReportHasNeitherLogFile() async throws {
        switchOn()
        takeScreenshot()
        try press("feedbackAddButton")
        try XCTUnwrap(sheet.draft).includesLogTail = false
        sheet.tapSave()
        await wait("never saved") { self.bannerText == "Saved report" }
        let saved = try store.read(id: XCTUnwrap(store.list().first).id)
        XCTAssertNil(saved.breadcrumbs)
        XCTAssertNil(saved.sessionTail)
        XCTAssertNotNil(saved.screenshot)
        let files = try FileManager.default.contentsOfDirectory(atPath: saved.folder.path).sorted()
        XCTAssertEqual(files, [FeedbackReportStore.reportFileName, FeedbackReportStore.screenshotFileName])
        XCTAssertEqual(logReads.value, 0, "the logs were read for a report that leaves them out")
    }

    func testCancelWritesNothing() async throws {
        switchOn()
        takeScreenshot()
        try press("feedbackAddButton")
        try XCTUnwrap(sheet.draft).note = "never mind"
        sheet.tapCancel()
        XCTAssertFalse(sheet.isUp, "Cancel left the sheet up")
        XCTAssertNil(capture.draft)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(store.list(), [])
        XCTAssertTrue(bannerWindows.isEmpty, "Cancel put a banner up")
        // Save after Cancel, as a second tap that arrives late, does nothing.
        sheet.tapSave()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(store.list(), [])
    }

    func testPressingAddNoteTwiceOpensOneSheet() async throws {
        switchOn()
        takeScreenshot()
        let add = try XCTUnwrap(find("feedbackAddButton") as? UIButton)
        add.sendActions(for: .primaryActionTriggered)
        add.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(sheet.presented, 1)
        sheet.tapSave()
        sheet.tapSave()
        await wait("never saved") { self.bannerText == "Saved report" }
        XCTAssertEqual(store.list().count, 1)
    }

    func testAScreenshotWhileTheSheetIsOpenOffersNothing() throws {
        switchOn()
        takeScreenshot()
        try press("feedbackAddButton")
        takeScreenshot()
        XCTAssertEqual(snapshots, 1, "the sheet itself was captured")
        XCTAssertTrue(bannerWindows.isEmpty, "a banner came up over the sheet")
        XCTAssertEqual(sheet.draft?.snapshot.report, Self.snapshot(number: 1).report)
    }

    func testSwitchingOffWithTheSheetOpenClosesItAndWritesNothing() throws {
        switchOn()
        takeScreenshot()
        try press("feedbackAddButton")
        switchOn(false)
        XCTAssertFalse(sheet.isUp)
        XCTAssertNil(capture.draft)
        XCTAssertEqual(store.list(), [])
    }

    func testDismissSavesNothing() async throws {
        switchOn()
        takeScreenshot()
        try press("feedbackDismissButton")
        await wait("the banner stayed up after Dismiss") { self.bannerWindows.isEmpty }
        XCTAssertEqual(store.list(), [])
        XCTAssertFalse(sheet.isUp)
    }

    func testTimingOutSavesNothing() async {
        XCTAssertEqual(FeedbackBanner.offerDuration, 5)
        makeCapture(offerDuration: 0.2)
        switchOn()
        takeScreenshot()
        XCTAssertEqual(bannerWindows.count, 1)
        await wait("the banner never timed out") { self.bannerWindows.isEmpty }
        XCTAssertEqual(store.list(), [])
        XCTAssertFalse(sheet.isUp)
    }

    // MARK: The game under the sheet

    private static let level = FeedbackGamePause.EngineState(inLevel: true, menuActive: false, paused: false)

    func testTheSheetPausesALevelAndResumesItOnSave() async throws {
        engine = Self.level
        switchOn()
        takeScreenshot()
        XCTAssertEqual(pausePresses, 0, "the banner paused the game")
        try press("feedbackAddButton")
        XCTAssertEqual(pausePresses, 1, "opening the sheet did not pause the level")
        engine?.paused = true
        sheet.tapSave()
        XCTAssertEqual(pausePresses, 2, "saving did not resume the level")
        await wait("never saved") { self.bannerText == "Saved report" }
    }

    func testTheSheetResumesALevelOnCancel() throws {
        engine = Self.level
        switchOn()
        takeScreenshot()
        try press("feedbackAddButton")
        engine?.paused = true
        sheet.tapCancel()
        XCTAssertEqual(pausePresses, 2)
    }

    func testTheSheetLeavesAGameThePlayerPausedAsItWas() throws {
        engine = FeedbackGamePause.EngineState(inLevel: true, menuActive: false, paused: true)
        switchOn()
        takeScreenshot()
        try press("feedbackAddButton")
        sheet.tapCancel()
        XCTAssertEqual(pausePresses, 0)
    }

    // MARK: Two notifications, one screenshot

    func testTheSecondDeliveryOfOneScreenshotIsTheSameScreenshot() async throws {
        switchOn()
        takeScreenshot(deliveries: 2)
        XCTAssertEqual(snapshots, 1, "one screenshot was captured twice")
        XCTAssertEqual(bannerWindows.count, 1)
        try press("feedbackAddButton")
        XCTAssertEqual(sheet.presented, 1)
        sheet.tapSave()
        await wait("never saved") { self.bannerText == "Saved report" }
        XCTAssertEqual(store.list().count, 1, "one screenshot became two reports")
    }

    func testASecondScreenshotReplacesTheOneOnOffer() async throws {
        switchOn()
        takeScreenshot()
        takeScreenshot()
        XCTAssertEqual(snapshots, 2)
        XCTAssertEqual(bannerWindows.count, 1, "banners stacked")
        try press("feedbackAddButton")
        XCTAssertEqual(sheet.draft?.snapshot.report, Self.snapshot(number: 2).report)
        sheet.tapSave()
        await wait("never saved") { self.bannerText == "Saved report" }
        XCTAssertEqual(store.list().map(\.report), [Self.snapshot(number: 2).report])
    }

    // MARK: The window

    func testOnlyTheCapsuleTakesTouchesAndTheWindowIsNeverKey() throws {
        switchOn()
        takeScreenshot()
        let window = try XCTUnwrap(capture.banner.window)
        window.layoutIfNeeded()
        let capsule = try XCTUnwrap((window.rootViewController as? FeedbackBannerController)?.capsule)
        let add = try XCTUnwrap(find("feedbackAddButton"))
        XCTAssertNotNil(window.hitTest(add.convert(CGPoint(x: add.bounds.midX, y: add.bounds.midY), to: window),
                                       with: nil))
        XCTAssertNil(window.hitTest(CGPoint(x: capsule.frame.midX, y: capsule.frame.maxY + 5), with: nil))
        XCTAssertNil(window.hitTest(CGPoint(x: window.bounds.midX, y: window.bounds.midY), with: nil))
        XCTAssertFalse(window.canBecomeKey)
        XCTAssertFalse(window.isKeyWindow)
        XCTAssertGreaterThan(window.windowLevel, .alert)
        XCTAssertTrue(window.bounds.inset(by: window.safeAreaInsets).contains(capsule.frame), "\(capsule.frame)")
        // Not on MAP or MENU, which stay pressable under the banner.
        XCTAssertLessThanOrEqual(capsule.frame.width, TouchLayoutEditorToolbar.availableWidth(
            in: window.bounds.inset(by: window.safeAreaInsets).size))
    }

    /// The real snapshot, of the test host's own window.
    func testTheSnapshotOfTheLauncherIsAPictureOfItsWindow() throws {
        let window = try XCTUnwrap(FeedbackSnapshot.launcherWindow)
        let snapshot = try XCTUnwrap(FeedbackSnapshot.take(library: nil, pose: nil))
        XCTAssertEqual(snapshot.report.screen, .launcher)
        XCTAssertEqual(snapshot.report.window.size, FeedbackReport.Size(window.bounds.size))
        XCTAssertNil(snapshot.report.window.hinge)
        XCTAssertNil(snapshot.report.window.engineState)
        XCTAssertEqual(snapshot.image.size, window.bounds.size)
        XCTAssertLessThanOrEqual(snapshot.image.scale, FeedbackSnapshot.maximumScale)
    }

    // MARK: Where it goes

    private let duoTall = CGRect(x: 0, y: 0, width: 669, height: 951)
    private let duoWide = CGRect(x: 0, y: 0, width: 951, height: 669)

    private func area(_ bounds: CGRect, insets: UIEdgeInsets = .zero, bent: Bool,
                      fold: CGRect?, active: Bool = true) -> CGRect {
        FeedbackBannerPlacement.area(bounds: bounds, safeAreaInsets: insets, hingePartiallyOpen: bent,
                                     divisions: fold.map { [FoldDivision(frame: $0, isActive: active)] } ?? [])
    }

    func testFlatItGoesAtTheTopOfTheSafeArea() {
        let insets = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        let phone = CGRect(x: 0, y: 0, width: 402, height: 874)
        let place = area(phone, insets: insets, bent: false, fold: nil)
        XCTAssertEqual(place, phone.inset(by: insets))
        let frame = FeedbackBannerPlacement.frame(for: CGSize(width: 200, height: 60), in: place)
        XCTAssertEqual(frame, CGRect(x: 101, y: 66, width: 200, height: 60))
        // An open Duo lying flat reports its band too, inactive.
        let band = CGRect(x: 0, y: 455.5, width: 669, height: 40)
        XCTAssertEqual(area(duoTall, bent: false, fold: band, active: false), duoTall)
    }

    func testHalfOpenItGoesInTheLowerHalfBelowTheFold() {
        let band = CGRect(x: 0, y: 455.5, width: 669, height: 40)
        let place = area(duoTall, insets: UIEdgeInsets(top: 20, left: 0, bottom: 20, right: 84),
                         bent: true, fold: band)
        XCTAssertEqual(place, CGRect(x: 0, y: 495.5, width: 585, height: 435.5))
        let frame = FeedbackBannerPlacement.frame(for: CGSize(width: 400, height: 52), in: place)
        XCTAssertGreaterThanOrEqual(frame.minY, band.maxY)
        XCTAssertTrue(place.contains(frame))
    }

    func testHeldLikeABookItGoesOnTheRoomierSideOfTheFold() {
        let band = CGRect(x: 455.5, y: 0, width: 40, height: 669)
        let columnLeft = area(duoWide, insets: UIEdgeInsets(top: 0, left: 84, bottom: 20, right: 0),
                              bent: true, fold: band)
        XCTAssertEqual(columnLeft, CGRect(x: 495.5, y: 0, width: 455.5, height: 649))
        let columnRight = area(duoWide, insets: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84),
                               bent: true, fold: band)
        XCTAssertEqual(columnRight, CGRect(x: 0, y: 0, width: 455.5, height: 649))
        for place in [columnLeft, columnRight] {
            let frame = FeedbackBannerPlacement.frame(for: CGSize(width: 260, height: 70), in: place)
            XCTAssertFalse(frame.intersects(band), "\(frame) is on the fold")
        }
    }
}
#endif
