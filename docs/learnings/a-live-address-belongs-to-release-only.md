# An address that makes a build live belongs to Release only

Written 2026-12-28, for the pull request that pointed the app at the crash
report receiver (issues #750 and #753).

`WADDLE_CRASH_REPORT_URL` was one target-level build setting, empty while
the receiver did not exist. Filling it in where it stood would have made
every configuration live, and the tests run in Debug:

- `CrashReportTests.testDormantWithoutAnEndpoint` launches with no override
  to prove a build with no address shows nothing. With the address in Debug
  it would have found the sheet instead, and the next test to tap Send
  without its loopback override would have filed a report with the real
  receiver, which keeps what it is sent for 30 days.
- The loopback override (`WADDLE_TEST_CRASH_REPORT_URL`) protects a test
  that sets it. Nothing protected a test, or a developer's simulator, that
  did not.

So the setting is empty for the target and set under `Release:` in
`App/project.yml`. `Scripts/check-crash-report-endpoint.sh` holds that, and
the two things a person would otherwise have to remember:

- The expected address is read from the receiver (its one route in
  `wrangler.jsonc`, the path in `src/receiver.ts`), not written a second
  time, so moving either side alone fails the pull request that does it.
- No CI job builds Release. The archive is the only Release `Info.plist`
  there is, so `Scripts/archive.sh` runs the check on it before the export;
  a Release build with the setting empty would otherwise ship with crash
  reports silently off. The unit-test job runs it with `--debug` on the app
  it built.

The same shape will fit the next setting that points a build at something
real: empty by default, set for Release, and a check that reads the built
`Info.plist` of both.
