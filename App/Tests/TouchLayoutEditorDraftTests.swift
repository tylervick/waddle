import CoreGraphics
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
        overrides.save(to: defaults)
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
        XCTAssertEqual(TouchOverlayLayoutOverrides.current(defaults: defaults)[.use], nil,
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
}
