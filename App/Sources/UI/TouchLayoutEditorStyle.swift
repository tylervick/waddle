import SwiftUI
import UIKit

/// Everything the layout editor is coloured and shaped with: the rings the
/// canvas draws, and the one dark surface the toolbar, the card and the
/// menus are cut from. One place, so the editor can be restyled without
/// looking for a colour in its views.
enum TouchLayoutEditorStyle {
    // MARK: On the canvas

    /// An untouched control's ring. The editor's alone: in play a control
    /// has no ring until it is held.
    static let ring = UIColor.white.withAlphaComponent(0.35)
    static let selectedRing = UIColor.systemYellow
    /// A control the selected one lies over.
    static let overlappedRing = UIColor.systemRed
    /// The dashed ring at a resized control's default size.
    static let ghostRing = UIColor.white.withAlphaComponent(0.45)
    static let ghostDashes: [NSNumber] = [5, 4]

    /// The line a dragged control has been pulled onto, and the dashed
    /// ring where it was when the drag began.
    static let guide = UIColor.systemYellow
    static let startRing = UIColor.white.withAlphaComponent(0.45)
    /// The label naming what a dragged control lines up with: the editor's
    /// one surface, in UIKit.
    static let snapLabelSurface = UIColor(red: 0.173, green: 0.173, blue: 0.184, alpha: 1)
    static let snapLabelText = UIColor.white

    // MARK: Behind the controls

    /// How much of the game still behind the controls is taken away, so
    /// that it reads as a picture to place things on and not as the game.
    static let backdropDim: CGFloat = 0.4
    /// The outline of the stick's and the view's touch areas, and their
    /// labels.
    static let touchAreaStroke = UIColor.white.withAlphaComponent(0.22)
    static let touchAreaText = UIColor.white.withAlphaComponent(0.75)
    static let touchAreaDashes: [NSNumber] = [6, 5]

    // MARK: Over the canvas

    /// Solid: anything behind a card, a label or the game, would read through it.
    static let surface = Color(red: 0.173, green: 0.173, blue: 0.184)
    static let surfaceEdge = Color.white.opacity(0.10)
    static let shadow = Color.black.opacity(0.5)
    static let cornerRadius: CGFloat = 22
    static let text = Color.white
    static let secondaryText = Color.white.opacity(0.68)
    static let warning = Color(red: 1, green: 0.45, blue: 0.42)
    static let separator = Color.white.opacity(0.18)
}

extension View {
    /// The editor's one surface behind a piece of its chrome.
    func touchLayoutEditorSurface(in shape: some InsettableShape) -> some View {
        background(TouchLayoutEditorStyle.surface, in: shape)
            .overlay(shape.strokeBorder(TouchLayoutEditorStyle.surfaceEdge, lineWidth: 1))
            .shadow(color: TouchLayoutEditorStyle.shadow, radius: 12, y: 6)
    }
}
