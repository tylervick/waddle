import XCTest
@testable import Waddle

/// Issue #372: where Details and Settings open. The rule is one line, and it
/// is pinned here because the rest of the feature is presentation that only a
/// look at the screen can check.
final class ShelfPanelTests: XCTestCase {

    /// A regular-width window gets the panel; a compact one keeps the pushed
    /// page and the sheet, which is every phone and the closed iPhone Duo.
    func testOnlyARegularWidthWindowOpensThePanel() {
        XCTAssertTrue(ShelfPanelModel.opensInPanel(regularWidth: true))
        XCTAssertFalse(ShelfPanelModel.opensInPanel(regularWidth: false))
    }

    /// Until the root has reported a size class, the shelf behaves as a
    /// phone: the page and the sheet are right everywhere, the panel is not.
    @MainActor
    func testAnUnmeasuredWindowIsTreatedAsCompact() {
        let model = ShelfPanelModel()
        XCTAssertFalse(model.opensInPanel)
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        XCTAssertTrue(model.opensInPanel)
    }

    /// The fold: SwiftUI writes false and then true to the inspector's
    /// binding while it swaps a column for a sheet. What was open has to
    /// still be there when the true arrives.
    @MainActor
    func testWhatWasOpenSurvivesTheSystemTogglingThePresentation() {
        let model = ShelfPanelModel()
        model.panel = .settings
        XCTAssertTrue(model.isPresented)
        XCTAssertEqual(model.panel, .settings)

        model.systemSetPresented(false)
        XCTAssertNil(model.panel, "a hidden panel reports nothing open")
        XCTAssertEqual(model.content, .settings, "but what it showed is kept")

        model.systemSetPresented(true)
        XCTAssertEqual(model.panel, .settings, "the panel came back empty after a fold")
    }

