import SwiftUI

/// What the shelf has open beside it on a regular-width window (issue #372).
enum ShelfPanel: Equatable {
    case game(Game)
    case settings

    static func == (lhs: ShelfPanel, rhs: ShelfPanel) -> Bool {
        switch (lhs, rhs) {
        case (.settings, .settings): return true
        case let (.game(a), .game(b)): return a.id == b.id
        default: return false
        }
    }

    /// The game this panel is showing, for the shelf to mark its tile.
    var gameID: UUID? {
        if case .game(let game) = self { return game.id }
        return nil
    }
}

/// The shelf's panel, held where both the shelf and the app's root can reach
/// it.
///
/// ## Why this is not `@State` in `ShelfView`
///
/// The panel is a SwiftUI inspector, and an inspector has to be attached
/// outside the shelf's `NavigationStack`. Attached inside it, on an iPhone Duo
/// the shelf's wordmark is centred across both columns and straddles the
/// divider, and after a rotation the column disappears while its Done button
/// stays in the shelf's bar (measured on the simulator, 2026-11-10; the
/// record is on issue #372). So `ContentView` owns the inspector, and what it
/// shows has to live somewhere both views see.
///
/// The two closures are the shelf's own `play` and `refresh`. The panel's
/// content is built at the root, but starting a session and reloading the
/// shelf are the shelf's business, and it registers them here when it
/// appears.
@MainActor
@Observable
final class ShelfPanelModel {
    /// What the panel shows, or nil when nothing is open.
    ///
    /// Separate from `isPresented` on purpose. When an iPhone Duo folds or
    /// unfolds, the inspector is torn down as a column and put back as a
    /// sheet (or the reverse), and SwiftUI writes `false` and then `true` to
    /// its binding on the way. Deriving presentation from this being non-nil
    /// lost the panel on the first fold, because the `false` cleared it and
    /// the `true` had nothing to show (seen on the simulator, 2026-11-10).
    /// So a `false` from the system hides the panel and keeps this; only
    /// closing it through `panel = nil` forgets it.
    private(set) var content: ShelfPanel?

    /// Whether the inspector is up. Read by its binding; written only
    /// through `panel` and `systemSetPresented`.
    private(set) var isPresented = false

    /// Whether the inspector's column is meant to be beside the shelf: open,
    /// or on its way back up, on a whole launcher. While it is not, a column
    /// inset left on the shelf is UIKit's leftover (`ColumnInsetRepair`,
    /// issue #496).
    var columnIsWanted: Bool { !isSplit && (isPresented || columnIsReturning) }

    /// What is open right now, or nil. Setting it opens or closes the panel.
    var panel: ShelfPanel? {
        get { (isSplit ? openInLowerHalf : isPresented || columnIsReturning) ? content : nil }
        set {
            // Opening or closing a panel settles what should be up; a close
            // still in flight would write over it.
            cancelStrayColumnClose()
            cancelColumnReturn()
            takenDownAt = nil
            if newValue != nil { opening += 1 }
            forgetPresentation(of: content, replacedBy: newValue)
            content = newValue
            if isSplit {
                openInLowerHalf = newValue != nil
            } else {
                isPresented = newValue != nil
            }
        }
    }

    /// Counts the times a panel has been opened, so that word of a sheet's
    /// dismissal can say which opening it is about
    /// (`sheetDismissedByPlayer`). Not observed: it only ever changes with
    /// `content`, which is.
    @ObservationIgnored private(set) var opening = 0

    // MARK: Two halves (issue #429)

    /// Whether the launcher is in two halves: an iPhone Duo standing half
    /// open with the fold across the window. The shelf has the upper half
    /// and the panel the lower one, at full width, and the inspector is not
    /// used at all: `isPresented` stays false for as long as this is true.
    ///
    /// Presentation in this pose is `openInLowerHalf`, a property of its
    /// own for the reason `content` is separate from `isPresented`: the
    /// inspector writes to its binding while it is taken down, and what the
    /// player has open must not depend on what it writes.
    private(set) var isSplit = false

    /// Whether the player has a panel open while the launcher is in two
    /// halves. Meaningless otherwise.
    private var openInLowerHalf = false

    /// The game whose page the lower half shows while nothing is open there:
    /// the first game on the shelf, which is the last one played
    /// (`Shelf.restingGame`). The shelf sets it each time it reloads.
    var restingGame: Game?

