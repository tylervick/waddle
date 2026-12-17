#if DEBUG
import SwiftUI
import XCTest
@testable import Waddle

/// When the feedback sheet pauses the game, and when it lets it go (#691).
@MainActor
final class FeedbackGamePauseTests: XCTestCase {
    private typealias State = FeedbackGamePause.EngineState

    private let level = State(inLevel: true, menuActive: false, paused: false)
    private let pausedLevel = State(inLevel: true, menuActive: false, paused: true)
    private let menu = State(inLevel: true, menuActive: true, paused: false)
    /// The title, a demo, an intermission or a finale.
    private let notALevel = State(inLevel: false, menuActive: false, paused: false)

    private var state: State?
    private var presses = 0
    private lazy var pause = FeedbackGamePause(read: { [unowned self] in state },
                                               pressPause: { [unowned self] in presses += 1 },
                                               pollInterval: nil)

    /// What the engine does with a press: in a level with no menu, the
    /// pause flips at the next tic.
    private func engineTakesThePress() {
        guard let current = state, current.inLevel, !current.menuActive else { return }
        state?.paused.toggle()
    }

    /// `G_BackgroundPause`: the app resigns active (Control Center, a call,
    /// the app switcher) and the engine opens its menu over whatever pause
    /// there is. A gamepad's menu button does the same.
    private func menuOpens() { state?.menuActive = true }
    /// `MN_ClearMenus`: the menu goes and `paused` is left as it was.
    private func menuCloses() { state?.menuActive = false }

    func testInALevelItPausesThenResumes() {
        state = level
        pause.sheetOpened()
        XCTAssertEqual(presses, 1)
        XCTAssertTrue(pause.pausedForTheSheet)
        engineTakesThePress()
        pause.sheetClosed()
        XCTAssertEqual(presses, 2)
        engineTakesThePress()
        XCTAssertEqual(state, level, "the level was left paused")
        XCTAssertFalse(pause.pausedForTheSheet)
    }

    func testAGameAlreadyPausedIsLeftAlone() {
        state = pausedLevel
        pause.sheetOpened()
        pause.sheetClosed()
        XCTAssertEqual(presses, 0)
        XCTAssertEqual(state, pausedLevel, "the player's own pause was undone")
    }

    func testAMenuIsLeftAlone() {
        state = menu
        pause.sheetOpened()
        pause.sheetClosed()
        XCTAssertEqual(presses, 0)
    }

    func testOutsideALevelNothingIsPressed() {
        state = notALevel
        pause.sheetOpened()
        pause.sheetClosed()
        XCTAssertEqual(presses, 0)
    }

    func testWithNoSessionNothingIsPressed() {
        state = nil
        pause.sheetOpened()
        pause.sheetClosed()
        XCTAssertEqual(presses, 0)
    }

    func testASessionThatEndedUnderTheSheetIsNotPressed() {
        state = level
        pause.sheetOpened()
        engineTakesThePress()
        state = nil
        pause.sheetClosed()
        XCTAssertEqual(presses, 1)
        XCTAssertFalse(pause.pausedForTheSheet)
    }

    /// A pause that has not taken yet: a second press would cancel the
    /// first in the same tic, or land after it and pause the game.
    func testAPauseThatNeverTookIsNotPressedAgain() {
        state = level
        pause.sheetOpened()
        pause.sheetClosed()
        XCTAssertEqual(presses, 1)
    }

    func testOpeningTwicePressesOnce() {
        state = level
        pause.sheetOpened()
        engineTakesThePress()
        pause.sheetOpened()
        XCTAssertEqual(presses, 1)
    }

    /// Issue #691's review: the app resigned active with the sheet up, so
    /// the engine opened its menu over the sheet's pause. Closing the sheet
    /// must not give up on the pause, or closing the menu leaves the level
    /// frozen under PAUSE with no pause key on the touch overlay.
    func testAMenuOpenedOverTheSheetsPauseIsWaitedOutThenResumed() {
        state = level
        pause.sheetOpened()
        engineTakesThePress()
        menuOpens()
        pause.sheetClosed()
        XCTAssertEqual(presses, 1, "pressed into the menu")
        XCTAssertTrue(pause.pausedForTheSheet, "gave up on the pause the sheet made")
        pause.poll()
        XCTAssertEqual(presses, 1, "pressed while the menu is still up")
        menuCloses()
        pause.poll()
        XCTAssertEqual(presses, 2, "the level was left paused once the menu closed")
        engineTakesThePress()
        XCTAssertEqual(state, level, "the level was left paused")
        XCTAssertFalse(pause.pausedForTheSheet)
        pause.poll()
        XCTAssertEqual(presses, 2, "pressed again after resuming")
    }

