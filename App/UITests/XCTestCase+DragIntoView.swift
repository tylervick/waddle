import XCTest

extension XCTestCase {
    /// Brings a row of `list` to where a tap lands on it, by slow drags only.
    ///
    /// `scrollTo` flicks, and a flick has no stopping place of its own. At
    /// the largest text size on a phone the Settings list ends three rows
    /// below Hidden Games, so a flick that reaches the list's end leaves
    /// that row with its upper half behind the sheet's navigation bar. The
    /// bar is drawn over the list, so the row is inside the window and
    /// "hittable"; the tap went to the bar, which scrolled the list back to
    /// its top (run 52067405440,
    /// docs/learnings/a-row-flicked-under-the-navigation-bar-takes-the-tap-for-the-bar.md).
    ///
    /// So here a row under a navigation bar is not on screen, a row that
    /// is not built yet is approached half a list at a time, and a row in
    /// the tree is dragged the distance it is short by, in either
    /// direction. Each drag ends in a hold, so nothing coasts.
    ///
    /// `list` is found by its own identifier, never by a row it holds
    /// (docs/learnings/lazy-form-hides-rows-from-uitests.md).
    @MainActor
    func dragIntoView(_ row: XCUIElement, in app: XCUIApplication, dragging list: XCUIElement,
                      maxDrags: Int = 30, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(list.waitForExistence(timeout: 5), "\(list) never appeared", file: file, line: line)
        var drags = 0
        while drags < maxDrags {
            let window = app.windows.firstMatch.frame
            let area = list.frame.intersection(window)
            let step = area.height * 0.5
            guard let distance = distanceShort(row, in: app, window: window) else {
                drag(app, in: area, by: step)
                drags += 1
                continue
            }
            if distance == 0 { break }
            drag(app, in: area, by: max(-step, min(step, distance)))
            drags += 1
        }
        XCTAssertEqual(distanceShort(row, in: app, window: app.windows.firstMatch.frame), 0,
                       "\(row) never came into view", file: file, line: line)
    }

    /// How far `row` is from being wholly between the navigation bar over it
    /// and the window's bottom edge: 0 when it is there, positive when the
    /// content has to move up, nil when the row is not in the tree.
    @MainActor
    private func distanceShort(_ row: XCUIElement, in app: XCUIApplication, window: CGRect) -> CGFloat? {
        guard row.exists else { return nil }
        let frame = row.frame
        // The bars over the row's own columns: on an iPad the shelf's bar is
        // beside the panel, not over it.
        let top = app.navigationBars.allElementsBoundByIndex.map { $0.frame }
            .filter { $0.minX < frame.maxX && $0.maxX > frame.minX && $0.maxY < window.midY }
            .map { $0.maxY }.max() ?? window.minY
        let margin: CGFloat = 12
        // A row taller than the space is placed by its top.
        if frame.minY < top { return frame.minY - top - margin }
        if frame.maxY > window.maxY && frame.height <= window.maxY - top - 2 * margin {
            return frame.maxY - window.maxY + margin
        }
        return 0
    }

    /// Moves what is under the middle of `area` by `distance` points, up
    /// when positive. A scroll view follows a touch only after its first ten
    /// points, which the drag adds.
    @MainActor
    private func drag(_ app: XCUIApplication, in area: CGRect, by distance: CGFloat) {
        let travel = (abs(distance) + 10) * (distance < 0 ? -1 : 1)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: area.midX, dy: area.midY + travel / 2))
        let to = origin.withOffset(CGVector(dx: area.midX, dy: area.midY - travel / 2))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
    }
}
