import SwiftUI

/// The card that opens beside the selected control (issue #678): its name,
/// a Size slider with the size, an Opacity slider (issue #702), Reset, and a
/// warning while the control lies over another. The arrows step through the controls, so none has to be
/// hit on the canvas.
///
/// It is the only thing on screen that changes a size. The slider stands
/// next to what it changes, which is what the slider at the top of the
/// screen and the handle on the ring before it both got wrong.
struct TouchLayoutEditorCard: View {
    static let width: CGFloat = 320
    /// At the accessibility text sizes the rows stand one under another
    /// and the words need more across.
    static let accessibilityWidth: CGFloat = 400
    static let padding: CGFloat = 16
    /// A slider's row, as the mockup has it: the thumb is 28 pt, and the
    /// two rows together are less than two rows of 44, which is what lets
    /// the card stand above the weapon buttons on a phone held sideways.
    static let sliderRowHeight: CGFloat = 36

    @Bindable var draft: TouchLayoutEditorDraft
    let control: TouchOverlayControl
    /// The canvas's layout for the table as it stands: it knows what each
    /// size is drawn at here, and which sizes draw differently.
    let layout: TouchOverlayLayout

    /// The card as large as the player's text asks for, or the largest
    /// text that fits the height offered. Beside a control on a phone held
    /// sideways there are about 300 pt, and the card has to be whole: a
    /// card that scrolled would hide the slider it is there for.
    ///
    /// The warning is under the rows and not among them, at a size of its
    /// own: the text size is chosen for the rows against the room left when
    /// the longest warning is kept free (`TouchLayoutEditorCardPlacement`),
    /// so a warning that comes and goes partway through a touch of the
    /// slider changes neither the text nor the card's place (review of pull
    /// request 703).
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .vertical) {
                rows
                rows.dynamicTypeSize(...DynamicTypeSize.accessibility3)
                rows.dynamicTypeSize(...DynamicTypeSize.accessibility1)
                rows.dynamicTypeSize(...DynamicTypeSize.xxLarge)
                rows.dynamicTypeSize(...DynamicTypeSize.large)
            }
            let others = Self.overlapped(by: control, in: layout)
            if let warning = Self.warning(for: control, over: others, named: Self.glyph(of:)) {
                Self.warningRow(warning)
                    .foregroundStyle(TouchLayoutEditorStyle.warning)
                    .padding(.horizontal, Self.padding)
                    .accessibilityElement()
                    .accessibilityLabel(Self.warning(for: control, over: others, named: Self.name(of:)) ?? warning)
                    .accessibilityIdentifier("layoutEditorCardWarning")
            }
        }
        .touchLayoutEditorSurface(in: RoundedRectangle(cornerRadius: TouchLayoutEditorStyle.cornerRadius,
                                                       style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var rows: some View {
        TouchLayoutEditorCardRows(draft: draft, control: control, layout: layout)
    }

    // MARK: What it says

    static func name(of control: TouchOverlayControl) -> String {
        TouchLayoutEditorCanvas.names[control] ?? control.rawValue
    }

    /// The size the slider stands at: what `layout` draws, in reference
    /// points.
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

    /// The range the slider for `control` offers, or nil when there is
    /// nothing to choose between: no room for a size above the smallest.
    /// That is a window with no size, which is what the editor is laid out
    /// in for a moment each time it is presented. `Slider` traps on an
    /// empty range, and since the selection outlives a turn (issue #649)
    /// an editor can be presented with a button already selected, so the
    /// slider is left out until there is a range.
    static func sliderRange(for control: TouchOverlayControl,
                            in layout: TouchOverlayLayout) -> ClosedRange<Double>? {
        let range = layout.diameterRange(for: control)
        guard range.upperBound - range.lowerBound >= 1 else { return nil }
        return Double(range.lowerBound) ... Double(range.upperBound)
    }

    /// The controls `control` lies over or under, back to front.
    static func overlapped(by control: TouchOverlayControl, in layout: TouchOverlayLayout) -> [TouchOverlayControl] {
        let own = layout.frame(for: control)
        return TouchOverlayControl.drawOrder.filter {
            $0 != control && TouchLayoutEditorCanvas.circlesOverlap(own, layout.frame(for: $0))
        }
    }

    /// What the card says while `control` overlaps `others`: which, and who
    /// gets a touch there, which is the one drawn on top. `named` is how a
    /// control is called: by its glyph to be read, by its name to be heard.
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

    static func glyph(of control: TouchOverlayControl) -> String {
        TouchLayoutEditorCanvas.titles[control] ?? control.rawValue
    }

    /// A warning as long as any that is likely, for the height kept free
    /// under the card for whichever comes (`TouchLayoutEditorCardPlacement`).
    static let longestWarning = "Overlaps USE, ◀, ▶. They get the touch there."

    /// One line, as the mockup has it, except at the accessibility sizes,
    /// where it wraps. The same view is the card's warning and what the
    /// placement measures warnings with, so the two cannot disagree.
    static func warningRow(_ text: String) -> some View {
        TouchLayoutEditorWarningRow(text: text)
    }
}

/// A warning under the card's rows, and its room below.
struct TouchLayoutEditorWarningRow: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        Text(text)
            .font(.footnote)
            .lineLimit(isLarge ? nil : 1)
            .minimumScaleFactor(isLarge ? 1 : 0.7)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, -2)
            .padding(.bottom, 8)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