    /// What the lower half shows: the open panel, or the resting game's
    /// page, or nil when the shelf has no game at all.
    var lowerHalf: ShelfPanel? { panel ?? restingGame.map(ShelfPanel.game) }

    // MARK: What the panel's screens have pushed and presented

    /// Settings' pushed screens and presentations, shared by every tree
    /// that draws Settings. See `SettingsPresentation`.
    private(set) var settingsPresentation = SettingsPresentation()

    /// One per game whose page has been drawn. Not observed: a page asks for
    /// its own while it is being drawn.
    ///
    /// An entry goes when its page closes (`forgetPresentation`,
    /// `pageClosed`), and the resting page never closes: another page opened
    /// over it in the lower half replaces only what was open, and the
    /// resting page's entry stays. So a question left waiting on it (a save
    /// warning or rename the player raised, held down by a fold's
    /// `presentationsHeld` long enough to reach the shelf and open another
    /// tile) goes up again when the resting page is drawn again (issue
    /// #472). That is deliberate. The question is about that page, nothing
    /// has answered it, and the page it comes back on is the one it asks
    /// about, drawn as it was when the question went up: a base change
    /// still waiting shows the chosen base in the picker
    /// (`GamePageView.reload`), with the stored base still the old one
    /// until the warning is answered. Clearing it would
    /// drop the edit it guards without a word, the defect pull request 461
    /// fixed. `ShelfPanelTests.testARestingPagesQuestionIsStillUpWhenThePageReturns`
    /// pins it.
    @ObservationIgnored private var gamePagePresentations: [UUID: GamePagePresentation] = [:]

    /// The presentation state of `game`'s page, the same object for every
    /// tree that draws that page.
    func gamePagePresentation(for game: Game) -> GamePagePresentation {
        if let existing = gamePagePresentations[game.id] { return existing }
        let fresh = GamePagePresentation()
        gamePagePresentations[game.id] = fresh
        return fresh
    }

    /// A page the shelf pushed has been popped: its state goes with it,
    /// unless that game is now the panel (the page moved, it did not close).
    func pageClosed(_ game: Game) {
        if content?.gameID != game.id { gamePagePresentations[game.id] = nil }
    }

    /// A game has been deleted: nothing may go on showing it (issue #570).
    ///
    /// The page's own Delete Game closes the page it is on. Deleted from
    /// anywhere else (its tile's long-press menu on the shelf, with the page
    /// open beside it) the panel still held the game, and showed Rename,
    /// Play and Delete Game for a row the store no longer has. Every control
    /// there acts on a deleted SwiftData model, and reading one can trap.
    ///
    /// Closed whether or not the panel is up just now: a panel the system
    /// has taken down (a fold, a narrowed window) is kept to come back, and
    /// this one must not. The id is passed, taken before the delete, so the
    /// caller reads nothing from the game afterwards.
    func gameDeleted(_ id: UUID) {
        gameLeftTheShelf(id)
    }

    /// A base game has been hidden from the shelf: its page closes, as the
    /// page's own Hide from Shelf closes it (issue #574).
    ///
    /// Hidden from its tile's long-press menu with the page open beside the
    /// shelf, the tile went and the page stayed, with no tile behind it and
    /// still offering Hide from Shelf for a game already hidden. Nothing
    /// could trap, since a hidden game still exists; but one action should
    /// end one way whichever menu it is chosen from, and the way back is
    /// Settings' Hidden Games, not the page.
    ///
    /// As for a deleted game, a panel the system has taken down and is
    /// keeping goes too: it must not come back for a game with no tile.
    ///
    /// The page's own Hide from Shelf and Delete Game say so here as well,
    /// though each closes the page it is on. That page can be a pushed one
    /// while the panel holds the same game out of sight, and then closing
    /// the page left the panel's copy to come back. Seen on an iPad,
    /// 2026-11-29: the page open as the column, the window narrowed (the
    /// page becomes a sheet), the sheet swiped away, the game hidden or
    /// deleted from its pushed page, the window widened: the column came
    /// back with the page, for the deleted game with Rename, Play and
    /// Delete Game on a row the store no longer had.
    /// `KeptPanelTests` drives it.
    func gameHidden(_ id: UUID) {
        gameLeftTheShelf(id)
    }

