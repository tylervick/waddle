import SwiftUI
import UIKit

/// Everything the layout editor is coloured and shaped with: the marks the
/// canvas draws, and the one dark surface the toolbar, the chip and the
/// menus are cut from. One place, so the editor can be restyled without
/// looking for a colour in its views.
enum TouchLayoutEditorStyle {
    // MARK: On the canvas

    /// The four corners round the selected control: white, with an edge
    /// of black so that they show on a bright scene. Nothing yellow means
    /// "selected" (issue #746): yellow is the guide's.
    static let corner = UIColor.white
    static let cornerEdge = UIColor.black.withAlphaComponent(0.7)
    /// The corners of a control the selected one lies over.
    static let overlappedRing = UIColor.systemRed
    /// The handle on the corners, and the arrow on it.
    static let handle = UIColor.white
    static let handleArrow = UIColor(white: 0x22 / 255.0, alpha: 1)
    /// The dashed square at a resized control's default size, and the one
    /// where a dragged control was when the drag began.
    static let defaultSizeSquare = UIColor.white.withAlphaComponent(0.55)
    static let startSquare = UIColor.white.withAlphaComponent(0.5)
    static let dashes: [NSNumber] = [5, 4]

    /// The line a dragged control has been pulled onto: Doom's own yellow,
    /// `FFFF73`, with a hair of black each side.
    static let guide = UIColor(red: 1, green: 1, blue: 0x73 / 255.0, alpha: 1)
    static let guideEdge = UIColor.black.withAlphaComponent(0.6)

    // MARK: Behind the controls

    /// How much of the game still behind the controls is taken away, so
    /// that it reads as a picture to place things on and not as the game.
    static let backdropDim: CGFloat = 0.4

    // MARK: Over the canvas

    /// Solid: anything behind it, a label or the game, would read through it.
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
