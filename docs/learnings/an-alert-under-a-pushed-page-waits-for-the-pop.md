# An alert on a view under a pushed page waits until the page is popped

`.alert` attached to a `NavigationStack`'s root view is not presented while a
destination is pushed over that view. The state is set, nothing appears, and
the alert comes up when the player goes back, detached from the tap that
caused it.

The shelf's engine-error alert had always hung on the shelf alone. So Play on
a game's pushed page, for a game with a missing file, did nothing visible,
and "A file in this game is missing from the library." appeared on the
return to the shelf (confirmed by #505's second review; it predates that
pull request). The Get Freedoom offer was first built the same way and its
UI test caught it at once: Play on the page "did not offer the download".

Hang the alert in both places, each active only in its own case, off the
same state: `ShelfView.engineErrorAlert(whilePagePushed:)` and
`freedoomOfferAlert(whilePagePushed:)` are attached to the shelf and to the
`navigationDestination`'s content, and each binding reads as nil unless
`pageGame != nil` matches its side. Where the page is a column beside the
shelf (iPad, an open iPhone Duo), nothing is pushed and the shelf's alert is
the one that shows.

The checks: `PlayTabTests.testPlayOnAGamesPageSaysAFileIsMissingOnThePage`
and route 3 of `testAFreedoomGameWithoutItsFileOffersTheDownloadOnEveryLaunchRoute`.

**Provenance:** issue #505, pull request #565, 2026-11-29.