    /// The shelf has reloaded, and these are the games on it.
    ///
    /// The net under `gameDeleted` and `gameHidden`. A game leaves the shelf
    /// by more routes than the two menus: deleting an imported IWAD in
    /// Settings' Files deletes its base game, and told nobody. With that
    /// game's panel taken down and kept, the page came back for it at the
    /// next widening of the window and the app crashed reading the deleted
    /// row (issue #574, review of pull request 577). Every route that
    /// changes the library reloads the shelf, or its tiles would be stale,
    /// so the reload is where the model learns of it, whatever the route.
    ///
    /// Only the panel's game is looked at. A pushed page is the shelf's own.
    func shelfReloaded(gameIDs: Set<UUID>) {
        if let id = content?.gameID, !gameIDs.contains(id) { gameLeftTheShelf(id) }
    }

    /// Nothing goes on showing `id`'s page: not the open panel, not one the
    /// system is keeping to bring back, not the lower half's resting page.
    private func gameLeftTheShelf(_ id: UUID) {
        if content?.gameID == id { panel = nil }
        if restingGame?.id == id { restingGame = nil }
        gamePagePresentations[id] = nil
    }

    /// The shelf's Settings sheet has been dismissed: the same, for Settings.
    func settingsSheetClosed() {
        if content != .settings { settingsPresentation = SettingsPresentation() }
    }

    /// Closing a panel, or opening another over it, forgets where the old
    /// one had got to. A panel that is merely moving between trees does not
    /// come through here with a different value.
    private func forgetPresentation(of old: ShelfPanel?, replacedBy new: ShelfPanel?) {
        guard old != new else { return }
        switch old {
        case .settings: settingsPresentation = SettingsPresentation()
        case .game(let game): gamePagePresentations[game.id] = nil
        case nil: break
        }
    }

    /// True while one tree is replacing another, and for a moment after.
    /// Screens keep their sheets, alerts and dialogs down while it is, and
    /// put them up again when it clears.
    ///
    /// What it waits for is the old tree's presentations finishing their
    /// dismissal. A presentation begun while another is still leaving the
    /// same presenter is refused by UIKit, and SwiftUI then believes it is
    /// up. Nothing reports the end of a dismissal to a tree that no longer
    /// exists, so it is held for `presentationHold` at least: longer than
    /// the system's dismissal (about a third of a second for a sheet), and
    /// long enough for a compact window's inspector sheet to have arrived
    /// for the screen inside it to present from.
    ///
    /// And then for as long as the window is still presenting or dismissing
    /// something (`presentationTransitionInFlight`), because the duration
    /// alone was not enough. Bent with the save warning up on a compact
    /// window, two dismissals run one after the other, the warning's and
    /// then the inspector's sheet under it: 0.8 s on the simulator here,
    /// where the sheet was still leaving when the 0.7 s ran out and the
    /// lower half's warning went up 0.14 s later, just after it had gone.
    /// On a slower CI runner the warning went up while the sheet was still
    /// leaving, UIKit refused it (its one `UIKit:Presentation` error of the
    /// run), and the warning never came back: the edit it asked about sat
    /// unanswered with nothing on screen (run 45555869938).
    private(set) var presentationsHeld = false
    @ObservationIgnored private var presentationHoldTask: Task<Void, Never>?
    static let presentationHold: Duration = .milliseconds(700)
    /// The longest a hold lasts, from its start, however long the window
    /// reports a transition: a stuck report must not keep the panel's
    /// presentations down for good.
    static let presentationHoldLimit: Duration = .seconds(4)
    private static let transitionPoll: Duration = .milliseconds(50)

    /// Whether the launcher's window is in the middle of presenting or
    /// dismissing something. The root sets it to
    /// `LauncherFold.presentationTransitionInFlight`; with no window to ask
    /// (a unit test) nothing is in flight and a hold is its duration.
    @ObservationIgnored var presentationTransitionInFlight: @MainActor () -> Bool = { false }

    private func holdPresentationsAcrossSwap() {
        presentationHoldTask?.cancel()
        presentationsHeld = true
        presentationHoldTask = Task { @MainActor in
            let start = ContinuousClock.now
            try? await Task.sleep(for: Self.presentationHold)
            while !Task.isCancelled, self.presentationTransitionInFlight(),
                  start.duration(to: .now) < Self.presentationHoldLimit {
                try? await Task.sleep(for: Self.transitionPoll)
            }
            guard !Task.isCancelled else { return }
            self.presentationHoldTask = nil
            self.presentationsHeld = false
        }
    }