    /// The regression this was added for: on a regular-width window SwiftUI
    /// writes true to the binding a moment after launch, with nothing open.
    /// Accepting it showed an empty column beside the shelf on an iPad and a
    /// landscape iPhone 17 Pro Max.
    @MainActor
    func testTheSystemCannotPresentAPanelWithNothingInIt() {
        let model = ShelfPanelModel()
        model.systemSetPresented(true)
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.panel)
    }

    /// Closing the panel forgets what it showed, so a later write of true
    /// from the system cannot bring a closed panel back.
    @MainActor
    func testAClosedPanelIsNotReopenedByTheSystem() {
        let model = ShelfPanelModel()
        model.panel = .settings
        model.panel = nil
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.content)

        model.systemSetPresented(true)
        XCTAssertFalse(model.isPresented, "a panel the player closed reopened by itself")
    }

    /// Unfolding an iPhone Duo with nothing open: SwiftUI puts an empty
    /// column up, writes true, and never re-reads the binding if that is
    /// refused. So just after the window becomes regular the write is
    /// accepted and then taken back, which SwiftUI can see.
    @MainActor
    func testTheUnfoldsStrayColumnIsAcceptedAndThenClosed() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        model.windowWidthChanged(isRegular: true, becameRegular: true)

        model.systemSetPresented(true)
        XCTAssertTrue(model.isPresented, "the write has to be accepted for the close to be a visible change")
        XCTAssertNil(model.panel, "but nothing is open")

        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(model.isPresented, "the stray column was left up")
    }

    /// The other order: the write arrives, and is refused, just before the
    /// width change is reported. The column is up all the same.
    @MainActor
    func testAWriteJustBeforeTheWidthChangeIsClosedToo() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        model.systemSetPresented(true)
        XCTAssertFalse(model.isPresented)

        model.windowWidthChanged(isRegular: true, becameRegular: true)
        XCTAssertTrue(model.isPresented)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(model.isPresented, "the stray column was left up")
    }

    /// A window that was regular from launch: refusing is enough there, and
    /// accepting even for a frame would flash a column at every launch.
    @MainActor
    func testAWindowThatStartedRegularRefusesAndNeverPresents() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.systemSetPresented(true)
        for _ in 0..<8 {
            XCTAssertFalse(model.isPresented)
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    /// The same unfold with a panel open is the column doing its job.
    @MainActor
    func testAnUnfoldWithAPanelOpenKeepsIt() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        model.systemSetPresented(false)
        model.windowWidthChanged(isRegular: true, becameRegular: true)
        model.systemSetPresented(true)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.panel, .settings)
    }

    /// Folded again before the close has run: in a compact window the
    /// accepted true would be an empty sheet, so it is taken back at once.
    @MainActor
    func testGoingBackToCompactTakesTheAcceptedWriteBack() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        model.windowWidthChanged(isRegular: true, becameRegular: true)
        model.systemSetPresented(true)
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        XCTAssertFalse(model.isPresented, "an empty sheet would be presented on the folded device")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(model.isPresented)
    }

    /// A panel opened while a close is in flight is not closed by it.
    @MainActor
    func testOpeningAPanelAbandonsTheClose() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        model.windowWidthChanged(isRegular: true, becameRegular: true)
        model.systemSetPresented(true)
        model.panel = .settings
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.panel, .settings)

        model.panel = nil
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(model.isPresented)
    }

    // MARK: Two halves (issue #429)

    /// Half open, Details and Settings open in the lower half whatever the
    /// window's width: a pushed page would take the shelf's half and a sheet
    /// would lie across the fold.
    @MainActor
    func testInTwoHalvesEverythingOpensInThePanel() {
        XCTAssertTrue(ShelfPanelModel.opensInPanel(regularWidth: false, isSplit: true))
        let model = ShelfPanelModel()
        XCTAssertFalse(model.opensInPanel)
        model.foldChanged(isSplit: true)
        XCTAssertTrue(model.opensInPanel)
        model.foldChanged(isSplit: false)
        XCTAssertFalse(model.opensInPanel)
    }

    /// The inspector is not used in two halves: a panel opened there is open
    /// (the shelf marks its tile, the lower half shows it) with the
    /// inspector's binding still false.
    @MainActor
    func testAPanelOpenedInTwoHalvesNeverPresentsTheInspector() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.foldChanged(isSplit: true)
        model.panel = .settings
        XCTAssertEqual(model.panel, .settings)
        XCTAssertEqual(model.lowerHalf, .settings)
        XCTAssertFalse(model.isPresented, "a column beside the shelf in the upper half")

        model.panel = nil
        XCTAssertNil(model.panel)
        XCTAssertNil(model.lowerHalf, "with no game on the shelf there is nothing to rest on")
    }

    /// Bending the device with a panel open moves it to the lower half, and
    /// opening it flat again puts the column back: the launcher follows the
    /// pose both ways without losing what was open.
    @MainActor
    func testAnOpenPanelSurvivesBendingAndOpeningFlat() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        XCTAssertTrue(model.isPresented)

        model.foldChanged(isSplit: true)
        XCTAssertFalse(model.isPresented, "the column has to come down where SwiftUI can see it")
        XCTAssertEqual(model.panel, .settings, "the panel was lost on the way into two halves")

        // The inspector writes false as it is taken down. Nothing depends on it.
        model.systemSetPresented(false)
        XCTAssertEqual(model.panel, .settings)

        // The column goes back up in a pass of its own, a frame later:
        // written in the same pass as the change of layout it was not
        // shown. Meanwhile the panel still counts as open.
        model.foldChanged(isSplit: false)
        XCTAssertEqual(model.panel, .settings, "the panel reads as closed while the column returns")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(model.isPresented, "the column did not come back")
        XCTAssertEqual(model.panel, .settings)
    }

    /// Bent again before the column has come back: it must not come up
    /// beside the shelf in the upper half.
    @MainActor
    func testBendingAgainBeforeTheColumnReturnsLeavesItDown() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        model.foldChanged(isSplit: true)
        model.foldChanged(isSplit: false)
        model.foldChanged(isSplit: true)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(model.isPresented)
        XCTAssertEqual(model.panel, .settings)
    }

    /// Closed in the frame before the column returns: it stays closed.
    @MainActor
    func testClosingThePanelBeforeTheColumnReturnsKeepsItClosed() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        model.foldChanged(isSplit: true)
        model.foldChanged(isSplit: false)
        model.panel = nil
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.panel)
    }

    /// A panel closed in the lower half is closed: opening flat brings no
    /// column back, and a later write from the system has nothing to show.
    @MainActor
    func testAPanelClosedInTwoHalvesStaysClosedWhenOpenedFlat() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        model.foldChanged(isSplit: true)
        model.panel = nil
        model.foldChanged(isSplit: false)
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.content)
        model.systemSetPresented(true)
        XCTAssertFalse(model.isPresented)
    }

    /// In two halves the system's `true` is never taken, with a panel open
    /// or not: on a window that has been regular all along it is refused.
    @MainActor
    func testTheSystemCannotPresentTheInspectorInTwoHalves() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.foldChanged(isSplit: true)
        model.panel = .settings
        model.systemSetPresented(true)
        for _ in 0..<8 {
            XCTAssertFalse(model.isPresented)
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertEqual(model.panel, .settings)
    }

    /// A closed iPhone Duo opened straight to half open: the window has just
    /// become regular, SwiftUI has put its column up, and refusing its write
    /// would leave it there. It is accepted and taken back, as when nothing
    /// is open on a flat device, and the panel stays in the lower half.
    @MainActor
    func testAColumnPutUpOnTheWayIntoTwoHalvesIsClosed() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        model.panel = .settings
        model.windowWidthChanged(isRegular: true, becameRegular: true)
        model.foldChanged(isSplit: true)
        XCTAssertFalse(model.isPresented)

        model.systemSetPresented(true)
        XCTAssertTrue(model.isPresented, "the write has to be accepted for the close to be a visible change")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(model.isPresented, "the column was left up beside the shelf")
        XCTAssertEqual(model.panel, .settings)
    }

    // MARK: What the panel has pushed and presented, across a fold (review of pull request 461)

    /// The path and the presentations are the model's, so the column's tree
    /// and the lower half's read the same thing: a fold in either direction
    /// leaves them as they were.
    @MainActor
    func testAFoldKeepsWhatSettingsHasPushedAndPresented() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.foldChanged(isSplit: true)
        model.panel = .settings
        let settings = model.settingsPresentation
        settings.path = [.files]
        settings.showControlFeel = true

        model.foldChanged(isSplit: false)
        XCTAssertTrue(model.settingsPresentation === settings, "opening flat started Settings again")
        XCTAssertEqual(model.settingsPresentation.path, [.files])
        XCTAssertTrue(model.settingsPresentation.showControlFeel)

        model.foldChanged(isSplit: true)
        XCTAssertTrue(model.settingsPresentation === settings, "bending started Settings again")
        XCTAssertEqual(model.settingsPresentation.path, [.files])
    }

    /// Closing a panel forgets where it had got to; the next Settings starts
    /// at its first screen.
    @MainActor
    func testClosingThePanelForgetsWhatItHadPushed() {
        let model = ShelfPanelModel()
        model.panel = .settings
        model.settingsPresentation.path = [.about]
        model.panel = nil
        XCTAssertEqual(model.settingsPresentation.path, [])

        let game = Game(name: "Sunlust", baseID: nil)
        model.panel = .game(game)
        let page = model.gamePagePresentation(for: game)
        page.pendingEdit = .base(UUID())
        XCTAssertTrue(model.gamePagePresentation(for: game) === page, "one page, one state, whichever tree asks")
        model.panel = nil
        XCTAssertNil(model.gamePagePresentation(for: game).pendingEdit)
    }

    /// A compact window's Settings sheet that the device is bent under moves
    /// to the lower half where it had got to: the panel is set first, so
    /// the sheet's dismissal is seen to be a move.
    @MainActor
    func testASheetThatMovesToThePanelKeepsItsPlace() {
        let model = ShelfPanelModel()
        model.settingsPresentation.path = [.files]
        model.foldChanged(isSplit: true)
        model.panel = .settings
        model.settingsSheetClosed()
        XCTAssertEqual(model.settingsPresentation.path, [.files])

        // Dismissed with no panel taking it over, it is closed.
        model.panel = nil
        model.settingsPresentation.path = [.files]
        model.settingsSheetClosed()
        XCTAssertEqual(model.settingsPresentation.path, [])
    }

    /// The resting page is not an open panel, so opening flat takes it away.
    /// With a save warning waiting on it, that would drop the question: the
    /// page becomes the open panel instead and comes along as the column.
    @MainActor
    func testARestingPageWithAQuestionUpBecomesThePanelWhenOpenedFlat() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let game = Game(name: "Sunlust", baseID: nil)
        model.restingGame = game
        model.foldChanged(isSplit: true)
        XCTAssertNil(model.panel)
        let edit = GameEdit.base(UUID())
        model.gamePagePresentation(for: game).pendingEdit = edit

        model.foldChanged(isSplit: false)
        XCTAssertEqual(model.panel, .game(game), "the page with the warning was dropped with the lower half")
        XCTAssertEqual(model.gamePagePresentation(for: game).pendingEdit, edit)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(model.isPresented, "the column did not come up for it")
    }

    /// With nothing waiting, the resting page goes with the lower half as
    /// before, and nothing is open on the flat device.
    @MainActor
    func testARestingPageWithNothingUpIsNotOpenedFlat() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.restingGame = Game(name: "Sunlust", baseID: nil)
        model.foldChanged(isSplit: true)
        model.foldChanged(isSplit: false)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(model.panel)
        XCTAssertFalse(model.isPresented)
    }

    /// A question left waiting on the resting page is still waiting when
    /// that page comes back (issue #472). The way there: inside the hold
    /// after a bend, the resting page's question is held down, so the shelf
    /// can be reached and another game's page opened over it; closing that
    /// page draws the resting page again. Its question is about that page
    /// and nothing has answered it, so it goes up again; clearing it would
    /// drop the edit it guards without a word, which is the defect pull
    /// request 461 fixed. Reason kept at `gamePagePresentations`.
    @MainActor
    func testARestingPagesQuestionIsStillUpWhenThePageReturns() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let resting = Game(name: "Sunlust", baseID: nil)
        let other = Game(name: "Eviternity", baseID: nil)
        model.restingGame = resting
        model.foldChanged(isSplit: true)
        let page = model.gamePagePresentation(for: resting)
        let edit = GameEdit.base(UUID())
        page.pendingEdit = edit
        XCTAssertTrue(model.presentationsHeld, "the bend should hold the question down")

        model.panel = .game(other)
        XCTAssertEqual(model.lowerHalf, .game(other))
        XCTAssertTrue(model.gamePagePresentation(for: resting) === page,
                      "opening another page threw away the resting page's state")

        model.panel = nil
        XCTAssertEqual(model.lowerHalf, .game(resting))
        XCTAssertTrue(model.gamePagePresentation(for: resting) === page)
        XCTAssertEqual(page.pendingEdit, edit, "the resting page came back with its question dropped")
        XCTAssertTrue(page.isAwaitingAnAnswer)
        XCTAssertTrue(model.panelHasDialogUp, "the warning is not counted as up for the root")

        // And it is still the one that comes along when opened flat.
        model.foldChanged(isSplit: false)
        XCTAssertEqual(model.panel, .game(resting))
        XCTAssertEqual(model.gamePagePresentation(for: resting).pendingEdit, edit)
    }

    /// Only the tree on screen presents and writes, asked of the model at
    /// the moment of the write: a binding made while the column was current
    /// must not clear the shared state once the device has been bent. And
    /// while one tree is replacing another nothing is presented at all,
    /// then it is put up again.
    @MainActor
    func testADismissalFromTheTreeThatWasReplacedDoesNotReachTheSharedState() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let game = Game(name: "Sunlust", baseID: nil)
        model.panel = .game(game)
        let page = model.gamePagePresentation(for: game)
        page.showRename = true

        let column = model.columnHost, lower = model.lowerHalfHost
        let fromTheColumn = column.presented({ page.showRename }, dismiss: { page.showRename = false })
        XCTAssertTrue(fromTheColumn.wrappedValue)
        XCTAssertFalse(lower.presents)

        model.foldChanged(isSplit: true)
        fromTheColumn.wrappedValue = false   // the column's alert going down with it
        XCTAssertTrue(page.showRename, "the departing column's dismissal cleared the alert")
        XCTAssertFalse(fromTheColumn.wrappedValue, "the departing column still presents")
        XCTAssertTrue(model.presentationsHeld)
        XCTAssertFalse(lower.presents, "presented while the old tree's alert is still leaving")

        try await Task.sleep(for: ShelfPanelModel.presentationHold + .milliseconds(300))
        XCTAssertFalse(model.presentationsHeld)
        XCTAssertTrue(lower.presents, "the lower half never put the alert back up")
        XCTAssertTrue(lower.presented({ page.showRename }, dismiss: { page.showRename = false }).wrappedValue)
    }

    /// The hold outlasts its duration while the window is still presenting
    /// or dismissing: bent with the save warning up on a compact window, the
    /// inspector's sheet was still leaving when the duration ran out, and a
    /// warning put up then was refused and never came back (run
    /// 45555869938). It ends once the window has nothing in flight.
    @MainActor
    func testTheHoldLastsWhileTheWindowIsStillDismissing() async throws {
        let model = ShelfPanelModel()
        var inFlight = true
        model.presentationTransitionInFlight = { inFlight }
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        let game = Game(name: "Sunlust", baseID: nil)
        model.panel = .game(game)
        model.foldChanged(isSplit: true)

        try await Task.sleep(for: ShelfPanelModel.presentationHold + .milliseconds(300))
        XCTAssertTrue(model.presentationsHeld, "released while the departing sheet was still being dismissed")
        XCTAssertFalse(model.lowerHalfHost.presents)

        inFlight = false
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(model.presentationsHeld, "still held with nothing in flight")
        XCTAssertTrue(model.lowerHalfHost.presents)
    }

    /// A window that never stops reporting a transition does not keep the
    /// panel's presentations down for good.
    @MainActor
    func testTheHoldEndsAtItsLimitWhateverTheWindowReports() async throws {
        let model = ShelfPanelModel()
        model.presentationTransitionInFlight = { true }
        model.foldChanged(isSplit: true)
        try await Task.sleep(for: ShelfPanelModel.presentationHoldLimit + .milliseconds(400))
        XCTAssertFalse(model.presentationsHeld, "a transition that never ends held presentations past the limit")
    }

    /// A screen nothing shares (a phone's page, a preview) has a host with
    /// no model: always current, never held.
    @MainActor
    func testAScreenWithNoPanelPresentsAndWritesFreely() {
        let host = PanelHost()
        var up = true
        let binding = host.presented({ up }, dismiss: { up = false })
        XCTAssertTrue(binding.wrappedValue)
        binding.wrappedValue = false
        XCTAssertFalse(up)
    }

    /// Settings is one panel; a game's panel is that game's.
    func testPanelsCompareBySettingsOrByGame() {
        XCTAssertEqual(ShelfPanel.settings, ShelfPanel.settings)
        XCTAssertNil(ShelfPanel.settings.gameID)
    }

    // MARK: A window that changes width class (issue #520)

    /// An iPad's window narrowed to compact width with a page open and its
    /// save warning up. The inspector writes `false` as its column goes,
    /// the warning's dismissal follows from the column's tree, and only then
    /// does the root see the new width (the order measured on the iPad).
    /// The warning must survive the dismissal, and the panel must come back
    /// as the compact sheet.
    @MainActor
    func testNarrowingTheWindowKeepsThePanelAndItsQuestion() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let game = Game(name: "Sunlust", baseID: nil)
        model.panel = .game(game)
        let page = model.gamePagePresentation(for: game)
        page.pendingEdit = .base(UUID())
        let warning = model.columnHost.presented({ page.pendingEdit != nil }, dismiss: { page.pendingEdit = nil })

        model.systemSetPresented(false)
        warning.wrappedValue = false   // the warning going down with the column
        model.windowWidthChanged(isRegular: false, becameRegular: false)

        XCTAssertNotNil(page.pendingEdit, "the warning's dismissal cancelled the edit it guarded")
        XCTAssertEqual(model.panel, .game(game), "the panel reads as closed while it comes back")
        try await Task.sleep(for: ShelfPanelModel.presentationHold + .milliseconds(300))
        XCTAssertTrue(model.isPresented, "the panel did not come back on the compact window")
        XCTAssertEqual(model.panel, .game(game))
        XCTAssertTrue(warning.wrappedValue, "the warning was not put up again")
    }

    /// The other order: the width change reaches the root first.
    @MainActor
    func testAWidthChangeJustBeforeTheColumnGoesBringsThePanelBackToo() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        model.systemSetPresented(false)
        XCTAssertTrue(model.presentationsHeld)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented, "the panel did not come back")
        XCTAssertEqual(model.panel, .settings)
    }

    /// And widened again: the sheet goes, and the column comes back.
    @MainActor
    func testWideningTheWindowAgainBringsTheColumnBack() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        model.windowWidthChanged(isRegular: true, becameRegular: true)
        model.panel = .settings
        model.systemSetPresented(false)
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented)

        model.systemSetPresented(false)
        model.windowWidthChanged(isRegular: true, becameRegular: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented, "the column did not come back")
        XCTAssertEqual(model.panel, .settings)
    }

    /// A `false` with no change of width near it is not a change of window,
    /// and leaves the panel down, as before; what it had up is still held
    /// across the moment the tree goes.
    @MainActor
    func testAFalseWithNoWidthChangeLeavesThePanelDown() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        model.systemSetPresented(false)
        XCTAssertTrue(model.presentationsHeld)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.panel)
        XCTAssertEqual(model.content, .settings, "what it showed is kept, as for any write from the system")
    }

    /// Closing the panel with Done is the player's close, never a change of
    /// window: a width change after it brings nothing back.
    @MainActor
    func testAPanelClosedWithDoneStaysClosedAcrossAWidthChange() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        model.panel = nil
        model.systemSetPresented(false)
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.panel)
    }

    // MARK: An open iPhone Duo turned (issue #586)
    //
    // Open, a Duo is regular width held wide (951x669 pt) and held tall
    // (669x951 pt), so a quarter turn changes no width class. What the
    // model received on the simulator, 2026-11-30 (iOS 27.1, Xcode 27.1;
    // seconds since launch), before it had a rule for this. Settings open
    // as the column, turned from wide to tall:
    //
    //     23.083 systemSetPresented(false)
    //            (nothing more; no windowWidthChanged; the panel was gone)
    //
    // Settings opened again on the tall window, then three more quarter
    // turns round to upright (tall to wide, wide to tall, tall to wide):
    //
    //     (tall to wide)  nothing written, the column stayed
    //     82.481 systemSetPresented(false)     wide to tall
    //     86.944 systemSetPresented(true)      tall to wide
    //
    // And with the root reporting the window's size, the same turn:
    //
    //     24.145 systemSetPresented(false)
    //     24.151 windowSizeChanged(669x951)
    //
    // 6 to 7 ms apart, the `false` first, in every turn logged.

    private static let duoWide = CGSize(width: 951, height: 669)
    private static let duoTall = CGSize(width: 669, height: 951)

    /// A model on an open Duo held wide, as the root reports it at launch.
    @MainActor
    private func modelOnAnOpenDuoHeldWide() -> ShelfPanelModel {
        let model = ShelfPanelModel()
        model.windowSizeChanged(Self.duoWide)
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        return model
    }

    /// Wide to tall with Settings open, in the order measured: the
    /// inspector's `false`, then the window's new size, and no change of
    /// width class. The panel comes back, and reads as open meanwhile; the
    /// `true` SwiftUI writes when the device is wide again finds it up.
    @MainActor
    func testTurningAnOpenDuoToTallKeepsThePanel() async throws {
        let model = modelOnAnOpenDuoHeldWide()
        model.panel = .settings
        model.settingsPresentation.path = [.files]
        let opened = model.opening

        model.systemSetPresented(false)
        model.windowSizeChanged(Self.duoTall)
        XCTAssertEqual(model.panel, .settings, "the panel reads as closed while it comes back")
        XCTAssertTrue(model.columnIsWanted, "the column's inset would be taken for a leftover while it comes back")
        XCTAssertTrue(model.presentationsHeld, "what the panel had up is not held across the swap")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented, "turned to tall, the panel did not come back")
        XCTAssertEqual(model.panel, .settings)
        XCTAssertEqual(model.settingsPresentation.path, [.files], "the panel came back without what it had pushed")
        XCTAssertEqual(model.opening, opened, "a panel carried across a turn is the same opening")

        // Back to wide: the size changes and nothing is written.
        model.windowSizeChanged(Self.duoWide)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented)
        XCTAssertEqual(model.panel, .settings)
    }

    /// The other order, not seen on the simulator: the root hears of the new
    /// size before the inspector writes. A game's page this time.
    @MainActor
    func testASizeChangeJustBeforeTheColumnGoesBringsThePanelBackToo() async throws {
        let model = modelOnAnOpenDuoHeldWide()
        let game = Game(name: "Sunlust", baseID: nil)
        model.panel = .game(game)

        model.windowSizeChanged(Self.duoTall)
        model.systemSetPresented(false)
        XCTAssertEqual(model.panel, .game(game))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented, "turned to tall, the page did not come back")
        XCTAssertEqual(model.panel, .game(game))
    }

    /// From tall with the panel brought back, bent to half open and opened
    /// flat: the panel is the lower half's, and then the column again.
    @MainActor
    func testAPanelKeptAcrossATurnSurvivesTheBendThatFollows() async throws {
        let model = modelOnAnOpenDuoHeldWide()
        model.panel = .settings
        model.systemSetPresented(false)
        model.windowSizeChanged(Self.duoTall)
        try await Task.sleep(for: .milliseconds(100))

        model.foldChanged(isSplit: true)
        XCTAssertEqual(model.lowerHalf, .settings, "bent from tall, the lower half lost the panel")
        XCTAssertFalse(model.isPresented)
        model.foldChanged(isSplit: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented, "opened flat, the column did not come back")
        XCTAssertEqual(model.panel, .settings)
    }

    /// A bend straight after the turn, before the column has gone back up:
    /// the panel is still the player's, and goes to the lower half.
    @MainActor
    func testBendingBeforeTheTurnedPanelReturnsKeepsItInTheLowerHalf() async throws {
        let model = modelOnAnOpenDuoHeldWide()
        model.panel = .settings
        model.systemSetPresented(false)
        model.windowSizeChanged(Self.duoTall)
        model.foldChanged(isSplit: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.lowerHalf, .settings)
        XCTAssertFalse(model.isPresented, "the inspector went up in two halves")
    }

    /// Nothing open: a turn opens nothing, and the `true` the inspector may
    /// write is still refused (#496's column is not wanted).
    @MainActor
    func testATurnWithNothingOpenPresentsNothing() async throws {
        let model = modelOnAnOpenDuoHeldWide()
        model.windowSizeChanged(Self.duoTall)
        model.systemSetPresented(false)
        model.windowSizeChanged(Self.duoWide)
        model.systemSetPresented(true)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.panel)
        XCTAssertFalse(model.columnIsWanted)
    }

    /// Closed with Done and then turned, in either order of the writes that
    /// follow: nothing comes back.
    @MainActor
    func testAPanelClosedWithDoneIsNotBroughtBackByATurn() async throws {
        let model = modelOnAnOpenDuoHeldWide()
        model.panel = .settings
        model.panel = nil
        model.systemSetPresented(false)
        model.windowSizeChanged(Self.duoTall)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.panel)
        XCTAssertNil(model.content)

        model.windowSizeChanged(Self.duoWide)
        model.systemSetPresented(true)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(model.isPresented, "a turn brought back a panel closed with Done")
    }

    /// On a compact window the panel is the inspector's sheet and the player
    /// can swipe it away (issue #579). That `false` with a change of the
    /// window's size beside it and no change of width class (an iPad's
    /// compact window dragged a little narrower) is not answered: the
    /// rule is for a regular-width window, where there is no sheet to swipe.
    @MainActor
    func testASheetSwipedAwayOnACompactWindowIsNotBroughtBackByAChangeOfSize() async throws {
        // A panel up on a compact window, with no change of width class
        // behind it for the `false` to be paired with instead.
        let model = ShelfPanelModel()
        model.windowSizeChanged(CGSize(width: 375, height: 1376))
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        model.panel = .settings
        XCTAssertTrue(model.isPresented)

        // The swipe, and the window resized in the same second.
        model.systemSetPresented(false)
        model.windowSizeChanged(CGSize(width: 360, height: 1376))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(model.isPresented, "a swiped sheet came back because the window changed size")
        XCTAssertNil(model.panel)

        // And the other order.
        model.systemSetPresented(true)
        model.windowSizeChanged(CGSize(width: 375, height: 1376))
        model.systemSetPresented(false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(model.isPresented, "a swiped sheet came back because the window had changed size")
    }

    /// The first size the root reports is the window being measured. A
    /// `false` beside it is not a turn.
    @MainActor
    func testTheFirstSizeReportedIsNotAChangeOfSize() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        model.systemSetPresented(false)
        model.windowSizeChanged(Self.duoWide)
        model.windowSizeChanged(Self.duoWide)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(model.isPresented)
        XCTAssertEqual(model.content, .settings)
    }

    /// One change of size answers one `false`. If the column is taken down
    /// again with the window as it is, it stays down and what it showed is
    /// kept, as for any `false` with nothing beside it.
    @MainActor
    func testOneChangeOfSizeBringsThePanelBackOnce() async throws {
        let model = modelOnAnOpenDuoHeldWide()
        model.panel = .settings
        model.windowSizeChanged(Self.duoTall)
        model.systemSetPresented(false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented)

        model.systemSetPresented(false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(model.isPresented, "the model put the column up a second time for one change of size")
        XCTAssertEqual(model.content, .settings)
    }

    // MARK: A sheet the player swipes away (issue #579)

    /// An iPad's window narrowed with Settings open (the panel is now the
    /// inspector's sheet), the sheet swiped away, the window widened. The
    /// inspector writes its `false` as the swipe is let go, UIKit reports
    /// the dismissal as the player's once the sheet has gone (the order
    /// measured), and the `true` SwiftUI writes on the widened window has
    /// nothing to show.
    @MainActor
    func testASheetThePlayerSwipesAwayIsClosedAndDoesNotComeBackWidened() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        model.settingsPresentation.path = [.files]
        model.systemSetPresented(false)
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented, "narrowed, the panel did not come back as the sheet")

        model.systemSetPresented(false)
        model.sheetDismissedByPlayer(opening: model.opening)
        XCTAssertNil(model.content, "a sheet the player swiped away is still held")
        XCTAssertNil(model.panel)
        XCTAssertFalse(model.isPresented)
        XCTAssertTrue(model.settingsPresentation.path.isEmpty, "the closed panel's pushed screens were kept")

        model.windowWidthChanged(isRegular: true, becameRegular: true)
        model.systemSetPresented(true)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(model.content)
        XCTAssertNil(model.panel)
        XCTAssertFalse(model.isPresented, "widened, the column came back for a sheet the player had swiped away")
        XCTAssertFalse(model.columnIsWanted)
    }

    /// Widened straight after the swipe, inside the time in which a `false`
    /// and a change of width class are taken for one change of window: the
    /// swipe is still the player's, and nothing is brought back. With the
    /// report first here, the order not seen, which must close it as well.
    @MainActor
    func testASwipeJustBeforeTheWindowWidensIsNotTakenForTheWidening() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        let game = Game(name: "Sunlust", baseID: nil)
        model.windowWidthChanged(isRegular: true, becameRegular: true)
        model.panel = .game(game)
        model.systemSetPresented(false)
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.isPresented)

        model.sheetDismissedByPlayer(opening: model.opening)
        model.systemSetPresented(false)
        model.windowWidthChanged(isRegular: true, becameRegular: true)
        model.systemSetPresented(true)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(model.content)
        XCTAssertFalse(model.isPresented, "the swipe was paired with the widening and the panel brought back")
    }

    /// A report with the window widened in between: the `false`, the
    /// system's `true` for what the `false` kept, and only then UIKit's
    /// report. The panel that came back is closed.
    @MainActor
    func testAReportThatFollowsTheSystemsFalseStillClosesThePanel() {
        let model = ShelfPanelModel()
        model.panel = .settings
        model.systemSetPresented(false)
        XCTAssertEqual(model.content, .settings)

        model.systemSetPresented(true)
        XCTAssertTrue(model.isPresented)
        model.sheetDismissedByPlayer(opening: model.opening)
        XCTAssertNil(model.content)
        XCTAssertNil(model.panel)
        XCTAssertFalse(model.isPresented)
    }

    /// The report trails the swipe. A panel opened again before it lands
    /// (the device opened or turned, a tile's Details) is another opening,
    /// and the report about the sheet that went does not close it: not the
    /// same panel opened again, and not a different one.
    @MainActor
    func testALateReportDoesNotCloseAPanelOpenedSinceTheSwipe() {
        let model = ShelfPanelModel()
        model.panel = .settings
        let swiped = model.opening
        model.systemSetPresented(false)

        model.windowWidthChanged(isRegular: true, becameRegular: true)
        model.panel = .settings
        model.sheetDismissedByPlayer(opening: swiped)
        XCTAssertEqual(model.panel, .settings, "a report about an earlier sheet closed the panel opened since")
        XCTAssertTrue(model.isPresented)

        let game = Game(name: "Sunlust", baseID: nil)
        model.panel = .game(game)
        model.sheetDismissedByPlayer(opening: swiped)
        XCTAssertEqual(model.panel, .game(game))

        // And a report about the opening that is up still closes it.
        model.sheetDismissedByPlayer(opening: model.opening)
        XCTAssertNil(model.panel)
    }

    /// The same panel carried from tree to tree by the system (a fold, a
    /// turn, a window narrowed) is one opening: its sheet's report closes
    /// it however many times it has gone down and up.
    @MainActor
    func testAPanelTheSystemCarriesIsStillTheSameOpening() async throws {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        model.panel = .settings
        let opened = model.opening
        model.systemSetPresented(false)
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        try await Task.sleep(for: .milliseconds(100))
        model.systemSetPresented(false)
        model.systemSetPresented(true)
        XCTAssertEqual(model.opening, opened)
        model.sheetDismissedByPlayer(opening: opened)
        XCTAssertNil(model.content)
    }

    /// Without the report, the same `false` is the system's and the panel
    /// is kept: a fold, a turn and a narrowed window still carry it.
    @MainActor
    func testAFalseNobodyReportsAsThePlayersStillKeepsThePanel() {
        let model = ShelfPanelModel()
        model.panel = .settings
        model.systemSetPresented(false)
        model.systemSetPresented(true)
        XCTAssertEqual(model.panel, .settings)
        XCTAssertTrue(model.isPresented)
    }

    /// In two halves there is no inspector's sheet. A report that arrives
    /// from one that was up before the bend closes nothing in the lower
    /// half.
    @MainActor
    func testAReportInTwoHalvesClosesNothing() {
        let model = ShelfPanelModel()
        model.panel = .settings
        model.foldChanged(isSplit: true)
        model.sheetDismissedByPlayer(opening: model.opening)
        XCTAssertEqual(model.panel, .settings)
    }

    // MARK: A deleted game (issue #570)

    /// Deleted from its tile on the shelf while its page is the column: the
    /// page closes, and what it had pushed and presented goes with it.
    @MainActor
    func testDeletingTheGameWhosePageIsOpenClosesThePanel() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let game = Game(name: "Sunlust", baseID: nil)
        model.panel = .game(game)
        let page = model.gamePagePresentation(for: game)
        page.pendingEdit = .base(UUID())

        model.gameDeleted(game.id)

        XCTAssertNil(model.panel, "the deleted game's page is still open")
        XCTAssertNil(model.content, "the deleted game is still held, for the system to bring back")
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.shownGameID, "a tile is still marked as shown")
        XCTAssertFalse(model.gamePagePresentation(for: game) === page, "the deleted page's state was kept")
    }

    /// Deleting some other game is no business of the open page's.
    @MainActor
    func testDeletingAnotherGameLeavesTheOpenPageAlone() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let open = Game(name: "Sunlust", baseID: nil)
        let other = Game(name: "Eviternity", baseID: nil)
        model.panel = .game(open)
        let page = model.gamePagePresentation(for: open)
        page.pendingEdit = .base(UUID())

        model.gameDeleted(other.id)

        XCTAssertEqual(model.panel, .game(open))
        XCTAssertTrue(model.isPresented)
        XCTAssertNotNil(model.gamePagePresentation(for: open).pendingEdit, "the open page lost its question")

        model.panel = .settings
        model.gameDeleted(other.id)
        XCTAssertEqual(model.panel, .settings)
    }

    /// A panel the system has taken down is kept, to come back with the
    /// next `true`. Not a deleted game's: nothing is left to come back.
    @MainActor
    func testADeletedGamesPageDoesNotComeBackWithTheSystemsNextWrite() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let game = Game(name: "Sunlust", baseID: nil)
        model.panel = .game(game)
        model.systemSetPresented(false)
        XCTAssertEqual(model.content, .game(game))

        model.gameDeleted(game.id)
        model.systemSetPresented(true)

        XCTAssertNil(model.content)
        XCTAssertFalse(model.isPresented, "an empty column went up for the deleted game")
    }

    /// In two halves: the deleted game's page leaves the lower half whether
    /// it was opened there or resting there. The shelf names the next
    /// resting game when it reloads, which it does straight after.
    @MainActor
    func testDeletingAGameTakesItsPageOutOfTheLowerHalf() {
        let model = ShelfPanelModel()
        model.foldChanged(isSplit: true)
        let game = Game(name: "Sunlust", baseID: nil)
        let other = Game(name: "Eviternity", baseID: nil)

        model.restingGame = other
        model.panel = .game(game)
        model.gameDeleted(game.id)
        XCTAssertNil(model.panel)
        XCTAssertEqual(model.lowerHalf, .game(other), "the resting page should be back")

        model.restingGame = game
        model.gameDeleted(other.id)
        XCTAssertEqual(model.lowerHalf, .game(game), "another game's delete took the resting page")
        model.gameDeleted(game.id)
        XCTAssertNil(model.lowerHalf, "the deleted game's page is still resting in the lower half")
        XCTAssertNil(model.shownGameID)
    }

    // MARK: A game hidden from the shelf (issue #574)

    /// Hidden from its tile on the shelf while its page is the column: the
    /// page closes, as it does for the page's own Hide from Shelf, and what
    /// it had pushed and presented goes with it.
    @MainActor
    func testHidingTheGameWhosePageIsOpenClosesThePanel() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let game = Game(name: "Freedoom Phase 1", baseID: nil)
        model.panel = .game(game)
        let page = model.gamePagePresentation(for: game)
        page.pendingEdit = .base(UUID())

        model.gameHidden(game.id)

        XCTAssertNil(model.panel, "the hidden game's page is still open")
        XCTAssertNil(model.content, "the hidden game is still held, for the system to bring back")
        XCTAssertFalse(model.isPresented)
        XCTAssertNil(model.shownGameID, "a tile is still marked as shown")
        XCTAssertFalse(model.gamePagePresentation(for: game) === page, "the hidden page's state was kept")
    }

    /// Hiding some other game is no business of the open page's, nor of
    /// Settings'.
    @MainActor
    func testHidingAnotherGameLeavesTheOpenPageAlone() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let open = Game(name: "Freedoom Phase 1", baseID: nil)
        let other = Game(name: "Freedoom Phase 2", baseID: nil)
        model.panel = .game(open)
        let page = model.gamePagePresentation(for: open)
        page.pendingEdit = .base(UUID())

        model.gameHidden(other.id)

        XCTAssertEqual(model.panel, .game(open))
        XCTAssertTrue(model.isPresented)
        XCTAssertTrue(model.gamePagePresentation(for: open) === page, "the open page's state was replaced")
        XCTAssertNotNil(page.pendingEdit, "the open page lost its question")

        model.panel = .settings
        model.gameHidden(other.id)
        XCTAssertEqual(model.panel, .settings)
        XCTAssertTrue(model.isPresented)
    }

    /// A panel the system has taken down is kept, to come back with the
    /// next `true`. Not a hidden game's: its tile is gone from the shelf.
    @MainActor
    func testAHiddenGamesPageDoesNotComeBackWithTheSystemsNextWrite() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let game = Game(name: "Freedoom Phase 1", baseID: nil)
        model.panel = .game(game)
        model.systemSetPresented(false)
        XCTAssertEqual(model.content, .game(game))

        model.gameHidden(game.id)
        model.systemSetPresented(true)

        XCTAssertNil(model.content)
        XCTAssertFalse(model.isPresented, "the hidden game's page came back")
    }

    /// In two halves: the hidden game's page leaves the lower half whether
    /// it was opened there or resting there. The shelf names the next
    /// resting game when it reloads, which it does straight after.
    @MainActor
    func testHidingAGameTakesItsPageOutOfTheLowerHalf() {
        let model = ShelfPanelModel()
        model.foldChanged(isSplit: true)
        let game = Game(name: "Freedoom Phase 1", baseID: nil)
        let other = Game(name: "Freedoom Phase 2", baseID: nil)

        model.restingGame = other
        model.panel = .game(game)
        model.gameHidden(game.id)
        XCTAssertNil(model.panel)
        XCTAssertEqual(model.lowerHalf, .game(other), "the resting page should be back")

        model.restingGame = game
        model.gameHidden(other.id)
        XCTAssertEqual(model.lowerHalf, .game(game), "another game's hide took the resting page")
        model.gameHidden(game.id)
        XCTAssertNil(model.lowerHalf, "the hidden game's page is still resting in the lower half")
        XCTAssertNil(model.shownGameID)
    }

    // MARK: The shelf's reload (issue #574)

    /// A game can leave the shelf with nobody telling the model (its IWAD
    /// deleted in Files). The shelf's reload says what is left, and a panel
    /// kept for a game that is not is dropped, so the system's next `true`
    /// has nothing to bring back.
    @MainActor
    func testAReloadWithoutThePanelsGameDropsAKeptPanel() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let game = Game(name: "Freedoom Phase 1", baseID: nil)
        let other = Game(name: "Freedoom Phase 2", baseID: nil)
        model.panel = .game(game)
        model.systemSetPresented(false)
        XCTAssertEqual(model.content, .game(game))

        model.shelfReloaded(gameIDs: [game.id, other.id])
        XCTAssertEqual(model.content, .game(game), "a reload that still has the game dropped its kept panel")

        model.shelfReloaded(gameIDs: [other.id])
        model.systemSetPresented(true)
        XCTAssertNil(model.content)
        XCTAssertFalse(model.isPresented, "the page came back for a game the shelf no longer has")
    }

    /// An open page whose game is still on the shelf is left alone, with
    /// what it has up; so is Settings, which is no game's. One whose game
    /// has gone closes.
    @MainActor
    func testAReloadClosesOnlyAPageWhoseGameHasGone() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let game = Game(name: "Freedoom Phase 1", baseID: nil)
        let other = Game(name: "Freedoom Phase 2", baseID: nil)
        model.panel = .game(game)
        let page = model.gamePagePresentation(for: game)
        page.pendingEdit = .base(UUID())

        model.shelfReloaded(gameIDs: [game.id, other.id])
        XCTAssertEqual(model.panel, .game(game))
        XCTAssertTrue(model.gamePagePresentation(for: game) === page, "the open page's state was replaced")

        model.shelfReloaded(gameIDs: [other.id])
        XCTAssertNil(model.panel, "the page of a game that has left the shelf is still open")
        XCTAssertFalse(model.isPresented)

        model.panel = .settings
        model.shelfReloaded(gameIDs: [])
        XCTAssertEqual(model.panel, .settings)
    }
}
