# The engine's HUD is placed in picture units, and the touch controls in window points

Found 2026-12-24 while switching on the engine's corner minimap (issue #754).

## Two coordinate systems that never meet

Everything the engine draws over the game (messages, the status bar, the
minimap) is an element of its status bar data,
`Engine/woof/base/all-all/sbardef.json` and `sbhuddef.json`, placed in the
picture's 320 x 200 units. The touch overlay's buttons are placed by
`TouchOverlayLayout` in window points, from the safe area. Neither knows where
the other is, so an engine element can land on a button, under a notch or
against a rounded corner on one device and clear them on the next. Upstream's
minimap (`"x": 2, "y": 1` in a list at y 8) landed on MAP on every wide
window.

## Converting one to the other

For a picture `H` points tall:

- a unit is `H / 200` points down and `H / 240` across (the 200 rows are
  shown at 4:3, so a unit is a fifth taller than it is wide);
- an element anchored to the left (`"alignment": 64`, wide-left) is not at
  the picture's left edge. The engine moves it out from the middle 4:3 by
  `st_wide_shift` (`i_video.c`), which with the default 16:9 anchoring stops
  at the edge of a centred 16:9 frame. On a picture wider than 16:9 it
  therefore starts `(W - H * 16 / 9) / 2` in. Within a tenth of the edge it
  snaps to the edge.

Checked against simulator screenshots: for `x = 78` the arithmetic gives
229.9 pt on a 956 x 440 window and the capture shows 230; 113.6 pt on a 4:3
picture 466 pt wide and the capture shows 114. An earlier guess that left
anchoring meant the picture's edge was 87 pt out on that phone.

A list places its children from its own origin, and a status bar's elements
from the bar's top (`200 - height`), which is why one layout's list says
`"y": -160` and the others `"y": 8` for the same place.

## One number in the data cannot place an element for every device

The first attempt moved the minimap in the data, to `"x": 78`, far enough to
clear MAP on the tightest window (a closed iPhone Duo on its side, where the
system keeps an 84 pt status column on the leading edge). On every other
device that left it most of the way to the middle of the screen, and the
owner said so. The data has a widescreen condition but none for a device, a
pose or a safe area.

What works is to let each side say what only it knows, at run time, in
window points:

- the app tells the engine the point the element may not start left of or
  above (`WoofIOS_SetMapPlace`, called `WoofIOS_SetMinimapOrigin` when this
  was written), and the engine moves it only as far as that asks;
- the engine tells the app where the last frame really drew it
  (`WoofIOS_GetMinimapRect`), and the app puts its control there
  (`MinimapStandIn`).

Ask the engine where it drew, never predict it from the data: whether the
element is drawn at all depends on strict mode, on the WAD's own SBARDEF and
on whether the full map is up.

## Changing engine code or data means rebuilding the engine

`woof.pk3` is built from `Engine/woof/base` and the framework from
`Engine/woof/src`, so an edit to either needs `mise run build-engine` before
the app sees it, and `Scripts/check-engine-fresh.sh` refuses the stale
framework until then.

## When each side speaks matters as much as what it says

Both halves were first exchanged on a quarter-second poll, and the map
jumped at the start of every session and after every turn. The engine now
asks before it draws:
[ask-the-app-before-the-frame-not-on-a-poll.md](ask-the-app-before-the-frame-not-on-a-poll.md).
