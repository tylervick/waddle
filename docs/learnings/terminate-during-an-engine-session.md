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

**So:** a test that needs a fresh launch ends the session first
(`releaseAutoquit()`, then wait for `engineExitLabel`) and calls
`terminate()` from the launcher, as
`SetupScreenOverlapTests.launchWithUSEAcrossTheEndOfARow` does. A terminate
at the very end of a test is still a mid-session terminate if the session is
up; it just fails in the test's last line instead of its first.
