# The engine's HUD is placed in picture units, and the touch controls in window points

Found 2026-12-24 while switching on the engine's corner minimap (issue #754).

## Two coordinate systems that never meet

Everything the engine draws over the game (messages, the status bar, the
minimap) is an element of its status bar data,
`Engine/woof/base/all-all/sbardef.json` and `sbhuddef.json`, placed in the
picture's 320 x 200 units. The touch overlay's buttons are placed by
`TouchOverlayLayout` in window points, from the safe area. Neither knows where
the other is, so an engine element can land on a button on one device and
clear it on the next. Upstream's minimap (`"x": 2, "y": 1` in a list at y 8)
landed on MAP on every wide window.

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

## What decides how far right the minimap sits

MAP's right edge, in units, on the tightest window. On phones and iPads that
asks for about 28. A closed iPhone Duo on its side asks for 70, because the
system keeps its 84 pt status column on the leading edge there and MAP stands
inside the safe area. So the shipped 78 leaves the minimap further from MAP
than it needs to be on every other device. One number in the data cannot do
better; the engine's data has a widescreen condition but none for a device.

`MinimapPlacementTests` is the check: it reads the two JSON files, converts
as above, and fails if the minimap comes within 8 pt of MAP's default frame
on any of the wide windows it lists. The closed-Duo row comes from
`iphone-duo-simulator-traps.md`, not from a capture: on a Mac with Device Hub
running, `devicectl device orientation set` reports success and turns
nothing, and Device Hub could not be driven that day.

## Changing the data means rebuilding the engine

`woof.pk3` is built from `Engine/woof/base`, so an edit there needs
`mise run build-engine` before the app sees it, and
`Scripts/check-engine-fresh.sh` refuses the stale framework until then.
