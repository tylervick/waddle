import CoreGraphics
import UIKit
import XCTest
@testable import Waddle

/// The layout editor's working copy lives with whoever presents the editor
/// (issue #649), so these are the rules it has to keep now that the editor
/// view no longer starts from the saved layout each time it is built:
/// opening starts from what is saved, an editor put up again keeps what it
/// had, and an abandoned edit does not come back.
@MainActor
final class TouchLayoutEditorDraftTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "TouchLayoutEditorDraftTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func saved(fire: CGPoint) -> TouchOverlayLayoutOverrides {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = fire
        TouchOverlayLayoutSet(all: overrides).save(to: defaults)
        return overrides
    }

    func testOpeningStartsFromTheSavedLayoutWithNothingSelected() {
        let onDisk = saved(fire: CGPoint(x: -40, y: -60))
        let presentation = SettingsPresentation()
        XCTAssertFalse(presentation.showLayoutEditor)

        presentation.openLayoutEditor(defaults: defaults)

        XCTAssertTrue(presentation.showLayoutEditor)
        XCTAssertEqual(presentation.layoutEditorDraft.overrides, onDisk)
        XCTAssertNil(presentation.layoutEditorDraft.selection)
    }

    /// What a turn does: the editor's view is thrown away and another is
    /// built while `showLayoutEditor` stays true. The second view is handed
    /// the same draft, so nothing about building it may reload the table.
    func testAnEditorBuiltAgainIsHandedTheUnsavedChanges() {
        _ = saved(fire: CGPoint(x: -40, y: -60))
        let presentation = SettingsPresentation()
        presentation.openLayoutEditor(defaults: defaults)
        presentation.layoutEditorDraft.overrides[.use] = CGPoint(x: -100, y: -120)
        presentation.layoutEditorDraft.overrides.setDiameter(120, for: .fire)
        presentation.layoutEditorDraft.selection = .fire
        let edited = presentation.layoutEditorDraft.overrides

        _ = TouchLayoutEditorView(draft: presentation.layoutEditorDraft).body
        _ = TouchLayoutEditorView(draft: presentation.layoutEditorDraft).body

        XCTAssertEqual(presentation.layoutEditorDraft.overrides, edited)
        XCTAssertEqual(presentation.layoutEditorDraft.selection, .fire)
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults)[.upright][.use], nil,
                       "an unsaved change reached the saved layout")
    }

    /// An editor presented with a button already selected, which a turn now
    /// does, is first laid out in a window with no size. The card's size
    /// slider had no range there, and `Slider` traps on an empty one: the
    /// app crashed on the turn until the slider waited for a range. The
    /// size is the handle's now (issue #746), which has no `Slider` to
    /// trap: in a window with no size it is not shown and steps nothing, and in a real one every control has sizes to step
    /// through.
    func testTheHandleDoesNothingInAWindowWithNoSize() {
        for control in TouchOverlayControl.allCases {
            let canvas = TouchLayoutEditorCanvas(overrides: .none)
            var reports = 0
            canvas.onChange = { _ in reports += 1 }
            canvas.onAdjust = { _ in reports += 1 }
            canvas.selection = control
            canvas.layoutIfNeeded()
            XCTAssertTrue(canvas.handle.isHidden, "\(control)")
            canvas.handle.accessibilityIncrement()
            canvas.handle.accessibilityDecrement()
            XCTAssertEqual(canvas.overrides, .none, "\(control)")
            XCTAssertEqual(reports, 0, "\(control)")

            canvas.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
            canvas.layoutIfNeeded()
            XCTAssertFalse(canvas.handle.isHidden, "\(control)")
            let range = TouchLayoutEditorSpace(size: canvas.bounds.size).layout().diameterRange(for: control)
            XCTAssertGreaterThanOrEqual(range.upperBound - range.lowerBound, 1, "\(control)")
            canvas.handle.accessibilityIncrement()
            XCTAssertGreaterThan(canvas.overrides.diameter(for: control) ?? 0, control.baseDiameter, "\(control)")
        }
    }

    /// Cancel leaves the abandoned table in the draft; the next opening
    /// must not show it.
    func testOpeningAgainAfterAnAbandonedEditDropsIt() {
        let onDisk = saved(fire: CGPoint(x: -40, y: -60))
        let presentation = SettingsPresentation()
        presentation.openLayoutEditor(defaults: defaults)
        presentation.layoutEditorDraft.overrides[.use] = CGPoint(x: -100, y: -120)
        presentation.layoutEditorDraft.selection = .use
        presentation.closeLayoutEditor()
        XCTAssertFalse(presentation.showLayoutEditor)

        presentation.openLayoutEditor(defaults: defaults)

        XCTAssertEqual(presentation.layoutEditorDraft.overrides, onDisk)
        XCTAssertNil(presentation.layoutEditorDraft.selection)
    }

    // MARK: Three layouts (issue #677)

    private static let uprightWindow = CGRect(x: 0, y: 0, width: 402, height: 874)
    private static let sidewaysWindow = CGRect(x: 0, y: 0, width: 874, height: 402)

    /// A draft opened on three different saved layouts, and a canvas wired
    /// to it as `TouchLayoutEditorCanvasRepresentable` wires it, upright.
    private func openedEditor() -> (TouchLayoutEditorDraft, TouchLayoutEditorCanvas, TouchOverlayLayoutSet) {
        var saved = TouchOverlayLayoutSet.apart
        saved[.upright] = TouchOverlayLayoutOverrides(offsets: [.menu: CGPoint(x: -30, y: 40)])
        saved[.sideways] = TouchOverlayLayoutOverrides(offsets: [.automap: CGPoint(x: 50, y: 30)],
                                                       diameters: [.use: 90])
        saved[.tabletop] = TouchOverlayLayoutOverrides(offsets: [.use: CGPoint(x: -70, y: -20)])
        saved.save(to: defaults)
        let draft = TouchLayoutEditorDraft()
        draft.begin(defaults: defaults)
        let canvas = TouchLayoutEditorCanvas(layouts: draft.layouts)
        canvas.frame = Self.uprightWindow
        canvas.layoutIfNeeded()
        TouchLayoutEditorCanvasRepresentable.connect(canvas, to: draft)
        return (draft, canvas, saved)
    }

    /// The device is turned: the canvas is given the other window, and the
    /// draft's layouts as `updateUIView` gives them.
    private func turn(_ canvas: TouchLayoutEditorCanvas, to window: CGRect, draft: TouchLayoutEditorDraft) {
        canvas.frame = window
        TouchLayoutEditorCanvasRepresentable.update(canvas, from: draft)
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
    }

    /// One whole drag of `control` on the canvas.
    private func drag(_ control: TouchOverlayControl, by: CGVector, on canvas: TouchLayoutEditorCanvas,
                      draft: TouchLayoutEditorDraft, file: StaticString = #filePath, line: UInt = #line) {
        TouchLayoutEditorCanvasRepresentable.update(canvas, from: draft)
        canvas.layoutIfNeeded()
        let start = canvas.frame(for: control)
        // By its edge away from the weapon buttons drawn over FIRE's middle.
        let grab = CGPoint(x: start.midX, y: start.maxY - 6)
        XCTAssertTrue(canvas.beginDrag(at: grab), "no drag began on \(control.rawValue)", file: file, line: line)
        XCTAssertEqual(draft.selection, control, "the touch landed on another button", file: file, line: line)
        canvas.continueDrag(to: CGPoint(x: grab.x + by.dx / 2, y: grab.y + by.dy / 2))
        canvas.continueDrag(to: CGPoint(x: grab.x + by.dx, y: grab.y + by.dy))
        canvas.layoutIfNeeded()
        canvas.endDrag()
    }

    private func layout(_ window: CGRect, _ overrides: TouchOverlayLayoutOverrides = .none) -> TouchOverlayLayout {
        TouchOverlayLayout(bounds: window, safeAreaInsets: .zero, hudReserve: 0, overrides: overrides,
                           pictureRect: TouchOverlayLayout.predictedPictureRect(in: window))
    }

    /// The editor opens on all three saved layouts and says which is on
    /// screen from its canvas's window.
    func testTheDraftOpensOnAllThreeAndFollowsTheCanvasShape() {
        let (draft, canvas, saved) = openedEditor()
        XCTAssertEqual(draft.layouts, saved)
        XCTAssertEqual(draft.shape, .upright)
        XCTAssertEqual(draft.overrides, saved[.upright])
        XCTAssertEqual(draft.otherShapes, [.sideways, .tabletop])

        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        XCTAssertEqual(canvas.shape, .sideways)
        XCTAssertEqual(draft.shape, .sideways)
        XCTAssertEqual(draft.overrides, saved[.sideways])
        XCTAssertEqual(draft.otherShapes, [.upright, .tabletop])
        XCTAssertFalse(draft.canUndo, "turning the device was a step to undo")
    }

    /// An editor put up again after a turn is a new canvas, laid out once
    /// with no size before it has its window (issue #649). It must not
    /// call the layout upright for that moment: the draft keeps the shape
    /// it had until the canvas has bounds to say otherwise.
    func testACanvasWithNoSizeYetDoesNotChangeTheShape() {
        let (draft, canvas, _) = openedEditor()
        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        XCTAssertEqual(draft.shape, .sideways)

        let again = TouchLayoutEditorCanvas(layouts: draft.layouts)
        TouchLayoutEditorCanvasRepresentable.connect(again, to: draft)
        again.setNeedsLayout()
        again.layoutIfNeeded()
        XCTAssertEqual(draft.shape, .sideways, "a canvas with no size reported a shape")

        again.frame = Self.sidewaysWindow
        again.layoutIfNeeded()
        XCTAssertEqual(draft.shape, .sideways)
        again.frame = Self.uprightWindow
        again.layoutIfNeeded()
        XCTAssertEqual(draft.shape, .upright)
    }

    /// Rule 7. A drag made with the upright layout showing changes Upright
    /// only. Sideways, the button is where the sideways layout has it,
    /// which is its default; back upright the change is still there,
    /// unsaved; and Done saves all three.
    func testADragChangesTheLayoutOnScreenOnlyAndATurnLosesNothing() {
        let (draft, canvas, saved) = openedEditor()
        drag(.fire, by: CGVector(dx: -80, dy: -220), on: canvas, draft: draft)

        let moved = draft.layouts[.upright]
        XCTAssertNotNil(moved[.fire], "the drag did not move FIRE in the upright layout")
        XCTAssertEqual(moved[.menu], saved[.upright][.menu], "the drag moved another button")
        XCTAssertEqual(draft.layouts[.sideways], saved[.sideways], "an upright drag changed Sideways")
        XCTAssertEqual(draft.layouts[.tabletop], saved[.tabletop], "an upright drag changed Tabletop")
        let uprightFire = canvas.frame(for: .fire)
        XCTAssertEqual(uprightFire, layout(Self.uprightWindow, moved).frame(for: .fire))

        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        XCTAssertEqual(draft.shape, .sideways)
        XCTAssertEqual(canvas.frame(for: .fire), layout(Self.sidewaysWindow).defaultFrame(for: .fire),
                       "FIRE sideways is not at its default: the upright drag is showing")
        XCTAssertEqual(canvas.frame(for: .automap),
                       layout(Self.sidewaysWindow, saved[.sideways]).frame(for: .automap),
                       "the sideways layout's own change is not showing")
        XCTAssertEqual(draft.selection, .fire, "the turn dropped the selection")

        turn(canvas, to: Self.uprightWindow, draft: draft)
        XCTAssertEqual(draft.shape, .upright)
        XCTAssertEqual(canvas.frame(for: .fire), uprightFire, "the upright drag did not survive the turn")
        XCTAssertEqual(draft.layouts[.upright], moved)
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), saved,
                       "an unsaved change reached the saved layouts")

        // A drag made sideways changes Sideways only.
        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        drag(.menu, by: CGVector(dx: -100, dy: 60), on: canvas, draft: draft)
        XCTAssertNotNil(draft.layouts[.sideways][.menu])
        XCTAssertEqual(draft.layouts[.upright], moved, "a sideways drag changed Upright")
        XCTAssertEqual(draft.layouts[.tabletop], saved[.tabletop])

        draft.save(to: defaults)
        let onDisk = TouchOverlayLayoutSet.current(defaults: defaults)
        XCTAssertEqual(onDisk, draft.layouts)
        XCTAssertEqual(onDisk[.upright], moved)
        XCTAssertNotEqual(onDisk[.sideways], saved[.sideways])
        XCTAssertEqual(onDisk[.tabletop], saved[.tabletop])
    }

    /// The size control writes through `draft.overrides`, which is the
    /// layout on screen and no other.
    func testASizeChangesTheLayoutOnScreenOnly() {
        let (draft, canvas, saved) = openedEditor()
        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        draft.overrides.setDiameter(120, for: .fire)
        draft.endStep()
        XCTAssertEqual(draft.layouts[.sideways].diameter(for: .fire), 120)
        XCTAssertEqual(draft.layouts[.upright], saved[.upright])
        XCTAssertEqual(draft.layouts[.tabletop], saved[.tabletop])
    }

    /// Rule 8. Copy to Sideways makes Sideways equal to Upright, is one
    /// step, and Undo restores what Sideways held. Tabletop likewise.
    func testCopyReplacesTheOtherLayoutAsOneStep() {
        let (draft, canvas, saved) = openedEditor()
        drag(.fire, by: CGVector(dx: -80, dy: -220), on: canvas, draft: draft)
        let upright = draft.layouts[.upright]
        XCTAssertNotEqual(upright, saved[.sideways], "the premise: the two layouts differ")

        draft.copy(to: .sideways)
        XCTAssertEqual(draft.layouts[.sideways], upright)
        XCTAssertEqual(draft.layouts[.upright], upright, "the copy changed the layout it was made from")
        XCTAssertEqual(draft.layouts[.tabletop], saved[.tabletop], "a copy to Sideways changed Tabletop")
        XCTAssertFalse(draft.canRedo)

        draft.undo()
        XCTAssertEqual(draft.layouts[.sideways], saved[.sideways], "Undo did not restore what Sideways held")
        XCTAssertEqual(draft.layouts[.upright], upright, "one Undo took back more than the copy")
        draft.redo()
        XCTAssertEqual(draft.layouts[.sideways], upright)

        draft.copy(to: .tabletop)
        XCTAssertEqual(draft.layouts[.tabletop], upright)
        draft.undo()
        XCTAssertEqual(draft.layouts[.tabletop], saved[.tabletop])
        XCTAssertEqual(draft.layouts[.sideways], upright)

        // From the sideways window the copy goes the other way, and the
        // copy is what is on screen upright afterwards.
        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        draft.undo()
        XCTAssertEqual(draft.layouts[.sideways], saved[.sideways])
        draft.copy(to: .upright)
        XCTAssertEqual(draft.layouts[.upright], saved[.sideways])
        turn(canvas, to: Self.uprightWindow, draft: draft)
        XCTAssertEqual(canvas.frame(for: .automap),
                       layout(Self.uprightWindow, saved[.sideways]).frame(for: .automap))
    }

    /// A copy onto a layout that is already the same is no step.
    func testACopyThatChangesNothingIsNoStep() {
        let (draft, _, _) = openedEditor()
        draft.copy(to: .sideways)
        XCTAssertTrue(draft.canUndo)
        draft.undo()
        XCTAssertFalse(draft.canUndo)
        draft.copy(to: .sideways)
        draft.copy(to: .sideways)
        draft.undo()
        XCTAssertFalse(draft.canUndo, "a second copy of the same layout was a step")
    }

    /// Rule 9. Undo and Redo act on the three together: a step made
    /// upright is taken back while Sideways is showing, and it shows only
    /// where it applies.
    func testAStepMadeUprightIsUndoneWhileSidewaysIsShowing() {
        let (draft, canvas, saved) = openedEditor()
        drag(.fire, by: CGVector(dx: -80, dy: -220), on: canvas, draft: draft)
        let moved = draft.layouts[.upright]

        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        let sidewaysFrames = TouchOverlayControl.allCases.map { canvas.frame(for: $0) }
        XCTAssertTrue(draft.canUndo)
        draft.undo()
        TouchLayoutEditorCanvasRepresentable.update(canvas, from: draft)
        canvas.layoutIfNeeded()

        XCTAssertEqual(draft.layouts[.upright], saved[.upright], "Undo sideways did not take the upright step back")
        XCTAssertEqual(draft.layouts[.sideways], saved[.sideways])
        XCTAssertEqual(TouchOverlayControl.allCases.map { canvas.frame(for: $0) }, sidewaysFrames,
                       "undoing an upright step moved a button in the sideways window")
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)

        draft.redo()
        XCTAssertEqual(draft.layouts[.upright], moved)
        turn(canvas, to: Self.uprightWindow, draft: draft)
        XCTAssertEqual(canvas.frame(for: .fire), layout(Self.uprightWindow, moved).frame(for: .fire))
    }

    /// The card's Reset puts one control back in the layout on screen, as
    /// one step, and leaves the other controls and the other layouts.
    func testTheCardsResetIsOneControlInTheLayoutOnScreen() {
        let (draft, canvas, saved) = openedEditor()
        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        draft.overrides[.use] = CGPoint(x: -20, y: -10)
        draft.endStep()
        let before = draft.layouts
        XCTAssertTrue(draft.isChanged(.use))
        XCTAssertFalse(draft.isChanged(.fire))

        draft.reset(.use)
        XCTAssertFalse(draft.isChanged(.use), "a place or a size was left")
        XCTAssertEqual(draft.layouts[.sideways][.automap], saved[.sideways][.automap], "Reset of USE moved MAP")
        XCTAssertEqual(draft.layouts[.upright], saved[.upright])
        XCTAssertEqual(draft.layouts[.tabletop], saved[.tabletop], "Reset sideways reached USE in Tabletop")
        draft.undo()
        XCTAssertEqual(draft.layouts, before, "Reset was not one step")
    }

    /// Reset All is every layout as shipped, as one step, and does not
    /// decide whether they are kept apart.
    func testResetAllClearsEveryLayoutAsOneStep() {
        let (draft, _, saved) = openedEditor()
        draft.resetAll()
        for shape in TouchLayoutShape.allCases { XCTAssertEqual(draft.layouts[shape], .none, shape.rawValue) }
        XCTAssertFalse(draft.layouts.sameInEveryShape, "Reset All switched Same in Every Shape on")
        draft.undo()
        XCTAssertEqual(draft.layouts, saved)
        XCTAssertFalse(draft.canUndo)
        draft.redo()
        draft.save(to: defaults)
        draft.begin(defaults: defaults)
        XCTAssertEqual(draft.layouts, .apart, "a reset that was saved did not stay reset")
    }

    /// Same in Every Shape, switched on: the layout on screen wins, as one
    /// step, and from then on a drag in one window is a drag in all.
    func testSharingTheLayoutOnScreenIsOneStepAndUndoRestoresTheOthers() {
        let (draft, canvas, saved) = openedEditor()
        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        draft.shareEverywhere()
        XCTAssertTrue(draft.layouts.sameInEveryShape)
        for shape in TouchLayoutShape.allCases {
            XCTAssertEqual(draft.layouts[shape], saved[.sideways], "\(shape.rawValue) is not the one on screen")
        }
        draft.undo()
        XCTAssertEqual(draft.layouts, saved, "Undo did not restore the layouts that lost")
        XCTAssertFalse(draft.canUndo, "sharing was more than one step")
        draft.redo()

        drag(.fire, by: CGVector(dx: -80, dy: -120), on: canvas, draft: draft)
        XCTAssertNotNil(draft.layouts[.sideways][.fire])
        XCTAssertEqual(draft.layouts[.upright], draft.layouts[.sideways])
        XCTAssertEqual(draft.layouts[.tabletop], draft.layouts[.sideways])
    }

    /// Switched off: a step, which changes nothing that is drawn, and from
    /// then on a drag stays where it is made.
    func testKeepingApartIsAStepAndChangesNoLayout() {
        let draft = TouchLayoutEditorDraft()
        draft.begin(defaults: defaults)
        XCTAssertTrue(draft.layouts.sameInEveryShape)
        XCTAssertFalse(draft.hasChanges)
        draft.keepApart()
        XCTAssertTrue(draft.canUndo)
        XCTAssertTrue(draft.hasChanges)
        XCTAssertTrue(draft.layouts.areEqual)
        draft.overrides[.fire] = CGPoint(x: -10, y: 0)
        draft.endStep()
        XCTAssertFalse(draft.layouts.areEqual)
        draft.undo()
        draft.undo()
        XCTAssertFalse(draft.hasChanges)
    }

    /// A touch of the card's slider that spans a turn (review of pull
    /// request 703): with the layouts kept apart, what it writes after the
    /// turn reaches neither layout, and the touch is one step in the layout
    /// it began in.
    func testASliderTouchThatSpansATurnEndsInTheLayoutItBeganIn() {
        let draft = TouchLayoutEditorDraft()
        draft.shape = .upright
        draft.keepApart()
        draft.slide(began: true)
        draft.slid { $0.setDiameter(100, for: .fire) }
        draft.slid { $0.setDiameter(110, for: .fire) }
        draft.shape = .sideways
        draft.slid { $0.setDiameter(120, for: .fire) }
        draft.slid { $0.setOpacity(0.5, for: .fire) }
        draft.slide(began: false)
        XCTAssertEqual(draft.layouts[.upright].diameter(for: .fire), 110)
        XCTAssertEqual(draft.layouts[.sideways], .none, "the turn's other layout was written")
        draft.undo()
        XCTAssertEqual(draft.layouts[.upright], .none, "one undo takes back the whole touch")
        XCTAssertFalse(draft.layouts.sameInEveryShape, "and only the touch")

        // The next touch, in the new shape, writes again.
        draft.slide(began: true)
        draft.slid { $0.setDiameter(130, for: .fire) }
        draft.slide(began: false)
        XCTAssertEqual(draft.layouts[.sideways].diameter(for: .fire), 130)
    }

    /// Reset's second choice from issue #676 (review of pull request 703):
    /// everything as the editor opened it, in every layout, without
    /// leaving, as one step that Undo takes back.
    func testPutBackIsEverythingAsItWasAsOneStep() {
        var opened = TouchOverlayLayoutSet.none
        opened.keepApart()
        var upright = TouchOverlayLayoutOverrides.none
        upright[.fire] = CGPoint(x: -40, y: -60)
        opened[.upright] = upright
        opened.save(to: defaults)
        let draft = TouchLayoutEditorDraft()
        draft.begin(defaults: defaults)
        let atOpening = draft.layouts
        XCTAssertFalse(draft.hasChanges)

        draft.shape = .sideways
        draft.overrides.setDiameter(120, for: .use)
        draft.endStep()
        draft.shareEverywhere()
        draft.overrides.setOpacity(0.5, for: .menu)
        draft.endStep()
        let changed = draft.layouts
        XCTAssertTrue(draft.hasChanges)

        draft.putBack()
        XCTAssertEqual(draft.layouts, atOpening)
        XCTAssertFalse(draft.hasChanges)
        draft.undo()
        XCTAssertEqual(draft.layouts, changed, "one step")
    }

    /// One quick drag of the size slider, as SwiftUI reported it on the
    /// iOS 27 simulator: the end comes before the last movements, which
    /// follow as an edit of their own a tenth of a second later. That is
    /// one touch and one step (UI Tests on pull request 703 counted two).
    /// A second touch a second later is a step of its own.
    func testTheLateEditsOfOneQuickDragOfTheSliderAreItsStep() {
        let draft = TouchLayoutEditorDraft()
        var clock: TimeInterval = 1_000
        draft.now = { clock }
        draft.selection = .fire

        draft.slide(began: true)
        draft.slid { $0.setDiameter(100, for: .fire) }
        draft.slid { $0.setDiameter(130, for: .fire) }
        draft.slide(began: false)
        clock += 0.1
        draft.slide(began: true)
        draft.slid { $0.setDiameter(145, for: .fire) }
        draft.slide(began: false)
        clock += 0.07
        draft.slide(began: true)
        draft.slid { $0.setDiameter(145, for: .fire) }
        draft.slide(began: false)
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 145)

        clock += 1
        draft.slide(began: true)
        draft.slid { $0.setDiameter(160, for: .fire) }
        draft.slide(began: false)

        draft.undo()
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 145, "the second touch is a step of its own")
        draft.undo()
        XCTAssertNil(draft.overrides.diameter(for: .fire), "the first touch and its late edits are one step")
        XCTAssertFalse(draft.canUndo)
    }

    /// A late edit joins its touch only if nothing else came between: a
    /// drag on the canvas, or an Undo, ends that touch for good.
    func testASliderTouchAfterAnythingElseIsAStepOfItsOwn() {
        let draft = TouchLayoutEditorDraft()
        var clock: TimeInterval = 1_000
        draft.now = { clock }
        draft.selection = .fire
        draft.slide(began: true)
        draft.slid { $0.setDiameter(100, for: .fire) }
        draft.slide(began: false)
        draft.endStep()  // the canvas starting a drag
        draft.overrides[.fire] = CGPoint(x: -10, y: 0)
        draft.endStep()
        clock += 0.1
        draft.slide(began: true)
        draft.slid { $0.setDiameter(120, for: .fire) }
        draft.slide(began: false)

        draft.undo()
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 100)
        XCTAssertEqual(draft.overrides[.fire], CGPoint(x: -10, y: 0), "the drag between was not taken with it")
        draft.undo()
        XCTAssertNil(draft.overrides[.fire])
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 100)
        draft.undo()
        XCTAssertNil(draft.overrides.diameter(for: .fire))
    }

    /// The size and then, within the window, the opacity: two sliders, two
    /// steps (review of pull request 703). Only the same slider's late edits
    /// join its touch.
    func testASizeThenAnOpacityAreTwoStepsHoweverClose() {
        let draft = TouchLayoutEditorDraft()
        var clock: TimeInterval = 1_000
        draft.now = { clock }
        draft.selection = .fire
        draft.slide(began: true, .size)
        draft.slid { $0.setDiameter(130, for: .fire) }
        draft.slide(began: false, .size)
        clock += 0.1
        draft.slide(began: true, .opacity)
        draft.slid { $0.setOpacity(0.6, for: .fire) }
        draft.slide(began: false, .opacity)

        draft.undo()
        XCTAssertNil(draft.overrides.opacity(for: .fire))
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 130, "one Undo took back the size too")
        draft.undo()
        XCTAssertNil(draft.overrides.diameter(for: .fire))
        XCTAssertFalse(draft.canUndo)
    }

    /// An Undo ends a slider's touch for good: a touch of the same slider
    /// right after it is a step of its own, and does not reopen the step
    /// before the one undone (review of pull request 703).
    func testASliderTouchAfterAnUndoIsAStepOfItsOwn() {
        let draft = TouchLayoutEditorDraft()
        var clock: TimeInterval = 1_000
        draft.now = { clock }
        draft.selection = .fire
        draft.overrides[.fire] = CGPoint(x: -10, y: 0)
        draft.endStep()
        draft.slide(began: true)
        draft.slid { $0.setDiameter(100, for: .fire) }
        draft.slide(began: false)
        draft.undo()
        clock += 0.1
        draft.slide(began: true)
        draft.slid { $0.setDiameter(120, for: .fire) }
        draft.slide(began: false)

        draft.undo()
        XCTAssertNil(draft.overrides.diameter(for: .fire))
        XCTAssertEqual(draft.overrides[.fire], CGPoint(x: -10, y: 0), "the move before was taken back with it")
        draft.undo()
        XCTAssertNil(draft.overrides[.fire])
        XCTAssertFalse(draft.canUndo)
    }

    /// The same for a step the draft applies itself (Reset, Reset All,
    /// Copy, Same in Every Shape): a slider touch right after one is its
    /// own step, and does not join it.
    func testASliderTouchAfterAnAppliedStepIsAStepOfItsOwn() {
        let draft = TouchLayoutEditorDraft()
        var clock: TimeInterval = 1_000
        draft.now = { clock }
        draft.selection = .fire
        draft.slide(began: true)
        draft.slid { $0.setDiameter(100, for: .fire) }
        draft.slide(began: false)
        clock += 0.05
        draft.resetAll()
        clock += 0.05
        draft.slide(began: true)
        draft.slid { $0.setDiameter(120, for: .fire) }
        draft.slide(began: false)

        draft.undo()
        XCTAssertNil(draft.overrides.diameter(for: .fire), "Reset All was taken back with the touch")
        draft.undo()
        XCTAssertEqual(draft.overrides.diameter(for: .fire), 100)
        draft.undo()
        XCTAssertNil(draft.overrides.diameter(for: .fire))
        XCTAssertFalse(draft.canUndo)
    }
}
