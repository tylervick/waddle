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

Put the trait where the rows are: `.waddleRowSurface()` on each `Section`, and
on any row a list holds outside one. A row's own `.listRowBackground(Color.clear)`,
such as the game page's hero, is then the only thing that clears it.

`MenuRowsTests` reads a row's pixels from a screenshot of the real app. On an
iPhone in CI it sees the sheet's grey; only an iPad run sees the glass. A
hosted unit test does not reach either: the sheet and the inspector are what
decide the fill.