    /// The menu opened and closed again while the sheet was still up.
    func testAMenuThatCameAndWentUnderTheSheetStillResumes() {
        state = level
        pause.sheetOpened()
        engineTakesThePress()
        menuOpens()
        menuCloses()
        pause.sheetClosed()
        XCTAssertEqual(presses, 2)
    }

    /// From the menu the player quit to the title, or started a new game,
    /// which clears `paused`: nothing is left to undo.
    func testLeavingTheLevelFromTheMenuForgetsThePause() {
        state = level
        pause.sheetOpened()
        engineTakesThePress()
        menuOpens()
        pause.sheetClosed()
        state = State(inLevel: true, menuActive: false, paused: false)
        pause.poll()
        XCTAssertEqual(presses, 1, "a new game was paused")
        XCTAssertFalse(pause.pausedForTheSheet)

        state = level
        pause.sheetOpened()
        engineTakesThePress()
        menuOpens()
        pause.sheetClosed()
        state = notALevel
        pause.poll()
        XCTAssertEqual(presses, 2)
        XCTAssertFalse(pause.pausedForTheSheet)
    }

    /// A second sheet opened while the first one's resume waits on a menu
    /// does not press again, and its closing settles both.
    func testASecondSheetWhileTheResumeWaitsPressesNothingNew() {
        state = level
        pause.sheetOpened()
        engineTakesThePress()
        menuOpens()
        pause.sheetClosed()
        pause.sheetOpened()
        XCTAssertEqual(presses, 1)
        menuCloses()
        pause.poll()
        XCTAssertEqual(presses, 1, "resumed under the second sheet")
        pause.sheetClosed()
        XCTAssertEqual(presses, 2)
    }

    func testTheDecisionsByThemselves() {
        XCTAssertTrue(FeedbackGamePause.shouldPause(level))
        for state in [pausedLevel, menu, notALevel, nil] as [State?] {
            XCTAssertFalse(FeedbackGamePause.shouldPause(state), "\(String(describing: state))")
        }
        func resume(_ ours: Bool, sheetUp: Bool = false, _ state: State?) -> FeedbackGamePause.Resume {
            FeedbackGamePause.resume(pausedForTheSheet: ours, sheetIsUp: sheetUp, state)
        }
        let pausedMenu = State(inLevel: true, menuActive: true, paused: true)
        XCTAssertEqual(resume(true, pausedLevel), .press)
        XCTAssertEqual(resume(true, sheetUp: true, pausedLevel), .wait)
        XCTAssertEqual(resume(true, pausedMenu), .wait)
        XCTAssertEqual(resume(true, menu), .wait)
        XCTAssertEqual(resume(false, pausedLevel), .forget)
        for state in [level, notALevel, nil] as [State?] {
            XCTAssertEqual(resume(true, state), .forget, "\(String(describing: state))")
        }
    }
}

/// The list Settings shows, over a real store.
@MainActor
final class FeedbackReportListTests: XCTestCase {
    private var diagnostics: URL!
    private var store: FeedbackReportStore!

