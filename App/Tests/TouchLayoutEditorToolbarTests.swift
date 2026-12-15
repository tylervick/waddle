import SwiftUI
import XCTest
@testable import Waddle

/// The layout editor's pill: close, undo, redo, layouts and Done, in one
/// row in the band between MAP and MENU at every text size (issues #422 and
/// #676). Measured as SwiftUI lays it out, in a hosting controller, with
/// the text size set in the environment.
@MainActor
final class TouchLayoutEditorToolbarTests: XCTestCase {
    private func fitted(_ size: DynamicTypeSize, offered width: CGFloat = 2000, canUndo: Bool = true) -> CGSize {
        TouchLayoutEditorWindows.fitted(
            TouchLayoutEditorToolbar(canUndo: canUndo, canRedo: canUndo, layoutsSymbol: "rectangle.split.2x1",
                                     close: {}, done: {}),
            size, offered: CGSize(width: width, height: 2000))
    }

    /// The narrowest band there is: a 360 pt phone held upright.
    private var narrowestBand: CGFloat {
        TouchLayoutEditorToolbar.availableWidth(in: CGSize(width: 360, height: 690))
    }

    /// One row, no taller than a bar, and never wider than the band: not on
    /// the windows the editor is shown in, and not on a 360 pt phone.
    func testThePillIsOneRowInsideTheBandAtEveryTextSize() {
        for size in DynamicTypeSize.allCases {
            let pill = fitted(size)
            XCTAssertEqual(pill.height, TouchLayoutEditorToolbar.height, accuracy: 0.5, "\(size)")
            XCTAssertLessThanOrEqual(pill.width, narrowestBand + 0.5, "\(size) on a 360 pt phone")
            for window in TouchLayoutEditorWindows.all {
                let band = TouchLayoutEditorToolbar.availableWidth(in: window.space.size)
                XCTAssertLessThanOrEqual(pill.width, band + 0.5, "\(size), \(window.name)")
            }
        }
    }

    /// The text grows to `largestText` and stops there, as a system bar's
    /// does, and is large on a long press after that.
    func testThePillGrowsWithTheTextUpToItsLargest() {
        XCTAssertGreaterThan(fitted(TouchLayoutEditorToolbar.largestText).width, fitted(.xSmall).width)
        XCTAssertEqual(fitted(.accessibility5), fitted(TouchLayoutEditorToolbar.largestText))
    }

    /// It is one size whether or not there is anything to undo, so nothing
    /// in it moves from under a finger.
    func testThePillIsOneSizeWhateverItOffers() {
        XCTAssertEqual(fitted(.large, canUndo: true), fitted(.large, canUndo: false))
    }

    /// The symbol is the window on screen.
    func testTheLayoutsSymbolIsTheWindowOnScreen() {
        for window in TouchLayoutEditorWindows.all {
            let symbol = TouchLayoutEditorView.symbol(for: window.size, hasHinge: window.hasHinge)
            let expected = window.name.hasPrefix("open Duo") ? "rectangle.split.2x1"
                : window.shape == .upright ? "rectangle.portrait" : "rectangle"
            XCTAssertEqual(symbol, expected, window.name)
            XCTAssertNotNil(UIImage(systemName: symbol), symbol)
        }
    }
}
