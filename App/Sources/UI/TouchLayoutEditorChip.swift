import SwiftUI

/// The chip that stands beside the selected control (issue #746): one
/// capsule with the control's size as a number, an opacity slider (issue
/// #702) and a reset. No name, no arrows and no words.
///
/// It took the place of a card in the middle of the screen (issue #678)
/// whose Size slider is the handle on the control's corners now
/// (`TouchLayoutEditorHandle`), so the number here is only read. While the
/// handle is pulled the chip is that number and nothing else.
///
/// What the card said is still there for VoiceOver: the number is named
/// for its control, the sentence about what the control lies over is the
/// chip's hint, and the card's two arrows are two actions, "Next control"
/// and "Previous control".
struct TouchLayoutEditorChip: View {
    static let height: CGFloat = 36
    /// The opacity slider's track.
    static let trackWidth: CGFloat = 96
    /// The chip while the handle is pulled, and the size of its figure.
    static let resizingWidth: CGFloat = 76
    static let resizingFigure: CGFloat = 17
    /// The number may grow with the player's text; past this the capsule
    /// would have to grow taller than it is.
    static let largestText = DynamicTypeSize.accessibility1

    @Bindable var draft: TouchLayoutEditorDraft
    let control: TouchOverlayControl
    /// The canvas's layout for the table as it stands: it knows what each
    /// size is drawn at here.
    let layout: TouchOverlayLayout
    var isResizing = false