    /// Whether a screen of the panel has an alert or dialog up, in any tree
    /// that draws it. The root asks this before it takes down the dialog a
    /// departing tree left behind (`LauncherFold.dismissDialogs`): a
    /// dialog of the shelf's own (a tile's actions, its delete
    /// confirmation, the engine's error) is on a tree that survives the
    /// fold and must be left alone, and UIKit shows one dialog at a time,
    /// so when the panel has one up, the dialog on screen is the panel's.
    var panelHasDialogUp: Bool {
        settingsPresentation.hasDialogUp || gamePagePresentations.values.contains(where: \.hasDialogUp)
    }

    /// What the column's tree tells its screens.
    var columnHost: PanelHost { PanelHost(model: self, tree: .whole) }
    /// What the lower half's tree tells its screens.
    var lowerHalfHost: PanelHost { PanelHost(model: self, tree: .lowerHalf) }

    /// The game whose page is on screen, for the shelf to mark its tile: the
    /// open panel's, or in two halves the resting page's too.
    var shownGameID: UUID? { (isSplit ? lowerHalf : panel)?.gameID }

    /// The root reports the pose here: `true` when the launcher parts in
    /// two, `false` when it is whole again.
    ///
    /// A panel that was open stays open across the change, both ways. Going
    /// in, the column is taken down where SwiftUI can see it (a change to
    /// the binding, with animations off, as `closeStrayColumn` does); coming
    /// out, it is put back up (`returnColumn`).
    func foldChanged(isSplit split: Bool) {
        guard split != isSplit else { return }
        // Asked first: a column still on its way back up counts as open, and
        // the next line forgets that it was.
        var wasOpen = panel != nil
        // A resting page with a question up (a save warning, a rename) is
        // not open in this sense, and opening flat would take the lower
        // half and the question away. It becomes the open panel instead.
        if !split, !wasOpen, let resting = restingGame,
           gamePagePresentations[resting.id]?.isAwaitingAnAnswer == true {
            content = .game(resting)
            opening += 1
            wasOpen = true
        }
        holdPresentationsAcrossSwap()
        // While `isSplit` still has its old value, so a close in flight is
        // taken back under the rules it was started under.
        cancelStrayColumnClose()
        cancelColumnReturn()
        var quiet = Transaction()
        quiet.disablesAnimations = true
        if split {
            openInLowerHalf = wasOpen
            isSplit = true
            withTransaction(quiet) { isPresented = false }
        } else {
            let open = wasOpen
            isSplit = false
            openInLowerHalf = false
            // Closed in the lower half is closed: nothing is left for a
            // later write from the system to bring back.
            if !open {
                forgetPresentation(of: content, replacedBy: nil)
                content = nil
            }
            if open { returnColumn() }
        }
    }

    /// True between the launcher becoming whole and the column going back
    /// up, so that `panel` does not report a moment with nothing open.
    private var columnIsReturning = false
    @ObservationIgnored private var columnReturnTask: Task<Void, Never>?