private struct TouchLayoutEditorCardRows: View {
    @Bindable var draft: TouchLayoutEditorDraft
    let control: TouchOverlayControl
    let layout: TouchOverlayLayout
    @Environment(\.dynamicTypeSize) private var typeSize

    private var name: String { TouchLayoutEditorCard.name(of: control) }
    private var percent: Int { TouchLayoutEditorCard.percent(of: control, in: layout) }

    private func step(_ by: Int) {
        let all = TouchOverlayControl.allCases
        guard let index = all.firstIndex(of: control) else { return }
        draft.selection = all[(index + by + all.count) % all.count]
    }

    var body: some View {
        // No spacing: what a warning adds is its own height and no more,
        // which is what its place under the card is kept free for.
        VStack(alignment: .leading, spacing: 0) {
            if typeSize.isAccessibilitySize {
                chooser
                HStack { label("Size"); Spacer(); value(percent) }
                slider
                HStack { label("Opacity"); Spacer(); value(opacityPercent) }
                opacitySlider
                reset
            } else {
                HStack(spacing: 8) { chooser; Spacer(minLength: 8); reset }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                    GridRow { label("Size"); slider; value(percent) }
                    GridRow { label("Opacity"); opacitySlider; value(opacityPercent) }
                }
            }
        }
        .padding(.horizontal, TouchLayoutEditorCard.padding)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    /// ‹ Fire ›. The chevrons' touch areas reach the card's edge.
    private var chooser: some View {
        HStack(spacing: 0) {
            chevron("chevron.left", "Previous control", "layoutEditorCardPrevious") { step(-1) }
                .padding(.leading, typeSize.isAccessibilitySize ? 0 : -12)
            Text(name)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("layoutEditorCardName")
            chevron("chevron.right", "Next control", "layoutEditorCardNext") { step(1) }
        }
    }

