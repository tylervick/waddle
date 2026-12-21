# A unit leg that goes silent for an hour is the runner, not a test

From 2026-12-16 `Unit tests` legs began to take 45 to 90 minutes, to run into
the 90-minute job limit, or to end with "The hosted runner lost communication
with the server" and no log (`main` run 50537281919, job 155936915782). The
test that happened to be running looks guilty in the log, usually one of
`HeroCaptionFitTests`. It is not. Measured 2026-12-19 over every `Unit tests`
job from 2026-12-15 to 12-19 (188 legs, a re-run's copies counted once; each
log fetched by job id).

## What a slow leg's log shows

One hole. xcodebuild prints nothing for minutes, then carries on at its usual
pace, and the tests pass:

| Job | Leg | Silent for | Where the hole is | Ended |
|---|---|---|---|---|
| 154584981568 | iPad | 71.3 min | inside `testBothButtonsEndInsideEveryViewportWhereNewGameCanFit` | job limit, tests still passing |
| 154506905379 | iPhone | 57.0 min | inside `testTheLineCountIsSwiftUIsAtEveryWidth` | job limit, tests still passing |
| 154015413894 | iPhone | 56.5 min | inside `GamePageActionRowTests`, between two of 138 identical layouts | green, 82 min |
| 154070422430 | iPad | 35.9 min and 18.1 min | before any test: xcodebuild waiting on the simulator's `deviceservice.lockdown` | failed, tests never started |
| 154584982008 | iPhone | 31.0 min | before any test, in the wait for the simulator | green, 58 min |
| 155892639460 | iPhone | 27.7 min | inside `testBothButtonsEndInsideEveryViewportWhereNewGameCanFit` | green, 52 min |
| 154037973721 | iPad | 22.5 min | inside a `HeroCaptionFitTests` case | green, 46 min |

The hole is in a different place each time, and twice it is before the first
test. A lost leg that kept its log (155894118450) stops in the middle of
`TouchOverlayOpacityTests`, whose tests take a millisecond each and lay
nothing out, 45 minutes before GitHub gave the runner up. So the runner's own
agent stopped answering as well, which is the machine and not the app. The
tests take the blame because they are most of a leg's minutes.

## What it lines up with

The runner image. `xcode-27-arm64` went from 20261123.0387.2 to
20261216.0451.1 (and the "Hosted Compute Agent" from 20261111.635 to
20261207.648) between 2026-12-16 21:39 and 12-17 09:24 UTC, with both in use
in that window. The log's first lines name both.

| Image | Legs | With a hole of 10 min or more | Longest green leg |
|---|---|---|---|
| 20261123.0387.2, all three legs | 144 | 0 (longest hole 9.5 min, the first boot) | 44 min |
| 20261216.0451.1, iPhone and iPad (iOS 27.0 simulator) | 27 | 9 | 82 min |
| 20261216.0451.1, iPhone Duo (iOS 27.1 simulator) | 11 | 0 | 30 min |
| no log (five lost or cut at the limit, one superseded) | 6, all iPhone or iPad | unknown | |

Run 49966895637 is the same commit of `main` on both: the Duo and iPad legs
drew the old image and took 26 and 24 minutes, the iPhone leg drew the new
one and took 82.

Not a merge: the old image stayed quick through 12-17 on `main` and on every
branch, and the new one had a 10.7-minute hole on `main` at cff077c3 (job
153897312505), before #716 and #715 merged. Not a
runtime unmount (`Scripts/report-runtime-unmounts.sh` printed none in these
legs). Not memory, as far as one sample after the fact can say: 55 to 71%
free and under 400 MB of swap at the end of each. The load averages after a
hole were 250 to 750 on three cores, so the machine was running, and busy
with something that report did not name.

## What the machine is doing in the hole

`Scripts/runner-heartbeat.sh` runs beside xcodebuild in the unit-test step and
prints `WADDLE_HEARTBEAT` every 30 s: load, free memory, swap, the CPU in use,
the busiest processes, and how late the line itself came. The pull request that
added it drew a hole on its own iPhone leg (job 155992610915, image
20261216.0451.1, green after 70 minutes): no test output for 48.7 minutes
from 00:40:48, inside `testBothButtonsEndInsideEveryViewportWhereNewGameCanFit`.
Its iPad leg, with no hole, is the comparison (155992610926, 25 minutes).

