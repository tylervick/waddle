# An address that makes a build live belongs to the archive alone

Written 2026-12-28, for the pull request that pointed the app at the crash
report receiver (issues #750 and #753, pull request 773), and rewritten
after its review. The file keeps its first name; its first answer was wrong.

`WADDLE_CRASH_REPORT_URL` was one target-level build setting, empty while
the receiver did not exist. Two ways of filling it in each made builds live
that nobody meant:

- **For every configuration**, the tests are live: they run in Debug.
  `CrashReportTests.testDormantWithoutAnEndpoint` would have found a sheet,
  and the next test to tap Send without its loopback override would have
  filed a report with the real receiver, which keeps what it is sent.
- **Under `Release:` only**, which is what the pull request did first and
  what this file first recommended. "Release" is not "the shipped build".
  `Scripts/profile-session.sh` builds Release for a phone and, with
  `--simulator-plumbing-check`, for a simulator, and the scheme's Profile
  action is Release. A Release build has the loopback override compiled
  out, so it cannot be aimed anywhere else, and on a simulator it is
  installed over whatever `CrashReportTests` left in the app's container. A
  tap on Send there would have posted a test's fixture to the receiver.

So the project sets the setting empty, once, for everything, and the address
reaches exactly one build: `Scripts/archive.sh` passes it on the command
line of its `xcodebuild archive`. `Scripts/check-crash-report-endpoint.sh`
holds the arrangement:

- The address is read from the receiver (its one route in `wrangler.jsonc`,
  the path in `src/receiver.ts`) and written nowhere in the app, so moving
  either side alone fails the pull request that does it.
- No script but `archive.sh`, and no workflow, may give the setting a
  value.
- The archive's `Info.plist` is read back before the export (`--archive`):
  without the address the build would ship with crash reports silently off.
- Every other built app must carry none (`--dormant`): the unit-test job's
  Debug app, and the profiling build before it is installed.

Before a setting is scoped to a configuration, list who builds that
configuration: `grep -rn -- '-configuration' Scripts .github` and the
scheme's actions. An archive made by hand in Xcode's Organizer gets no
address and is dormant; releases are made by `Scripts/archive.sh`.
