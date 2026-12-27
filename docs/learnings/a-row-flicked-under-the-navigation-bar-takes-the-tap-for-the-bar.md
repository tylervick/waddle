# A row flicked under the navigation bar is "hittable", and its tap goes to the bar

`scrollTo` used to call a row on screen when it existed, was hittable and lay
inside the window, and to flick (`swipeUp`) until it was. A flick has no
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
it past. #755's Map section made the list longer and the third flick common.

The failure's screen recording is what shows it. The hierarchy captured at the
failure has the list back at its top and reads as "the tap did nothing".

`scrollTo` now treats a row under a navigation bar as not on screen, and
brings a row that is in the tree and within reach to its place with a slow
drag of the distance it is short by, held at the end so nothing coasts. A row
further off, or not built yet, is still flicked towards.
