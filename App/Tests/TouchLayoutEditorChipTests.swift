import SwiftUI
import XCTest
@testable import Waddle

/// The chip beside the selected control (issue #746): where it stands, in
/// every window the editor is shown in and at every text size, what is in
/// it, and what it says to VoiceOver. The chip is measured as SwiftUI lays
/// it out and placed by the code the editor places it with
/// (`TouchLayoutEditorChipPlacement.frame`).
///
/// These were the card's tests (issue #678) until the chip took the card's
/// place. The rules about where it may stand are the ones the card kept:
/// on screen, never over its control, over a neighbour only where no place
/// avoids it.
@MainActor
final class TouchLayoutEditorChipTests: XCTestCase {
    private typealias Window = TouchLayoutEditorWindows.Window
    private typealias Spot = TouchLayoutEditorChipSpot

    private struct Placed {
        var chip: CGRect
        var spot: Spot

        var covered: [CGRect] { spot.neighbours.filter { Spot.covers(chip, $0) } }
        var isOverOwn: Bool { chip.intersects(spot.square) || spot.isInHandlesReach(chip) }
        var isOnScreen: Bool { spot.bounds.insetBy(dx: -0.01, dy: -0.01).contains(chip) }
    }

    private var sizes: [String: CGSize] = [:]

    private func draft(_ overrides: TouchOverlayLayoutOverrides, in window: Window) -> TouchLayoutEditorDraft {
        let draft = TouchLayoutEditorDraft()
        draft.shape = window.shape
        draft.overrides = overrides
        return draft
    }

    /// What the chip for `control` measures, as SwiftUI lays it out.
    private func measure(_ control: TouchOverlayControl, in window: Window,
                         _ overrides: TouchOverlayLayoutOverrides = .none,
                         _ size: DynamicTypeSize = .large, resizing: Bool = false) -> CGSize {
        let layout = window.space.layout(overrides)
        let draft = draft(overrides, in: window)
        // Measuring is what is slow, and the same chip comes up often.
        let key = "\(size) \(resizing) \(TouchLayoutEditorChip.percent(of: control, in: layout)) "
            + "\(draft.isChanged(control))"
        if let known = sizes[key] { return known }
        let measured = TouchLayoutEditorWindows.fitted(
            TouchLayoutEditorChip(draft: draft, control: control, layout: layout, isResizing: resizing), size,
            offered: CGSize(width: 2000, height: 2000))
        sizes[key] = measured
        return measured
    }

    /// The chip for `control` where the editor puts it.
    private func place(_ control: TouchOverlayControl, in window: Window,
                       _ overrides: TouchOverlayLayoutOverrides = .none,
                       _ size: DynamicTypeSize = .large, resizing: Bool = false) -> Placed {
        let space = window.space
        let pill = TouchLayoutEditorWindows.fitted(TouchLayoutEditorToolbar(close: {}, done: {}), size,
                                                   offered: CGSize(width: 2000, height: 2000))
        let chrome = CGRect(x: (space.size.width - pill.width) / 2, y: TouchLayoutEditorToolbar.topPadding,
                            width: pill.width, height: pill.height)
        let spot = Spot(control, in: space, layout: space.layout(overrides), chrome: chrome)
        let chip = TouchLayoutEditorChipPlacement(spot: spot, isResizing: resizing)
            .frame(for: measure(control, in: window, overrides, size, resizing: resizing))
        return Placed(chip: chip, spot: spot)
    }

    /// The windows the issue names for the chip's place: an iPhone 18 Pro
    /// upright and sideways, a closed iPhone Duo and an 11-inch iPad.
    private var named: [Window] {
        TouchLayoutEditorWindows.all.filter {
            ["iPhone 18 Pro upright", "iPhone 18 Pro sideways", "closed Duo", "11-inch iPad upright",
             "11-inch iPad sideways"].contains($0.name)
        }
    }

    // MARK: What it is

    /// One capsule 36 pt tall and about 262 pt wide; while the handle is
    /// pulled, 76 pt wide and as tall.
    func testTheChipIsOneCapsuleAndTheNumberAloneWhileResizing() {
        let phone = TouchLayoutEditorWindows.phones[0]
        let whole = measure(.fire, in: phone)
        XCTAssertEqual(whole.height, 36, accuracy: 0.5)
        XCTAssertEqual(whole.width, 262, accuracy: 12, "about 262 pt")
        let shrunk = measure(.fire, in: phone, resizing: true)
        XCTAssertEqual(shrunk.height, 36, accuracy: 0.5)
        XCTAssertEqual(shrunk.width, 76, accuracy: 0.5)
        // The same width whatever the number, so nothing in it moves from
        // under a finger when a pinch changes the size.
        var small = TouchOverlayLayoutOverrides.none
        small.setDiameter(44, for: .fire)
        XCTAssertEqual(measure(.fire, in: phone, small).width, whole.width, accuracy: 0.5, "52% against 100%")
    }

