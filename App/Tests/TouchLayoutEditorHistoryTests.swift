import CoreGraphics
import UIKit
import XCTest
@testable import Waddle

/// Undo and Redo in the layout editor (issue #676): the rules the draft's
/// history keeps, driven the way the editor drives it. A drag goes through
/// a real `TouchLayoutEditorCanvas` wired to the draft as
/// `TouchLayoutEditorCanvasRepresentable` wires it, with no `UITouch`, and
/// so does a pull of the handle, which is what changes a size since issue
/// #746; the opacity slider and the toolbar's buttons are the draft's own
/// calls.
@MainActor
final class TouchLayoutEditorHistoryTests: XCTestCase {
    private static let phoneLandscape = CGRect(x: 0, y: 0, width: 874, height: 402)

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "TouchLayoutEditorHistoryTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// A draft opened on a saved layout that is not the default one, so
    /// that "back where it was" and "back to the default" are different
    /// tables. FIRE is out from under the weapon buttons, which are drawn
    /// over it and would take a touch on its middle.
    private func openedDraft() -> TouchLayoutEditorDraft {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -220, y: 0)
        overrides.setDiameter(100, for: .use)
        TouchOverlayLayoutSet(all: overrides).save(to: defaults)
        let draft = TouchLayoutEditorDraft()
        draft.begin(defaults: defaults)
        return draft
    }

    private func canvas(for draft: TouchLayoutEditorDraft) -> TouchLayoutEditorCanvas {
        let view = TouchLayoutEditorCanvas(layouts: draft.layouts)
        view.frame = Self.phoneLandscape
        view.layoutIfNeeded()
        TouchLayoutEditorCanvasRepresentable.connect(view, to: draft)
        return view
    }

    /// One whole gesture on `control`: finger down on it, `movements` moves
    /// adding up to `by`, finger up. The canvas is brought up to the draft
    /// first, as `updateUIView` does after an Undo.
    private func drag(_ control: TouchOverlayControl, by: CGVector, movements: Int = 1,
                      on view: TouchLayoutEditorCanvas, draft: TouchLayoutEditorDraft,
                      file: StaticString = #filePath, line: UInt = #line) {
        TouchLayoutEditorCanvasRepresentable.update(view, from: draft)
        view.layoutIfNeeded()
        let start = view.frame(for: control)
        let grab = CGPoint(x: start.midX, y: start.midY)
        XCTAssertTrue(view.beginDrag(at: grab), "no drag began on \(control.rawValue)", file: file, line: line)
        XCTAssertEqual(draft.selection, control, "the touch landed on another button", file: file, line: line)
        for step in 1...movements {
            let part = CGFloat(step) / CGFloat(movements)
            view.continueDrag(to: CGPoint(x: grab.x + by.dx * part, y: grab.y + by.dy * part))
            view.layoutIfNeeded()
        }
        view.endDrag()
    }

    /// One pull of `control`'s handle: finger down on it, a movement for
    /// each of `diameters`, finger up. The canvas reports once per
    /// movement, as it does for a drag.
    private func pull(_ control: TouchOverlayControl, through diameters: [CGFloat],
                      on view: TouchLayoutEditorCanvas, draft: TouchLayoutEditorDraft,
                      file: StaticString = #filePath, line: UInt = #line) {
        draft.selection = control
        TouchLayoutEditorCanvasRepresentable.update(view, from: draft)
        view.layoutIfNeeded()
        let frame = view.frame(for: control), grab = view.handle.center
        let from = view.overrides.diameter(for: control) ?? control.baseDiameter
        XCTAssertTrue(view.beginDrag(at: grab), "no pull began on \(control.rawValue)", file: file, line: line)
        XCTAssertTrue(view.isPulling, "the touch landed on a button", file: file, line: line)
        for diameter in diameters {
            let ratio = diameter / from
            view.continueDrag(to: CGPoint(x: frame.midX + (grab.x - frame.midX) * ratio,
                                          y: frame.midY + (grab.y - frame.midY) * ratio))
            view.layoutIfNeeded()
        }
        view.endDrag()
        XCTAssertEqual(draft.overrides.diameter(for: control), diameters.last,
                       "the pull did not end at the size asked for", file: file, line: line)
    }

    /// One touch of the opacity slider: the binding is written once for
    /// every value the thumb passes, and the slider says when the touch is
    /// over.
    private func slide(_ control: TouchOverlayControl, through opacities: [CGFloat],
                       draft: TouchLayoutEditorDraft) {
        // A touch is a second after whatever came before it, as a finger's
        // is: edits closer than `slideRejoin` are one touch to the draft.
        let later = draft.now() + 1
        draft.now = { later }
        draft.selection = control
        draft.slide(began: true, .opacity)
        for opacity in opacities { draft.slid { $0.setOpacity(opacity, for: control) } }
        draft.slide(began: false, .opacity)
    }

    // MARK: Rule 1

    func testUndoPutsADraggedButtonBackExactlyAndRedoPutsItWhereTheDragLeftIt() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        let before = draft.overrides

        drag(.fire, by: CGVector(dx: -120, dy: -80), on: view, draft: draft)
        let after = draft.overrides
        XCTAssertNotEqual(after, before, "the drag changed nothing")
        XCTAssertEqual(after[.fire]?.x ?? .nan, -340, accuracy: 0.001)

        draft.undo()
        XCTAssertEqual(draft.overrides, before)
        draft.redo()
        XCTAssertEqual(draft.overrides, after)
    }

    // MARK: Rule 2

    /// A real drag reports once per movement of the finger. One Undo takes
    /// all of it back, and there is then nothing more to undo.
    func testADragReportedInManyMovementsIsOneStep() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        let before = draft.overrides
        var reports = 0
        let report = view.onChange
        view.onChange = { reports += 1; report?($0) }

        drag(.fire, by: CGVector(dx: -200, dy: -100), movements: 25, on: view, draft: draft)
        XCTAssertEqual(reports, 25, "the premise: the canvas reported every movement")
        XCTAssertNotEqual(draft.overrides, before)

        draft.undo()
        XCTAssertEqual(draft.overrides, before, "one Undo did not take the whole drag back")
        XCTAssertFalse(draft.canUndo, "the drag was more than one step")
    }

    /// Two drags are two steps, taken back last first.
    func testEachDragIsItsOwnStep() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        let before = draft.overrides
        drag(.fire, by: CGVector(dx: -120, dy: -80), movements: 5, on: view, draft: draft)
        let afterFire = draft.overrides
        drag(.use, by: CGVector(dx: -60, dy: -90), movements: 5, on: view, draft: draft)
        XCTAssertNotEqual(draft.overrides, afterFire)

        draft.undo()
        XCTAssertEqual(draft.overrides, afterFire)
        draft.undo()
        XCTAssertEqual(draft.overrides, before)
        XCTAssertFalse(draft.canUndo)
    }

    /// A touch that never moved a button is no step: touching one to select
    /// it must not light Undo up, or empty Redo.
    func testATouchThatMovesNothingIsNoStep() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        drag(.fire, by: CGVector(dx: -120, dy: -80), on: view, draft: draft)
        draft.undo()

        let fire = view.frame(for: .fire)
        XCTAssertTrue(view.beginDrag(at: CGPoint(x: fire.midX, y: fire.midY)))
        view.endDrag()
        XCTAssertFalse(view.beginDrag(at: CGPoint(x: 437, y: 100)), "the premise: nothing is there")
        view.endDrag()

        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)
    }

    /// The canvas says when a gesture ends, once, and only for a gesture
    /// that began on a button.
    func testTheCanvasReportsTheEndOfADragOnce() {
        let view = TouchLayoutEditorCanvas(overrides: .none)
        view.frame = Self.phoneLandscape
        view.layoutIfNeeded()
        var ends = 0
        view.onEnd = { ends += 1 }

        let fire = view.frame(for: .fire)
        let grab = CGPoint(x: fire.midX, y: fire.midY)
        view.beginDrag(at: grab)
        for step in 1...10 { view.continueDrag(to: CGPoint(x: grab.x - CGFloat(step) * 10, y: grab.y)) }
        XCTAssertEqual(ends, 0, "an end was reported while the finger was down")
        view.endDrag()
        XCTAssertEqual(ends, 1)
        view.endDrag()
        XCTAssertEqual(ends, 1, "a second end for the same drag")

        view.beginDrag(at: CGPoint(x: 437, y: 100))
        view.endDrag()
        XCTAssertEqual(ends, 1, "a touch on empty space is no gesture")
    }

    // MARK: Rule 3

    /// The size slider is the handle now (issue #746): one pull of it is
    /// one step, however many sizes it passed.
    func testOnePullOfTheHandleIsOneStepHoweverManySizesItPassed() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        let before = draft.overrides

        pull(.fire, through: Array(stride(from: CGFloat(95), through: 130, by: 1)), on: view, draft: draft)
        let afterFirst = draft.overrides
        XCTAssertEqual(afterFirst.diameter(for: .fire), 130)
        pull(.fire, through: Array(stride(from: CGFloat(120), through: 60, by: -1)), on: view, draft: draft)
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 60)

        draft.undo()
        XCTAssertEqual(draft.overrides, afterFirst, "the second pull was not one step")
        draft.undo()
        XCTAssertEqual(draft.overrides, before, "the first pull was not one step")
        XCTAssertFalse(draft.canUndo)
    }

    /// And the slider the chip still has keeps the rule: one touch of the
    /// opacity slider is one step, however many values it passed.
    func testOneTouchOfTheSliderIsOneStepHoweverManyValuesItPassed() {
        let draft = openedDraft()
        let before = draft.overrides

        slide(.fire, through: Array(stride(from: CGFloat(0.99), through: 0.6, by: -0.01)), draft: draft)
        let afterFirst = draft.overrides
        XCTAssertEqual(afterFirst.opacity(for: .fire) ?? 0, 0.6, accuracy: 0.0001)
        slide(.fire, through: Array(stride(from: CGFloat(0.61), through: 0.9, by: 0.01)), draft: draft)
        XCTAssertEqual(draft.overrides.opacity(for: .fire) ?? 0, 0.9, accuracy: 0.0001)

        draft.undo()
        XCTAssertEqual(draft.overrides, afterFirst, "the second touch was not one step")
        draft.undo()
        XCTAssertEqual(draft.overrides, before, "the first touch was not one step")
        XCTAssertFalse(draft.canUndo)
    }

    /// A size changed with no touch to end (VoiceOver's steps of the
    /// handle report none) is still a step, and choosing another button
    /// closes it.
    func testSizesChangedWithNoTouchAreAStepPerButton() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        let before = draft.overrides
        func step(_ control: TouchOverlayControl, up: Bool) {
            draft.selection = control
            TouchLayoutEditorCanvasRepresentable.update(view, from: draft)
            view.layoutIfNeeded()
            if up { view.handle.accessibilityIncrement() } else { view.handle.accessibilityDecrement() }
        }
        step(.fire, up: true)
        step(.fire, up: true)
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 92, "two steps of four from 84")
        XCTAssertTrue(draft.canUndo, "an unfinished change cannot be undone")
        let afterFire = draft.overrides
        step(.menu, up: true)
        XCTAssertEqual(draft.overrides.diameter(for: .menu), 50)

        draft.undo()
        XCTAssertEqual(draft.overrides, afterFire)
        draft.undo()
        XCTAssertEqual(draft.overrides, before)
        XCTAssertFalse(draft.canUndo)
    }

    /// The same with one button: its size changed with no touch to end,
    /// and then a drag of it, which changes no selection. The drag is its
    /// own step (review of #684: one Undo took back both).
    func testADragAfterAnUnendedSizeChangeOfTheSameButtonIsItsOwnStep() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        let before = draft.overrides
        draft.selection = .fire
        draft.overrides.setDiameter(90, for: .fire)
        draft.overrides.setDiameter(96, for: .fire)
        let afterSize = draft.overrides

        drag(.fire, by: CGVector(dx: -120, dy: -80), movements: 6, on: view, draft: draft)
        XCTAssertEqual(draft.selection, .fire)
        let afterDrag = draft.overrides
        XCTAssertNotEqual(afterDrag[.fire], afterSize[.fire], "the premise: the drag moved FIRE")

        draft.undo()
        XCTAssertEqual(draft.overrides, afterSize, "Undo of the drag took the size back with it")
        draft.undo()
        XCTAssertEqual(draft.overrides, before)
        XCTAssertFalse(draft.canUndo)
        draft.redo()
        draft.redo()
        XCTAssertEqual(draft.overrides, afterDrag)
    }

    // MARK: Rule 4

    func testResetAllIsOneStepAndOneUndoRestoresEveryPositionAndSize() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        drag(.fire, by: CGVector(dx: -120, dy: -80), movements: 4, on: view, draft: draft)
        drag(.menu, by: CGVector(dx: -90, dy: 50), movements: 4, on: view, draft: draft)
        pull(.use, through: [80, 70, 90], on: view, draft: draft)
        pull(.weaponNext, through: [56, 64], on: view, draft: draft)
        let changed = draft.overrides
        XCTAssertNotNil(changed[.menu])
        XCTAssertEqual(changed.diameter(for: .weaponNext), 64)

        draft.resetAll()
        XCTAssertEqual(draft.overrides, .none)

        draft.undo()
        XCTAssertEqual(draft.overrides, changed, "one Undo did not bring back all that Reset All cleared")
        draft.redo()
        XCTAssertEqual(draft.overrides, .none)
    }

    // MARK: Rule 6

    func testAChangeAfterAnUndoEmptiesRedo() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        drag(.fire, by: CGVector(dx: -120, dy: -80), on: view, draft: draft)
        drag(.use, by: CGVector(dx: -60, dy: -90), on: view, draft: draft)
        draft.undo()
        XCTAssertTrue(draft.canRedo)
        let afterUndo = draft.overrides

        // While the finger is still down: the step is not over, and the
        // undone one is already gone.
        TouchLayoutEditorCanvasRepresentable.update(view, from: draft)
        view.layoutIfNeeded()
        let menu = view.frame(for: .menu)
        view.beginDrag(at: CGPoint(x: menu.midX, y: menu.midY))
        view.continueDrag(to: CGPoint(x: menu.midX - 80, y: menu.midY + 40))
        XCTAssertFalse(draft.canRedo, "Redo is offered over a change in progress")
        view.endDrag()
        let afterMenu = draft.overrides

        XCTAssertFalse(draft.canRedo)
        draft.redo()
        XCTAssertEqual(draft.overrides, afterMenu, "Redo did something with nothing to redo")
        draft.undo()
        XCTAssertEqual(draft.overrides, afterUndo)
    }

    // MARK: Rule 7

    func testEachControlIsOfferedOnlyWhenItHasSomethingToDo() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        func offered() -> [Bool] { [draft.canUndo, draft.canRedo, draft.hasChanges] }
        XCTAssertEqual(offered(), [false, false, false], "a newly opened editor")

        // Nothing to do is also nothing done.
        let opened = draft.overrides
        draft.undo()
        draft.redo()
        XCTAssertEqual(draft.overrides, opened)
        XCTAssertEqual(offered(), [false, false, false])

        let home = view.frame(for: .fire)
        drag(.fire, by: CGVector(dx: -120, dy: -80), on: view, draft: draft)
        XCTAssertEqual(offered(), [true, false, true], "after a drag")
        draft.undo()
        XCTAssertEqual(offered(), [false, true, false], "after undoing it")
        draft.redo()
        XCTAssertEqual(offered(), [true, false, true], "after redoing it")

        // Dragged back by hand to where it was: there are steps to undo,
        // and nothing differs from how the editor opened.
        // Aimed at where FIRE began, not back by the vector it went: the
        // first drag may have been pulled into line on the way (issue #679).
        let away = view.frame(for: .fire)
        drag(.fire, by: CGVector(dx: home.midX - away.midX, dy: home.midY - away.midY), on: view, draft: draft)
        XCTAssertEqual(draft.overrides, opened, "the premise: the second drag undid the first")
        XCTAssertEqual(offered(), [true, false, false], "back where it was by hand")

        draft.resetAll()
        XCTAssertEqual(offered(), [true, false, true], "after Reset All")
    }

    // MARK: Rule 8

    func testOpeningStartsWithAnEmptyHistory() {
        let presentation = SettingsPresentation()
        presentation.openLayoutEditor(defaults: defaults)
        let draft = presentation.layoutEditorDraft
        let view = canvas(for: draft)
        drag(.fire, by: CGVector(dx: -120, dy: -80), on: view, draft: draft)
        drag(.use, by: CGVector(dx: -60, dy: -90), on: view, draft: draft)
        draft.undo()
        XCTAssertTrue(draft.canUndo)
        XCTAssertTrue(draft.canRedo)
        presentation.closeLayoutEditor()

        presentation.openLayoutEditor(defaults: defaults)

        XCTAssertFalse(draft.canUndo, "an editor opened again can undo the last one's steps")
        XCTAssertFalse(draft.canRedo, "an editor opened again can redo the last one's steps")
        XCTAssertFalse(draft.hasChanges)
    }

    /// What a turn or a fold does: the editor's view is thrown away and
    /// another is built on the same draft (issue #649). The steps are the
    /// draft's, so they are all still there to take back.
    func testTheHistorySurvivesTheEditorBeingBuiltAgain() {
        let presentation = SettingsPresentation()
        presentation.openLayoutEditor(defaults: defaults)
        let draft = presentation.layoutEditorDraft
        let opened = draft.overrides
        var view = canvas(for: draft)
        drag(.fire, by: CGVector(dx: -120, dy: -80), on: view, draft: draft)
        let afterFire = draft.overrides
        drag(.use, by: CGVector(dx: -60, dy: -90), on: view, draft: draft)
        let afterUse = draft.overrides
        draft.undo()

        _ = TouchLayoutEditorView(draft: presentation.layoutEditorDraft).body
        _ = TouchLayoutEditorView(draft: presentation.layoutEditorDraft).body
        view = canvas(for: draft)

        XCTAssertEqual(draft.overrides, afterFire)
        XCTAssertTrue(draft.canUndo)
        XCTAssertTrue(draft.canRedo)
        draft.redo()
        XCTAssertEqual(draft.overrides, afterUse)
        draft.undo()
        draft.undo()
        XCTAssertEqual(draft.overrides, opened)
        // And what counts as a change is still measured from the table the
        // player opened the editor on.
        XCTAssertFalse(draft.hasChanges)
        drag(.menu, by: CGVector(dx: -90, dy: 50), on: view, draft: draft)
        XCTAssertTrue(draft.hasChanges)
    }

    // MARK: Rule 9

    func testDoneAfterAnUndoSavesWhatIsOnScreenAndCancelSavesNothing() {
        let presentation = SettingsPresentation()
        _ = openedDraft()
        let onDisk = TouchOverlayLayoutSet.current(defaults: defaults)
        presentation.openLayoutEditor(defaults: defaults)
        let draft = presentation.layoutEditorDraft
        let view = canvas(for: draft)
        drag(.fire, by: CGVector(dx: -120, dy: -80), on: view, draft: draft)
        let afterFire = draft.layouts
        drag(.use, by: CGVector(dx: -60, dy: -90), on: view, draft: draft)
        draft.undo()
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), onDisk,
                       "a step or an Undo reached the saved layout")

        // Cancel: the editor closes and nothing is written.
        presentation.closeLayoutEditor()
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), onDisk)

        // Done: the table on screen, which is the one Undo went back to,
        // and the layouts that are not on screen as they were.
        draft.save(to: defaults)
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), afterFire)
        XCTAssertNotEqual(afterFire, onDisk)
    }

    // MARK: Rule 10

    func testUndoAndRedoLeaveTheSelectionAlone() {
        let draft = openedDraft()
        let view = canvas(for: draft)
        drag(.fire, by: CGVector(dx: -120, dy: -80), on: view, draft: draft)
        XCTAssertEqual(draft.selection, .fire, "the premise: a drag selects its button")
        drag(.use, by: CGVector(dx: -60, dy: -90), on: view, draft: draft)
        XCTAssertEqual(draft.selection, .use)

        draft.undo()
        XCTAssertEqual(draft.selection, .use)
        draft.undo()
        XCTAssertEqual(draft.selection, .use, "Undo of FIRE's drag selected FIRE")
        draft.redo()
        XCTAssertEqual(draft.selection, .use)
        draft.resetAll()
        XCTAssertEqual(draft.selection, .use)

        // Choosing another button is not a step either.
        let steps = draft.history
        draft.selection = .menu
        draft.selection = nil
        XCTAssertEqual(draft.history, steps)
    }

    // MARK: The history on its own

    /// The history is a stack of values and asks only that they compare:
    /// the editor's value is one table today and will be something else.
    func testTheHistoryDoesNotCareWhatTheValueIs() {
        var history = TouchLayoutEditHistory(["a"])
        history.value = ["a", "b"]
        history.value = ["a", "b", "c"]
        history.endStep()
        history.endStep() // nothing written since: no step
        history.apply(["z"])

        history.undo()
        XCTAssertEqual(history.value, ["a", "b", "c"])
        history.undo()
        XCTAssertEqual(history.value, ["a"])
        XCTAssertFalse(history.canUndo)
        history.redo()
        history.redo()
        XCTAssertEqual(history.value, ["z"])
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.opened, ["a"])
    }
}
