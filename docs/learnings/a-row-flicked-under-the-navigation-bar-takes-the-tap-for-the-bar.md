# A row flicked under the navigation bar is "hittable", and its tap goes to the bar

`scrollTo` calls a row on screen when it exists, is hittable and lies
inside the window, and flicks (`swipeUp`) until it is. A flick has no
stopping place of its own. At the largest text size on a phone the Settings
list ends three rows below Hidden Games, so a flick that reaches the list's
end leaves `hiddenGamesButton` with its upper half behind the sheet's
navigation bar. The bar is drawn over the list, not above it, so the row is
inside the window and `isHittable` says yes. The tap at the row's centre went
to the bar instead, which scrolled the list back to its top, and the test
failed with "Hidden Games screen never appeared" on a Settings list showing
Touch Controls (`HiddenGamesScreenTests.testTheNameSitsAboveRestoreAtAnAccessibilityTextSize`,
run 52067405440; one local run in three on an iPhone 18 Pro, iOS 27.2).

Whether it happens is a matter of how far the second flick travelled: where
it left the row wholly on screen the test passed (main's run 52039523248, two
flicks), and where it left the row hanging off the bottom a third flick threw
it past. #755's Map section made the list longer and the third flick common (the
section left again with the parked minimap, issue #777; the trap did not).

The failure's screen recording is what shows it. The hierarchy captured at the
failure has the list back at its top and reads as "the tap did nothing".

`dragIntoView` (`App/UITests/XCTestCase+DragIntoView.swift`) is for these
lists: a row under a navigation bar is not on screen, and the list is moved by
slow drags held at the end, half a list at a time until the row is built and
then by the distance it is short. The three largest-text-size Settings tests
use it.

It is its own file, and `scrollTo` is as it was, for two reasons found by
trying the other way first (run 52087034790). A slow drag inside `scrollTo`
left a shelf tile at the window's bottom edge where a flick had carried it
well up, and `PlayTabTests.testATilesActionsStayOnItThroughATurnToPortrait`
then measured "the actions cover their tile": its callers lean on where a
flick happens to stop. And a change to `XCTestCase+UIHelpers.swift` selects
nearly every class for the pull request's run (`Scripts/ui-test-selection.sh`),
which on that run was 38 classes against a 150 minute limit and was stopped
for time in its thirty-sixth.
