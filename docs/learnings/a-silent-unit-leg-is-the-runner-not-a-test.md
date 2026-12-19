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
with something the report did not name.

## Not known

What the machine is doing in the hole, and whether the hole and a lost runner
are one thing that sometimes ends. Why the Duo leg is spared (11 legs is few).
Whether the six legs with no log drew the new image: the first of them,
153156402169, started 15 hours before the first leg known to have.

The image cannot be pinned from a workflow, so there is no fix here. A lost
or limit-cut leg is re-run by hand, once.

## The measurement

`Scripts/runner-heartbeat.sh` runs beside xcodebuild in the unit-test step and
prints `WADDLE_HEARTBEAT` every 30 s: load, free memory, swap, the four
busiest processes. On the next slow leg, read the lines inside the hole:

- lines on time all through it: the machine was fine and something in the
  simulator hung; the busiest processes say what;
- a line marked `WADDLE_HEARTBEAT_LATE`: the machine did not run the script
  either, for the `late=` it gives.

It is no help when the log is lost with the runner, which five of six were.
Leaving something behind in that case needs a place off the runner that a
`run:` step can write to as it goes, and a job with `contents: read` has
none. A commit status per leg would do it (`statuses: write`, and a line in
every pull request's checks); that is the owner's call.

**Provenance:** 2026-12-19, the investigation of `main` run 50537281919.
