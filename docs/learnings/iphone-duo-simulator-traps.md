# The iPhone Duo simulator: what a script can drive, and which red means nothing

Measured 2026-11-09 with Xcode 27.1 (27A9275) and the iOS 27.1 simulator
runtime (24A94232), while proving the toolchain bump in PR #349.

## The 27.1 runtime runs one device

The iOS 27.1 simulator runtime supports exactly one device type, iPhone Duo.
Every other type is "Incompatible device" there (actions/runner-images#15000),
and the Duo does not exist on 27.0. So one Xcode needs two runtimes: CI builds
against the 27.1 SDK and runs its existing legs on another runtime (`OS=27.0`
at first; `OS=27.2` since 2026-12-20 for the unit tests and since 2026-12-21
for the UI tests, for the reasons in
[a-silent-unit-leg-is-the-runner-not-a-test.md](a-silent-unit-leg-is-the-runner-not-a-test.md));
a Duo leg pins `OS=27.1` on its own. Reading `SIMULATOR_OS` as "should equal `XCODE_VERSION`"
is the mistake this section exists to prevent.

The GitHub image is `runs-on: xcode-27`, named for its Xcode major, not
`macos-27`. It pre-creates the iPhone 18 lineup and no iPhone 17 Pro. The two
have the same screen (a screenshot of each is 1206x2622 px), which is why the
402x874 pt figures in the layout tests survived the move.

## Two displays, not one that resizes

`xcrun devicectl device info displays --device <udid>` reports both:

| Display | Pixels @3x | Points | Active when |
|---|---|---|---|
| `LCD` (outer) | 1398x2034 | 466x678 | closed |
| `LCD-1` (inner) | 2007x2853 | 669x951 | open |

The simulator boots closed. Held in portrait and opened, the app's window is
**951x669**, wider than tall; rotating the open device gives 669x951. Figures
published before the SDK shipped (626x890 inner) were wrong; measure.

Built against the 27.1 SDK, the system keeps a column about 84 pt wide for the
clock, status icons and toolbar buttons: on the trailing edge in portrait, on
the leading edge in landscape-left. The safe area is therefore asymmetric in
every Duo pose.

## Nothing Apple ships folds it from a script

Device Hub can be driven by desktop control instead, hinge and drags included:
see `driving-device-hub-by-desktop-control.md` (2026-11-20). What follows is
still true of scripts.

`simctl`, `devicectl` and XCUITest have no hinge command; the hinge lives only
in the Device Hub window. The third-party `hinge` script
(github.com/artemnovichkov/hinge) does it by spawning a small helper inside
the simulator that posts a vendor HID event, and `open`, `close`, `half` and
`orient` all worked here. It rides private interfaces, so expect it to break
on some later Xcode. Read its source before running it: one bash script and a
207-line Objective-C file, no network.

A session can be started with no tap through the profiling seam, which is what
makes a fold experiment scriptable end to end. The game it names has to be in
the library: the app bundles none since issue #505, so launch once with
`SIMCTL_CHILD_WADDLE_TEST_FREEDOOM_DIR=<checkout>/App/Resources/GameData`
first (a Debug build imports Freedoom from there), or tap Get Freedoom.

```
SIMCTL_CHILD_WADDLE_PROFILE_GAME="Freedoom Phase 1" \
SIMCTL_CHILD_WADDLE_PROFILE_DEMO=demo1 \
SIMCTL_CHILD_WADDLE_FORCE_TOUCH_OVERLAY=1 \
  xcrun simctl launch <udid> com.tylervick.waddle -debugHUD YES
```

The debug HUD's `win=WxH` field then reads the engine's own window size in
each pose.

## Seven ways XCUITest misleads on the Duo

1. **Synthesized drags do nothing while the device is open.** Taps land;
   swipes and `press(forDuration:thenDragTo:)` do not. The control was Apple's
   Settings app, not ours: the same drag moved its first list cell from y=82
   to y=-14 on the closed device and left every cell where it was on the open
   one. So on an open Duo every stick, automap, drag-to-turn and
   scroll-to-a-button test fails, and that red says nothing about the app.
   Whether a real finger drag works on the inner display has to be checked by
   hand in Device Hub or on a device.
2. **`XCUIDevice` does not rotate it.** `TouchControlsTests`' two rotation
   tests skip with "this simulator does not perform interface rotation".
   `devicectl device orientation set` does rotate it.
3. **The screen recording is of the inner display.** On a closed device every
   failure video is 2006x2852 px of black.
4. **The back button has no title.** The system lays navigation buttons out
   vertically in the status column, where the back button carries the
   identifier `BackButton` and no label, so a test that taps a button named
   for the previous screen finds nothing.
5. **`XCUIScreen.main.screenshot()` is always the outer display.** On an open
   device it returns 1398x2034 px of a screen that is switched off, and the
   test still passes. A capture of what the player sees has to come from the
   host, taken while the test holds the screen still, and the host has to
   name the display: `xcrun simctl io <udid> screenshot --display=LCD-1`.
   This file used to say a bare `simctl io screenshot` follows the active
   display. It does not (measured 2026-11-20): with no `--display` it prints
   "Defaulting to display: … name: LCD" and takes the outer one, and
   `--display=LCD-1` on a closed device returns 2007x2853 px of black. So
   neither the size nor the exit status of a host shot says what pose the
   device was in; check that the picture is not one flat colour. The PNG is
   RGBA whatever `--mask` says, with the buffer the way up the panel is.
   A shot of the open inner display is upright in both poses; one of the
   closed outer display is the panel's own way up. (After a turn made by
   Device Hub instead of devicectl, the outer display's shot is upright
   too: `sweeping-the-duo-by-host-shots.md`.)
   `Scripts/capture-screenshots.sh capture duo-inner` is the consumer.