    /// Puts the column back up on the main queue's next turn after the
    /// launcher became whole.
    ///
    /// The ordering it relies on: the pass that takes the lower half away
    /// has ended before the binding is written. Written inside that pass,
    /// alongside the change of layout, the `true` was read back from the
    /// binding and nothing was shown: on the simulator, 2026-11-21, the
    /// column failed to come back in 3 of 5 openings, with animations on or
    /// off. `foldChanged` is called from the fold reader's own main-queue
    /// block, the one that also sets the root's `halves`, so a block queued
    /// behind it runs after SwiftUI has finished with that change. With the
    /// write there the column came back in 6 of 6 (three fresh launches,
    /// each opened flat twice). An earlier version waited 80 ms instead,
    /// which also worked and said nothing about what it was waiting for.
    /// It is the mirror of `closeStrayColumn`, where two writes in one pass
    /// cancel out.
    private func returnColumn() {
        columnIsReturning = true
        columnReturnTask = Task { @MainActor in
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { done.resume() }
            }
            guard !Task.isCancelled else { return }
            self.columnReturnTask = nil
            self.columnIsReturning = false
            guard !self.isSplit, self.content != nil else { return }
            self.isPresented = true
        }
    }

    private func cancelColumnReturn() {
        columnReturnTask?.cancel()
        columnReturnTask = nil
        columnIsReturning = false
    }

    /// The inspector's own writes to its binding.
    ///
    /// These cannot be taken at their word. On a regular-width window
    /// SwiftUI writes `true` here with nothing open: measured on an iPad and
    /// a landscape iPhone 17 Pro Max a moment after launch, 2026-11-10,
    /// where accepting it put an empty column beside the shelf. So `true`
    /// is honoured only when there is something to show, which is exactly
    /// the fold case above.
    ///
    /// With nothing to show there are two cases, and they need opposite
    /// answers:
    ///
    /// - **At launch, or on a phone's rotation**, refusing is enough. The
    ///   column never appears.
    /// - **When an iPhone Duo has just been unfolded**, refusing is not
    ///   enough. SwiftUI has put the column up, and having had its write
    ///   refused it does not look at the binding again: the empty column
    ///   stays. It only takes a column down for a change it can see. So in
    ///   the moments after the window becomes regular width the write is
    ///   *accepted*, which makes this model and SwiftUI agree that the
    ///   column is up, and then taken back a frame later with animations
    ///   off, which SwiftUI acts on.
    ///
    /// An earlier version bounced the binding on a timer after the width
    /// change instead. It raced the system: on the first unfold after
    /// launch the column went up after the bounce had already run.
    /// Reacting to the write itself has nothing to race.
    ///
    /// In two halves (`isSplit`) the column is never wanted, whatever is
    /// open, so every `true` there is one of the two cases above.
    func systemSetPresented(_ presented: Bool) {
        guard presented, content == nil || isSplit else {
            if !presented, isPresented, content != nil, !isSplit {
                panelTakenDown()
            } else if presented {
                takenDownAt = nil
            }
            isPresented = presented && content != nil
            return
        }
        if windowJustBecameRegular {
            closeStrayColumn()
        } else {
            refusedPresentationAt = ContinuousClock.now
            isPresented = false
        }
    }

    /// The root reports the window's width class here. `becameRegular` is
    /// the transition from compact (an unfold), as opposed to a window that
    /// was regular from the start.
    func windowWidthChanged(isRegular: Bool, becameRegular: Bool) {
        // The first report is the window being measured, not changing.
        if widthMeasured, isRegular != windowIsRegularWidth { widthClassChanged() }
        widthMeasured = true
        windowIsRegularWidth = isRegular
        guard isRegular else {
            // In a compact window an accepted `true` would be an empty
            // sheet; whatever was in flight is abandoned.
            becameRegularAt = nil
            cancelStrayColumnClose()
            return
        }
        guard becameRegular else { return }
        becameRegularAt = ContinuousClock.now
        // The other order: SwiftUI's write arrived, and was refused, just
        // before this notification did. The column is already up.
        if content == nil || isSplit, let refused = refusedPresentationAt,
           refused.duration(to: ContinuousClock.now) < Self.strayColumnWindow {
            closeStrayColumn()
        }
    }

    // MARK: A window that changes width class (issue #520)

    /// The inspector's own `false` while a panel is open on a whole
    /// launcher: SwiftUI taking the panel down. The player closes it through
    /// Done (`panel = nil`), or on a compact window by swiping its sheet
    /// away, which writes `false` here too and is told apart by UIKit
    /// (`sheetDismissedByPlayer`).
    ///
    /// It is a change of tree, as a fold is, and needs the same two things.
    /// What the panel had presented goes down with the old tree and writes
    /// as it goes; seen on an iPad window narrowed to compact width
    /// (2026-11-24), the save warning's dismissal arrived 74 ms after this
    /// write and cleared the edit it guarded, the change was not made, and
    /// nothing said so. So presentations are held, as across a fold, and the
    /// dismissal is refused. And the panel has to be put up again in the new
    /// form, which SwiftUI does not do on an iPad: it wrote `false` and then
    /// nothing, and the panel was gone. When a change of width class goes
    /// with this write, in either order, the panel comes back
    /// (`returnColumn`): as the inspector's sheet on a compact window, as
    /// the column on a regular one. And when the window stays regular width
    /// and changes size with this write, which is an open iPhone Duo turned
    /// (`windowSizeChanged`, issue #586).
    ///
    /// An iPhone Duo folded shut writes `false` and then `true` itself
    /// (`swiftui-inspector-writes-its-own-binding.md`); there the return
    /// agrees with what SwiftUI writes, and the hold should keep a question
    /// that was up. That has not been tried on the Duo.
    private func panelTakenDown() {
        holdPresentationsAcrossSwap()
        let now = ContinuousClock.now
        if let changed = widthClassChangedAt, changed.duration(to: now) < Self.widthChangePairing {
            bringPanelBack()
        } else if windowIsRegularWidth, let turned = windowSizeChangedAt,
                  turned.duration(to: now) < Self.widthChangePairing {
            bringPanelBack()
        } else {
            takenDownAt = now
            takenDownOnRegularWidth = windowIsRegularWidth
        }
    }

    /// The player has dismissed the inspector's sheet on a compact window: a
    /// swipe down, or the accessibility escape. That closes the panel, as
    /// Done does (issue #579).
    ///
    /// The inspector reports it as one more `false`, which
    /// `systemSetPresented` has to take for the system's own and keeps
    /// `content` for. So a page the player had swiped away came back as the
    /// column whenever the window next became regular width (an iPad window
    /// widened, seen 2026-11-29), with whatever had become stale meanwhile.
    /// The write itself cannot say whose it is. UIKit can: it calls
    /// `presentationControllerDidDismiss` for a dismissal the player made
    /// and never for one made in code, which is what a fold, a turn and a
    /// widened window are. `PanelSheetDismissal` listens for it and calls
    /// this. It comes after the inspector's `false`, which is written when
    /// the swipe is let go; UIKit reports once the sheet has gone (1.6 s
    /// later on an iPhone 18 Pro Max simulator). Either order closes the
    /// panel.
    ///
    /// `opening` is the model's `opening` as it was when the dismissed
    /// sheet went up. The report trails the swipe, so the player can have
    /// opened a panel again before it lands (the window made regular, a
    /// tile's Details), and a report about the sheet that went must not
    /// close the panel that is up now: one from an earlier opening closes
    /// nothing.
    ///
    /// In two halves there is no inspector's sheet, and a report that
    /// arrives late from one that was up before the bend closes nothing.
    func sheetDismissedByPlayer(opening reported: Int) {
        guard !isSplit, content != nil, reported == opening else { return }
        panel = nil
    }

    private func widthClassChanged() {
        widthClassChangedAt = ContinuousClock.now
        if let down = takenDownAt, down.duration(to: ContinuousClock.now) < Self.widthChangePairing,
           content != nil, !isSplit, !isPresented {
            bringPanelBack()
        }
    }

    // MARK: A window that changes shape and stays regular width (issue #586)

    /// The root reports the window's size here, each time it changes.
    ///
    /// An open iPhone Duo is regular width held wide (951x669 pt) and held
    /// tall (669x951 pt), so a quarter turn changes no width class. Turned
    /// from wide to tall with a panel open, the inspector writes one `false`
    /// and nothing after it: the panel was down, with `content` held, until
    /// the device was wide again, and a bend on the way forgot it. Measured
    /// on the simulator, 2026-11-30 (iOS 27.1), times since launch:
    ///
    /// ```
    /// 23.083 systemSetPresented(false)     wide to tall, Settings open
    ///        (nothing more; UIKit reports the inspector hidden)
    /// ```
    ///
    /// and, with Settings opened again on the tall window, round to upright
    /// by three more quarter turns:
    ///
    /// ```
    /// (tall to wide)                       no write, the column stays
    /// 82.481 systemSetPresented(false)     wide to tall
    /// 86.944 systemSetPresented(true)      tall to wide, 4.5 s later
    /// ```
    ///
    /// No `windowWidthChanged` in either. So only wide to tall takes the
    /// panel down, and SwiftUI brings it back only when the window is wide
    /// again. The window's size is what changes with that `false`: the root
    /// saw the new size 6 to 7 ms after it, in every turn logged. A `false`
    /// on a regular-width window with a change of the window's size beside it,
    /// in either order, is therefore the system's, as one beside a change
    /// of width class is (`panelTakenDown`), and the panel is put back up
    /// (`returnColumn`). On the tall window that is the inspector drawn over
    /// the shelf's trailing side, the form a panel opened there has. The
    /// `true` SwiftUI writes when the window is wide again then finds the
    /// panel already up.
    ///
    /// One change of size brings a panel back once. Were UIKit to take the
    /// column down again at the same size, it stays down: there is nothing
    /// to be gained from arguing with it.
    ///
    /// A compact window is left out. There the inspector is a sheet, the
    /// player can swipe it away, and that `false` must not be answered
    /// because the device was turned in the same second (issue #579); a turn
    /// that changes the width class is `widthClassChanged`'s.
    func windowSizeChanged(_ size: CGSize) {
        defer { windowSize = size }
        // The first report is the window being measured, not changing.
        guard let before = windowSize, before != size else { return }
        let now = ContinuousClock.now
        if let down = takenDownAt, down.duration(to: now) < Self.widthChangePairing,
           takenDownOnRegularWidth, windowIsRegularWidth, content != nil, !isSplit, !isPresented {
            bringPanelBack()
        } else {
            windowSizeChangedAt = now
        }
    }

    @ObservationIgnored private var windowSize: CGSize?
    @ObservationIgnored private var windowSizeChangedAt: ContinuousClock.Instant?
    /// Whether the window was regular width when `takenDownAt` was set.
    @ObservationIgnored private var takenDownOnRegularWidth = false

    private func bringPanelBack() {
        takenDownAt = nil
        windowSizeChangedAt = nil
        holdPresentationsAcrossSwap()
        returnColumn()
    }

    /// How far apart the inspector's `false` and the root's change of width
    /// class can be and still be one change of window. They come from one
    /// trait change: 0.27 s apart on the iPad (2026-11-24). The same time is
    /// allowed between the `false` and a change of the window's size on a
    /// regular-width window (`windowSizeChanged`): 7 ms apart on the iPhone
    /// Duo. A `false` with neither near it leaves the panel down, as before.
    private static let widthChangePairing: Duration = .seconds(1)

    @ObservationIgnored private var takenDownAt: ContinuousClock.Instant?
    @ObservationIgnored private var widthMeasured = false
    @ObservationIgnored private var widthClassChangedAt: ContinuousClock.Instant?

    /// How long after the window becomes regular width a `true` with nothing
    /// to show is treated as the unfold's stray column.
    private static let strayColumnWindow: Duration = .seconds(3)

    @ObservationIgnored private var becameRegularAt: ContinuousClock.Instant?
    @ObservationIgnored private var refusedPresentationAt: ContinuousClock.Instant?
    @ObservationIgnored private var strayColumnTask: Task<Void, Never>?

    private var windowJustBecameRegular: Bool {
        guard let since = becameRegularAt else { return false }
        return since.duration(to: ContinuousClock.now) < Self.strayColumnWindow
    }

    /// Agree that the column is up, then take it down where SwiftUI can see.
    private func closeStrayColumn() {
        cancelStrayColumnClose()
        guard content == nil || isSplit, windowIsRegularWidth else { return }
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { isPresented = true }
        strayColumnTask = Task { @MainActor in
            // A frame or so: written back in the same pass, the two writes
            // cancel out and SwiftUI sees no change.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, self.content == nil || self.isSplit else { return }
            withTransaction(quiet) { self.isPresented = false }
            self.strayColumnTask = nil
        }
    }

    /// Abandons a close in flight. One that had already agreed the column
    /// was up takes that back, unless a panel has been opened since.
    private func cancelStrayColumnClose() {
        guard let task = strayColumnTask else { return }
        task.cancel()
        strayColumnTask = nil
        if content == nil || isSplit, isPresented {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { isPresented = false }
        }
    }

    /// Whether the window is wide enough for a panel at all: regular
    /// horizontal size class, read at the root. Not read inside the shelf,
    /// whose own column narrows the moment a panel opens beside it.
    private(set) var windowIsRegularWidth = false

    var play: (Game, LaunchMode) -> Void = { _, _ in }
    var changed: () -> Void = {}
    /// The shelf's Get Freedoom download, for a game's page in the panel to
    /// show beside the tile's (issue #568). The shelf's, registered as the
    /// two closures above are.
    var getFreedoom: GetFreedoom?

    /// Whether Details and Settings open in the panel (`true`) or the way a
    /// phone has them, as a pushed page and a sheet (`false`).
    var opensInPanel: Bool {
        Self.opensInPanel(regularWidth: windowIsRegularWidth, isSplit: isSplit)
    }

    /// The whole rule, as a function a test can call: a regular-width window
    /// gets the panel, a compact one keeps the page and the sheet. In two
    /// halves the panel is the lower half whatever the width: a pushed page
    /// would take the shelf's half, and a sheet would lie across the fold.
    nonisolated static func opensInPanel(regularWidth: Bool, isSplit: Bool = false) -> Bool {
        regularWidth || isSplit
    }
}