    override func setUp() async throws {
        diagnostics = FileManager.default.temporaryDirectory
            .appendingPathComponent("feedback-list-\(UUID().uuidString)", isDirectory: true)
        store = FeedbackReportStore(diagnosticsDirectory: diagnostics)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: diagnostics)
    }

    private func report(_ note: String, second: Double) -> FeedbackReport {
        FeedbackReport(
            note: note, createdAt: Date(timeIntervalSince1970: 1_797_274_987 + second),
            screen: .session(name: "Freedoom Phase 1", gameState: "gs=level load=-1 lt=40"),
            window: FeedbackReport.Window(
                size: FeedbackReport.Size(width: 874, height: 402), orientation: .landscapeLeft,
                safeArea: FeedbackReport.Insets(top: 0, left: 62, bottom: 21, right: 62)),
            touch: .current(shape: .sideways), build: .current)
    }

    func testItListsDeletesAndDeletesAll() throws {
        let list = FeedbackReportList(store: store)
        list.reload()
        XCTAssertEqual(list.entries, [])
        let first = try store.save(report("one", second: 1), screenshotPNG: Data([1]))
        let second = try store.save(report("two", second: 2), screenshotPNG: Data([2]))
        let third = try store.save(report("three", second: 3), screenshotPNG: Data([3]))
        list.reload()
        XCTAssertEqual(list.entries.map(\.id), [third, second, first])

        list.delete(ids: [second])
        XCTAssertEqual(list.entries.map(\.id), [third, first])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory.appendingPathComponent(second).path))

        list.delete(ids: [third, first])
        XCTAssertEqual(list.entries, [])
        XCTAssertNil(list.read(id: "nothing"))
    }

    /// The hidden folder a save cut short leaves is not in the list, and
    /// Delete All still takes it, which is why it is offered on an empty list.
    func testDeleteAllTakesWhatTheListDoesNotShow() throws {
        let list = FeedbackReportList(store: store)
        try store.save(report("one", second: 1), screenshotPNG: Data([1]))
        let leftover = store.directory.appendingPathComponent(".staging-20261214T190307Z-0001")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try Data([9]).write(to: leftover.appendingPathComponent(FeedbackReportStore.screenshotFileName))
        list.reload()
        XCTAssertEqual(list.entries.count, 1)
        list.deleteAll()
        XCTAssertEqual(list.entries, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
        // Again, on an empty list: nothing to remove is not an error.
        list.deleteAll()
        XCTAssertEqual(list.entries, [])
    }

    func testTheRowsWords() {
        XCTAssertEqual(FeedbackReportText.firstLine(of: "\n  \n  First thing  \nSecond"), "First thing")
        XCTAssertNil(FeedbackReportText.firstLine(of: " \n\t"))
        let landscape = report("", second: 0)
        XCTAssertEqual(FeedbackReportText.screen(landscape.screen), "Freedoom Phase 1")
        XCTAssertEqual(FeedbackReportText.shape(landscape.window), "Landscape")
        var halfOpen = landscape.window
        halfOpen.size = FeedbackReport.Size(width: 669, height: 951)
        halfOpen.hinge = FeedbackReport.Hinge(pose: .partiallyOpen)
        XCTAssertEqual(FeedbackReportText.shape(halfOpen), "Portrait, half open")
        XCTAssertEqual(FeedbackReportText.screen(.launcher), "Launcher")
        XCTAssertEqual(FeedbackReportText.screen(.layoutEditor), "Layout editor")
        XCTAssertTrue(FeedbackReportText.summary(of: landscape).hasPrefix("Freedoom Phase 1 · Landscape · "))
    }
}

/// The sheet's own window, in the test host's scene.
@MainActor
final class FeedbackNoteSheetTests: XCTestCase {
    private func wait(_ what: String, until condition: () -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    private func draft() -> FeedbackDraft {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        return FeedbackDraft(snapshot: FeedbackSnapshot(
            report: FeedbackReport(
                note: "", createdAt: .now, screen: .launcher,
                window: FeedbackReport.Window(
                    size: FeedbackReport.Size(width: 402, height: 874), orientation: .portrait,
                    safeArea: FeedbackReport.Insets(top: 62, left: 0, bottom: 34, right: 0)),
                touch: .current(shape: .upright), build: .current),
            image: image))
    }

    func testItComesUpKeyOverTheAppAndGivesTheKeyBack() async throws {
        let launcher = try XCTUnwrap(FeedbackSnapshot.launcherWindow)
        launcher.makeKey()
        let sheet = FeedbackNoteSheet()
        sheet.present(draft(), save: {}, cancel: {})
        let window = try XCTUnwrap(sheet.window)
        XCTAssertTrue(window.isKeyWindow, "the note could not be typed")
        XCTAssertGreaterThan(window.windowLevel, launcher.windowLevel)
        XCTAssertLessThan(window.windowLevel, .alert + 1, "over the banner")
        await wait("the sheet was never presented") {
            window.rootViewController?.presentedViewController is FeedbackSheetHostingController
        }
        XCTAssertEqual(window.rootViewController?.presentedViewController?.isModalInPresentation, true)

        sheet.dismiss()
        XCTAssertNil(sheet.window)
        await wait("the sheet's window stayed up") { window.isHidden }
        XCTAssertTrue(launcher.isKeyWindow, "the key window was not handed back")
    }

    /// Nothing on the list that the report does not hold, and nothing in
    /// the report that is not on the list.
    func testTheListNamesEveryPartOfTheReport() {
        XCTAssertEqual(FeedbackSheetView.items.map(\.title) + [FeedbackSheetView.logTailTitle],
                       ["Screenshot", "Note", "Screen", "Touch layout", "Window", "Build", "Log tail"])
        XCTAssertTrue(FeedbackSheetView.logTailDetail.contains("WAD file names"))
        XCTAssertEqual(FeedbackSheetView.caption,
                       "Saved on this iPhone, in Waddle's own storage. Nothing is sent anywhere. Reports are copied off later over the cable.")
    }
}
#endif
