# Sizing an automap view resets its line function

Found 2026-12-28. The owner, on an iPhone Duo, three times over two builds:
"the map jumps around after initially loading the game", then "it draws over
the view before jumping to the correct position", then "I don't see the map
jump when continuing a game but I do see it when initially starting a new
game still".

## What happened

Where the app has room for the map outside the picture, `AM_MiniRecorder`
(`am_map.c`, a Waddle patch, issue #765) points `AM_drawFline` at a function
that records each segment, calls `AM_MiniDrawer`, and puts the pointer back.

`AM_MiniDrawer` first compares the place it is given with the last one, and
if they differ sizes the view: `ResetViewScreenSize`, which ends in
`AM_ResetThickness`, which calls `AM_EnableSmoothLines`, which assigns
`AM_drawFline`. So on any frame where the place had changed, the recorder
was replaced from inside the call it had been set for. That frame's map was
drawn into the framebuffer, at the picture's top left corner and at the
strip's zoom, and the app was handed a frame with no lines.

"The place had changed" is the first frame of every level, because
`AM_MiniStart` forgets the place when a level starts, and the first frame
after every change of the strip's size (a turn). A level's first frame is
the one the screen melt brings in, so it stayed on screen for over a second.

## Why two fixes missed it

- PR 771 made the engine draw no minimap until the app had said where the
  map goes. On Continue the app said so one frame late, so the engine
  skipped exactly the bad frame, and Continue looked fixed. On a new game
  the app had answered long before, during the title screen, and nothing
  was skipped.
- That fix was judged on a session warped straight into a level. A warp is
  a session that starts in a level, like Continue; it is not a new game
  chosen in the menu. Drive the path the player takes.
- Logging on the device recorded what each side decided: the strip's rect,
  the picture's rect, whether the record path was taken. Every decision was
  right. Nothing recorded what the frame had in it.

## How it was found

A screen recording of a real New Game on a simulator, exported at a fixed
frame rate (`ffmpeg -vf fps=10`; `simctl io recordVideo` is variable-rate, so
a time offset does not find a frame), and the frames around the melt looked
at. The map was in the picture in a place and at a size that matched
nothing the corner minimap does, which is what pointed at the recorder.

## The fix, and the check

`AM_MiniRecorder` sizes the view itself and swaps the pointer afterwards, so
`AM_MiniDrawer` finds the place unchanged. `MapPlaceSessionTests` reads the
engine's own count of frames handed over with no lines (`empty=` in
`WoofIOS_DebugMapStrip`), which is 0 for every frame of a level: the
player's arrow is made of lines. On `main` before the fix it was 1 for a new
game and 2 for a session with a change of level.

A function pointer swapped for the length of a call is only as safe as
everything that call can reach. Before swapping one of upstream's, read
what assigns it.
