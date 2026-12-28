# A session that starts in a level draws its first frame before the overlay lays out

Found on 2026-12-27, after the owner reported of the map outside the picture
(#765) "the map jumps around after initially loading the game". The check is
`MapStripScreenTests` (UI): the engine's readout `inpicture=` must be 0 after
a session in a window with a strip. This file covers what that does not say.

## What happens

The engine owns the main thread and UIKit gets a turn only when the engine
pumps the run loop, once a frame. `OverlayPresenter` installs the overlay
from a timer, so in one of those turns, and the overlay's first
`layoutSubviews` and first quarter-second poll come in a later one.

A session that goes through the title screen has had hundreds of turns
before a level is drawn. One that goes straight into a level (Continue, a
suspend save, `WADDLE_TEST_WARP`) has not: the level's first frame is drawn
with the overlay not yet laid out, and often not yet installed. The screen
wipe then runs inside `D_Display` for over a second with no pump at all,
holding that frame on screen.

So anything the overlay tells the engine from its layout (where the map
goes, how far in the minimap must start) is unknown for that frame, and the
frame is on screen for a long time. With #765 the frame had the minimap in
the picture's corner; after the melt MAP went to lie over it, and a quarter
second later the map moved to the strip and MAP went back.

## What to do

- A thing the engine draws on the app's say-so needs a third state, "not
  told yet", in which it draws nothing; `WoofIOS_MinimapWaits` is the
  pattern. The session start resets it, because the value left by the last
  session's overlay is for a window that may have changed.
- Give the wait an end that does not depend on the overlay existing.
- Tell the engine from the overlay's first layout, and force that layout
  where the overlay is installed (`view.layoutIfNeeded()` in `tryInstall`).
- The UI tests all start with the warp, so they see this path and the
  owner's New Game path is the one they do not. Both are worth a look by
  hand.
