# `listRowBackground` on a `List` reaches some rows and not others

Measured 2026-12-22 on an iPhone 18 Pro and an iPad Pro 13-inch (M4), both
iOS 27.0, building #710 and #711. The check is
`App/UITests/MenuRowsTests.swift`; this file is what it does not say.

`listRowBackground` is a trait of the row. `waddleScrollSurface()` used to put
it on the `List` itself, and that looked as if it worked: the rows were dark
and nothing showed behind them. With the same modifier there, a row's pixels
came out:

| Where | What filled the row |
|---|---|
| iPhone, the game page pushed onto the shelf | `AppSurface`, (30, 30, 33): the trait arrived |
| iPhone, Settings in its sheet | the system's own grey, (44, 44, 46) |
| iPad, Settings and the game page in the panel (the inspector) | the system's glass, with the wall behind it showing through the row's text |

On a flat background the glass is hard to see, so this went unnoticed until
the menus stood on the wall. Over the bricks it was plain in the panel's
"Weapon Selector" and "Hide from Shelf" rows, and an open iPhone Duo draws the
same panel.

Put the trait where the rows are. `.waddleRowSurface()` on a `Section` reaches
its rows in every host, but **not on a section whose rows come and go**: on the
iOS 27.2 simulator, deleting a Files row by its swipe crashed the app in
`-[UICollectionView _Bug_Detected_In_Client_Of_UICollectionView_Invalid_Number_Of_Items_In_Section:]`,
from SwiftUI's `UICollectionViewListCoordinatorBase.performUpdates`.
`FilesScreenTests.testDeletingFreedoomWithASaveAsksFirstAndTheTileOffersItBack`
failed 7 of 9 runs with the trait on the section, and passed 12 of 12 with it on
each row inside the `ForEach` (and 6 of 6 with no trait at all). On iOS 27.0 it
passed with the trait on the section, so a local run on 27.0 does not catch it;
CI's UI tests run on 27.2. So: on the rows of a `ForEach` that has `onDelete` or
`onMove`, on an empty state that gives way to rows, and on a row outside a
section; on the section only where its rows are fixed while it is shown. A row's
own `.listRowBackground(Color.clear)`, such as the game page's hero, is then the
only thing that clears it.

`MenuRowsTests` reads a row's pixels from a screenshot of the real app. On an
iPhone in CI it sees the sheet's grey; only an iPad run sees the glass. A
hosted unit test does not reach either: the sheet and the inspector are what
decide the fill.