    var body: some View {
        let hint = Self.hint(for: control, in: layout) ?? ""
        Group {
            if isResizing {
                number(hint)
                    .font(.system(size: Self.resizingFigure, weight: .semibold))
                    .frame(width: Self.resizingWidth)
            } else {
                HStack(spacing: 10) {
                    number(hint)
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 46)
                    hairline
                    HStack(spacing: 6) {
                        Image(systemName: "circle.lefthalf.filled")
                            .font(.system(size: 16))
                            .foregroundStyle(TouchLayoutEditorStyle.secondaryText)
                            .accessibilityHidden(true)
                        opacitySlider
                    }
                    hairline
                    reset
                }
                .padding(.leading, 14)
                .padding(.trailing, 4)
            }
        }
        .foregroundStyle(TouchLayoutEditorStyle.text)
        .frame(height: Self.height)
        .touchLayoutEditorSurface(in: Capsule())
        .dynamicTypeSize(...Self.largestText)
        .accessibilityElement(children: .contain)
        .accessibilityHint(hint)
        .modifier(StepActions(draft: draft, control: control))
        .accessibilityIdentifier("layoutEditorChip")
    }

    private var controlName: String { TouchLayoutEditorChip.name(of: control) }
    private var sizePercent: Int { TouchLayoutEditorChip.percent(of: control, in: layout) }
    private var opacityValue: Int { TouchLayoutEditorChip.opacityPercent(of: control, in: layout) }

    /// The size, which is what VoiceOver lands on first: it says whose it
    /// is, since nothing else on the chip does, and carries the warning.
    private func number(_ hint: String) -> some View {
        Text("\(sizePercent)%")
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .accessibilityLabel("\(controlName) size")
            .accessibilityValue("\(sizePercent) percent")
            .accessibilityHint(hint)
            .modifier(StepActions(draft: draft, control: control))
            .accessibilityIdentifier("layoutEditorChipSize")
    }

    private var hairline: some View {
        Rectangle().fill(TouchLayoutEditorStyle.separator).frame(width: 1, height: 18)
    }

    /// From the faintest a control may be to as it has always been drawn,
    /// in whole percents. Whole by rounding and not by the slider's `step`:
    /// a stepped slider on iOS 27 reports an end and a beginning of editing
    /// for every step of a slow drag, which made each of them a step to
    /// undo (docs/learnings/a-stepped-slider-reports-an-edit-for-every-step.md).
    private var opacitySlider: some View {
        let range = TouchOverlayLayoutOverrides.opacityRange
        return Slider(value: Binding(
            get: { Double(layout.opacity(for: control)) },
            set: { value in draft.slid { $0.setOpacity(CGFloat((value * 100).rounded() / 100), for: control) } }),
                      in: Double(range.lowerBound)...Double(range.upperBound),
                      label: { Text("\(controlName) opacity") },
                      onEditingChanged: { draft.slide(began: $0, .opacity) })
            .accessibilityValue("\(opacityValue) percent")
            .accessibilityAdjustableAction { direction in
                let by: CGFloat = direction == .increment ? 0.05 : -0.05
                draft.overrides.setOpacity(layout.opacity(for: control) + by, for: control)
            }
            .modifier(StepActions(draft: draft, control: control))
            .accessibilityIdentifier("layoutEditorOpacitySlider")
            .frame(width: Self.trackWidth)
    }

    private var reset: some View {
        let changed = draft.isChanged(control)
        return Button { draft.reset(control) } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(TouchLayoutEditorStyle.text.opacity(changed ? 1 : 0.35))
                .frame(width: 40, height: Self.height)
                .contentShape(Rectangle())
        }
        .disabled(!changed)
        .accessibilityLabel("Reset \(controlName)")
        .modifier(StepActions(draft: draft, control: control))
        .accessibilityIdentifier("layoutEditorChipReset")
    }

    /// The card's two arrows, as actions: on the chip and on each thing in
    /// it, so that they are offered wherever VoiceOver is on the chip.
    private struct StepActions: ViewModifier {
        let draft: TouchLayoutEditorDraft
        let control: TouchOverlayControl

        func body(content: Content) -> some View {
            content
                .accessibilityAction(named: Text(TouchLayoutEditorChip.nextAction)) {
                    draft.selection = TouchLayoutEditorChip.control(after: control, by: 1)
                }
                .accessibilityAction(named: Text(TouchLayoutEditorChip.previousAction)) {
                    draft.selection = TouchLayoutEditorChip.control(after: control, by: -1)
                }
        }
    }

    // MARK: What it says

    static let nextAction = "Next control"
    static let previousAction = "Previous control"

    /// The control `by` places on from `control` in the order they are
    /// drawn, round from the last to the first.
    static func control(after control: TouchOverlayControl, by: Int) -> TouchOverlayControl {
        let all = TouchOverlayControl.drawOrder
        guard let index = all.firstIndex(of: control) else { return control }
        return all[((index + by) % all.count + all.count) % all.count]
    }

    static func name(of control: TouchOverlayControl) -> String {
        TouchLayoutEditorCanvas.names[control] ?? control.rawValue
    }

    static func glyph(of control: TouchOverlayControl) -> String {
        TouchLayoutEditorCanvas.titles[control] ?? control.rawValue
    }

    /// The size `layout` draws `control` at, in reference points.
    static func diameter(of control: TouchOverlayControl, in layout: TouchOverlayLayout) -> CGFloat {
        layout.shownDiameter(for: control)
    }

    /// The drawn size as a whole percentage of the control's default.
    static func percent(of control: TouchOverlayControl, in layout: TouchOverlayLayout) -> Int {
        Int((diameter(of: control, in: layout) / control.baseDiameter * 100).rounded())
    }

    /// How strongly the control is drawn, as a whole percentage.
    static func opacityPercent(of control: TouchOverlayControl, in layout: TouchOverlayLayout) -> Int {
        Int((layout.opacity(for: control) * 100).rounded())
    }

    /// The controls `control` lies over or under, back to front.
    static func overlapped(by control: TouchOverlayControl, in layout: TouchOverlayLayout) -> [TouchOverlayControl] {
        let own = layout.frame(for: control)
        return TouchOverlayControl.drawOrder.filter {
            $0 != control && TouchLayoutEditorCanvas.circlesOverlap(own, layout.frame(for: $0))
        }
    }

    /// What is said while `control` overlaps `others`: which, and who gets
    /// a touch there, which is the one drawn on top. `named` is how a
    /// control is called: by its name to be heard.
    static func warning(for control: TouchOverlayControl, over others: [TouchOverlayControl],
                        named: (TouchOverlayControl) -> String) -> String? {
        guard !others.isEmpty else { return nil }
        let order = TouchOverlayControl.drawOrder
        let own = order.firstIndex(of: control) ?? 0
        let above = others.filter { (order.firstIndex(of: $0) ?? 0) > own }
        let list = others.map(named).joined(separator: others.count > 2 ? ", " : " and ")
        if others.count == 1 || above.isEmpty {
            return "Overlaps \(list). A touch there would go to \(named(above.first ?? control))."
        }
        return above.count == others.count
            ? "Overlaps \(list). They get the touch there."
            : "Overlaps \(list). The top one gets the touch."
    }

    /// The chip's accessibility hint: the sentence the card showed while
    /// its control lay over another, by the controls' names. Nil while it
    /// lies over none. On screen the red corners say it.
    static func hint(for control: TouchOverlayControl, in layout: TouchOverlayLayout) -> String? {
        warning(for: control, over: overlapped(by: control, in: layout), named: name(of:))
    }
}

