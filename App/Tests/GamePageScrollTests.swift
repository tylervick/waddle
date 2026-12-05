import SwiftUI
import XCTest
@testable import Waddle

/// The game page's art keeps one size while the page scrolls (issue #624).
///
/// On a closed iPhone Duo the bar over the page compacts as the page scrolls
/// under it, so the form's safe area grows with every frame of a scroll:
/// 562 pt at the top, 591 pt and more 30 pt down (iOS 27.1, logged in the
/// app). The page sized its art from that height, so the art grew out of its
/// floor as the page moved and the rows under it jumped.
///
/// A hosted window has no such bar, so the test makes one: an extra top safe
/// area of `barCompaction` at the top that shrinks point for point as the
/// page scrolls, which is what the Duo's bar does to the form. The window is
/// the closed Duo's width and a height at which the art is capped by the
/// viewport and off its floor, so it would move with the viewport.
@MainActor
final class GamePageScrollTests: XCTestCase {
    private let windowWidth: CGFloat = 466
    private let windowSize = CGSize(width: 466, height: 780)
    private let barCompaction: CGFloat = 30

    /// The stand-in for the Duo's bar: how much of the page's top it covers.
    @Observable final class Bar {
        var top: CGFloat = 0
    }

    private struct Hosted {
        let window: UIWindow
        let bar: Bar
        let scrollView: UIScrollView
    }

    private var frames: [String: CGRect] = [:]
    private var measured: GamePageMeasurements?
    private var seededGameIDs: [UUID] = []

    override func tearDown() async throws {
        for id in seededGameIDs {
            try? FileManager.default.removeItem(at: LibraryService.savesDirectory(forGameID: id))
        }
        seededGameIDs = []
    }

    private func settle(_ window: UIWindow) {
        for _ in 0..<10 {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func host(size: CGSize) throws -> Hosted {
        let fixture = ShelfPreviewFixture.continueHero()
        let game = try XCTUnwrap(try fixture.library.shelfGames().first)
        seededGameIDs.append(game.id)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let bar = Bar()
        bar.top = barCompaction
        let controller = UIHostingController(rootView: NavigationStack {
            BarredPage(bar: bar) {
                GamePageView(game: game, library: fixture.library,
                             onPlay: { _, _ in }, onChanged: {}, onClose: {})
            }
        }
        .environment(\.gamePageMeasurementsReport) { [weak self] in self?.measured = $0 }
        .environment(\.gamePageActionFrameReport) { [weak self] in self?.frames[$0] = $1 }
        .environment(\.gamePageArtFrameReport) { [weak self] in self?.frames["heroArt"] = $0 })
        window.rootViewController = controller
        window.isHidden = false
        settle(window)
        func scrollViews(_ view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        let scrollView = try XCTUnwrap(scrollViews(window).first, "the page has no scroll view")
        addTeardownBlock { @MainActor in
            window.isHidden = true
            window.rootViewController = nil
        }
        return Hosted(window: window, bar: bar, scrollView: scrollView)
    }

    /// Scrolls `distance` below the page's top, compacting the bar as the
    /// Duo's does, and returns where the art and Continue were drawn, and the
    /// offset they were drawn at.
    private func scroll(_ page: Hosted, to distance: CGFloat) throws
        -> (art: CGRect, button: CGRect, offset: CGFloat) {
        page.scrollView.contentOffset.y = distance - page.scrollView.adjustedContentInset.top
        page.bar.top = max(0, barCompaction - distance)
        settle(page.window)
        let art = try XCTUnwrap(frames["heroArt"], "the art was never drawn")
        let button = try XCTUnwrap(frames["continueButton"], "Continue was never drawn")
        return (art, button, page.scrollView.contentOffset.y)
    }

    /// A page hosted in a window of the closed Duo's width, at the first
    /// height where the art is capped by the viewport and off its floor, by
    /// more than the bar compacts either way, so a height read off the
    /// scrolled form would move it. Searched rather than written down: what
    /// the test window takes off the page differs by device (a closed Duo's
    /// status column, an iPad's bars), and at one fixed height the art was
    /// capped on one CI leg and not on another.
    private func pageWhereTheArtIsCapped() throws -> (page: Hosted, rest: (art: CGRect, button: CGRect, offset: CGFloat)) {
        for height in stride(from: CGFloat(600), through: 1100, by: 20) {
            let page = try host(size: CGSize(width: windowWidth, height: height))
            let rest = try scroll(page, to: 0)
            let natural = PlayableDetailLayout.artHeight(contentWidth: try XCTUnwrap(measured).artContentWidth,
                                                         viewportHeight: .infinity)
            if rest.art.height > PlayableDetailLayout.minimumArtHeight + barCompaction,
               rest.art.height < natural - barCompaction {
                return (page, rest)
            }
            page.window.isHidden = true
            page.window.rootViewController = nil
        }
        // A failure, not a skip: a test that cannot see the art move proves nothing.
        return (try XCTUnwrap(nil as Hosted?, "no window from 600 to 1100 pt caps the art off its floor here"),
                (.zero, .zero, 0))
    }

    func testTheArtKeepsItsSizeAndTheRowsTheirPlaceWhileThePageScrolls() throws {
        let (page, rest) = try pageWhereTheArtIsCapped()

        for distance: CGFloat in [5, 10, 20, 30, 45, 80, 30, 10] {
            let now = try scroll(page, to: distance)
            XCTAssertEqual(now.art.width, rest.art.width, accuracy: 0.5,
                           "the art's width changed \(distance) pt down")
            XCTAssertEqual(now.art.height, rest.art.height, accuracy: 0.5,
                           "the art's height changed \(distance) pt down: \(rest.art.height) at the top, \(now.art.height) here")
            XCTAssertEqual(now.button.minY - now.art.minY, rest.button.minY - rest.art.minY, accuracy: 0.5,
                           "Continue moved against the art \(distance) pt down")
            XCTAssertEqual(now.art.minY + now.offset, rest.art.minY + rest.offset, accuracy: 0.5,
                           "the art did not move with the scroll \(distance) pt down")
        }

        let back = try scroll(page, to: 0)
        XCTAssertEqual(back.art.height, rest.art.height, accuracy: 0.5, "back at the top, the art is another size")
        XCTAssertEqual(back.art.minY, rest.art.minY, accuracy: 0.5, "back at the top, the art is elsewhere")
    }

    /// The hold is on scrolling, not on the page: a container that changes
    /// size while the page is scrolled (a turn, a fold, a narrowed window)
    /// is laid out for its new height at once.
    func testAContainerThatChangesSizeWhileScrolledIsMeasuredAgain() throws {
        let page = try host(size: windowSize)
        _ = try scroll(page, to: 0)
        _ = try scroll(page, to: 80)
        let held = try XCTUnwrap(measured).viewportHeight
        page.window.frame.size.height = windowSize.height - 100
        settle(page.window)
        // What the form has now: the scroll view less its safe area.
        let scrollView = page.scrollView
        let form = scrollView.bounds.height - scrollView.adjustedContentInset.top
            - scrollView.adjustedContentInset.bottom
        let after = try XCTUnwrap(measured).viewportHeight
        XCTAssertNotEqual(after, held, accuracy: 0.5, "the page kept the old window's height after the window changed size")
        XCTAssertEqual(after, form, accuracy: 0.5, "the page did not take the new window's height")
    }

    /// The page under the stand-in bar: a top safe area of `bar.top`.
    struct BarredPage<Content: View>: View {
        let bar: Bar
        @ViewBuilder let content: Content

        var body: some View {
            content.safeAreaPadding(.top, bar.top)
        }
    }
}