    // MARK: Rule 6: where it stands

    /// The rules on made-up geometry, one at a time.
    func testTheChipsPlaceFollowsTheRules() {
        let size = CGSize(width: 262, height: 36)
        let chrome = CGRect(x: 300, y: 4, width: 250, height: 44)
        func spot(_ square: CGRect, neighbours: [CGRect] = [], wide: Bool) -> Spot {
            let bounds = wide ? CGRect(x: 0, y: 0, width: 850, height: 380) : CGRect(x: 0, y: 0, width: 402, height: 780)
            let middle = CGPoint(x: bounds.midX, y: bounds.midY)
            let handle = TouchLayoutEditorMarks.handleFrame(at: CGPoint(
                x: square.midX > middle.x ? square.minX : square.maxX,
                y: square.midY > middle.y ? square.minY : square.maxY))
            return Spot(square: square, handle: handle, neighbours: neighbours,
                        chrome: wide ? chrome : chrome.offsetBy(dx: -224, dy: 0), bounds: bounds,
                        middle: middle, isWide: wide)
        }

        // Wider than tall: level with the control's middle, on the side
        // toward the middle of the window, 14 pt from the square.
        let right = CGRect(x: 700, y: 200, width: 94, height: 94)
        XCTAssertEqual(spot(right, wide: true).frame(for: size),
                       CGRect(x: 700 - 14 - 262, y: 247 - 18, width: 262, height: 36))
        let left = CGRect(x: 60, y: 200, width: 94, height: 94)
        XCTAssertEqual(spot(left, wide: true).frame(for: size),
                       CGRect(x: 154 + 14, y: 247 - 18, width: 262, height: 36))
        // Moved further out past a neighbour it would cover, and past the
        // next one that then would be.
        let near = CGRect(x: 600, y: 215, width: 64, height: 64), far = CGRect(x: 330, y: 220, width: 48, height: 48)
        XCTAssertEqual(spot(right, neighbours: [near], wide: true).frame(for: size).maxX, 600 - 14)
        XCTAssertEqual(spot(right, neighbours: [far, near], wide: true).frame(for: size).maxX, 330 - 14)
        // A neighbour above or below the chip's band is not in its way.
        let above = CGRect(x: 600, y: 120, width: 64, height: 64)
        XCTAssertEqual(spot(right, neighbours: [above], wide: true).frame(for: size).maxX, 700 - 14)
        // Never lower than 44 pt above the bottom of the safe area.
        let low = CGRect(x: 700, y: 328, width: 52, height: 52)
        XCTAssertEqual(spot(low, wide: true).frame(for: size).minY, 380 - 44)

        // Taller than wide: centred under the square, 12 pt below it.
        let middle = CGRect(x: 150, y: 400, width: 94, height: 94)
        XCTAssertLessThan(spot(middle, wide: false).handle.midY, middle.midY, "the premise: its handle is above")
        XCTAssertEqual(spot(middle, wide: false).frame(for: size),
                       CGRect(x: 197 - 131, y: 494 + 12, width: 262, height: 36))
        // 8 pt inside the sides.
        let edge = CGRect(x: 300, y: 500, width: 94, height: 94)
        XCTAssertEqual(spot(edge, wide: false).frame(for: size).maxX, 402 - 8)
        XCTAssertEqual(spot(CGRect(x: 8, y: 500, width: 58, height: 58), wide: false).frame(for: size).minX, 8)
        // 48 pt above the square's top where a neighbour stands below.
        let upper = CGRect(x: 150, y: 200, width: 58, height: 58)
        let under = CGRect(x: 160, y: 270, width: 64, height: 64)
        XCTAssertEqual(spot(upper, neighbours: [under], wide: false).frame(for: size).minY, upper.minY - 48)
        // In the upper half the handle is on the square's lower corner,
        // and a chip below stands clear of the circle it takes touches
        // in: 22 pt under its centre, which is the square's bottom.
        let top = CGRect(x: 150, y: 100, width: 58, height: 58)
        XCTAssertEqual(spot(top, wide: false).frame(for: size).minY, 158 + 22)
        // Above where there is no room below; in the lower half the
        // handle is on the upper corner, and the chip is 22 pt over its
        // centre.
        let bottom = CGRect(x: 150, y: 780 - 94 - 30, width: 94, height: 94)
        XCTAssertEqual(spot(bottom, wide: false).frame(for: size).maxY, bottom.minY - 22)
        // Beside a control so small that 14 pt from its square is inside
        // the handle's circle: further out, to the circle's edge.
        let small = CGRect(x: 700, y: 200, width: 54, height: 54)
        let beside = spot(small, wide: true)
        XCTAssertEqual(beside.distanceFromHandle(beside.frame(for: size)), 22, accuracy: 0.01)
        XCTAssertEqual(beside.frame(for: size).midY, small.midY)
        XCTAssertLessThan(beside.frame(for: size).maxX, small.minX - 14)
    }

