# "The sheet never opened" usually means the sheet opened and the row is below the fold

A `XCTAssertTrue(app.buttons["x"].waitForExistence(timeout: 5))` that fails
immediately after tapping something that presents a sheet reads as *the sheet
never presented*. That inference is wrong often enough to be worth distrusting
by default.

SwiftUI's `Form` and `List` are lazy collection views, and `LazyVGrid` is a
lazy grid. None of them instantiate rows below the visible bounds, so those
rows are not merely off-screen — they are **absent from the accessibility
hierarchy**, and every XCUITest query for them fails exactly the way a missing
screen does. The failure is indistinguishable from a presentation that never
happened unless you go and look.

**Look before theorising — the evidence is already in the result bundle.** Run
the test with `-resultBundlePath`, then:

```bash
xcrun xcresulttool export attachments --path out.xcresult --output-path ./attach
# manifest.json maps every attachment to its test; the useful one is named
# "App UI hierarchy for <bundle id>"
```

That file is the full element tree *with frames*, captured at the moment of
failure. It settles the question in one read: if the sheet's own navigation bar
and its first rows are in the tree, the sheet presented and the problem is
geometry. The failure message in the plain xcodebuild log carries a shorter
version of the same evidence — the `from input {( ... )}` list is the elements
that *did* match the query's type, so a `detailPlayButton` sitting in that list
while `detailSchemePicker` is missing already tells you the sheet is up.

**Provenance:** issue #169, 2026-08-16. Both failing tests were reported as
"the detail sheet never presented", with a SwiftUI context-menu dismissal race
as the suspected cause. The hierarchy showed `PlayableDetailView` presented and
correct every time: its header art was drawn at the *tile* aspect ratio (3:4),
which at a sheet's full width came out 481 pt tall, so the Controls picker and
the preset Edit button sat below the fold of a lazy `Form` and were never
built. The fix was a height cap (`PlayableDetailLayout`), not a presentation
fix — and `ShelfHeroLayout` already existed, having been written for the same
defect one screen over, where a `LazyVGrid` hid the whole library behind an
oversized hero.

## The same laziness unfinds a list that is found by one of its rows

A scroll container located through a row it holds,
`app.collectionViews.containing(.button, identifier: "touchSchemePicker").firstMatch`,
is found only while that row is built. XCUITest resolves the query again for
every action, so the first swipe works and, once it has scrolled the row out of
the lazy list, the next one fails with `Failed to swipe up CollectionView ...:
No matches found for first query match sequence: Descendants matching type
CollectionView -> Elements containing elements matching type Button with
identifier 'touchSchemePicker'` while the list is on screen and correct.

It hides for a long time, because it takes a second swipe.
`HiddenGamesScreenTests.testTheNameSitsAboveRestoreAtAnAccessibilityTextSize`
reached its row in one swipe on every run until 48721814092 (2026-12-11, the
iPhone's first shard on `main`), where that swipe travelled a little less, left
`hiddenGamesButton` in the tree but hanging off the window's bottom edge, and
`scrollTo` rightly swiped again.

Give the list its own identifier and find it by that:
`app.collectionViews["settingsList"]`, as `gamePage` and `aboutView` already
were. Where a test must find a container by a child, settle the container's
frame once before the first drag and drag by coordinate, as
`DuoLayoutSweepTests.bringIntoView` does.

## A swipe that scrolls the wrong view passes while the row is already built

`scrollTo(row, in: app)` with no `swiping:` swipes the app from the window's
centre. On an iPad Settings is a column at the window's right (x 656 to 1032
of 1032), so that swipe scrolls the shelf beside it and the Settings list never
moves. The call still passed for as long as the row was built without
scrolling: all ten of the loop's swipes went to the shelf, the closing
`waitForExistence` found the row, and `tap()` brought it into view by itself
(job 160867387050, the last green one, shows exactly that).

A row added above is what exposes it. #755 put the Map section (a switch and
its footer) over Music, at the largest text size the lazy list stopped
building `musicButton` and `filesButton`, and
`FilesScreenTests.testARowReadsTheSameAtAnAccessibilityTextSize` and
`MusicSettingsTests.testThePickerAtTheLargestTextSize` failed on the iPad with
"never scrolled into view" (run 52039523248, job 160931511953). The failure's
"App UI hierarchy" attachment showed it in two frames: after ten swipes
`touchSchemePicker` was still at y 179 and the shelf's `playFreedoom1` was at
y -104. The app was right; a swipe inside the column reaches every row.

So a red "never scrolled into view" after a pull request adds a row is first a
question about what the swipe moved. Pass the list: `swiping:
app.collectionViews["settingsList"]`. The same holds for any `scrollTo` with no
`swiping:` made while a side panel is open on an iPad; those that remain pass
only because their rows are built without scrolling.
