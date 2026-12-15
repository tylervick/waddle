import SwiftUI
import XCTest
@testable import Waddle

/// The card beside the selected control: where it stands, at every text
/// size and in every window the editor is shown in, and what it says. The
/// card is measured as SwiftUI lays it out and placed by the code the
/// editor places it with (`TouchLayoutEditorCardPlacement.frame`).
@MainActor
final class TouchLayoutEditorCardTests: XCTestCase {
    private typealias Window = TouchLayoutEditorWindows.Window
    private typealias Spot = TouchLayoutEditorCardSpot

    private struct Placed {
        var card: CGRect
        var control: Spot.Control
        var neighbours: [CGRect]
        var chrome: CGRect
        var bounds: CGRect
        /// The height of the warning the card shows, 0 for none.
        var warning: CGFloat

        var covered: [CGRect] {
            neighbours.filter { circle in
                let x = min(max(circle.midX, card.minX), card.maxX), y = min(max(circle.midY, card.minY), card.maxY)
                return hypot(circle.midX - x, circle.midY - y) < circle.width / 2 - 0.5
            }
        }
        /// How far the card is from the control, edge to edge.
        var distance: CGFloat {
            hypot(max(control.frame.minX - card.maxX, card.minX - control.frame.maxX, 0),
                  max(control.frame.minY - card.maxY, card.minY - control.frame.maxY, 0))
        }
    }

    private var heights: [String: CGFloat] = [:]

    /// The card for `control` where the editor puts it. `slidingFrom` is
    /// the layout the touch of the slider that is going on began from.
    private func place(_ control: TouchOverlayControl, in window: Window, _ overrides: TouchOverlayLayoutOverrides,
                       slidingFrom: TouchOverlayLayoutOverrides? = nil, _ size: DynamicTypeSize = .large) -> Placed {
        let space = window.space
        let layout = space.layout(overrides)
        let draft = TouchLayoutEditorDraft()
        draft.shape = window.shape
        draft.overrides = overrides
        let pill = TouchLayoutEditorWindows.fitted(TouchLayoutEditorToolbar(close: {}, done: {}), size,
                                                   offered: CGSize(width: 2000, height: 2000))
        let chrome = CGRect(x: (space.size.width - pill.width) / 2, y: TouchLayoutEditorToolbar.topPadding,
                            width: pill.width, height: pill.height)
        let others = TouchLayoutEditorCard.overlapped(by: control, in: layout)
        let warning = TouchLayoutEditorCard.warning(for: control, over: others,
                                                    named: TouchLayoutEditorCard.glyph(of:))
        let placement = TouchLayoutEditorCardPlacement(
            control: .init(control, in: space, overrides: overrides),
            placedFor: .init(control, in: space, overrides: slidingFrom ?? overrides),
            neighbours: TouchOverlayControl.allCases.filter { $0 != control }.map { space.frame(for: $0, in: layout) },
            chrome: chrome,
            width: size.isAccessibilitySize ? TouchLayoutEditorCard.accessibilityWidth : TouchLayoutEditorCard.width)
        func height(_ text: String?) -> CGFloat {
            guard let text else { return 0 }
            let key = "\(size) \(text)"
            let height = heights[key] ?? TouchLayoutEditorWindows.fitted(
                TouchLayoutEditorCard.warningRow(text), size,
                offered: CGSize(width: placement.width - 2 * TouchLayoutEditorCard.padding, height: 2000)).height
            heights[key] = height
            return height
        }
        let current = height(warning)
        let card = placement.frame(in: space.size, longest: max(height(TouchLayoutEditorCard.longestWarning), current),
                                   current: current) { offered in
                // Measuring is what is slow, and the same card comes up often.
                let key = "\(size) \(control) \(offered) \(warning ?? "") \(draft.isChanged(control))"
                let height = heights[key] ?? TouchLayoutEditorWindows.fitted(
                    TouchLayoutEditorCard(draft: draft, control: control, layout: layout), size, offered: offered).height
                heights[key] = height
                return CGSize(width: offered.width, height: height)
            }
        return Placed(card: card, control: placement.control, neighbours: placement.neighbours, chrome: chrome,
                      bounds: CGRect(origin: .zero, size: space.size), warning: current)
    }