    /// At the default places, at the default text size, in every window:
    /// the chip is on screen and covers nothing at all, not its control,
    /// its handle, the pill or a neighbour.
    func testAtTheDefaultPlacesTheChipCoversNothing() {
        for window in TouchLayoutEditorWindows.all {
            for control in TouchOverlayControl.allCases {
                let placed = place(control, in: window)
                let name = "\(control.rawValue), \(window.name): \(placed.chip)"
                XCTAssertTrue(placed.isOnScreen, "off screen. \(name)")
                XCTAssertFalse(placed.isOverOwn, "over its control. \(name)")
                XCTAssertFalse(placed.chip.intersects(placed.spot.chrome), "over the toolbar. \(name)")
                XCTAssertEqual(placed.covered, [], "over a neighbour. \(name)")
                XCTAssertTrue(placed.spot.isClear(placed.chip), name)
            }
        }
    }

    /// In the windows the issue names, for all six controls at their
    /// default places, the chip is where the rules say, wherever that
    /// place is clear: beside the control toward the middle in a window
    /// wider than tall, under it or over it in one taller than wide.
    func testAtTheDefaultPlacesTheChipIsWhereTheRulesSay() {
        var byRule = 0
        for window in named {
            let isWide = window.size.width > window.size.height
            for control in TouchOverlayControl.allCases {
                let placed = place(control, in: window)
                let chip = placed.chip, spot = placed.spot, square = spot.square
                let name = "\(control.rawValue), \(window.name): \(chip) by \(square)"
                let wanted = spot.wanted(for: chip.size)
                guard let rule = wanted.first(where: spot.isClear) else {
                    // No place the rules give is free here (MAP and MENU
                    // beside the pill): the nearest that is.
                    XCTAssertTrue(spot.isClear(chip), name)
                    continue
                }
                byRule += 1
                XCTAssertEqual(chip, rule, name)
                if isWide {
                    XCTAssertEqual(chip.midY, min(square.midY, spot.bounds.maxY - 44 + 18), accuracy: 0.01,
                                   "not level with its control. \(name)")
                    let onLeft = square.midX > spot.middle.x
                    let gap = onLeft ? square.minX - chip.maxX : chip.minX - square.maxX
                    XCTAssertGreaterThanOrEqual(gap, 14 - 0.01, "on the side away from the middle. \(name)")
                    if gap > 14.01 {
                        // Further out only past a neighbour, and 14 pt past
                        // it, or to the edge of the handle's circle.
                        let edge = onLeft ? chip.maxX + 14 : chip.minX - 14
                        XCTAssertTrue(spot.neighbours.contains { abs((onLeft ? $0.minX : $0.maxX) - edge) < 0.01 }
                                      || abs(spot.distanceFromHandle(chip) - 22) < 0.01,
                                      "further out than any neighbour or the handle puts it. \(name)")
                    }
                } else {
                    let x = min(max(square.midX - chip.width / 2, 8), spot.bounds.maxX - 8 - chip.width)
                    XCTAssertEqual(chip.minX, x, accuracy: 0.01, "not centred under its control. \(name)")
                    let below = chip.minY - square.maxY, above = square.minY - chip.minY
                    let handleBetween = chip.midY > square.midY ? spot.handle.midY > square.midY
                                                                 : spot.handle.midY < square.midY
                    if chip.midY > square.midY {
                        XCTAssertEqual(below, handleBetween ? 22 : 12, accuracy: 0.01, name)
                    } else {
                        XCTAssertEqual(above, handleBetween ? 58 : 48, accuracy: 0.01, name)
                    }
                }
            }
        }
        // FIRE, USE and the weapon buttons everywhere, at the least.
        XCTAssertGreaterThanOrEqual(byRule, named.count * 4, "the rules' own places were hardly ever free")
    }

