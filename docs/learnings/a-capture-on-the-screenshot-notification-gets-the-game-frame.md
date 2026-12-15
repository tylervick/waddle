# A capture taken when the screenshot notification fires gets the game frame, and the notification arrives twice

Measured 2026-12-14 for issue 687, on an iPhone 18 Pro simulator (iOS 27.0,
Xcode 27.1 27A9275, macOS 27.2), `main` at `d846a020`, Debug build. The
question was whether the Debug-only feedback capture (issues 688 to 693) can
make its own picture of a session when
`UIApplication.userDidTakeScreenshotNotification` arrives, since that
notification carries no image and Photos access is ruled out.

The same probe was then run on a physical iPhone Duo (iPhone19,4, iOS
27.2.1) the same day, open and in landscape; its results are in their own
section below and agree with the simulator's, with one addition: **each
screenshot delivered the notification twice.**

## What was measured

A throwaway probe (`assets/screenshot-capture-2026-12-14/CaptureProbe.swift`,
never part of the app) was started from `OverlayPresenter.tryInstall` with
SDL's window, in a session playing Freedoom Phase 2's `demo1`
(`WADDLE_PROFILE_GAME`, `WADDLE_PROFILE_DEMO`, `WADDLE_TEST_FREEDOOM_DIR`,
`WADDLE_FORCE_TOUCH_OVERLAY=1`). Six and twelve seconds in, on the main
thread, it drew the window three ways and measured the middle half of each
image, where the picture is and no button is.

| Call on SDL's `UIWindow` | Portrait 402x874 | Landscape 874x402 |
|---|---|---|
| `drawHierarchy(in:afterScreenUpdates: false)` | mean 23 to 40 of 255, 57 to 66% of pixels lit, 1978 to 3630 colours | mean 21 to 34, 61 to 68% lit, 2201 to 3111 colours |
| `drawHierarchy(in:afterScreenUpdates: true)` | the same picture | the same picture |
| `layer.render(in:)` | mean 0, 0% lit, 3 colours | mean 0, 0% lit, 18 colours |

- **`drawHierarchy` returns the game frame with the touch overlay on it.**
  `portrait-drawHierarchy.jpg` and `landscape-drawHierarchy.jpg` in the
  assets folder show the level, the status bar, MAP, MENU, USE, FIRE and the
  weapon buttons. No bridge into the engine was needed.
- **`layer.render(in:)` does not.** The Metal layer comes out empty
  (`portrait-layer-render.jpg`). Anything built on `CALayer.render`, which
  includes `UIGraphicsImageRenderer` over a layer and most "snapshot a view"
  helpers, saves a report with no game in it.
- **`afterScreenUpdates: true` buys nothing and costs more:** 25 to 31 ms
  against 14 to 18 ms at 1x.
- **Cost on the main thread, at the screen's own 3x** (1206x2622 px): 18 to
  28 ms for the draw, then 88 to 109 ms for `pngData()`. The engine runs on
  the main thread, so the draw is a hitch of about one frame and cannot be
  moved; the PNG encoding is four more frames and must be done off the main
  thread. These are simulator times on a Mac under load, an upper bound in
  kind, not a device number.
- **The capture is of the frame on screen when the handler runs.** The probe
  kept a counter in a label on the window, stepped by a `CADisplayLink`, and
  every capture shows the counter's value at the moment the capture began.

## How stale the capture is

Two delays add up, and only one could be measured here.

1. **Delivery inside the app: at most one engine frame.** `WoofIOS_Run`
   blocks the main thread and SDL services the main run loop once per engine
   frame. The probe's display link fired 232 to 254 times in six seconds
   while `leveltime` advanced 203 to 208 tics, so about 40 a second on a 60 Hz
   screen: main-thread work, a notification handler included, runs once per
   engine frame, between two frames.
2. **From the system's screenshot to the notification being posted: not
   measured.** Nothing on this Mac posts the notification to a simulator.
   Device Hub's Screenshot button and Controls > Screenshot save a picture on
   the Mac (three files appeared on the Desktop, and the probe's observer
   logged nothing), and Xcode 27.1 has no Simulator app with its old
   Trigger Screenshot item. `simctl io screenshot` is a host capture too.