    /// At the default places, at the default text size: the card covers
    /// nothing at all, is on screen, and stands close. The furthest off is
    /// FIRE's, which has the weapon buttons or USE between it and any room.
    func testAtTheDefaultPlacesTheCardCoversNothingAndStandsClose() {
        for window in TouchLayoutEditorWindows.all {
            for control in TouchOverlayControl.allCases {
                let placed = place(control, in: window, .none)
                let name = "\(control.rawValue), \(window.name): \(placed.card)"
                XCTAssertTrue(placed.bounds.contains(placed.card), "off screen. \(name)")
                XCTAssertFalse(placed.card.intersects(placed.control.frame), "over its control. \(name)")
                XCTAssertFalse(placed.card.intersects(placed.chrome), "over the toolbar. \(name)")
                XCTAssertEqual(placed.covered, [], "over a neighbour. \(name)")
                let scale = window.space.layout().scale
                XCTAssertLessThanOrEqual(placed.distance, 105 * max(scale, 1), "far from its control. \(name)")
            }
        }
    }

    /// Layouts to try: each control in the corners, at the edges and in
    /// the middle, with the others at their defaults.
    private func layouts(of control: TouchOverlayControl, in window: Window) -> [TouchOverlayLayoutOverrides] {
        let base = window.space.layout()
        return [0.02, 0.5, 0.98].flatMap { x in
            [0.02, 0.35, 0.65, 0.98].map { y in
                var overrides = TouchOverlayLayoutOverrides.none
                overrides[control] = base.clampedOverrideOffset(
                    placing: control, at: CGPoint(x: window.size.width * x, y: window.size.height * y))
                return overrides
            }
        }
    }

    /// Wherever the control is: the card is on screen and off it, and it
    /// covers a neighbour or the toolbar only when no place for a card that
    /// size is clear of both. Every place 8 pt apart is tried to see.
    func testTheCardCoversANeighbourOnlyWhenThereIsNoOtherPlace() {
        for window in TouchLayoutEditorWindows.phones + TouchLayoutEditorWindows.duo {
            for control in [TouchOverlayControl.fire, .weaponPrev, .menu] {
                for overrides in layouts(of: control, in: window) {
                    let placed = place(control, in: window, overrides)
                    let name = "\(control.rawValue) at \(placed.control.frame), \(window.name): \(placed.card)"
                    XCTAssertTrue(placed.bounds.insetBy(dx: -0.01, dy: -0.01).contains(placed.card), "off screen. \(name)")
                    XCTAssertFalse(placed.card.intersects(placed.control.frame), "over its control. \(name)")
                    guard !placed.covered.isEmpty || placed.card.intersects(placed.chrome) else { continue }
                    let room = placed.bounds.insetBy(dx: Spot.margin, dy: Spot.margin)
                    var other = placed
                    for x in stride(from: room.minX, through: max(room.maxX - placed.card.width, room.minX), by: 8) {
                        for y in stride(from: room.minY, through: max(room.maxY - placed.card.height, room.minY), by: 8) {
                            other.card.origin = CGPoint(x: x, y: y)
                            let clear = other.covered.isEmpty
                                && !other.card.insetBy(dx: -Spot.gap, dy: -Spot.gap).intersects(placed.chrome)
                                && !other.card.insetBy(dx: -Spot.gap, dy: -Spot.gap).intersects(placed.control.reach)
                            XCTAssertFalse(clear, "\(other.card) was free. \(name)")
                        }
                    }
                }
            }
        }
    }

