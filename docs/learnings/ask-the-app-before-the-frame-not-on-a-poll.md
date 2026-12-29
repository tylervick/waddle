# What the engine draws by has to be asked for before the frame, not polled

Found 2026-12-28, while taking the minimap's place apart after two fixes
that the owner called hacky.

## The shape that went wrong

The app decides where the map goes: the picture's corner, a margin in from
the safe area (#754), or a strip outside the picture where the layout has
room (#765). The engine draws by that decision. They talked like this:

- the overlay that decides was installed by a quarter-second timer, which
  fires only when the engine next lets the run loop turn;
- the decision depends on the engine's picture rect, which the overlay
  learned from another quarter-second poll;
- MAP was laid over the corner minimap from a third.

The engine owns the main thread and draws when it likes. So a session that
starts in a level (Continue) drew its first frame before there was an
overlay, with the minimap in the corner, and the screen melt held it for
1.2 s before the map moved out to the strip. After a turn the engine's
picture was upright up to a quarter of a second before the overlay knew: on
the owner's Duo, 150 ms of corner minimap inside the upright picture.

PR 771 covered the first of these with a waiting state in the engine (no
minimap until the app has spoken) and a fallback (35 frames and two
seconds) for an app that never does. A wait needs a timeout, the timeout
needs a number, and the other gaps were still there.

## The shape that works

One owner, and the other side asks. Before the engine draws a frame in a
window or a picture it has not asked about, the session's first frame
included, it calls the app on its own thread (`WoofIOS_MapHost.place_map`,
from `WoofIOS_BeforeFrame` in `D_Display`). The app installs its overlay if
there is none, lays it out for that picture, and the layout pass
(`TouchOverlayView.placeMap`, the only place the decision is made) tells the
engine with `WoofIOS_SetMapPlace` before the call returns. What only the app
can see change (the safe area, the fold, a controller hiding the controls)
goes through the same layout pass.

The engine cannot draw before the answer because it does not get past the
question. There is no unknown state, so no wait, no fallback and no number.

The other direction is the same idea: the engine calls `map_shown` after a
frame that changed what is shown of the map, instead of being asked on a
timer whether one did.

## Details that are easy to get wrong

- **The answer can change the question.** On a Duo standing half open the
  layout pass confines the picture to the upper half, which is a new
  picture. `WoofIOS_BeforeFrame` asks again until the geometry it asked
  about is the geometry it has; it settles in two.
- **A wipe does not return.** `D_Display` shows a level's first frame from
  inside its wipe loop for over a second, without pumping the run loop. So
  the map's frame is ended before the loop (`WoofIOS_MapFrameComposed`), and
  the app commits what it changed with `CATransaction.flush()`; left to the
  run loop, the strip and MAP would turn up when the melt was over.

- **Events arrive in the middle of a frame, in more than one place.**
  `D_Display` begins with `I_StartDisplay`, which pumps events for
  low-latency input. A turn delivered in that pump changes the window and
  the picture after a question asked above it, and UIKit lays the overlay
  out in the same pump against the picture it last heard of. That frame
  drew the corner minimap in an upright picture, about one run in two on an
  iPhone 18 Pro simulator and never on a Pro Max; CI found it, not the
  local runs. So the first question sits below `I_StartDisplay`,
  `I_ResetScreen` and `R_ExecuteSetViewSize`. That is still not the last
  pump: `R_RenderPlayerView` calls `NetUpdate` four times, and `NetUpdate`
  pumps events whenever a tic has come due (`BuildNewTic`, `I_StartTic`); a
  reviewer found it by reading, it was never seen. So the question is asked
  a second time directly above `ST_Drawer`, the one drawer that draws the
  map, and nothing between there and the minimap lets events in. A turn
  that arrives after that reaches a frame already drawn, whose map is where
  its picture is; the next frame asks. When placing such a question, grep
  for `NetUpdate` and `SDL_PumpEvents` between it and the drawing it
  governs. `firstmove=` in the readout says what moved the minimap: its
  rect, the app's corner, the window and the picture, before and after.
- **A frame can be held with the map already in its place.** A wipe from
  one level straight to another (a load inside a level, `idclev`, a restart
  after death) leaves the strip where it was, so nothing "appeared" and
  the app committed nothing: the strip showed the last level's map for the
  length of the melt. `map_shown` now says when its frame is about to be
  held, and the app commits for every such frame. `heldstale=` in the
  readout counts the held frames whose map was still waiting to be drawn.

## What is still polled, and why

The fold. A Duo's division region turns active about a third of a second
after the hinge reads partly open and nothing announces it
(`iphone-duo-half-open-pose.md`), so `followFold()` stays on the overlay's
quarter-second timer. That delay is the system's, on the way into the pose;
it is not a gap between the app and the engine.

## The check

`MapPlaceSessionTests`: `unanswered=` in `WoofIOS_DebugMapStrip` counts the
frames of a level drawn while a host was set and had not answered, and
`handovers=` and `cornermoves=` count the map changing places. For a session
that starts in a level they were 1 handover on `main`; all three are 0 now.
