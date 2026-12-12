import SwiftUI
import XCTest
@testable import Waddle

/// `ForegroundReturn`: what `WaddleApp` does when the app comes back from
/// the background hangs on it (issue #622).
final class ForegroundReturnTests: XCTestCase {
    private func returns(_ phases: [ScenePhase]) -> [Bool] {
        var tracker = ForegroundReturn()
        return phases.map { tracker.isReturn(to: $0) }
    }

    /// The phases a home-button press and a return go through, as the
    /// breadcrumb log records them. The old rule (`.background` straight to
    /// `.active`) matched none of these changes.
    func testAReturnThroughInactiveIsAReturn() {
        XCTAssertEqual(returns([.active, .inactive, .background, .inactive, .active]),
                       [false, false, false, false, true])
    }

    func testAReturnStraightFromTheBackgroundIsAReturn() {
        XCTAssertEqual(returns([.active, .background, .active]), [false, false, true])
    }

    /// Control Centre, a system alert, the app switcher opened and closed:
    /// the app never left the screen.
    func testInactiveAndBackIsNotAReturn() {
        XCTAssertEqual(returns([.active, .inactive, .active]), [false, false, false])
    }

    /// One return is reported once, and the next trip out is another.
    func testEachReturnIsReportedOnce() {
        XCTAssertEqual(returns([.background, .inactive, .active, .inactive, .active,
                                .inactive, .background, .inactive, .active]),
                       [false, false, true, false, false, false, false, false, true])
    }

    /// A launch is not a return: the launch pass covers it.
    func testALaunchIsNotAReturn() {
        XCTAssertEqual(returns([.inactive, .active]), [false, false])
    }
}