So the claim that can be made is: the app's capture is the frame showing when
the notification reaches it, which is at least one engine frame after the
system's screenshot and otherwise as late as iOS is in posting it. For a
report about where a button sits that is harmless. For one about a single
frame (a flash, a glitch), the system's screenshot in Photos is the faithful
one and the report's picture may be later.

## On a physical iPhone Duo

Measured 2026-12-14 with a Debug build of `main` at `05e01606` plus the probe,
started by hand from the Home Screen, the phone open and in landscape (window
951x669 pt, 2853x2007 px). The owner took real screenshots with the buttons;
the probe's folder was copied off with `devicectl device copy from`.

- **`drawHierarchy` returns the game frame with the touch overlay on a real
  GPU.** All fourteen captures show the level, the status bar, MAP, MENU, USE,
  FIRE and the weapon buttons: middle half 63 to 99% lit, mean 24 to 48 of
  255, 434 to 5000 colours (the 434 is a view filled by one grey wall).
  `layer.render(in:)` was empty every time: mean 0, one colour. No bridge
  over `SDL_RenderReadPixels` is needed.
- **Every screenshot delivered the notification twice.** Six screenshots,
  one about six seconds into the session during the title's demo and five in
  a level, produced twelve calls of the observer, in six pairs. Both calls of
  a pair ran back to back on the main thread with the same counter and the
  same level time, and three of the six pairs saved byte-identical
  full-size pictures. The probe was started once (its two timers fired once
  each) and holds one observer, registered with `object: nil`. Which object
  posts the second one was not logged. The simulator could not show this,
  since nothing posts the notification there. **A handler has to treat a
  second notification within the same moment as the same screenshot**, or
  every screenshot becomes two reports.
- **Cost on the main thread at the screen's own scale:** the draw took 39 to
  52 ms for the first call of a pair and 13 to 31 ms for a repeat or a timed
  capture; `pngData()` took 102 to 280 ms for a 3.9 to 7.0 MB file. At 1x
  (951x669) the draw took 11 to 33 ms. So one capture is a hitch of a few
  frames at this phone's refresh rate before any encoding, and the encoding
  must leave the main thread; a 1x or 2x picture is worth considering for
  the report, since the full-size one is 7 MB.
- **`afterScreenUpdates: true`** again gave the same picture for more time
  (21 to 60 ms against 11 to 33 ms).

## What the device run does not settle

How late iOS posts the notification after its own screenshot. The probe's log
gives the counter at each delivery (147, 607, 977, 1277, 1577 and 1771) and
its own captures show the same value, so the capture is of the frame on
screen when the handler runs; what is missing is the counter visible in each
screenshot in Photos, which did not reach the Mac. The staleness in display
frames is the logged counter minus that one. Between screenshots the counter
advanced on the order of a hundred a second, so on the phone the main run
loop is serviced about once per display frame and delivery inside the app
adds no more than that.

The Duo closed, in portrait and half open were not run on the device.

The probe as run on the phone differed from the asset in two lines: it
started without `WADDLE_PROBE_CAPTURE`, and it restarted for each session.

## If a later device or OS shows black

The engine can already read its frame back: `I_WritePNGfile`
(`Engine/woof/src/i_video.c`) calls `UpdateRender()` and then
`SDL_RenderReadPixels(renderer, NULL)`. A bridge would need:

- A `WoofIOS_` function that does those two steps and hands back RGBA bytes
  with their size. It must redraw first, as `I_WritePNGfile` does: after
  `SDL_RenderPresent` the back buffer's contents are not defined, and a
  handler run from the run loop is always after a present.
- To be called on the main thread from the run loop, which is between frames
  and therefore safe; never from another thread.
- The app to draw the touch overlay over it itself: the read-back is the
  renderer's output in pixels, with the letterbox and without any UIKit view.
  The overlay is ordinary UIKit and `drawHierarchy` on it alone works.
- An engine rebuild, and with it `Scripts/check-engine-fresh.sh` and the
  patch list in `Engine/WOOF_UPSTREAM.md`.

## Traps met on the way

- A workspace's `Vendor/out/WoofEngine.xcframework` can be older than its
  sources. The app then fails to compile with `cannot find
  'WoofIOS_DebugMusicState' in scope` and similar; `Scripts/check-engine-fresh.sh`
  says so directly, and `mise run build-engine` took 166 s.
- Device Hub's Screenshot button writes to the Desktop of whoever is logged
  in. Move the files away afterwards.