/// Where the chip goes: everything it is placed by, in the safe area's
/// coordinates, and the rules.
///
/// - In a window wider than it is tall the chip is level with the control's
///   middle, on the side toward the middle of the window, `besideGap` from
///   the corners' square, moved further out past any neighbour it would
///   cover, and never lower than `lowestTop` above the bottom of the safe
///   area.
/// - In a window taller than it is wide it is centred under the square,
///   `belowGap` below it, or as far above the square's top where there is
///   no room below, and `sideMargin` inside the sides.
/// - It stands clear of the whole circle the handle takes touches in,
///   `handleReach` round the handle's centre and not only its disc: the
///   chip is drawn over the canvas and gets a touch on it first, so a chip
///   inside that circle would take touches meant for the handle (review of
///   #751: a thumb going back to the handle hit Reset). The handle is on
///   the square's corner nearest the middle of the window.
/// - It never covers the selected control. Where the place those rules
///   give is off the screen, over the pill or over a neighbour, it takes
///   the nearest place that is none of those, and covers a neighbour only
///   where no place avoids it.
struct TouchLayoutEditorChipSpot: Equatable {
    static let besideGap: CGFloat = 14
    static let belowGap: CGFloat = 12
    static let sideMargin: CGFloat = 8
    /// Kept between the chip and the top and bottom of the safe area.
    static let edgeMargin: CGFloat = 4
    /// In a wide window the chip's top is at least this far above the
    /// bottom of the safe area.
    static let lowestTop: CGFloat = 44
    /// Between the square and the chip while the handle is pulled.
    static let resizingGap: CGFloat = 10
    /// Between the handle's disc and the chip while the handle is pulled:
    /// that chip is a number, takes no touch and is up only while a finger
    /// is already on the handle.
    static let handleGap: CGFloat = 4
    /// How near the handle's centre the chip may come: the handle's reach.
    static let handleReach = TouchLayoutEditorMarks.handleReach
    /// Between the chip and the pill.
    static let chromeGap: CGFloat = 8

    /// The square the selected control's corners are the corners of.
    var square: CGRect
    /// The handle's disc.
    var handle: CGRect
    /// Every other control's frame.
    var neighbours: [CGRect]
    /// The pill's frame.
    var chrome: CGRect
    /// The safe area.
    var bounds: CGRect
    /// The middle of the window.
    var middle: CGPoint
    /// Whether the window is wider than it is tall.
    var isWide: Bool

    init(square: CGRect, handle: CGRect, neighbours: [CGRect], chrome: CGRect, bounds: CGRect,
         middle: CGPoint, isWide: Bool) {
        self.square = square
        self.handle = handle
        self.neighbours = neighbours
        self.chrome = chrome
        self.bounds = bounds
        self.middle = middle
        self.isWide = isWide
    }

