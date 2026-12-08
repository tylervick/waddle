# A safe area can change with the scroll, so a height read from it is a scroll position

Found 2026-12-05 for issue #624. On a closed iPhone Duo (iOS 27.1 simulator)
the game page's hero art grew from its 96 pt floor to about 146 pt as the
page was scrolled, and the rows under it moved against the finger: a 40 pt
drag moved the title 30 pt up, the next 19 pt *down*.

## What it was

`GamePageView` read `viewportHeight` with `onGeometryChange` on its `Form`:
`proxy.size.height`, the form inside its safe area. That is right at rest
(`geometry-proxy-size-already-excludes-safe-area.md`). But on the closed Duo
the bar over the page compacts as the page scrolls under it, and the safe
area follows the bar frame by frame. Logged in the app:

```
form size (350.0, 562.0)    at the top
form size (350.0, 563.0)
...                         one reading per frame of the scroll
form size (350.0, 591.3)
form size (350.0, 562.0)    back at the top
```

The art's height is `min(natural, max(viewport - caption - 300, 96))`, so
wherever the cap binds, every point the bar gave up was a point of art.

Not seen on an iPhone 18 Pro (27.0) or 17 Pro (26.3), portrait or landscape,
on an 18 Pro Max's inspector sheet, or in an iPad's column: their bars do not
move the form's safe area, and the same probe measured a constant height.
Do not assume that holds on the next OS.

## What it is: iOS 27's bar minimization

The bar is minimizing (`UIBarMinimization`, new in iOS 27; SwiftUI's
`toolbarMinimizationBehavior`). Its `safeAreaAdjustment` defaults to
`automatic`, and on the closed Duo that moved the safe area with the bar.
An iPhone 18 Pro does the same once its bar is made to minimize
(`toolbarMinimizationBehavior(.onScrollDown)`): with the fix taken out the
page's height went 724, 724.33, 725 … 732 pt under 25 pt drags.

## The fix: take the dependency away, not sample around it

`toolbarMinimizationSafeAreaAdjustment(.disabled, for: .navigationBar)`
(`barMinimizationKeepsTheSafeArea()` in `App/Sources/UI/BarMinimization.swift`)
on the page and on the shelf, whose hero is budgeted from the same height
and which followed the bar the same way (562 to 564.67 pt under one slow
drag, a full shelf on the closed Duo). The bar still minimizes; the safe area
stays where it is at rest, so the height the art is sized from is the same
at every offset. Logged on the closed Duo with it: the page measured 562 pt
once and never again, and each slow drag moved the title 5 pt, the first
one too.

**Do not hold the height while scrolled instead.** The first version of the
fix did: it took the height only with the page at its top
(`onScrollGeometryChange`, offset plus top inset over 0.5 pt) or when the
container changed size. Review of pull request 625 found both gates leak:

- The bar's minimization shrinks the scroll view's top content inset frame
  by frame along with the offset, so offset plus inset stays where the first
  frame left it. A slow drag whose first frame moved 0.33 pt never counted
  as scrolled, and the art grew with the bar (562 → 566.67 pt taken while
  "at the top"; reproduced on a second Duo).
- A container change while scrolled took the minimized-bar height, so the
  art was 30 pt too tall until the page came back to the top, and then
  jumped.

## The checks

- `GamePageScrollTests` reads `navigationBarMinimization.safeAreaAdjustment`
  on the hosted page's and shelf's navigation item. A hosted test cannot
  minimize the bar (a programmatic offset does not; only a drag does), and a
  `safeAreaPadding` stand-in does not move the scroll view's content insets
  the way the real bar does, so it could not see the first leak.
- `GamePageTests.testTheArtKeepsItsSizeWhileTheBarMinimizes` drives the real
  bar on CI's iPhone through the `WADDLE_TEST_MINIMIZE_BAR` seam. It knows
  the bar minimized because the bar's own title text leaves the tree; the
  back button is no sign, since a closed Duo keeps it in the status column.
  It skips, saying why, before iOS 27 (nothing minimizes) and where the page
  opens as the column beside the shelf: there it is not under the stack's
  bar, and in an iPad's portrait column it does not scroll. Its first version
  checked for a back button and failed on the iPad leg that runs after a
  merge, while the pull request's iPhone-only check was green.

`closed-duo-before-after.webp` (in `assets/game-page-scroll-2026-12-05/`):
`main` above, the first version of the fix below, at rest and after one, two
and three 40 pt drags, which were fast enough to get past its gate.

## How it hid

A unit-test host has no such bar, so the page measured one height at every
offset there. The jump showed only in the launched app, on the one device
whose bar compacts, and a UI-test probe that read frames after each drag
found it where a recording of flicks on a phone had not.
