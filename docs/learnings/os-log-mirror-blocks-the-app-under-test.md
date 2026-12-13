# The app under test writes every `os_log` line to a pty, and a starved reader puts its main thread to sleep

The first test of the iPad's first shard failed four times in six days with
`Failed to get matching snapshots: Timed out while evaluating UI query`, at a
different step each time (issue #669). The app was not frozen and not
spinning. Its main thread was asleep in `writev`, one log line at a time.

## The mechanism

`xcodebuild` launches the app under test with `OS_ACTIVITY_DT_MODE` set. With
it, every `os_log` line is also written to the process's standard error,
synchronously, by the thread that logged. Standard error is a pty, and
`xcodebuild` reads it on a utility-priority queue
(`-[IDEConsoleAdaptor _getOutputFromFileHandle:]`). Nearly everything written
is XCTest's own automation logging from inside the app, on the main thread:
several lines per attribute of every element a query looks at, 340 MB in one
iPad shard.

When the runner has no CPU to spare the reader is ready to run and not run,
the pty fills, and each of those lines costs the main thread a sleep. In run
49100776800 a first-match query that made 322 attribute fetches in 1.0 s one
launch earlier made 100 in 31 s.

This is the backed-up pty of issues 365 and 394
(`dup2-fails-a-blocked-writer-with-sigpipe.md`) without `SessionLogCapture`
in the way: no engine session was running, so the write went straight to the
pty and nothing in the app could have dropped it.

## What starves the reader

`chronod`, the widget daemon, logs `Lazy refresh timer fired - pending
descriptors to fetch: [...]` when it starts and again 605 to 652 s later
(four runs). The second time it starts about 30 widget extension processes
over two and a half minutes, on a runner with three CPUs. In all four
failures the first stalled query came 2 to 15 s after that line. The iPad's
first shard reaches its first test about nine minutes after the boot, so the
burst lands inside it; the iPhone's never failed this way in 43 jobs.

That the extensions are what took the CPU is inferred from the timing. The
one spindump with samples was taken while `spindump` itself was using a third
of the machine.

## What the tests do about it

`App/UITests/TargetAppLogMirror.m` replaces `-[XCUIApplication launch]`, in
a category's `+load`, with one that sets `OS_ACTIVITY_DT_MODE=NO` in the
launch environment first, unless the test set the variable itself. It is
Objective-C so that nothing has to register it: a Swift principal class
would be named in `App/project.yml`, and a change there makes a TestFlight
build due. The app then writes none of XCTest's logging to the pty:
872 bytes for one test against 506,576. `TEST_RUNNER_WADDLE_UITEST_KEEP_OS_LOG_MIRROR=1`
in `xcodebuild`'s environment brings the mirror back for a run.

**What is still in the simulator's log, and what may not be.** XCTest's lines
are logged at the default level and are still in the `simulator-log`
artifact with the mirror off: the first test of run 49123330619's iPad shard
1, made with this change, has 30,275 default-level lines from the app in
that archive, 28,835 of them XCTest's, and 18 at info. It has none at debug
level, because the app logged none: its one `log.debug`
(`App/Sources/UI/WADDrop.swift`, DEBUG builds, on a drop) did not fire. The
mirror did print debug-level lines to standard error, and a collected log
archive does not usually keep them from an app (the same window holds 793
debug lines, all from other processes). So whether that one line survives
anywhere with the mirror off is **not verified**; to read it, run with the
variable above.

**The executable check:** `App/UITests/TargetAppLogMirrorTests.swift`. Know
its limit: it reads back the launch environment the *runner* holds, so it
shows the hook ran and set the variable. It does not show the app's mirror
is off. If a later Xcode stops honouring `NO`, or renames the variable, it
stays green; the sign then is the size of
`StandardOutputAndStandardError-com.tylervick.waddle.txt` in a result
bundle's diagnostics (hundreds of megabytes a shard with the mirror, about a
kilobyte a launch without). No stronger test was added: the app's copy of
its output exists only after the run, and seeing the mirror from inside the
app would mean a change under `App/Sources`.

Locally, with `xcodebuild` stopped for 3 s of every 3.03 s through one
`GamePageTests` test, the test took 98.7 and 92.7 s with the mirror and 27.8
and 30.8 s without (16 to 19 s unpaused, either way). Those four timings were
taken with an earlier form of the hook, a Swift principal class; the byte
count and the check's pass and fail were repeated with the Objective-C one
(874 bytes), the paused runs were not. Why about 10 s of slowdown remains
with the mirror off was not measured. The runner's own traffic with
`xcodebuild` is the guess.

Things that do not work, so nobody tries them twice:

- **The scheme's Test action.** `OS_ACTIVITY_DT_MODE: "NO"` under `test:
  environmentVariables:` in `project.yml` never reaches the app. `xcodebuild`
  consumes it: the `.xctestrun` built from that scheme has, under the
  runner's `EnvironmentVariables`, `IDE_DISABLED_OS_ACTIVITY_DT_MODE=1` and
  `CFLOG_FORCE_DISABLE_STDERR=1` where it had `OS_ACTIVITY_DT_MODE=YES`, and
  nothing new under `UITargetAppEnvironmentVariables` (read from the file,
  2026-12-13, Xcode 27.1; issue #669 names only the first). The app's copy
  of its output was still 506,172 bytes. Adding the variable to
  `UITargetAppEnvironmentVariables` by hand, or to the test's
  `launchEnvironment`, does reach the app.

Not tried:

- **The scheme's Run action.** Its variables are where
  `UITargetAppEnvironmentVariables` comes from, so it would probably reach
  the app, and probably also take `os_log` out of the console for anyone
  running the app from Xcode. Neither was tested.

The burst itself is not waited out, as PosterBoard's renders are
(`ui-test-launch-flakes-and-the-wallpaper-gallery.md`): that would add ten
minutes after boot to every leg, and any other shortage of CPU would still
find the same sleep.

## Reading it from a run

A failed UI test carries a `Spindump` attachment, taken as the query times
out (three of the four here say `No samples`; the fourth settled it):

```
xcrun xcresulttool export attachments --path UITestResults.xcresult --output-path att \
  --test-id 'BackgroundSuspendTests/testAPageThatStartedASessionShowsItsSaveAndAsksBeforeABaseChange()'
```

Find the app's `com.apple.main-thread` in it. `writev` over `spec_write` and
`lck_mtx_sleep` is a write to a full tty; 362 of 367 samples were there. In
the `simulator-log` artifact, the app's rate of XCTest lines shows the same
thing without a spindump, and `chronod`'s line dates the burst:

```
/usr/bin/log show --archive simulator.logarchive --style compact \
  --predicate 'process == "chronod" AND eventMessage CONTAINS "Lazy refresh timer fired"'
```

Also in that log and not shown to matter: `apsd` reconnecting to
`sandbox.push.apple.com` about ten times a second for the whole job (49,919
connections in 82 minutes), through the 94 tests that passed.

**Provenance:** issue #669, found 2026-12-13 from runs 49100776800,
48951260817, 48691802759 and 48125284086.