    /// The spot for `control` as `layout` draws it in `space`, with the
    /// handle where the canvas puts it.
    init(_ control: TouchOverlayControl, in space: TouchLayoutEditorSpace, layout: TouchOverlayLayout,
         chrome: CGRect) {
        let window = CGRect(origin: .zero, size: space.window)
        let inWindow = TouchLayoutEditorMarks.square(round: layout.frame(for: control))
        let handle = TouchLayoutEditorMarks.handleFrame(
            at: TouchLayoutEditorMarks.handleCenter(for: inWindow, in: window))
        let dx = -space.insets.left, dy = -space.insets.top
        self.init(square: inWindow.offsetBy(dx: dx, dy: dy), handle: handle.offsetBy(dx: dx, dy: dy),
                  neighbours: TouchOverlayControl.allCases.filter { $0 != control }
                      .map { space.frame(for: $0, in: layout) },
                  chrome: chrome, bounds: CGRect(origin: .zero, size: space.size),
                  middle: CGPoint(x: window.midX + dx, y: window.midY + dy),
                  isWide: space.window.width > space.window.height)
    }

    /// Where a chip may stand.
    var room: CGRect { bounds.insetBy(dx: Self.sideMargin, dy: Self.edgeMargin) }

    /// How deep `chip` lies over the circle drawn in `circle`.
    static func depth(_ chip: CGRect, over circle: CGRect) -> CGFloat {
        let x = min(max(circle.midX, chip.minX), chip.maxX), y = min(max(circle.midY, chip.minY), chip.maxY)
        return max(0, min(circle.width, circle.height) / 2 - hypot(circle.midX - x, circle.midY - y))
    }

    /// Whether `chip` covers any of the circle drawn in `circle` worth
    /// saying so: half a point.
    static func covers(_ chip: CGRect, _ circle: CGRect) -> Bool { depth(chip, over: circle) > 0.5 }

    /// How far `chip` is from the handle's centre: nothing where the
    /// centre is in it.
    func distanceFromHandle(_ chip: CGRect) -> CGFloat {
        let x = min(max(handle.midX, chip.minX), chip.maxX), y = min(max(handle.midY, chip.minY), chip.maxY)
        return hypot(handle.midX - x, handle.midY - y)
    }

    /// Whether any of `chip` is where a touch is the handle's.
    func isInHandlesReach(_ chip: CGRect) -> Bool { distanceFromHandle(chip) < Self.handleReach - 0.01 }

    /// The square round the circle the handle takes touches in.
    private var reach: CGRect {
        CGRect(x: handle.midX - Self.handleReach, y: handle.midY - Self.handleReach,
               width: 2 * Self.handleReach, height: 2 * Self.handleReach)
    }

    /// How far along one axis the chip has to be from the handle's centre
    /// to be out of its reach, when it is `across` from it on the other.
    private static func clearance(across: CGFloat) -> CGFloat {
        across >= handleReach ? 0 : (handleReach * handleReach - across * across).squareRoot()
    }

    private func isOverOwn(_ chip: CGRect) -> Bool { chip.intersects(square) || isInHandlesReach(chip) }
    private func isOverChrome(_ chip: CGRect) -> Bool {
        chip.insetBy(dx: -Self.chromeGap + 0.01, dy: -Self.chromeGap + 0.01).intersects(chrome)
    }

    /// On screen, off the selected control and its handle, off the pill
    /// and off every neighbour.
    func isClear(_ chip: CGRect) -> Bool {
        room.insetBy(dx: -0.01, dy: -0.01).contains(chip) && !isOverOwn(chip) && !isOverChrome(chip)
            && !neighbours.contains { Self.covers(chip, $0) }
    }

    private func clamped(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        high < low ? low : min(max(value, low), high)
    }