    private func chevron(_ symbol: String, _ label: String, _ identifier: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(TouchLayoutEditorStyle.secondaryText)
                .frame(minWidth: 40, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var reset: some View {
        let changed = draft.isChanged(control)
        return Button { draft.reset(control) } label: {
            ViewThatFits(in: .horizontal) {
                Text("Reset \(name)").lineLimit(1).fixedSize()
                Text("Reset").lineLimit(1).fixedSize()
            }
            .font(.subheadline)
            .foregroundStyle(TouchLayoutEditorStyle.secondaryText.opacity(changed ? 1 : 0.45))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(!changed)
        .accessibilityLabel("Reset \(name)")
        .accessibilityIdentifier("layoutEditorCardReset")
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(TouchLayoutEditorStyle.secondaryText)
    }

    private var opacityPercent: Int { TouchLayoutEditorCard.opacityPercent(of: control, in: layout) }

    private func value(_ percent: Int) -> some View {
        Text("\(percent)%")
            .font(.subheadline)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: 46, alignment: .trailing)
            .accessibilityHidden(true) // the slider says it
    }

    @ViewBuilder private var slider: some View {
        // The layout's range, not the stored one: every position in it
        // draws a different size. Whole reference points by rounding and
        // not by the slider's `step`: a stepped slider on iOS 27 reports an
        // end and a beginning of editing for every point of a slow drag,
        // which made each of them a step to undo.
        if let range = TouchLayoutEditorCard.sliderRange(for: control, in: layout) {
            Slider(value: Binding(
                get: { Double(TouchLayoutEditorCard.diameter(of: control, in: layout)) },
                set: { value in draft.slid { $0.setDiameter(CGFloat(value.rounded()), for: control) } }),
                   in: range,
                   label: { Text("\(name) size") },
                   onEditingChanged: { draft.slide(began: $0, .size) })
                .accessibilityValue("\(percent) percent")
                .accessibilityAdjustableAction { direction in
                    // A twentieth of the default size at a time.
                    let by = max(1, (control.baseDiameter / 20).rounded()) * (direction == .increment ? 1 : -1)
                    let now = TouchLayoutEditorCard.diameter(of: control, in: layout)
                    draft.overrides.setDiameter(
                        min(max(now + by, CGFloat(range.lowerBound)), CGFloat(range.upperBound)), for: control)
                }
                .accessibilityIdentifier("layoutEditorSizeSlider")
                .frame(minHeight: TouchLayoutEditorCard.sliderRowHeight)
        }
    }

    /// From the faintest a control may be to as it has always been drawn,
    /// in whole percents, unstepped for the reason the Size slider is.
    private var opacitySlider: some View {
        let range = TouchOverlayLayoutOverrides.opacityRange
        return Slider(value: Binding(
            get: { Double(layout.opacity(for: control)) },
            set: { value in draft.slid { $0.setOpacity(CGFloat((value * 100).rounded() / 100), for: control) } }),
                      in: Double(range.lowerBound)...Double(range.upperBound),
                      label: { Text("\(name) opacity") },
                      onEditingChanged: { draft.slide(began: $0, .opacity) })
            .accessibilityValue("\(opacityPercent) percent")
            .accessibilityAdjustableAction { direction in
                let by: CGFloat = direction == .increment ? 0.05 : -0.05
                draft.overrides.setOpacity(layout.opacity(for: control) + by, for: control)
            }
            .accessibilityIdentifier("layoutEditorOpacitySlider")
            .frame(minHeight: TouchLayoutEditorCard.sliderRowHeight)
    }
}

/// Where the card goes.
enum TouchLayoutEditorCardSpot {
    /// Kept between the card and a control, and between it and the edges.
    static let gap: CGFloat = 10
    static let margin: CGFloat = 8
    /// How much further off a place beside the control may be than one
    /// above or below it and still be taken, in a window wider than it is
    /// tall: there the height is what is scarce, and the picture is under
    /// whatever stands above the controls.
    static let besideBonus: CGFloat = 60
    /// What a point of being out of level with the control costs a card
    /// beside it, against a point further away. Under 1, so that a card
    /// kept from being level by a neighbour below (the weapon buttons, with
    /// USE under the card) stays beside its control rather than going round
    /// the neighbour; the card with both sliders is that much taller.
    static let levelWeight: CGFloat = 0.6

    /// The control a card is placed for, in the safe area's coordinates, as
    /// everything here is.
    struct Control: Equatable {
        /// Where it is drawn now.
        var frame: CGRect
        /// Where it is drawn at the smallest and at the largest size its
        /// slider offers, together: what it may yet grow over.
        var reach: CGRect

        init(frame: CGRect, reach: CGRect) {
            self.frame = frame
            self.reach = reach
        }

        init(_ control: TouchOverlayControl, in space: TouchLayoutEditorSpace,
             overrides: TouchOverlayLayoutOverrides) {
            let now = space.layout(overrides)
            let range = now.diameterRange(for: control)
            frame = space.frame(for: control, in: now)
            reach = [range.lowerBound, range.upperBound].reduce(frame) { rect, diameter in
                var sized = overrides
                sized.setDiameter(diameter, for: control)
                return rect.union(space.frame(for: control, in: space.layout(sized)))
            }
        }
    }

    /// The top of the room there is for a card under or beside the toolbar.
    private static func top(_ room: CGRect, _ chrome: CGRect) -> CGFloat { max(room.minY, chrome.maxY + gap) }

    /// The narrowest the card is drawn, and the least height it needs.
    static let narrowest: CGFloat = 250
    static let shortest: CGFloat = 130

    /// How wide the card is drawn: `wanted`, unless that fits nowhere and a
    /// narrower one fits beside the control. That is a control in the
    /// middle of a phone held sideways, where there is no height above or
    /// below it and about 285 pt on either side.
    static func width(_ wanted: CGFloat, for control: Control, chrome: CGRect, in bounds: CGRect) -> CGFloat {
        let room = bounds.insetBy(dx: margin, dy: margin)
        let wanted = min(wanted, room.width)
        let beside = max(control.reach.minX - gap - room.minX, room.maxX - control.reach.maxX - gap)
        guard beside < wanted, beside >= narrowest else { return wanted }
        return roomiest(width: wanted, for: control, chrome: chrome, in: bounds) >= shortest ? wanted : beside
    }

    /// The tallest a card `width` wide may be and still have somewhere to
    /// stand whatever size the control is given, clear of the toolbar and
    /// of every neighbour if a card of the least height can be. Where none
    /// can, the most room there is (`roomiest`), and the card covers what
    /// it must.
    static func tallest(width: CGFloat, for control: Control, neighbours: [CGRect],
                        chrome: CGRect, in bounds: CGRect) -> CGFloat {
        let most = roomiest(width: width, for: control, chrome: chrome, in: bounds)
        func isClear(_ height: CGFloat) -> Bool {
            placed(CGSize(width: width, height: height), beside: control, neighbours: neighbours,
                   chrome: chrome, in: bounds).cost.prefix(3).allSatisfy { $0 == 0 }
        }
        guard most > shortest, !isClear(most), isClear(shortest) else { return most }
        var clear = shortest, covering = most
        while covering - clear > 1 {
            let middle = ((clear + covering) / 2).rounded()
            if isClear(middle) { clear = middle } else { covering = middle }
        }
        return clear
    }

    /// The most room there is for a card `width` wide whatever size the
    /// control is given: above it, below it, or beside it.
    static func roomiest(width: CGFloat, for control: Control, chrome: CGRect, in bounds: CGRect) -> CGFloat {
        let room = bounds.insetBy(dx: margin, dy: margin)
        let top = top(room, chrome), reach = control.reach
        let above = reach.minY - gap - top
        let below = room.maxY - max(top, reach.maxY + gap)
        let besideFits = max(reach.minX - gap - room.minX, room.maxX - reach.maxX - gap) >= width
        return max(above, below, besideFits ? room.maxY - top : 0, 0)
    }

    /// The card's frame: on screen, off the selected control, then off the
    /// toolbar, then off the other controls, and of what is left the
    /// nearest to the selected one, level with it if it is beside it. It
    /// covers a neighbour only when there is no place that does not, and
    /// then as little as it can.
    ///
    /// Beside the control, "off" is off the largest size its slider gives
    /// it: the card may not move sideways while its slider is dragged.
    /// Above or below, it is off the size the control has, with room to be
    /// pushed as far as the largest needs (`pushed(_:off:in:)`).
    ///
    /// Every place worth trying has the card against something: an edge of
    /// the screen, the selected control, a neighbour or the toolbar, or
    /// level with the selected control. So those are the places tried.
    static func frame(for size: CGSize, beside control: Control, neighbours: [CGRect],
                      chrome: CGRect, in bounds: CGRect) -> CGRect {
        placed(size, beside: control, neighbours: neighbours, chrome: chrome, in: bounds).card
    }

    /// `frame(for:beside:neighbours:chrome:in:)`, and what the place costs:
    /// over its control, over the toolbar, over the neighbours (each zero
    /// when clear), and how far off.
    static func placed(_ size: CGSize, beside control: Control, neighbours: [CGRect],
                       chrome: CGRect, in bounds: CGRect) -> (card: CGRect, cost: [CGFloat]) {
        let room = bounds.insetBy(dx: margin, dy: margin)
        let frame = control.frame, reach = control.reach
        func spots(_ low: CGFloat, _ high: CGFloat, _ length: CGFloat, _ middle: CGFloat,
                   _ things: [(CGFloat, CGFloat)]) -> [CGFloat] {
            guard high - length > low else { return [low] }
            let wanted = [low, high - length, middle - length / 2]
                + things.flatMap { [$0.0 - gap - length, $0.1 + gap] }
            return Array(Set(wanted.map { min(max($0, low), high - length) })).sorted()
        }
        let xs = spots(room.minX, room.maxX, size.width, frame.midX,
                       ([reach, chrome] + neighbours).map { ($0.minX, $0.maxX) })
        let ys = spots(room.minY, room.maxY, size.height, frame.midY,
                       ([frame, chrome] + neighbours).map { ($0.minY, $0.maxY) })
        let slack: CGFloat = 0.01
        let top = top(room, chrome)

        func isOff(_ card: CGRect) -> Bool {
            if card.maxX + gap <= reach.minX + slack || card.minX + slack >= reach.maxX + gap { return true }
            if card.maxY + gap <= frame.minY + slack { return reach.minY - gap - size.height + slack >= top }
            if card.minY + slack >= frame.maxY + gap { return reach.maxY + gap + size.height <= room.maxY + slack }
            return false
        }
        /// How deep the card lies over the circle drawn in `circle`.
        func depth(_ card: CGRect, over circle: CGRect) -> CGFloat {
            let x = min(max(circle.midX, card.minX), card.maxX), y = min(max(circle.midY, card.minY), card.maxY)
            return max(0, circle.width / 2 + 2 - hypot(circle.midX - x, circle.midY - y))
        }
        func area(_ a: CGRect, _ b: CGRect) -> CGFloat {
            let both = a.intersection(b)
            return both.isNull ? 0 : both.width * both.height
        }
        let isWide = bounds.width > bounds.height
        func cost(_ card: CGRect) -> [CGFloat] {
            let dx = max(frame.minX - card.maxX, card.minX - frame.maxX, 0)
            let dy = max(frame.minY - card.maxY, card.minY - frame.maxY, 0)
            let off = dx > 0 ? abs(card.midY - frame.midY) * Self.levelWeight : abs(card.midX - frame.midX) * 0.05
            return [
                isOff(card) ? 0 : 1 + area(card, frame).rounded(),
                area(card, chrome.insetBy(dx: -gap + 1, dy: -gap + 1)).rounded(),
                neighbours.reduce(0) { $0 + depth(card, over: $1) }.rounded(),
                hypot(dx, dy) + off + (isWide && dx == 0 ? besideBonus : 0),
            ]
        }
        var best: (cost: [CGFloat], card: CGRect)?
        for x in xs {
            for y in ys {
                let card = CGRect(origin: CGPoint(x: x, y: y), size: size)
                let cost = cost(card)
                if let best, !cost.lexicographicallyPrecedes(best.cost) { continue }
                best = (cost, card)
            }
        }
        return best.map { ($0.card, $0.cost) } ?? (CGRect(origin: room.origin, size: size), [1, 0, 0, 0])
    }

    /// `card`, placed when its control was smaller, moved up or down just
    /// far enough to be off it as it is now. Never sideways, so the slider
    /// stays under the finger that is dragging it.
    static func pushed(_ card: CGRect, off frame: CGRect, from start: CGRect) -> CGRect {
        guard card.maxX > frame.minX, card.minX < frame.maxX else { return card }
        if card.midY < start.midY {
            return card.offsetBy(dx: 0, dy: min(0, frame.minY - gap - card.maxY))
        }
        return card.offsetBy(dx: 0, dy: max(0, frame.maxY + gap - card.minY))
    }
}

/// Stands the card beside its control (`TouchLayoutEditorCardSpot`). Takes
/// all it is offered, and has three subviews: the card, and unseen, the
/// longest warning and the one the card shows now. The card is placed as if
/// it carried the longest, so that it has one place whether it warns or
/// not, and its rows are given the room that leaves them, which is the same
/// whatever the warning: the slider does not move from under the finger
/// when a control grows on to another, and the text does not change size.
struct TouchLayoutEditorCardPlacement: Layout {
    /// The control as it is, and as it was when the touch of the slider
    /// that is going on began: what the card was placed for.
    let control: TouchLayoutEditorCardSpot.Control
    let placedFor: TouchLayoutEditorCardSpot.Control
    let neighbours: [CGRect]
    let chrome: CGRect
    let width: CGFloat

    /// The card's frame, given the height of the longest warning and of
    /// the one it shows now (0 for none), and what the card measures when
    /// offered a size.
    func frame(in bounds: CGSize, longest: CGFloat, current: CGFloat, measure: (CGSize) -> CGSize) -> CGRect {
        let bounds = CGRect(origin: .zero, size: bounds)
        let width = TouchLayoutEditorCardSpot.width(width, for: placedFor, chrome: chrome, in: bounds)
        let tallest = TouchLayoutEditorCardSpot.tallest(width: width, for: placedFor, neighbours: neighbours,
                                                        chrome: chrome, in: bounds)
        let height = measure(CGSize(width: width, height: max(tallest - longest, 0) + current)).height
        var card = TouchLayoutEditorCardSpot.pushed(
            TouchLayoutEditorCardSpot.frame(for: CGSize(width: width, height: height - current + longest),
                                            beside: placedFor, neighbours: neighbours, chrome: chrome, in: bounds),
            off: control.frame, from: placedFor.frame)
        card.size.height = height
        return card
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3, bounds.width > 0, bounds.height > 0 else { return }
        let inside = TouchLayoutEditorCardSpot.width(
            width, for: placedFor, chrome: chrome, in: CGRect(origin: .zero, size: bounds.size))
            - 2 * TouchLayoutEditorCard.padding
        let warnings = subviews.dropFirst().map {
            $0.sizeThatFits(ProposedViewSize(width: inside, height: nil)).height
        }
        let frame = frame(in: bounds.size, longest: max(warnings[0], warnings[1]), current: warnings[1]) {
            subviews[0].sizeThatFits(ProposedViewSize($0))
        }.offsetBy(dx: bounds.minX, dy: bounds.minY)
        subviews[0].place(at: frame.origin, proposal: ProposedViewSize(frame.size))
        for unseen in subviews.dropFirst() {
            unseen.place(at: frame.origin, proposal: ProposedViewSize(width: inside, height: nil))
        }
    }
}

/// The card where it belongs in `space`: the whole of what the editor puts
/// over the canvas for a selected control, and what the tests measure.
struct TouchLayoutEditorPlacedCard: View {
    @Bindable var draft: TouchLayoutEditorDraft
    let control: TouchOverlayControl
    let space: TouchLayoutEditorSpace
    /// The toolbar's frame.
    let chrome: CGRect
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = space.layout(draft.overrides)
        let warning = TouchLayoutEditorCard.warning(
            for: control, over: TouchLayoutEditorCard.overlapped(by: control, in: layout),
            named: TouchLayoutEditorCard.glyph(of:))
        TouchLayoutEditorCardPlacement(
            control: .init(control, in: space, overrides: draft.overrides),
            placedFor: .init(control, in: space, overrides: draft.slidingFrom ?? draft.overrides),
            neighbours: TouchOverlayControl.allCases.filter { $0 != control }
                .map { space.frame(for: $0, in: layout) },
            chrome: chrome,
            width: typeSize.isAccessibilitySize
                ? TouchLayoutEditorCard.accessibilityWidth : TouchLayoutEditorCard.width
        ) {
            TouchLayoutEditorCard(draft: draft, control: control, layout: layout)
            unseen(TouchLayoutEditorCard.longestWarning)
            unseen(warning)
        }
    }

    @ViewBuilder private func unseen(_ warning: String?) -> some View {
        Group {
            if let warning {
                TouchLayoutEditorCard.warningRow(warning)
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .hidden()
        .accessibilityHidden(true)
    }
}