    /// One touch of the slider, from the smallest size to the largest: the
    /// control never grows under the card, the card never moves sideways
    /// from under the finger, and it moves up or down only as far as the
    /// control pushes it. Its text stays one size the whole touch, so its
    /// rows stay one height, whether or not the control has grown on to
    /// another and the card warns of it: at the accessibility sizes on an
    /// open Duo a warning that came partway through used to change the
    /// text size and move the card (review of pull request 703).
    func testTheCardKeepsOffAControlThatGrowsUnderItsSlider() {
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            for window in TouchLayoutEditorWindows.phones + TouchLayoutEditorWindows.duo {
                for control in TouchOverlayControl.allCases {
                    for start in [TouchOverlayLayoutOverrides.none] + layouts(of: control, in: window).prefix(6) {
                        let range = window.space.layout().diameterRange(for: control)
                        var first: Placed?
                        for diameter in stride(from: range.lowerBound, through: range.upperBound, by: 29) {
                            var now = start
                            now.setDiameter(diameter, for: control)
                            let placed = place(control, in: window, now, slidingFrom: start, size)
                            let name = "\(control.rawValue) at \(diameter), \(window.name), \(size): \(placed.card)"
                            XCTAssertFalse(placed.card.intersects(placed.control.frame), "over its control. \(name)")
                            XCTAssertTrue(placed.bounds.insetBy(dx: -0.01, dy: -0.01).contains(placed.card),
                                          "off screen. \(name)")
                            let at = first ?? placed
                            XCTAssertEqual(placed.card.minX, at.card.minX, accuracy: 0.01, "moved sideways. \(name)")
                            XCTAssertEqual(placed.card.width, at.card.width, accuracy: 0.01, "changed width. \(name)")
                            // Within a pixel: the warning measured alone
                            // rounds apart from the card round it by 1/3 pt.
                            // A step of text size is several points.
                            XCTAssertEqual(placed.card.height - placed.warning, at.card.height - at.warning,
                                           accuracy: 0.5, "changed its text size. \(name)")
                            first = at
                        }
                    }
                }
            }
        }
    }

    /// At every accessibility text size the card is whole, on screen, off
    /// its control and off the toolbar, on a phone held either way and on a
    /// Duo closed and open. It covers no neighbour at the default places
    /// either: where the player's size does not fit, the largest that does
    /// is used (`TouchLayoutEditorCard.body`).
    func testTheCardFitsAtTheAccessibilityTextSizes() {
        for window in TouchLayoutEditorWindows.phones + TouchLayoutEditorWindows.duo {
            for control in TouchOverlayControl.allCases {
                for size in DynamicTypeSize.allCases where size.isAccessibilitySize {
                    let placed = place(control, in: window, .none, size)
                    let name = "\(control.rawValue), \(window.name), \(size): \(placed.card)"
                    XCTAssertTrue(placed.bounds.insetBy(dx: -0.01, dy: -0.01).contains(placed.card), "off screen. \(name)")
                    XCTAssertFalse(placed.card.intersects(placed.control.frame), "over its control. \(name)")
                    XCTAssertFalse(placed.card.intersects(placed.chrome), "over the toolbar. \(name)")
                    XCTAssertEqual(placed.covered, [], "over a neighbour. \(name)")
                }
            }
        }
    }

    /// On a phone held upright there is the room, and the text is the
    /// player's own.
    func testTheCardGrowsWithTheTextWhereThereIsRoom() {
        let upright = TouchLayoutEditorWindows.phones[0]
        let sizes = [DynamicTypeSize.large, .accessibility1, .accessibility3, .accessibility5]
        let heights = sizes.map { place(.fire, in: upright, .none, $0).card.height }
        XCTAssertEqual(heights, heights.sorted())
        XCTAssertEqual(Set(heights).count, sizes.count, "two text sizes gave one card: \(heights)")
    }

    // MARK: What it says

    func testTheWarningNamesWhatIsCoveredAndWhoGetsTheTouch() {
        func warning(_ control: TouchOverlayControl, _ others: [TouchOverlayControl]) -> String? {
            TouchLayoutEditorCard.warning(for: control, over: others, named: TouchLayoutEditorCard.glyph(of:))
        }
        XCTAssertNil(warning(.fire, []))
        // FIRE is drawn under everything, and MENU over everything.
        XCTAssertEqual(warning(.fire, [.weaponNext]), "Overlaps ▶. A touch there would go to ▶.")
        XCTAssertEqual(warning(.weaponNext, [.fire]), "Overlaps FIRE. A touch there would go to ▶.")
        XCTAssertEqual(warning(.fire, [.weaponPrev, .weaponNext]), "Overlaps ◀ and ▶. They get the touch there.")
        XCTAssertEqual(warning(.menu, [.fire, .use]), "Overlaps FIRE and USE. A touch there would go to ≡.")
        XCTAssertEqual(warning(.weaponPrev, [.fire, .weaponNext]), "Overlaps FIRE and ▶. The top one gets the touch.")
    }

    /// The default arrangement warns of nothing, in any window.
    func testTheDefaultArrangementOverlapsNothing() {
        for window in TouchLayoutEditorWindows.all {
            for control in TouchOverlayControl.allCases {
                XCTAssertEqual(TouchLayoutEditorCard.overlapped(by: control, in: window.space.layout()), [],
                               "\(control.rawValue), \(window.name)")
            }
        }
    }
}
