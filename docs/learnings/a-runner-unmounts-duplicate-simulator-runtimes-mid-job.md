# A hosted runner unmounts its duplicate simulator runtimes mid-job, and SimLaunchHost can die with them

Found 2026-12-08 (issue 641). Run 48075415139, the merge of #613, lost one
unit test on attempt 1 (iPad, `GamePageActionRowTests`) and one on attempt 3
(iPhone, `GetFreedoomTests`). Each was recorded only as `Test crashed with
signal term.`, and the rest of each suite passed after xcodebuild restarted
it. Nothing in the change caused either.

## The mechanism

The `xcode-27-arm64` image (20261123.0387.2, unchanged since before the
failures) registers some runtimes twice: once as a cryptex mount and once as
a disk-image fallback under `/Library/Developer/CoreSimulator/Volumes/`. At
boot these were tvOS 27.0 (24J360), watchOS 27.0 (24R362), and on some
runners the iPhone19-4 build of iOS 27.2 (24B91016s). `xcrun simctl runtime
list -v` shows the losing copy as `Unusable - Cryptex Mount Preferred`.

`simdiskimaged` sorts this out on its own schedule: a pass shortly after
login, and another when its 600 s rescan comes round (in the samples, about
5 and 10 to 13 minutes after the job started). Each pass logs `Image is a
duplicate of existing image … preferring cryptex variant` and unmounts the
fallback. SimLaunchHost has every runtime's `liblaunch` loaded, so the volume
is busy, the third attempt is `force=true`, and SimLaunchHost dies with
SIGBUS: `ktriageinfo` reads `Object has no pager because the backing vnode
was force unmounted`. The booted simulator's launchd then takes its daemons
down (`XPC_EXIT_REASON_SIGTERM_TIMEOUT` reports for logd, splashboardd and
others), and the test running in the app dies with them.

The crash does not happen every time. A probe runner watching an idle booted
simulator saw the second pass at +10.5 minutes with SimLaunchHost surviving.
Whether a test dies depends on what is running at that moment, which is why
it looked new on 2026-12-08: the image had not changed.

## What it looks like

- In the xcresult: `Test crashed with signal term.`, no assertion, and
  `Restarting after unexpected exit, crash, or test timeout` in the log about
  11 minutes later.
- In the result bundle's diagnostics (`xcresulttool export diagnostics`):
  `simctl_diagnostics/simdiskimaged.log` has the `Unmounting
  /Library/Developer/CoreSimulator/Volumes/…` lines, and
  `DiagnosticReports/SimLaunchHost.arm64-*.ips` has the SIGBUS.
- `unable to connect to "com.apple.instruments.deviceservice.lockdown"` is
  **not** the signature: it appears in green iPad jobs too.

There is no `simdiskimaged.log` file on the runner. Its lines are in the host's
unified log (`log show --predicate 'process == "simdiskimaged"'`).
`Scripts/report-runtime-unmounts.sh` reads them and the crash reports after
the test steps in `ci.yml` and `ui-tests.yml`. It prints
`WADDLE_RUNTIME_UNMOUNT_IN_WINDOW` and a warning when an unmount and a
SimLaunchHost crash both fall inside the step.

## What the jobs do about it

`Scripts/delete-unused-simulator-runtimes.sh` deletes every runtime except
the iOS versions the jobs pin. It starts in the background right after
checkout, and the jobs wait for it before touching a simulator. The forced
unmounts, and SimLaunchHost's crashes, then happen while nothing is booted.

Two things the probe runs showed, and the script handles:

- A delete can be refused while the daemon is busy with that image
  (`SimDiskImageError` code 24, `Please retry in 179s`). The tvOS 27.0 pair
  was refused this way, and the copy left behind was unmounted at +12.5
  minutes, mid-window.
- The daemon re-registers a deleted duplicate on its next scan. The tvOS
  pair came back with new ids.

So the script lists again and deletes again until only the kept runtimes are
left, within a deadline (7 minutes). It refuses to delete anything if a
kept runtime is missing, because a wrong pin would otherwise delete the
runtime the tests need.

A deleter that outlives its wait would be the hazard it exists to remove:
deleting, and so unmounting, while the tests run. So each `simctl` call has
its own time limit. The jobs also start it with `--start`, which keeps its
PID, and wait with `--finish`. When the wait runs out, `--finish` stops the
deleter, the call it is in, and any `simctl runtime delete` left under sudo.

Not measured: unmounting the `Volumes/` mounts by hand. That probe arm never
got a runner, and the control runs show the daemon mounting the fallback
again on a later pass, so on its own it would not last. Not tried: stopping
`simdiskimaged`, because simctl and xcodebuild need it to find any runtime.
