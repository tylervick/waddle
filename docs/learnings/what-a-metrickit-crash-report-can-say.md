# What a MetricKit crash report can say, and what it cannot

Written 2026-12-24 for issue #750, which puts a crash's MetricKit report in
front of the player ("Waddle closed unexpectedly") and lets them send it.
Each item is a trap for whoever reads a report, or changes what makes one.
The report's text is `App/Sources/Diagnostics/CrashReportText.swift`.

## What limits a report

- **An engine error is not a crash.** `I_Error` longjmps back into
  `WoofIOS_Run` (`Engine/woof/src/woof_ios.c`), the launcher shows "Couldn't
  run this game", and the process lives
  (`i-error-ends-the-session-not-the-process.md`). MetricKit never sees it and
  the sheet never offers it. Its message is in the session log and the
  `session end` breadcrumb, which leave the device only in Export Diagnostics.
- **The engine must not catch the fatal signals.** Upstream's `I_Signal()`
  (`Engine/woof/src/i_exit.c`) installs a handler for `SIGABRT`, `SIGFPE`,
  `SIGILL` and `SIGSEGV` that runs the at-signal list and re-raises. Its only
  caller is `i_main.c`, which the iOS build leaves out
  (`Engine/WOOF_UPSTREAM.md`), so on iOS those signals keep their default
  action and the OS writes the report. A handler that ran first would put its
  own frames on the crashed thread and run engine teardown inside a crash.
  `woof_ios.c` does change one disposition: it ignores `SIGTERM` for the
  length of a session, which is not a crash signal.
  `CrashSignalDispositionTests` is the check: the engine reads the six
  dispositions with `sigaction` as a session reaches its game loop
  (`WoofIOS_DebugSignalDispositions`), and the test fails on anything but
  `default`. Calling `I_Signal()` from `WoofIOS_Run` turned it red
  (`segv=handler bus=default abrt=handler ill=handler fpe=handler trap=default`).
- **One thread.** MetricKit marks one call stack `threadAttributed`, and the
  report carries only that one. The engine runs on the main thread inside
  SDL's pump; the audio callback and the music synthesiser run on their own
  threads. A crash there is reported with that thread's stack and nothing
  about what the game was doing.
- **A stack is all there is.** No register state, no memory, no map, tic or
  WAD name. Which game was running is in the session log, not the report.
- **Kills that are not crashes produce no crash diagnostic:** the system
  ending the app for memory, a watchdog kill of a hung app, the player
  flicking it away. They show only as counts in the daily metric payload
  (`applicationExitMetrics`, under `Diagnostics/Metrics/` since #167). A hang
  is a different diagnostic and is not offered.
- **A Swift `fatalError`** (`fatalError("SwiftData container failed: …")` in
  `WaddleApp.init`) is reported as a trap with its stack, without its message.
- **Delivery is not instant and not certain.** It needs a later launch. The
  simulator delivers no payload at all, and a build run under the debugger
  gives the crash to the debugger. So every test works from payload JSON
  (`App/Tests/Fixtures/metrickit-crash-payload.json`), and nothing in this
  repository has yet seen a payload from a real crash of this app.

## `offsetIntoBinaryTextSegment` has two meanings

A frame in the payload's JSON has `binaryName`, `binaryUUID`, `address` and
`offsetIntoBinaryTextSegment`. In Apple's sample payloads the last is what
its name says, a small distance from the start of the binary (`123`,
`165304`). In payloads developers have posted from devices it is the binary's
**load address** (`4365729792`, which is `0x104380000`), and the distance is
`address` less it; the two recipes that circulate for `atos` (`-l 0x1
<offset>` and `-l <offset> <address>`) are those two readings. Neither was
measured here: there is no device payload to measure.

`CrashReportText` reads each frame as what it is. iOS maps nothing below
4 GB in a 64-bit process and no binary is 4 GB long, so a value of
`0x100000000` or more can only be a load address, and is subtracted from
`address`; a smaller one is used as the distance. The report line is always
`binary 0xdistance uuid`, which is what `atos -offset` takes. If the first
real report resolves to nonsense, this is the first place to look, and the
raw payload is still on the phone (Export Diagnostics).

The frame order is the same kind of fact. MetricKit nests each caller inside
its callee's `subFrames`, so the report walks root first and expects the
crash at the top. That is what the documented shape shows and it has not
been seen from a device either.

## Resolving a report

`Scripts/symbolicate-crash-report.sh <report.txt> <Waddle.app.dSYM>`, with
the `Waddle-<build>-dSYM` artifact of the build on the report's `App:` line
(`testflight.yml`, kept 90 days). It refuses a dSYM whose UUID is not the
frames'; `Scripts/test-symbolicate-crash-report.sh` is the check. Measured
on a Release device build of this branch (unsigned, the same link and
`dsymutil` step an archive runs): see the pull request for #750 for the
resolved lines.

Two things that cost time making the suite:

- `clang -g file.c -o binary` in one step deletes its temporary object, the
  debug map points at nothing, and `dsymutil` makes a dSYM with no DWARF
  after one warning line. `atos` then answers every offset with a bare
  `function (in binary) + 4`, which looks like a wrong flag. Compile to an
  object, link, then `dsymutil`.
- `atos` resolves any offset against any dSYM. A wrong build gives a
  confident wrong name, never an error, so the UUID check is the script's
  whole reason.

## What must not change without the App Store label changing

The label is "Crash Data, not linked to the player" (the owner's decision of
2026-12-29, replacing "Data Not Collected"; `App/PrivacyInfo.xcprivacy`
declares the same, and `docs/app-store/submission-checklist.md` has the
answers). "Not linked" and `PRIVACY.md` hold only while a report is
anonymous and sent by the player's own tap. In code that means: one request
per tap of Send and no other (`CrashReportSender`), no retry and no queue, no
redirect followed, nothing in the body but `schema`, `name`, `note` and
`report`, `name` always the fixed word "anonymous" and `note` always empty
(the sheet asks for neither and has nothing to type in; the receiver's
schema 1 still requires both members), the report on the sheet byte for
byte, and no identifier of the device or the install
anywhere. `CrashReportModelTests`
and the UI class `CrashReportTests` (a listener on loopback that counts
connections) hold each of them.