6. **`app.frame` is wrong on the open device.** With the Duo open and held
   upright the app's window is 951x669 pt, the host photographs it wide
   (2853x2007 px), and `XCUIApplication.frame` says 669x951 (two runs,
   2026-11-20). An assertion that the interface is landscape fails on a
   correctly posed device, and one that it is tall passes on anything. Judge
   the window's shape from a host shot's size.
7. **On the wide window a pushed page is a column.** A game's page and
   Settings open beside the shelf, closed by `Done`; there is no back button
   to find. `returnToShelf` looks for `Done` when there is none.

## Capturing store screenshots on the closed device

Measured 2026-11-20 on the `xcode-27` CI image, while capturing the outer
display for issue #409 (`Scripts/capture-screenshots.sh capture duo`).

- **`devicectl device orientation set --device <udid> landscapeLeft` rotates
  a closed Duo on a headless runner, but a rotation made while no app is
  frontmost does not reliably reach the app launched next.** Two runs with
  identical commands, both printing `New Device Orientation: landscapeLeft`:
  in one the app came up landscape (678x466 pt), in the other portrait.
  Nothing failed in the second; it produced six portrait shots that the
  export turned a quarter turn, so a green run uploaded a sideways set at
  exactly the right pixel size. `ScreenshotCaptureTests` now asserts the
  interface is landscape, and asks the script (through a file) to turn the
  device away and back while the app is on screen.
- **`XCUIScreen.main.screenshot()` still hands back a portrait buffer**,
  1398x2034 px, with the picture turned a quarter turn clockwise. It is the
  same thing the capture script already corrects on a device that was
  portrait when the shot was taken, so the same `sips --rotate 270` rights
  it, to 2034x1398.
- **The attachment states its orientation twice, and `sips` keeps both.** An
  `eXIf` chunk, and an XMP packet (`iTXt`, `tiff:Orientation`). This is true
  of every device's XCUIScreen attachment, not only the Duo's; it was found
  here. With only `eXIf` removed, `sips` still turned the file on every
  conversion (a 2034x1398 PNG became a 1398x2034 BMP) and an image viewer
  showed correct files sideways, so an eyeball check said the opposite of
  the truth in both directions. The export now drops both chunks. To judge a
  shot, strip every chunk but `IHDR`, `IDAT` and `IEND` from a copy first, or
  read the pixels: the status bar's red digits are along the bottom edge of
  an upright in-game shot.
- **The unlabelled back button is in sheets too**, not only on pushed pages.
  Settings > Files on the closed Duo has `BackButton` in the status column
  and no "Settings"-titled button in the Files navigation bar, and the
  sheet's Done is in a toolbar rather than a navigation bar. `closeSettings`
  falls back to the identifier.
- An in-game shot fills the display. The partial render that kept two slots
  of the 2026-09-23 re-capture on their iOS 26 shots did not appear here.

## What the engine did

A session started on the open device survived close, reopen, rotate and
half-open with no crash, and the window followed each time: `win=951x669`,
`466x678`, `951x669`, `669x951`, and `678x466` closed in landscape. SDL
3.4.18 with the patch in `Scripts/patches/SDL/` needed nothing further for
this, on the simulator.

## What CI can and cannot cover

`ci.yml` runs the unit suite on an iPhone Duo as a third destination, on the
27.1 runtime. A simulator boots closed and nothing opens it without a
third-party tool, so that leg is the closed pose only: a 466x678 pt window
with the status column down one side. The open display has no CI coverage.

A leg on a new device proves nothing unless something can fail there and
nowhere else. `App/Tests/LiveDeviceOverlayLayoutTests.swift` is that
something: it pins both of the Duo's displays to exact overlay scales, fails
on a Duo that presents any other screen instead of falling back to the
generic phone band, and checks the bottom cluster against the status bar with
the window's real safe-area insets. Add a row there, not just a destination,
when a device is added.
