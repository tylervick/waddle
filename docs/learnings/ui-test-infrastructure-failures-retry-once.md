# Most red iPad UI runs were real; the simulator's own failures get one retry, and nothing else does

"The iPad UI legs keep failing" was measured on 2026-12-05 across every
`UI Tests` job from 2026-11-21 to 2026-12-06 01:30 UTC (358 runs; every
attempt's jobs via `actions/runs/<id>/jobs?filter=all`, each non-green job's
annotations and its own log, fetched by job id). The iPad leg exists from
2026-11-24 (issue 519).

## What the failures were

Jobs that reached a verdict, on push, nightly and dispatch, from 2026-11-24.
A full leg was one job until #600 (2026-12-05) and two shards after it, so
these count jobs, not runs. Two jobs cancelled by a person are left out.

| Class | iPad (64 jobs) | iPhone (66 jobs) |
|---|---|---|
| Green | 43 | 50 |
| Real defect, showed on iPad only: `testAPoseChangeKeepsTheHeroGamesActionsUpAndOnIt`, a popover arrow (fixed by #548) | 5 | 0 |
| Test-order / shared store: #602 (28 tests, fixed by #605) and #615 (fixed by #616), on both legs alike | 5 | 6 |
| A test's own iPad window resize: #627 (shelf 738 not > 832, possibly the app) and #628 (`restoreFullWidth` left the window at 375 pt) | 2 | 0 |
| Other test failures, once each (`TouchMenuTests` 0 of 5 taps, a fold's save warning, `LegacySaveLoadTests` on a branch) | 0 | 2 |
| Runner-side job cancel with only "The operation was canceled." (issue 415) | 6 | 0 |
| XCTest could not terminate the app (`Failed to terminate com.tylervick.waddle`) | 1 (+1 beside the #548 failure) | 0 |
| Other infrastructure: job never got a runner; artifact upload "The server is busy." after `TEST SUCCEEDED` | 2 | 0 |
| Timeout: the 90/120 min limits before #590 and #600 sized them; one 3 h nightly where `PlayTabTests` crawled (290 to 807 s per test, 2 h 08 m against 27 min) | 2 | 8 |
| **Failed** | **21 (33%)** | **16 (24%)** |

The iPhone's pull-request smoke (209 jobs, all iPhone) failed 9 times: 2
launch timeouts (issue 386), 1 background-assertion timeout, 2 "Timed out
while evaluating UI query", 1 #615, 3 the pull request's own change.

So of the iPad's 21: 12 were the tests or the app (5 + 5 + 2), all but #627
and #628 already fixed; 9 were the runner (6 + 1 + 2) or a limit that has
since been raised (2, one of them a crawling runner). The iPad and the
iPhone failed about equally often for real reasons; the difference is the
runner-side cancel, which hit only iPad jobs.

## The runner-side cancel stopped on 2026-11-30, cause unknown

Issue 415's signature, the job cancelled with only "The operation was
canceled.": in `ui-tests.yml`, six iPad jobs from 11-24 to 11-30 (five in
`Boot the simulator and wait for it to settle`, two of them 1 to 2 s after
`WADDLE_SIMULATOR_SETTLED` at load averages of 590 and 758 on 3 cores), and
no iPhone job. In `ci.yml` over the same days, 30 jobs, every one since #448
split the legs a `Unit tests (iPad)` job. The last of both was 2026-11-30
(10:22 and 11:11 UTC); none in the 36 iPad UI jobs and 55
`Unit tests (iPad)` jobs that ran since (their 3 cancels: two superseded pull-request runs and one job no runner took). The runner image was the same version before
and after (`xcode-27-arm64` 20261123.0387.2). A cancelled job has no verdict
for a retry inside the run, so the workflow records the runner instead: the
`Describe the runner after a cancel` step prints load, memory, disk and the
busiest processes when it happens again.

## What is retried, and what is not

`Scripts/ui-test-infra-retry.sh` reads the result bundle of a failed test
step. It allows one retry of the failed tests only when every failure message
in the bundle is one of four XCTest messages, anchored at XCTest's own words:
a launch timeout (386), a launched app with no process ID (396), a terminate
that failed (main at aedfbc7, run 47576578430), a background assertion that
timed out. An assertion anywhere in the run, a crash, a failure outside a
test, or more than three tests, and there is no retry. Its suite is
`Scripts/test-ui-test-infra-retry.sh`; against the real bundles it selects
aedfbc7's `SetupScreenOverlapTests` test and refuses the #627 assertion.

"Timed out while evaluating UI query" is deliberately not on the list: a
hung main thread in the app produces it too. Xcode's
`-retry-tests-on-failure` is not used because it cannot be scoped: it retries
assertion failures as well, and a test that passes on its second try
reports as passed.

A retried run is not a clean one, and says so: the job summary gets a
"UI test retried after an infrastructure failure: not a clean run" section,
each test a warning annotation with that title, and the log a
`WADDLE_UI_TEST_INFRA_RETRY test=... retry=passed|failed signature=...`
line. To count them over recent runs:

```bash
for r in $(gh run list --workflow ui-tests.yml --limit 50 --json databaseId --jq '.[].databaseId'); do
  for j in $(gh api "repos/{owner}/{repo}/actions/runs/$r/jobs" --jq '.jobs[].id'); do
    gh api "repos/{owner}/{repo}/check-runs/$j/annotations" \
      --jq '.[] | select(.title == "UI test retried after an infrastructure failure") | "'"$r"' \(.message)"'
  done
done
```

## Two traps met while measuring

- `gh run view --job <id> --log` for a job of attempt 1 of a re-run run
  printed attempt 2's log: two "failed" jobs read `** TEST SUCCEEDED **`.
  `curl -L` on `actions/jobs/<id>/logs` with a token returns the right
  attempt.
- A job's `cancelled` conclusion covers four different events here: a
  timeout ("has exceeded the maximum execution time"), a person ("The run
  was canceled by"), a superseded pull-request run ("Canceling since a
  higher priority waiting request"), and issue 415's runner-side cancel
  (that line alone). Read the annotations before counting.