    /// The places the rules give for a chip of `size`, the one wanted most
    /// first. They are not checked against anything but the rules.
    func wanted(for size: CGSize) -> [CGRect] {
        let room = self.room
        if isWide {
            let onLeft = square.midX > middle.x
            let top = clamped(square.midY - size.height / 2, room.minY, bounds.maxY - Self.lowestTop)
            var x = onLeft ? square.minX - Self.besideGap - size.width : square.maxX + Self.besideGap
            // The handle is on this side of the square: out of its reach.
            let across = max(top - handle.midY, handle.midY - (top + size.height), 0)
            let clear = Self.clearance(across: across)
            if clear > 0 {
                x = onLeft ? min(x, handle.midX - clear - size.width) : max(x, handle.midX + clear)
            }
            for _ in neighbours {
                let chip = CGRect(origin: CGPoint(x: x, y: top), size: size)
                guard let hit = neighbours.first(where: { Self.covers(chip, $0) }) else { break }
                x = onLeft ? min(x, hit.minX - Self.besideGap - size.width) : max(x, hit.maxX + Self.besideGap)
            }
            return [CGRect(origin: CGPoint(x: x, y: top), size: size)]
        }
        let x = clamped(square.midX - size.width / 2, room.minX, room.maxX - size.width)
        let handleIsBelow = handle.midY > square.midY
        let clear = Self.clearance(across: max(x - handle.midX, handle.midX - (x + size.width), 0))
        let below = max(square.maxY + Self.belowGap, handleIsBelow ? handle.midY + clear : -.infinity)
        let above = min(square.minY - Self.belowGap,
                        handleIsBelow ? .infinity : handle.midY - clear) - size.height
        return [below, above].map { CGRect(origin: CGPoint(x: x, y: $0), size: size) }
    }

    /// The chip's frame: the first of the places the rules give that is
    /// clear, and where none is, the place nearest the first that is on
    /// screen, off the selected control, then off the pill, then off the
    /// neighbours. It covers a neighbour only when no place does not, and
    /// then as little as it can.
    ///
    /// Every place worth trying has the chip against something: an edge of
    /// the room, the selected control, a neighbour or the pill, or where
    /// the rules wanted it. So those are the places tried.
    func frame(for size: CGSize) -> CGRect {
        let wanted = wanted(for: size)
        if let clear = wanted.first(where: isClear) { return clear }
        let room = self.room, gap = Self.belowGap
        func spots(_ low: CGFloat, _ high: CGFloat, _ length: CGFloat, _ own: [CGFloat],
                   _ things: [(CGFloat, CGFloat)]) -> [CGFloat] {
            guard high - length > low else { return [low] }
            let tried = [low, high - length] + own + things.flatMap { [$0.0 - gap - length, $0.1 + gap] }
            return Array(Set(tried.map { min(max($0, low), high - length) })).sorted()
        }
        // No gap is wanted round the reach itself: its edge is the place.
        let own = square.union(reach.insetBy(dx: gap, dy: gap))
        let things = [own, chrome.insetBy(dx: gap - Self.chromeGap, dy: gap - Self.chromeGap)] + neighbours
        let xs = spots(room.minX, room.maxX, size.width, wanted.map(\.minX) + [square.midX - size.width / 2],
                       things.map { ($0.minX, $0.maxX) })
        let ys = spots(room.minY, room.maxY, size.height, wanted.map(\.minY) + [square.midY - size.height / 2],
                       things.map { ($0.minY, $0.maxY) })
        func area(_ a: CGRect, _ b: CGRect) -> CGFloat {
            let both = a.intersection(b)
            return both.isNull ? 0 : both.width * both.height
        }
        let first = wanted[0]
        func cost(_ chip: CGRect) -> [CGFloat] {
            [
                isOverOwn(chip)
                    ? 1 + (area(chip, square) + 100 * max(0, Self.handleReach - distanceFromHandle(chip))).rounded()
                    : 0,
                isOverChrome(chip) ? 1 + area(chip, chrome).rounded() : 0,
                neighbours.reduce(0) { $0 + Self.depth(chip, over: $1) }.rounded(),
                hypot(chip.minX - first.minX, chip.minY - first.minY),
            ]
        }
        var best: (cost: [CGFloat], chip: CGRect)?
        for x in xs {
            for y in ys {
                let chip = CGRect(origin: CGPoint(x: x, y: y), size: size)
                let cost = cost(chip)
                if let best, !cost.lexicographicallyPrecedes(best.cost) { continue }
                best = (cost, chip)
            }
        }
        return best?.chip ?? CGRect(origin: room.origin, size: size)
    }