/// The inspector's content: a game's page or Settings, each in its own
/// navigation stack so Files, Hidden Games and About push inside the panel.
struct ShelfPanelView: View {
    let model: ShelfPanelModel
    let library: LibraryService

    var body: some View {
        // `content`, not `panel`: the inspector asks for its content while it
        // is being put back after a fold, a moment at which `isPresented` has
        // been written false and not yet true again.
        Group {
        switch model.content {
        case .game(let game):
            NavigationStack {
                GamePageView(game: game, library: library,
                             onPlay: { model.play($0, $1) },
                             onChanged: { model.changed() },
                             onClose: { model.panel = nil },
                             presentation: model.gamePagePresentation(for: game),
                             getFreedoom: model.getFreedoom)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { model.panel = nil }
                                .accessibilityIdentifier("panelDoneButton")
                        }
                        #if DEBUG
                        // Test-only seam, same WADDLE_* family as the
                        // others: writes the inspector's `false` as the
                        // system does when it takes the panel down and
                        // nothing brings it back, so the panel is kept out
                        // of sight. No gesture a UI test can make on an
                        // iPad or an iPhone simulator does that any more: a
                        // swipe is now the player's close (issue #579), and
                        // every other `false` there is paired with a change
                        // of width class or followed by SwiftUI's own
                        // `true`. `KeptPanelTests` presses it. Never set in
                        // production.
                        if ProcessInfo.processInfo.environment["WADDLE_TEST_PANEL_TAKE_DOWN"] != nil {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Take Down") { model.systemSetPresented(false) }
                                    .accessibilityIdentifier("panelTakeDownButton")
                            }
                        }
                        #endif
                    }
            }
            // A different game is a different page, not the same page with
            // new arguments: its saves, files and pickers are all `@State`.
            .id(game.id)
        case .settings:
            PlayerSettingsView(library: library, onDone: { model.panel = nil },
                               presentation: model.settingsPresentation)
        case nil:
            EmptyView()
        }
        }
        .environment(\.panelHost, model.columnHost)
        // Tells the model when the player swipes the compact sheet away
        // (issue #579). Nothing to listen to while the panel is a column.
        .background {
            PanelSheetDismissal(opening: model.opening) { model.sheetDismissedByPlayer(opening: $0) }
        }
    }
}

