import SwiftUI
import XCTest
@testable import Waddle

/// The layouts menu: which windows it shows for a device, what it calls
/// them, and that it fits (issue #677).
@MainActor
final class TouchLayoutEditorLayoutsMenuTests: XCTestCase {
    private func windows(_ window: TouchLayoutEditorWindows.Window) -> [TouchLayoutWindow] {
        TouchLayoutWindow.all(shape: window.shape, size: window.size, insets: window.insets, hasHinge: window.hasHinge)
    }

    /// A phone and an iPad have two, a Duo three, and the one marked is the
    /// one on screen, drawn at the window's own size.
    func testTheWindowsAreTheOnesTheDeviceHas() {
        for window in TouchLayoutEditorWindows.all {
            let shown = windows(window)
            XCTAssertEqual(shown.map(\.shape), window.hasHinge ? [.upright, .sideways, .tabletop] : [.upright, .sideways],
                           window.name)
            let here = shown.filter(\.isOnScreen)
            XCTAssertEqual(here.map(\.shape), [window.shape], window.name)
            XCTAssertEqual(here.first?.size, window.size, window.name)
            for other in shown where other.split == nil {
                XCTAssertEqual(TouchLayoutShape(windowSize: other.size), other.shape,
                               "\(window.name): the picture of \(other.name) is of another shape's window")
            }
        }
        let tabletop = windows(TouchLayoutEditorWindows.duo[0])[2]
        XCTAssertNotNil(tabletop.split, "Tabletop is drawn flat")
    }

    /// Named as a player holds them. A Duo turned is said to be: there the
    /// layout on screen is the one the other pose uses held the usual way.
    func testTheWindowsAreNamedForTheDeviceAndThePose() {
        let names = Dictionary(uniqueKeysWithValues: TouchLayoutEditorWindows.all.map {
            ($0.name, windows($0).map { ($0.isOnScreen ? "*" : "") + $0.name })
        })
        XCTAssertEqual(names["iPhone 18 Pro upright"], ["*Portrait", "Landscape"])
        XCTAssertEqual(names["iPhone 18 Pro sideways"], ["Portrait", "*Landscape"])
        XCTAssertEqual(names["closed Duo"], ["*Closed", "Open", "Tabletop"])
        XCTAssertEqual(names["open Duo"], ["Closed", "*Open", "Tabletop"])
        XCTAssertEqual(names["closed Duo, turned"], ["Closed", "*Closed, turned", "Tabletop"])
        XCTAssertEqual(names["open Duo, turned"], ["*Open, turned", "Open", "Tabletop"])
    }

    /// The menu is whole under the pill at every text size, kept the same
    /// and kept apart: no taller than the room there is.
    func testTheMenuFitsUnderThePillAtEveryTextSize() {
        for apart in [false, true] {
            let draft = TouchLayoutEditorDraft()
            if apart { draft.keepApart() }
            for window in TouchLayoutEditorWindows.all {
                draft.hasHinge = window.hasHinge
                draft.shape = window.shape
                let room = window.space.size.height - TouchLayoutEditorToolbar.topPadding
                    - TouchLayoutEditorToolbar.height - 16
                for size in DynamicTypeSize.allCases {
                    let menu = TouchLayoutEditorWindows.fitted(
                        TouchLayoutEditorLayoutsMenu(draft: draft, windows: windows(window)), size,
                        offered: CGSize(width: window.space.size.width, height: room))
                    XCTAssertLessThanOrEqual(menu.height, room + 0.5, "\(window.name), \(size), apart \(apart)")
                    XCTAssertLessThanOrEqual(menu.width, window.space.size.width, "\(window.name), \(size)")
                }
            }
        }
    }

    func testTheQuestionSaysWhichArrangementWins() {
        XCTAssertEqual(TouchLayoutEditorLayoutsMenu.shareMessage(here: "Open", others: ["Closed", "Tabletop"]),
                       "Open, the one on screen, replaces Closed and Tabletop. Undo puts them back.")
    }
}