    /// The chip's frame while the handle is pulled: centred on the square,
    /// `resizingGap` below it or as far above its top, whichever is on the
    /// far side from the handle, where the finger is not. On the handle's
    /// side, clear of its disc, where the far side has no room. It keeps
    /// off the pill where it can, and goes over it before it goes over the
    /// control: it is a number, and up for as long as a finger is down.
    func resizingFrame(for size: CGSize) -> CGRect {
        let room = self.room
        let x = clamped(square.midX - size.width / 2, room.minX, room.maxX - size.width)
        let handleIsBelow = handle.midY > square.midY
        let below = max(square.maxY + Self.resizingGap, handleIsBelow ? handle.maxY + Self.handleGap : -.infinity)
        let above = min(square.minY - Self.resizingGap,
                        handleIsBelow ? .infinity : handle.minY - Self.handleGap) - size.height
        func chip(_ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: size) }
        func isInside(_ y: CGFloat) -> Bool {
            chip(y).minY >= room.minY - 0.01 && chip(y).maxY <= room.maxY + 0.01
        }
        func fits(_ y: CGFloat) -> Bool { isInside(y) && !isOverChrome(chip(y)) }
        let far = handleIsBelow ? above : below, near = handleIsBelow ? below : above
        let y = [far, near].first(where: fits) ?? [far, near].first(where: isInside)
            ?? clamped(far, room.minY, room.maxY - size.height)
        return chip(y)
    }
}

/// Stands the chip where its spot says, at the size it takes. Takes all it
/// is offered, and has one subview.
struct TouchLayoutEditorChipPlacement: Layout {
    let spot: TouchLayoutEditorChipSpot
    var isResizing = false

    func frame(for size: CGSize) -> CGRect {
        isResizing ? spot.resizingFrame(for: size) : spot.frame(for: size)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let chip = subviews.first, bounds.width > 0, bounds.height > 0 else { return }
        let frame = frame(for: chip.sizeThatFits(.unspecified)).offsetBy(dx: bounds.minX, dy: bounds.minY)
        chip.place(at: frame.origin, proposal: ProposedViewSize(frame.size))
    }
}

/// The chip where it belongs in `space`: the whole of what the editor puts
/// over the canvas for a selected control, and what the tests measure.
struct TouchLayoutEditorPlacedChip: View {
    @Bindable var draft: TouchLayoutEditorDraft
    let control: TouchOverlayControl
    let space: TouchLayoutEditorSpace
    /// The toolbar's frame.
    let chrome: CGRect

    var body: some View {
        let layout = space.layout(draft.overrides)
        TouchLayoutEditorChipPlacement(
            spot: TouchLayoutEditorChipSpot(control, in: space, layout: layout, chrome: chrome),
            isResizing: draft.isResizing
        ) {
            TouchLayoutEditorChip(draft: draft, control: control, layout: layout, isResizing: draft.isResizing)
                // A number while a finger is on the handle: not a thing to touch.
                .allowsHitTesting(!draft.isResizing)
        }
        // The chip is at its place or it is not there: it fades, and never
        // travels. A touch on another control takes it away and gives it a
        // new place in one update, and lifted inside the fade it was the
        // same chip coming back, so it slid from the old control to the
        // new one as it did (issue #758).
        .transaction { $0.animation = nil }
    }
}
