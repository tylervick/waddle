import SwiftUI
import XCTest
@testable import Waddle

/// The game page and the shelf tell the navigation bar to leave the safe area
/// where it is when the bar minimizes (issue #624).
///
/// Both lay themselves out from their own height inside the safe area: the
/// page caps its hero art by it, the shelf spends its hero's budget against
/// it. From iOS 27 the bar can minimize as a screen scrolls under it (a
/// closed iPhone Duo's does by itself), and by default the safe area follows
/// it: on the Duo the page's height went 562 pt at rest to 591 pt 30 pt down,
/// one reading per frame, and the art grew with it. An earlier fix held the
/// height while scrolled, and a slow drag and a turn while scrolled both got
/// past it. Disabling the adjustment leaves nothing scrolling can move.
///
/// What decides it is UIKit's `navigationBarMinimization` on the navigation
/// item of the screen on top; this reads that, on the hosted screens. A
/// hosted test cannot make the bar minimize (only a finger's drag does), so
/// `GamePageTests.testTheArtKeepsItsSizeWhileTheBarMinimizes` drives the real
/// bar in a UI test.
@MainActor
final class GamePageScrollTests: XCTestCase {
    private var seededGameIDs: [UUID] = []

    override func tearDown() async throws {
        for id in seededGameIDs {
            try? FileManager.default.removeItem(at: LibraryService.savesDirectory(forGameID: id))
        }
        seededGameIDs = []
    }

    /// The safe-area adjustment on the navigation item of the screen on top
    /// of the hosted navigation stack.
    @available(iOS 27.0, *)
    private func topSafeAreaAdjustment<Content: View>(of content: Content) throws -> UIBarMinimizationSafeAreaAdjustment {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = UIHostingController(rootView: NavigationStack { content })
        window.isHidden = false
        addTeardownBlock { @MainActor in
            window.isHidden = true
            window.rootViewController = nil
        }
        for _ in 0..<20 {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        func navigationControllers(_ controller: UIViewController) -> [UINavigationController] {
            ((controller as? UINavigationController).map { [$0] } ?? [])
                + controller.children.flatMap(navigationControllers)
        }
        let root = try XCTUnwrap(window.rootViewController)
        let stack = try XCTUnwrap(navigationControllers(root).first, "the hosted screen has no navigation controller")
        let top = try XCTUnwrap(stack.topViewController, "the navigation controller shows nothing")
        return top.navigationItem.navigationBarMinimization.safeAreaAdjustment
    }

    func testTheGamePageKeepsItsSafeAreaWhenTheBarMinimizes() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("no bar minimizes before iOS 27") }
        let fixture = ShelfPreviewFixture.continueHero()
        let game = try XCTUnwrap(try fixture.library.shelfGames().first)
        seededGameIDs.append(game.id)
        let adjustment = try topSafeAreaAdjustment(of:
            GamePageView(game: game, library: fixture.library, onPlay: { _, _ in }, onChanged: {}, onClose: {}))
        XCTAssertEqual(adjustment, .disabled,
                       "the game page lets a minimizing bar move its safe area, and with it the art")
    }

    func testTheShelfKeepsItsSafeAreaWhenTheBarMinimizes() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("no bar minimizes before iOS 27") }
        let fixture = ShelfPreviewFixture.continueHero()
        if let played = try fixture.library.recentlyPlayed(limit: 1).first { seededGameIDs.append(played.id) }
        let adjustment = try topSafeAreaAdjustment(of:
            ShelfView(library: fixture.library, importer: fixture.importer,
                      lastExitCode: .constant(nil), panelModel: ShelfPanelModel()))
        XCTAssertEqual(adjustment, .disabled,
                       "the shelf lets a minimizing bar move its safe area, and with it the hero's budget")
    }
}
