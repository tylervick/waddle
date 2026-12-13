# `app.terminate()` during an engine session waits on a fallback that sometimes never comes

For the length of an engine session the engine sets `SIGTERM` to `SIG_IGN`
(`Engine/woof/src/woof_ios.c`, see `sdl-main-ready-and-sigterm.md`). XCTest's
`XCUIApplication.terminate()` asks Xcode to end the app, and Xcode sends
`SIGTERM` first. Outside a session the app exits on it at once. Inside one it
is ignored, and the app ends only when Xcode falls back to `SIGKILL`.

Measured from the simulator log of UI Tests run 48194564427 (iPad, shard 2,
2026-12-09), which records every app exit as `exited due to SIGTERM` or
`exited due to SIGKILL | sent by xcodebuild`:

- Every exit that followed a terminate outside a session was `SIGTERM`.
- Every exit that followed a terminate inside a session was `SIGKILL`.
  When the fallback works it comes about 11 s after the request (pid 37227:
  terminate 02:30:06, `SIGKILL` 02:30:17). Locally (Xcode 27.1, iOS 27.0
  iPad) it took 10 s, four times out of four.
- Twice in that run it never came. XCTest gave up about 67 s later with
  `Failed to terminate com.tylervick.waddle:<pid>: Failed to terminate
  com.tylervick.waddle:0`, and the app was only killed in the test's
  teardown (pid 36673: terminate 02:28:02, `SIGKILL` 02:29:15). Nothing in the
  app's log shows it hung; it was still running its session.

Why Xcode's fallback sometimes does not fire on a CI runner is unknown. The
same message failed `main` at aedfbc7 (run 47576578430) in the same class, and
`Scripts/ui-test-infra-retry.sh` retries it once; a retry does not help when
the test terminates mid-session every time.

## A test that ends with its session up exposes the next test

`XCUIApplication.launch()` terminates a running instance before it starts the
new one, the same way `terminate()` does. So a test needs no `terminate()` of
its own to be exposed: one that simply ends with its session up hands that
session to whatever launches the app next. That is the next test's first
`launch()`, or a teardown block of its own that launches the app to reset the
store, and the `Failed to terminate` is then charged to a test that did
nothing wrong. A test that fails halfway through a session leaves one up the
same way, whatever it would have done had it passed.

Measured on `main` at b80fd840 (UI Tests run 49089066661, 2026-12-13, all
four jobs green): three `SIGKILL` exits on the phone and the same three on
the iPad, each 11 s after the start of the test that followed a
`SoftKeyboardTests` test. All three of that class's tests hold their autoquit
and never release it. Nothing failed, because the fallback fired every time;
each was one more draw on the fallback that failed #644.

**So:** the app is never terminated or relaunched with a session up, and
there are two places that see to it (issue #646).

- Every test ends with `EngineSessionControl.endIfRunning()`.
  `WaddleUITestBundle`, the bundle's principal class, registers it as a
  teardown block on each test as it starts, so no class has to remember it.
  A test that left a session up prints one line in the run's log:
  `[engine-session-teardown] <test> left a session running; ended in 0.4 s`.
- A test that terminates or relaunches the app in the middle, with a session
  that may be up, calls `endEngineSessionIfRunning()` first. So does a
  teardown block that launches the app: teardown blocks run last-registered
  first, so a test's own blocks run ahead of the bundle's.

The helper asks the app rather than reading the screen. In debug builds the
app publishes "a session is running" as the state of a notify(3) name and
ends the session when a second name is posted
(`EngineSession.installTestSessionControl`). `releaseAutoquit()` and a wait
for `engineExitLabel` cannot do the same job from a teardown: the session may
have no autoquit at all (the screenshot captures), a held one whose budget
has not run out, or the engine's error box up, and a launch that never
started a session has no exit label to wait for. With no session running the
helper costs no accessibility query.

A test that has asserted on the end of its session (`releaseAutoquit()`, then
`engineExitLabel`) has already done this and needs nothing more. A terminate
at the very end of a test is still a mid-session terminate if the session is
up; it just fails in the test's last line instead of its first.

To check a run, read the app's exits from the simulator's log. Every one
should be `SIGTERM`; a full local phone run with the teardown step in place
had 185 exits and no `SIGKILL`. (`log` is a zsh builtin: to read a
`simulator.logarchive` from a CI run's `simulator-log-*` artifact, call
`/usr/bin/log show <archive>` with the same predicate.)

```sh
xcrun simctl spawn <udid> log show --last 2h --style compact --predicate \
  'process == "SpringBoard" AND eventMessage CONTAINS "Process exited" AND eventMessage CONTAINS "app<com.tylervick.waddle>"'
```