| | Before the hole (00:37 to 00:42) | In the hole (00:42 to 01:28) | After (01:28 on) |
|---|---|---|---|
| Busiest process | `Waddle`, 75 to 100% | `geod`, `chronod`, `jetpackassetd`, `searchd`, `dasd`, `healthd`, `SpringBoard`, 35 to 90% each; `Waddle` not in the top four | `Waddle`, 97 to 100% |
| Load, one minute | 350 to 690 | 480 to 755 | falling from 690 to 170 |
| The line came late by | 0 to 18 s | 22 to 266 s, most over a minute | 0 to 3 s |
| Memory free; swap in use | 55 to 59%; none | 57 to 59%; 200 to 218 MB | 53 to 57%; falling |

So the machine was not stopped. It was running the simulator's own background
services (maps, widgets, Spotlight, asset downloads, the activity scheduler)
on all three cores for 45 minutes, a 30-second sleep took minutes to come
back, and the test host got little or nothing until they were done. A runner
agent starved the same way is what "lost communication" says of itself. It is
not memory.

The iPad leg never had those services at the top. Its first five minutes
after boot were other ones (`NewsToday2`, `ScreenTimeAgent`,
`STExtractionService`), its lines at most 55 s late, and then `Waddle`.

The same pull request's iPad leg then showed the worse form twice. Job
156028659142 lost its runner after 82 minutes, log and all. Its re-run,
156052062663, kept its log: the heartbeat printed at 03:41:05 and next at
04:18:39, 2,225 s late, with nothing between. The load averages over that gap
went from 465, 223, 100 to 467, 511, 489, so the clock ran and about 500
threads wanted a core the whole time, and a `sleep 30` did not come back for
37 minutes. The test output stopped for the same 35.6 minutes, inside
`FeedbackCaptureTests.testSaveWritesTheReportWithTheNoteAndSaysSo`, which
then failed its wait for a banner to go ("never went away"): a casualty, not
a defect, and the leg's only failure of 1,626 tests. A runner agent that
cannot run for half an hour is a lost runner.

## One hole with the CPU measured

Pull request 727 tried two things in front of the tests, with the heartbeat
running. One leg of it, job 156182902547 (iPhone, image 20261216.0451.1),
kept its log through a hole of 81 minutes before xcodebuild had started: no
compiler, no app, no test. What was running was the booted simulator and the
trial's own script, which had removed four of its services with
`simctl spawn <device> launchctl disable` and `bootout` and was on the
fifth, `dasd`. That pair of calls took from 11:42:38 to 13:04:02 to return;
the log does not say which of the two hung.

| | In that hole (46 lines) |
|---|---|
| `cpu=`, every process's CPU added up | 185 to 328%, median 297% of three cores |
| Load, one minute | 377 to 733 |
| The line came late by | median 33 s, 17 lines over a minute, one 641 s |
| Busiest | `maild`: top of 32 of the 46 lines, 63% on average |
| Next, averaged over the hole | `PromotedContentJetService` 32%, `promotedcontentd` 30%, `rapportd` 27%, `WidgetRenderer_Default` 23%, `backboardd` 20%, `cloudd` 19%, `configd_sim` 18% |
| Memory free | 58 to 65%, but for one line at 29% |

In the one hole measured, then, the three cores were in use by the machine's
own processes whenever a line was printed, and those were the simulator's
background services. That is one hole: nothing is printed inside a gap (641 s
here), the first hole's top four added up to about two cores, the second has
no lines at all for 37 minutes, and the seven before had no heartbeat. The
busy services are not the first hole's (`geod`, `chronod`, `jetpackassetd`
and `searchd` were the four already removed), so it is not a short list of
culprits, though one of them, `maild`, led this one. The load was already
428, with `cpu=` at 253%, in the last line before the hole, and the leg that
settled and passed was at 492 when it settled: a fresh boot is that busy
anyway, and what makes a hole is that it does not end. One leg cannot rule
out that the script's own removals set this one off.

## Two things tried, neither shown to help

Both on pull request 727, one run each, all on image 20261216.0451.1 where
the log says. Neither is in the repository.