/// The lower half of the launcher while it is in two halves (issue #429):
/// the open panel, or the last-played game's page while nothing is open, so
/// Play is always under the thumb.
///
/// The same pages the inspector shows, in the same navigation stacks. Two
/// things differ, and `launcherIsInTwoHalves` in the environment is how the
/// pages know: what they would present as a sheet they push instead, since a
/// sheet covers the window and lies across the fold; and the resting page has
/// no Done, there being nothing behind it to go back to.
struct LowerHalfPanelView: View {
    let model: ShelfPanelModel
    let library: LibraryService

    var body: some View {
        Group {
            switch model.lowerHalf {
            case .game(let game):
                NavigationStack {
                    GamePageView(game: game, library: library,
                                 onPlay: { model.play($0, $1) },
                                 onChanged: { model.changed() },
                                 // The resting page closes to the shelf's
                                 // next answer; `changed` has already asked.
                                 onClose: { model.panel = nil },
                                 presentation: model.gamePagePresentation(for: game),
                                 getFreedoom: model.getFreedoom)
                        .toolbar {
                            if model.panel != nil {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Done") { model.panel = nil }
                                        .accessibilityIdentifier("panelDoneButton")
                                }
                            }
                        }
                }
                .id(game.id)
            case .settings:
                PlayerSettingsView(library: library, onDone: { model.panel = nil },
                                   presentation: model.settingsPresentation)
            case nil:
                // Every game hidden or deleted: the shelf above says so with
                // its Add tile, and there is no page to show.
                Color.appBackground
            }
        }
        .environment(\.launcherIsInTwoHalves, true)
        .environment(\.panelHost, model.lowerHalfHost)
    }
}

extension EnvironmentValues {
    /// True inside the lower half of a launcher that has parted at the fold
    /// (issue #429). A page there pushes what it would otherwise present as
    /// a sheet.
    @Entry var launcherIsInTwoHalves = false
}
