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

## The fix

The page takes the height only at the top of its scroll
(`onScrollGeometryChange`), or when the container itself changes size (the
form's size plus its safe-area insets, which the bar's compaction does not
change: a turn, a fold, a narrowed window). Back at the top it takes what the
form measures there. `GamePageScrollTests` stands a SwiftUI
`safeAreaPadding` in for the bar; `additionalSafeAreaInsets` on the hosting
controller did not reach the form's geometry in a test host and proved
nothing. Pick a window where the art is capped and off its floor, or nothing
can move and the test passes on the bug.

`closed-duo-before-after.webp` (in `assets/game-page-scroll-2026-12-05/`):
`main` above, the fix below, at rest and after one, two and three 40 pt drags.

## How it hid

A unit-test host has no such bar, so the page measured one height at every
offset there. The jump showed only in the launched app, on the one device
whose bar compacts, and a UI-test probe that read frames after each drag
found it where a recording of flicks on a phone had not.
