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
    /// does, is first laid out in a window with no size. The size slider
    /// has no range there, and `Slider` traps on one narrower than its
    /// step: the app crashed on the turn until the slider waited for a
    /// range.
    func testTheSizeSliderHasNoRangeInAWindowWithNoSize() {
        let empty = TouchLayoutEditorChrome.layout(in: .zero)
        let phone = TouchLayoutEditorChrome.layout(in: CGSize(width: 402, height: 874))
        for control in TouchOverlayControl.allCases {
            XCTAssertNil(TouchLayoutEditorSizeControl.sliderRange(for: control, in: empty), "\(control)")
            let range = TouchLayoutEditorSizeControl.sliderRange(for: control, in: phone)
            XCTAssertNotNil(range, "\(control)")
            if let range {
                XCTAssertGreaterThanOrEqual(range.upperBound - range.lowerBound,
                                            Double(TouchLayoutEditorSizeControl.step), "\(control)")
            }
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
        var saved = TouchOverlayLayoutSet.none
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
        XCTAssertEqual(TouchLayoutEditorShapeLabel.title(for: draft.shape), "Upright layout")

        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        XCTAssertEqual(canvas.shape, .sideways)
        XCTAssertEqual(draft.shape, .sideways)
        XCTAssertEqual(draft.overrides, saved[.sideways])
        XCTAssertEqual(draft.otherShapes, [.upright, .tabletop])
        XCTAssertEqual(TouchLayoutEditorShapeLabel.title(for: draft.shape), "Sideways layout")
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

    /// Reset's Default Layout clears the layout on screen and not all
    /// three, and As It Was is the layout on screen as it was opened.
    func testResetActsOnTheLayoutOnScreen() {
        let (draft, canvas, saved) = openedEditor()
        XCTAssertFalse(draft.canRevert)

        draft.resetToDefault()
        XCTAssertEqual(draft.layouts[.upright], .none)
        XCTAssertEqual(draft.layouts[.sideways], saved[.sideways], "Default Layout cleared Sideways too")
        XCTAssertEqual(draft.layouts[.tabletop], saved[.tabletop], "Default Layout cleared Tabletop too")
        XCTAssertTrue(draft.canRevert)

        // Sideways is as it was opened, whatever was done upright.
        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        XCTAssertFalse(draft.canRevert, "As It Was is offered for a layout that has not changed")
        draft.resetToDefault()
        XCTAssertEqual(draft.layouts[.sideways], .none)
        XCTAssertEqual(draft.layouts[.upright], .none)
        XCTAssertTrue(draft.canRevert)
        draft.revert()
        XCTAssertEqual(draft.layouts[.sideways], saved[.sideways])
        XCTAssertEqual(draft.layouts[.upright], .none, "As It Was sideways put the upright layout back too")

        draft.undo()
        draft.undo()
        XCTAssertEqual(draft.layouts[.sideways], saved[.sideways])
        XCTAssertEqual(draft.layouts[.upright], .none)
        draft.undo()
        XCTAssertEqual(draft.layouts, saved)
    }

    /// Done after a Default Layout in each window and a copy over the
    /// third leaves nothing stored, and the next opening is three defaults.
    func testThreeLayoutsResetAndSavedLeaveNoKey() {
        let (draft, canvas, _) = openedEditor()
        draft.resetToDefault()
        turn(canvas, to: Self.sidewaysWindow, draft: draft)
        draft.resetToDefault()
        draft.copy(to: .tabletop)
        draft.save(to: defaults)
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutSet.userDefaultsKey))
        draft.begin(defaults: defaults)
        XCTAssertEqual(draft.layouts, .none)
    }
}