| Tried before xcodebuild | Leg | What happened |
|---|---|---|
| Boot and wait for the simulator to settle, as the UI tests do (`Scripts/prepare-ui-test-simulator.sh`); run 50603937642 | iPhone, 156144905168 | `WADDLE_SIMULATOR_SETTLED` 223 s after boot, step 11.9 min, no hole, green in 39 min |
| | iPad, 156144905089 | the step took 28.1 min, then the leg lost its runner 46 min into the tests, log and all |
| Boot, then `launchctl disable` and `bootout` ten services (the first hole's seven and three asset and store ones); run 50615918764 | iPhone Duo, 156182902669 | all ten stopped in 4 min, 1,626 tests passed, 25 min |
| | iPhone, 156182902547 | the hole above, on the fifth service; never reached a test in 90 min |
| | iPad, 156182902581 | lost its runner 48 min into that step, log and all |

What that does and does not show:

- Waiting to settle was not tested on the leg that mattered. The script also
  exits 0 when its 900 s wait runs out (`WADDLE_SIMULATOR_NOT_SETTLED`), 28.1
  minutes fits that, and the log that would say is gone. So the iPad leg may
  never have settled. What is known is that the step does not prevent a lost
  runner, and that `UI tests` jobs, which have the same step, lose theirs
  too (156175921214, inside the step itself).
- Stopping the ten services was not tested on an iPhone or iPad leg either:
  on neither were all ten ever stopped. A stall can begin before the
  stopping is done, which is reason enough not to pursue it, but whether a
  simulator without those services stalls is not known.
- Three of the four iPhone and iPad legs were lost or stalled, against 9 of
  27 stalling before. Four legs cannot say it got worse; nothing got better.
- The tests do not need the ten services, at least on the Duo.

## What the image's maintainers say

The same thing is reported by others, and acknowledged, in
[actions/runner-images#15553](https://github.com/actions/runner-images/issues/15553)
("a booted iOS simulator pins the runner at load 400+ and never settles").
The maintainers believe the cause is the Xcode 27.3 release candidate, which
image 20261216.0451 added: it installs a newer CoreSimulator that every
Xcode on the machine shares
([#15534](https://github.com/actions/runner-images/issues/15534),
[#15374](https://github.com/actions/runner-images/issues/15374)). The
[release notes](https://github.com/actions/runner-images/releases/tag/xcode-27-arm64%2F20261216.0451)
list no other Xcode or simulator change. That is their belief and fits the
dates; nothing here proves it. Their pull request to remove the release
candidate, [#15551](https://github.com/actions/runner-images/pull/15551),
was still a draft on 2026-12-20, and their advice meanwhile is the 27.2
simulator runtime in place of 27.0.

## The 27.2 runtime instead of 27.0

That advice was tried on draft pull request 728 (2026-12-20): the iPhone and
iPad unit legs on the iOS 27.2 runtime, nothing else changed, three runs, all
on image 20261216.0451.1. "Silence" is the longest stretch without a line
from xcodebuild.

| Run | Leg | Job | Longest silence | Highest load | Lines over a minute late (worst) |
|---|---|---|---|---|---|
| 50635691000 | iPhone | 22.1 min | 168 s | 600 | 0 (44 s) |
| | iPad | 18.5 min | 122 s | 652 | 1 (67 s) |
| 50640654212, attempt 1 | iPhone | 17.5 min | 122 s | 622 | 0 (53 s) |
| | iPad | 16.9 min | 137 s | 571 | 1 (75 s) |
| 50640654212, attempt 2 | iPhone | 14.7 min | 160 s | 548 | 1 (77 s) |
| | iPad | 16.1 min | 138 s | 585 | 2 (100 s) |

On 27.0 the same day, same image:

| Run | Leg | Job | Longest silence | Where it sits |
|---|---|---|---|---|
| 50630125184 (pull request 727) | iPhone, 156228170142 | 49.1 min | 1,934 s | in the middle of the tests |
| | iPad | 19.8 min | 215 s | none of ten minutes |
| 50611158306 (`main`) | iPhone, 156167603210 | 42.8 min | 1,226 s, then 350 s | after the last test had passed |
| | iPad, 156167603173 | 32.2 min | 611 s | after the last test had passed |
| 50635761798 (`main`) | iPhone, 156244517298 | 30.2 min | 604 s | after the last test had passed |
| | iPad | cut at the job limit after 95 min | | no log |

These are not all one thing. Only the 1,934 s hole is the stall this file
describes, in a log that survives: silence in the middle of the tests on a
starved machine. The three silences after the last test are each ended by
xcodebuild's own line, `Failure collecting diagnostics from simulator: Timed
out after 600.0 seconds`. That may be the same trouble with the simulator or
may not; nothing here shows which. The sixth leg left no log to say what it
was.

The ten legs on 27.2 (these six and four on pull request 729) show neither
kind: no gap over 308 s, and that line in none of them. On 27.0 that day it
was one stall in the tests, three diagnostics timeouts and one leg cut with
no log, of six; in the days before, 9 of 27 legs with a hole of ten minutes
or more. That is good evidence and not proof: ten legs, on one afternoon and
evening, and with only one certain stall on 27.0 that day the comparison
leans on the days before. The load after a boot is as high on 27.2 as on
27.0 (518 to 838); what differs is that it ends.

The 1,934 s hole is the second with `cpu=` measured, and the first during
the tests with no trial script running: 270 to 308% in its 13 lines, ten of
them over a minute late, `WidgetRenderer_Default` on top of ten.

So the unit tests' pin, `SIMULATOR_OS` in `ci.yml`, is 27.2 since then. What
that gives up: the unit tests no longer run on the iOS 27.0 runtime. They run
on 27.2, and on 27.1 on the Duo. `App/project.yml`'s deployment target is iOS
26.0, which CI did not test before either. The measurements in the tests'
and learnings' comments that say "iOS 27.0" were taken there and have not
been taken again.

### The UI tests followed a day later

The UI tests were run on 27.2 as well, each leg once, whole suite, on the
same image (pull request 729):

| Leg | Shard | Settled after boot | Test step | Tests | Failed |
|---|---|---|---|---|---|
| iPhone, run 50656941317 | 1 of 2 | 155 s | 66 min | 109 | 1 |
| | 2 of 2 | 209 s | 62 min | 77 | 0 |
| iPad, run 50665872464 | 1 of 2 | 391 s | 70 min | 109 | 2 |
| | 2 of 2 | 271 s | 64 min | 77 | 0 |

No shard stalled and no runner was lost, where none of `main`'s last eight
iPad shard jobs on 27.0 had passed. But two tests failed on 27.2 every time
and passed on 27.0, and they were about the app, not the runner, so the UI
tests stayed on 27.0 for a day:

- `GamePageTests.testTheMenuRowsAtAnAccessibilitySizeBehaveLikeTheSystemPicker`,
  on both devices: iOS 27.2 insets a form row 20 pt where the test aimed its
  tap by 16
  ([ios-27-2-widens-a-form-rows-inset.md](ios-27-2-widens-a-form-rows-inset.md),
  issue #730).
- `PlayTabTests.testASheetSwipedAwayDoesNotComeBackAsTheColumnWhenTheWindowWidens`,
  on the iPad: iPadOS 27.2 keeps an empty column up beside the shelf, which
  the app now takes down
  ([ios-27-2-keeps-the-stray-column-up.md](ios-27-2-keeps-the-stray-column-up.md),
  issue #731).

With both fixed, the legs were run again on 2026-12-21 (pull request 738,
1b3605ed and the pin, still image 20261216.0451.1):

| Leg | Shard | Settled after boot | Test step | Tests | Failed |
|---|---|---|---|---|---|
| iPhone, run 50867875585 | 1 of 2 | 207 s | 73 min | 109 | 0 |
| | 2 of 2 | 229 s | 65 min | 77 | 0 |
| iPad, run 50904614608 | 1 of 2 | 468 s | 75 min | 109 | 0 |
| | 2 of 2 | 365 s | 71 min | 77 | 0 |

No shard stalled, none lost its runner and no test failed. The longest a
heartbeat line came late was 171 s, once; the rest of the four jobs' lines
were under two minutes late.

So `ui-tests.yml`'s `SIMULATOR_OS` is 27.2 since then, and there is one pin
again: `Scripts/check-simulator-pins.sh` holds `ui-tests.yml` and
`Scripts/check-red-green.sh`'s default to `SIMULATOR_OS` in `ci.yml`, as it
did before the two runtimes parted. What that gives up: nothing in CI runs on
the iOS 27.0 runtime any more. The UI tests run on 27.2 only, the unit tests
on 27.2 and, on the Duo, 27.1. A layout or a behaviour that differs between
27.0 and 27.2 is now seen on 27.2 alone: the two above are such differences,
and nothing here looks for a third in the other direction. The UI tests'
comments and the learnings that say "iOS 27.0" were measured there and have
not been measured again.

"Settled after boot" counts from the boot. The step that reports it took 12
to 17 minutes in these four jobs, because
`Scripts/prepare-ui-test-simulator.sh` does not boot until the host has been
up for ten minutes (it waited 436 to 457 s here); that wait is the script's
own, on any runtime, and not the stall.

### One UI shard's hole, read from the simulator's log

`main` run 50703075981 (d9c59352), "UI tests (iPad, shard 2 of 2)", job
156461066308, image 20261216.0451.1, iOS 27.0. No test failed: 29 passed,
and the watchdog stopped the step at its 107 minutes in the eighth of
thirteen classes (exit 124). The time had gone before the first test. The
simulator settled 221 s after boot at a load of 654; the step printed its
shard's classes at 01:36:30 and xcodebuild's first line came at 02:51:22,
74.9 minutes later, with nothing between. The same run's other iPad shard
settled at a load of 541 and passed.

The step had no heartbeat then, but a UI job uploads the simulator's log,
and over the hole it is nearly empty:

| | Lines in the simulator's log |
|---|---|
| 01:37:04 to 01:39:25, before | 4,478 |
| 01:39:25 to 02:51:07, 71.7 min | 86: one at 02:00:52, `=== system wallclock time adjusted` at 02:28:44, 43 at 02:33, 41 at 02:46 |
| 02:51:07 to 02:51:20, after | 17,646 |

`CoreSimulator.log`, the host's side, has no line from 01:33:31 to 02:51:12
either. The runner's agent was slow before the hole as well: the step
before took 75 s to print its own header.

That is not what the unit legs' measured holes looked like. There the
simulator's services held the three cores, and services that busy write to
the log. Here they wrote one line in 21 minutes and one in the next 28, and
the clock was put right in the middle. That fits a machine that was not
given the time by its host better than one busy with its own work, which is
the open question under "Not known" below. It is one job, and a count of log
lines is not a measurement of CPU: `logd` starved by the rest would look the
same.

Two earlier iPad shard jobs on `main` have the same hole in the same place
and kept their logs: 155945974115 (35.6 minutes before xcodebuild's first
line, then cut at the limit) and 156260269553 (12.8 minutes). Of the 23 UI
jobs in `main`'s nine runs before this one, 12 have no log to fetch (six
failed, six cancelled).

So "Run UI tests" in `ui-tests.yml` now runs the heartbeat too, and the next
hole in a UI job will have `cpu=` and the busiest processes in it, beside
the simulator's log. Nothing else was changed, and nothing was there to
change: a wait with a limit or a retry gives a starved machine no time back,
and stopping xcodebuild early wedges CoreSimulator
([killed-xcodebuild-wedges-coresimulator.md](killed-xcodebuild-wedges-coresimulator.md)).
Such a job was re-run by hand, once, while the UI tests were on 27.0. The
holes above are all from 27.0; none has been seen in a UI job on 27.2, in
the eight shard jobs run there.

Look at this again when a job's "Set up job" step shows an `xcode-27-arm64`
image newer than 20261216.0451: whether 27.0 is quick again there, whether
27.2 still is, and, if both are, whether the heartbeat has done its work.
If 27.0 is quick again, a leg on it gets back the coverage given up above;
whether that is worth a fourth leg's runner is the owner's call
([five-macos-runners-and-what-asks-for-them.md](five-macos-runners-and-what-asks-for-them.md)).

## Not known

- Why this happens on the new image and not the old, beyond the maintainers'
  belief above.
- Whether the machine is busy with its own work or is not being given the
  time by its host. In the two holes with `cpu=` it was its own work, near
  300%; in the first hole the busiest four added up to about two of the
  three cores; the second printed nothing for 37 minutes. Near 300% in a
  hole is the simulator's work, far under it is the host.
- Whether a lost runner's log would show the same thing. A lost one leaves
  nothing.
- What those services are doing for an hour. Most of them are ones that talk
  to the network, which is a guess from their names: nothing here measured
  the network.
- Whether the test host is starved or blocked on one of them. Three holes
  begin just after the app logs `[Client] XPC connection invalidated`
  (155992610915, 154584981568 and 154037973721), which may mean something or
  nothing.
- Why the Duo leg is spared (11 legs is few).
- Whether the six legs with no log drew the new image: the first of them,
  153156402169, started 15 hours before the first leg known to have.

## What to do with one

The image cannot be pinned from a workflow. Moving the legs to the 27.2
runtime (above) is a way round it, not a fix. A lost or limit-cut leg is
re-run by hand, once. `ui-tests.yml`'s settle step waits
for these same services, which is likely why its settles ran to 67 minutes on
27.0 in the same days
([a-step-that-outlives-its-job-leaves-no-evidence.md](a-step-that-outlives-its-job-leaves-no-evidence.md)).

On the next slow leg read the `WADDLE_HEARTBEAT` lines inside the hole: `cpu=`,
what is busiest, whether `Waddle` is there at all, and how late the lines
are. Up to a minute late is ordinary while a simulator boots; a line more
than 60 s late carries `WADDLE_HEARTBEAT_LATE`.

The heartbeat is no help when the log is lost with the runner, which five of
six were. Leaving something behind in that case needs a place off the runner
that a `run:` step can write to as it goes, and a job with `contents: read`
has none. A commit status per leg would do it (`statuses: write`, and a line
in every pull request's checks); that is the owner's call.

**Provenance:** 2026-12-19 and -20, the investigation of `main` run
50537281919 and pull requests 723, 727, 728 and 729; the UI tests' move on
2026-12-21, pull request 738.
