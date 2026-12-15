import UIKit
import XCTest
@testable import Waddle

/// Opacity for each control (issue #702), numbered as its definition of
/// done: stored in a table of its own, nothing stored is today's look, a
/// limit under which nothing is read, drawn so in play and in the editor
/// and pressed the same, and one undo step that Reset, Reset All and a copy
/// all treat like a place or a size.
@MainActor
final class TouchOverlayOpacityTests: XCTestCase {
    // MARK: 1. Stored beside the sizes

    func testAnOpacityIsStoredInATableOfItsOwn() throws {
        var layout = TouchOverlayLayoutOverrides.none
        layout[.fire] = CGPoint(x: -10, y: -20)
        layout.setDiameter(96, for: .use)
        layout.setOpacity(0.6, for: .fire)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: layout.encoded()) as? [String: Any])
        XCTAssertEqual(object["opacity"] as? [String: Double], ["fireButton": 0.6])
        XCTAssertEqual(TouchOverlayLayoutOverrides.decode(layout.encoded()), layout)
    }

    /// A build that does not know the table reads every key as a control's
    /// pair and drops what is not one: "opacity" is no control, so it is
    /// dropped and every place and size is still read.
    func testAReaderThatDoesNotKnowOpacitiesStillReadsPlacesAndSizes() throws {
        XCTAssertNil(TouchOverlayControl(rawValue: TouchOverlayLayoutOverrides.opacityKey))
        var layout = TouchOverlayLayoutOverrides.none
        layout[.fire] = CGPoint(x: -10, y: -20)
        layout.setDiameter(96, for: .use)
        layout.setOpacity(0.5, for: .use)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: layout.encoded()) as? [String: Any])
        object.removeValue(forKey: TouchOverlayLayoutOverrides.opacityKey)
        let older = TouchOverlayLayoutOverrides(jsonObject: object)
        XCTAssertEqual(older[.fire], CGPoint(x: -10, y: -20))
        XCTAssertEqual(older.diameter(for: .use), 96)
    }

    // MARK: 2. No entry is today's look

    func testNoOpacityIsDrawnAsBeforeAndHasNoEntry() throws {
        var layout = TouchOverlayLayoutOverrides.none
        layout.setOpacity(1, for: .fire)
        XCTAssertNil(layout.opacity(for: .fire))
        XCTAssertTrue(layout.isEmpty)
        let drawn = TouchOverlayLayout(bounds: CGRect(x: 0, y: 0, width: 874, height: 402),
                                       safeAreaInsets: .zero, hudReserve: 0, overrides: .none)
        for control in TouchOverlayControl.allCases {
            XCTAssertEqual(drawn.opacity(for: control), 1, control.rawValue)
        }
        layout.setOpacity(0.7, for: .fire)
        layout.setOpacity(nil, for: .fire)
        XCTAssertTrue(layout.isEmpty)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: layout.encoded()) as? [String: Any])
        XCTAssertNil(object["opacity"])
    }

    // MARK: 3. The limit

    func testUnderTheLimitIsReadAsTheLimit() {
        let limit = TouchOverlayLayoutOverrides.opacityRange.lowerBound
        XCTAssertEqual(limit, 0.4)
        var layout = TouchOverlayLayoutOverrides.none
        layout.setOpacity(0.1, for: .fire)
        XCTAssertEqual(layout.opacity(for: .fire), limit)
        let stored = Data(#"{"opacity":{"useButton":0,"fireButton":-3,"menuButton":2,"automapButton":true}}"#.utf8)
        let read = TouchOverlayLayoutOverrides.decode(stored)
        XCTAssertEqual(read.opacity(for: .use), limit)
        XCTAssertEqual(read.opacity(for: .fire), limit)
        XCTAssertNil(read.opacity(for: .menu), "over 1 is read as 1, which is no entry")
        XCTAssertNil(read.opacity(for: .automap), "a boolean is not a number")
    }

    // MARK: 4. Drawn in play, pressed the same

    func testThePlayOverlayDrawsEachControlAtItsOpacityAndATouchStillLands() throws {
        var layout = TouchOverlayLayoutOverrides.none
        layout.setOpacity(0.4, for: .fire)
        let view = TouchOverlayView(gamepad: TouchGamepad(), scheme: .modern, tuning: .default,
                                    debugHUDEnabled: false, layouts: TouchOverlayLayoutSet(all: layout))
        view.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        view.layoutIfNeeded()
        func button(_ control: TouchOverlayControl, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == control.rawValue { return view }
            return view.subviews.lazy.compactMap { button(control, in: $0) }.first
        }
        let fire = try XCTUnwrap(button(.fire, in: view))
        let use = try XCTUnwrap(button(.use, in: view))
        XCTAssertEqual(fire.alpha, 0.4, accuracy: 0.0001)
        XCTAssertEqual(use.alpha, 1)
        let hit = view.hitTest(CGPoint(x: fire.frame.midX, y: fire.frame.midY), with: nil)
        XCTAssertTrue(hit === fire, "a touch on a faint FIRE went to \(String(describing: hit))")
    }

    func testTheEditorDrawsEachControlAtItsOpacity() {
        var layout = TouchOverlayLayoutOverrides.none
        layout.setOpacity(0.55, for: .use)
        let canvas = TouchLayoutEditorCanvas(overrides: layout)
        canvas.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        canvas.layoutIfNeeded()
        let use = canvas.subviews.first { $0.accessibilityIdentifier == TouchLayoutEditorCanvas.identifier(for: .use) }
        XCTAssertEqual(use?.alpha ?? 0, 0.55, accuracy: 0.0001)
        var fainter = layout
        fainter.setOpacity(0.8, for: .use)
        canvas.layouts = TouchOverlayLayoutSet(all: fainter)
        canvas.layoutIfNeeded()
        XCTAssertEqual(use?.alpha ?? 0, 0.8, accuracy: 0.0001, "the canvas follows the slider")
    }

    // MARK: 5. One step, reset, copied, shared

    func testOneTouchOfTheSliderIsOneStepAndResetsRestoreIt() {
        let draft = TouchLayoutEditorDraft()
        draft.slide(began: true)
        for value: CGFloat in [0.95, 0.8, 0.65, 0.5] { draft.overrides.setOpacity(value, for: .fire) }
        draft.slide(began: false)
        XCTAssertEqual(draft.overrides.opacity(for: .fire) ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertTrue(draft.isChanged(.fire))
        draft.undo()
        XCTAssertNil(draft.overrides.opacity(for: .fire))
        XCTAssertFalse(draft.canUndo, "one touch, one step")
        draft.redo()
        draft.reset(.fire)
        XCTAssertNil(draft.overrides.opacity(for: .fire), "the card's Reset")
        draft.undo()
        draft.resetAll()
        XCTAssertNil(draft.overrides.opacity(for: .fire), "Reset All")
    }

    func testACopyAndSameInEveryShapeCarryIt() {
        let draft = TouchLayoutEditorDraft()
        draft.shape = .upright
        draft.overrides.setOpacity(0.6, for: .menu)
        XCTAssertEqual(draft.layouts[.sideways].opacity(for: .menu), 0.6, "same in every shape")
        draft.keepApart()
        draft.overrides.setOpacity(0.7, for: .menu)
        XCTAssertEqual(draft.layouts[.sideways].opacity(for: .menu), 0.6, "kept apart")
        draft.copy(to: .sideways)
        XCTAssertEqual(draft.layouts[.sideways].opacity(for: .menu), 0.7, "copied")
    }
}
