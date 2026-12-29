import XCTest

extension XCTestCase {
    /// Opens a list row's swipe actions by a slow drag held at its end, where
    /// `swipeLeft()` flicks.
    ///
    /// A flick is over in 0.2 s, and a list starts following a touch only
    /// once the system has said the touch is not one of its own gestures.
    /// That word normally comes within 30 ms of the touch going down. On a
    /// starved simulator it came 307 ms after, 100 ms after the finger had
    /// lifted: the row never moved, and the test failed with "revealed no
    /// Delete action" on an app that had done nothing wrong (run 52467464424,
    /// docs/learnings/a-flick-can-end-before-the-system-lets-the-app-see-it.md).
    ///
    /// A drag this slow is still on its way when a late answer arrives, and
    /// the row opens by where the finger is held, not by how fast it left.
    /// It covers 40% of the row from the row's own frame: enough to leave
    /// the actions open on a phone and in an iPad's column, and short of the
    /// full swipe that would delete without the button.
    @MainActor
    func dragSwipeActionsOpen(on row: XCUIElement) {
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
    }
}
