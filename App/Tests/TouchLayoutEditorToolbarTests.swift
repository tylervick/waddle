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

    /// However small the window, the band offered is at least
    /// `minimumWidth`, as it was on `main` before the pill (review of pull
    /// request 703): the feedback banner measures itself against it.
    func testTheBandIsNeverNarrowerThanItsMinimum() {
        for size in [CGSize(width: 100, height: 200), CGSize(width: 200, height: 100), .zero] {
            XCTAssertEqual(TouchLayoutEditorToolbar.availableWidth(in: size), TouchLayoutEditorToolbar.minimumWidth,
                           "\(size)")
        }
        XCTAssertGreaterThan(narrowestBand, TouchLayoutEditorToolbar.minimumWidth, "a real phone is not at the floor")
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

    /// The pill and the hint under it never cover a control at its default
    /// place: in every window and at every text size. This is
    /// what `testTheChromeNeverCoversAButtonAtItsDefaultPlace` held for the
    /// toolbar and column the pill replaced (review of pull request 703).
    func testThePillAndHintNeverCoverAControlAtItsDefaultPlace() {
        for window in TouchLayoutEditorWindows.all {
            let space = window.space
            let layout = space.layout()
            for size in DynamicTypeSize.allCases {
                let pill = fitted(size, offered: space.size.width)
                let pillRect = CGRect(x: (space.size.width - pill.width) / 2, y: TouchLayoutEditorToolbar.topPadding,
                                      width: pill.width, height: pill.height)
                let hint = TouchLayoutEditorWindows.fitted(TouchLayoutEditorView.hintView, size,
                                                           offered: CGSize(width: space.size.width, height: 2000))
                let hintRect = CGRect(x: (space.size.width - hint.width) / 2,
                                      y: pillRect.maxY + TouchLayoutEditorView.hintSpacing,
                                      width: hint.width, height: hint.height)
                // With a control selected the hint is not there, and the
                // pill is where it was: checking both covers both.
                for control in TouchOverlayControl.allCases {
                    let frame = space.frame(for: control, in: layout)
                    for (name, part) in [("pill", pillRect), ("hint", hintRect)] {
                        XCTAssertFalse(part.intersects(frame), "\(window.name), \(size): the \(name) at \(part) "
                                       + "covers \(control.rawValue) at \(frame)")
                    }
                }
            }
        }
    }
}
