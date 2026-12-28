import UIKit

/// Everything the session's overlay lays its controls out by, as it stands
/// now (issue #748): the layout editor that runs over the paused game is
/// given this, and so draws each control exactly where play does. The
/// Settings editor has no session to ask and predicts the same things
/// (`TouchLayoutEditorCanvas.layout`).
///
/// A value, and equal to the last one while nothing moved: the overlay hands
/// it over after every layout pass and every poll, and only a different one
/// lays anything out again.
struct TouchLayoutLiveGeometry: Equatable {
    /// The overlay's bounds, which are the window's.
    var bounds: CGRect
    var safeAreaInsets: UIEdgeInsets
    /// The debug strip's height, or nothing without Show Debug Info.
    var hudReserve: CGFloat
    /// Where the engine draws the game, in the overlay's coordinates.
    var pictureRect: CGRect
    /// The halves of a device standing half open, or nil.
    var split: HalfOpenSplit?

    /// The layout play draws `overrides` with.
    func layout(_ overrides: TouchOverlayLayoutOverrides = .none) -> TouchOverlayLayout {
        TouchOverlayLayout(bounds: bounds, safeAreaInsets: safeAreaInsets, hudReserve: hudReserve,
                           overrides: overrides, pictureRect: pictureRect,
                           controlsArea: split?.controlsArea)
    }

    /// Which of the player's three layouts play is drawing.
    var shape: TouchLayoutShape { TouchLayoutShape(bounds: bounds, split: split) }

    /// The part of the window the Adjust Controls button, the bar and the
    /// chip are placed in: the safe area, under the debug strip, and below
    /// the fold while the device stands half open.
    @MainActor var chromeArea: CGRect {
        AdjustControlsPlacement.area(bounds: bounds, safeAreaInsets: safeAreaInsets,
                                     hudReserve: hudReserve, controlsArea: split?.controlsArea)
    }

    /// The same room as the editor's chrome is given it: the area's size,
    /// and what was taken off the window to leave it.
    @MainActor var space: TouchLayoutEditorSpace {
        let area = chromeArea
        return TouchLayoutEditorSpace(
            size: area.size,
            insets: UIEdgeInsets(top: area.minY - bounds.minY, left: area.minX - bounds.minX,
                                 bottom: bounds.maxY - area.maxY, right: bounds.maxX - area.maxX),
            live: self)
    }
}

/// Where the Adjust Controls button stands over Doom's menu, and where the
/// bar that takes its place stands while the controls are adjusted (issue
/// #748). Pure: rects in, rects out.
@MainActor
enum AdjustControlsPlacement {
    /// The button: a capsule this size where the band has room for it.
    static let buttonSize = CGSize(width: 216, height: 44)
    /// The bar is never wider than this.
    static let barMaxWidth: CGFloat = 250
    /// Between the button, or the bar, and the edge of the area it is at.
    static let edgePadding = TouchLayoutEditorToolbar.topPadding

    /// The safe area, less the debug strip at its top, and only what is
    /// below the fold of a device standing half open.
    static func area(bounds: CGRect, safeAreaInsets: UIEdgeInsets, hudReserve: CGFloat,
                     controlsArea: CGRect?) -> CGRect {
        var area = bounds.inset(by: safeAreaInsets)
        if let controlsArea { area = area.intersection(controlsArea) }
        guard !area.isNull else { return .zero }
        let reserve = min(max(hudReserve, 0), area.height)
        return CGRect(x: area.minX, y: area.minY + reserve, width: area.width, height: area.height - reserve)
    }

    /// The band at the top of `layout`'s window between where MAP and ≡
    /// stand by default, less the clearance the Settings editor's pill
    /// keeps from each (`TouchLayoutEditorToolbar.clearance`).
    static func band(in layout: TouchOverlayLayout) -> ClosedRange<CGFloat> {
        let left = layout.defaultFrame(for: .automap).maxX + TouchLayoutEditorToolbar.clearance
        let right = layout.defaultFrame(for: .menu).minX - TouchLayoutEditorToolbar.clearance
        return right > left ? left...right : left...left
    }

    /// The button's frame: centred in the band, `edgePadding` under the top
    /// of `area`, and no wider than the band however narrow the window.
    static func buttonFrame(in area: CGRect, layout: TouchOverlayLayout) -> CGRect {
        let band = band(in: layout)
        let width = min(buttonSize.width,
                        max(TouchLayoutEditorToolbar.minimumWidth, band.upperBound - band.lowerBound))
        let middle = (band.lowerBound + band.upperBound) / 2
        return CGRect(x: (middle - width / 2).rounded(), y: area.minY + edgePadding,
                      width: width, height: buttonSize.height)
    }

    /// How far round the selected control's square the bar keeps away: the
    /// reach of the handle on its corner, which is as far as anything of
    /// the control's takes a touch.
    static let selectionMargin = TouchLayoutEditorMarks.handleReach

    /// The bar's frame for a bar of `size`: top centre of `area`, where the
    /// button was, unless the square round the selected control comes under
    /// it there. Then it is at the bottom centre, so that it never covers
    /// the thing being moved. `middle` is the band's.
    ///
    /// It is one place or the other, decided from where the control is now
    /// and nothing else: a control dragged up under the bar sends it down,
    /// and one dragged away again brings it back.
    static func barFrame(for size: CGSize, in area: CGRect, middle: CGFloat, selected: CGRect?) -> CGRect {
        let x = min(max((middle - size.width / 2).rounded(), area.minX), max(area.minX, area.maxX - size.width))
        let top = CGRect(x: x, y: area.minY + edgePadding, width: size.width, height: size.height)
        guard let selected,
              selected.insetBy(dx: -selectionMargin, dy: -selectionMargin).intersects(top) else { return top }
        return CGRect(x: x, y: area.maxY - edgePadding - size.height, width: size.width, height: size.height)
    }
}