    /// The chip is drawn over the canvas and takes a touch on it before
    /// the canvas can give it to the handle, so no part of it may be in
    /// the circle the handle takes touches in: 22 pt round its centre.
    /// Every control, at 169 places and four sizes, in every window; and
    /// at the default places, where the review of #751 found it 17 pt from
    /// the handle and Reset under a thumb going back to the handle.
    func testNoPartOfTheChipIsEverInTheHandlesCircle() {
        var placements = 0
        for window in TouchLayoutEditorWindows.all {
            let base = window.space.layout()
            for control in TouchOverlayControl.allCases {
                let untouched = place(control, in: window)
                XCTAssertGreaterThanOrEqual(untouched.spot.distanceFromHandle(untouched.chip), 22 - 0.01,
                                            "\(control.rawValue) untouched, \(window.name): \(untouched.chip)")
                let range = base.diameterRange(for: control)
                let diameters = [range.lowerBound, control.baseDiameter,
                                 (control.baseDiameter + range.upperBound) / 2, range.upperBound]
                for column in 0...12 {
                    for row in 0...12 {
                        let at = CGPoint(x: window.size.width * CGFloat(column) / 12,
                                         y: window.size.height * CGFloat(row) / 12)
                        for diameter in diameters {
                            var overrides = TouchOverlayLayoutOverrides.none
                            overrides.setDiameter(diameter.rounded(), for: control)
                            let sized = window.space.layout(overrides)
                            overrides[control] = sized.clampedOverrideOffset(placing: control, at: at)
                            let placed = place(control, in: window, overrides)
                            placements += 1
                            let distance = placed.spot.distanceFromHandle(placed.chip)
                            guard distance < 22 - 0.01 else { continue }
                            XCTFail("\(control.rawValue) \(Int(diameter)) at \(placed.spot.square), "
                                    + "\(window.name): the chip \(placed.chip) is \(distance) pt from the handle "
                                    + "at \(placed.spot.handle)")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(placements, 40_000)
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

    /// Wherever the control is: the chip is on screen and off it, and it
    /// covers a neighbour or the toolbar only when no place for a chip
    /// that size is clear of both. Every place 8 pt apart is tried to see.
    func testTheChipCoversANeighbourOnlyWhenThereIsNoOtherPlace() {
        for window in TouchLayoutEditorWindows.phones + TouchLayoutEditorWindows.duo {
            for control in [TouchOverlayControl.fire, .weaponPrev, .menu] {
                for overrides in layouts(of: control, in: window) {
                    let placed = place(control, in: window, overrides)
                    let name = "\(control.rawValue) at \(placed.spot.square), \(window.name): \(placed.chip)"
                    XCTAssertTrue(placed.isOnScreen, "off screen. \(name)")
                    XCTAssertFalse(placed.isOverOwn, "over its control. \(name)")
                    guard !placed.covered.isEmpty || placed.chip.intersects(placed.spot.chrome) else { continue }
                    let room = placed.spot.room, gap = Spot.belowGap
                    let own = placed.spot.square.union(placed.spot.handle)
                    var other = placed
                    for x in stride(from: room.minX, through: max(room.maxX - placed.chip.width, room.minX), by: 8) {
                        for y in stride(from: room.minY, through: max(room.maxY - placed.chip.height, room.minY), by: 8) {
                            other.chip.origin = CGPoint(x: x, y: y)
                            let clear = other.covered.isEmpty
                                && !other.chip.insetBy(dx: -gap, dy: -gap).intersects(placed.spot.chrome)
                                && !other.chip.insetBy(dx: -gap, dy: -gap).intersects(own)
                                && !placed.spot.isInHandlesReach(other.chip)
                            XCTAssertFalse(clear, "\(other.chip) was free. \(name)")
                        }
                    }
                }
            }
        }
    }

    // MARK: Rule 5: while the handle is pulled

    /// From the smallest size to the largest, wherever the control is: the
    /// chip, whole (as it is under a pinch) and shrunk to the number (as
    /// it is under a pull), is on screen and never over its control.
    func testTheChipKeepsOffAControlAtEverySize() {
        for window in TouchLayoutEditorWindows.phones + TouchLayoutEditorWindows.duo {
            for control in TouchOverlayControl.allCases {
                for start in [TouchOverlayLayoutOverrides.none] + layouts(of: control, in: window).prefix(6) {
                    let range = window.space.layout().diameterRange(for: control)
                    for diameter in stride(from: range.lowerBound, through: range.upperBound, by: 29) {
                        var now = start
                        now.setDiameter(diameter, for: control)
                        for resizing in [false, true] {
                            let placed = place(control, in: window, now, resizing: resizing)
                            let name = "\(control.rawValue) at \(diameter), \(window.name), "
                                + "\(resizing ? "resizing" : "whole"): \(placed.chip) by \(placed.spot.square)"
                            XCTAssertFalse(placed.chip.intersects(placed.spot.square), "over its control. \(name)")
                            XCTAssertTrue(placed.isOnScreen, "off screen. \(name)")
                        }
                    }
                }
            }
        }
    }

    /// The number alone stands centred on the square, 10 pt below it or
    /// 46 pt above its top, on the far side from the handle, where the
    /// finger is not; on the handle's side only where the far one has no
    /// room.
    func testWhileResizingTheNumberIsOnTheFarSideFromTheHandle() {
        var far = 0
        for window in TouchLayoutEditorWindows.all {
            for control in TouchOverlayControl.allCases {
                for overrides in [TouchOverlayLayoutOverrides.none] + layouts(of: control, in: window) {
                    let placed = place(control, in: window, overrides, resizing: true)
                    let chip = placed.chip, square = placed.spot.square, handle = placed.spot.handle
                    let name = "\(control.rawValue), \(window.name): \(chip) by \(square), handle \(handle)"
                    XCTAssertEqual(chip.width, 76, accuracy: 0.5, name)
                    XCTAssertTrue(placed.isOnScreen, "off screen. \(name)")
                    // The handle's disc and not its whole circle: this chip
                    // is a number that takes no touch.
                    XCTAssertFalse(chip.intersects(square) || chip.intersects(handle),
                                   "over its control or its handle. \(name)")
                    let x = min(max(square.midX - chip.width / 2, 8), placed.spot.bounds.maxX - 8 - chip.width)
                    XCTAssertEqual(chip.minX, x, accuracy: 0.01, "not centred. \(name)")
                    let handleIsAbove = handle.midY < square.midY, chipIsAbove = chip.midY < square.midY
                    if handleIsAbove != chipIsAbove {
                        far += 1
                        XCTAssertEqual(chipIsAbove ? square.minY - chip.minY : chip.minY - square.maxY,
                                       chipIsAbove ? 46 : 10, accuracy: 0.01, name)
                    } else {
                        // The far side had no room: off the screen, or the pill.
                        let room = placed.spot.room
                        let wouldBe = CGRect(x: chip.minX, y: handleIsAbove ? square.maxY + 10 : square.minY - 46,
                                             width: chip.width, height: chip.height)
                        XCTAssertTrue(wouldBe.maxY > room.maxY || wouldBe.minY < room.minY
                                        || wouldBe.insetBy(dx: -8, dy: -8).intersects(placed.spot.chrome),
                                      "on the handle's side with room on the far one. \(name)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(far, 100, "the far side was hardly ever taken")
    }

    // MARK: At the largest text sizes

    /// At every text size the chip is one capsule 36 pt tall, whole and on
    /// screen, off its control and off the toolbar, on a phone held either
    /// way, on a Duo closed and open and on an iPad, and covers no
    /// neighbour at the default places.
    func testTheChipHoldsAtEveryTextSize() {
        for window in TouchLayoutEditorWindows.all {
            for control in TouchOverlayControl.allCases {
                for size in DynamicTypeSize.allCases {
                    let placed = place(control, in: window, .none, size)
                    let name = "\(control.rawValue), \(window.name), \(size): \(placed.chip)"
                    XCTAssertEqual(placed.chip.height, 36, accuracy: 0.5, "broke out of its capsule. \(name)")
                    XCTAssertTrue(placed.isOnScreen, "off screen. \(name)")
                    XCTAssertFalse(placed.isOverOwn, "over its control. \(name)")
                    XCTAssertFalse(placed.chip.intersects(placed.spot.chrome), "over the toolbar. \(name)")
                    XCTAssertEqual(placed.covered, [], "over a neighbour. \(name)")
                }
            }
        }
    }

    /// The number grows with the player's text, up to the size the capsule
    /// holds, and the chip with it; nothing else in it changes.
    func testTheNumberGrowsWithTheTextUpToWhatTheCapsuleHolds() {
        let upright = TouchLayoutEditorWindows.phones[0]
        let sizes = [DynamicTypeSize.large, .xxxLarge, TouchLayoutEditorChip.largestText]
        let widths = sizes.map { measure(.fire, in: upright, .none, $0).width }
        XCTAssertEqual(widths, widths.sorted())
        XCTAssertEqual(Set(widths).count, sizes.count, "two text sizes gave one chip: \(widths)")
        XCTAssertEqual(measure(.fire, in: upright, .none, .accessibility5),
                       measure(.fire, in: upright, .none, TouchLayoutEditorChip.largestText))
        XCTAssertLessThanOrEqual(widths.last ?? .infinity, 360 - 16, "wider than a 360 pt phone has room for")
    }

    // MARK: What it says

    /// Rule 9: the sentence the card showed is the chip's hint, by the
    /// controls' names, while the selected control lies over another.
    func testTheHintNamesWhatIsCoveredAndWhoGetsTheTouch() {
        func warning(_ control: TouchOverlayControl, _ others: [TouchOverlayControl]) -> String? {
            TouchLayoutEditorChip.warning(for: control, over: others, named: TouchLayoutEditorChip.name(of:))
        }
        XCTAssertNil(warning(.fire, []))
        // FIRE is drawn under everything, and MENU over everything.
        XCTAssertEqual(warning(.fire, [.weaponNext]), "Overlaps Next weapon. A touch there would go to Next weapon.")
        XCTAssertEqual(warning(.weaponNext, [.fire]), "Overlaps Fire. A touch there would go to Next weapon.")
        XCTAssertEqual(warning(.fire, [.weaponPrev, .weaponNext]),
                       "Overlaps Previous weapon and Next weapon. They get the touch there.")
        XCTAssertEqual(warning(.menu, [.fire, .use]), "Overlaps Fire and Use. A touch there would go to Menu.")
        XCTAssertEqual(warning(.weaponPrev, [.fire, .weaponNext]),
                       "Overlaps Fire and Next weapon. The top one gets the touch.")

        // And the hint is that sentence for the layout as it stands.
        let space = TouchLayoutEditorWindows.phones[1].space
        XCTAssertNil(TouchLayoutEditorChip.hint(for: .use, in: space.layout()))
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.use] = space.layout().clampedOverrideOffset(
            placing: .use, at: CGPoint(x: space.layout().frame(for: .fire).midX - 50,
                                       y: space.layout().frame(for: .fire).midY))
        let layout = space.layout(overrides)
        XCTAssertEqual(TouchLayoutEditorChip.overlapped(by: .use, in: layout), [.fire], "the premise: USE is on FIRE")
        XCTAssertEqual(TouchLayoutEditorChip.hint(for: .use, in: layout),
                       "Overlaps Fire. A touch there would go to Use.")
    }

    /// The default arrangement warns of nothing, in any window.
    func testTheDefaultArrangementOverlapsNothing() {
        for window in TouchLayoutEditorWindows.all {
            for control in TouchOverlayControl.allCases {
                XCTAssertEqual(TouchLayoutEditorChip.overlapped(by: control, in: window.space.layout()), [],
                               "\(control.rawValue), \(window.name)")
                XCTAssertNil(TouchLayoutEditorChip.hint(for: control, in: window.space.layout()))
            }
        }
    }

    /// Rule 10: "Next control" and "Previous control" move the selection
    /// through the controls in the order they are drawn, and round.
    func testTheTwoActionsStepThroughTheControlsInDrawOrder() {
        XCTAssertEqual(TouchLayoutEditorChip.nextAction, "Next control")
        XCTAssertEqual(TouchLayoutEditorChip.previousAction, "Previous control")
        let order = TouchOverlayControl.drawOrder
        XCTAssertEqual(order, [.fire, .use, .weaponPrev, .weaponNext, .automap, .menu])
        var forward: [TouchOverlayControl] = [.fire], back: [TouchOverlayControl] = [.fire]
        for _ in 0..<order.count {
            forward.append(TouchLayoutEditorChip.control(after: forward.last ?? .fire, by: 1))
            back.append(TouchLayoutEditorChip.control(after: back.last ?? .fire, by: -1))
        }
        XCTAssertEqual(forward, order + [.fire])
        XCTAssertEqual(back, [.fire] + order.reversed())
    }
}
