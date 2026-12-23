# A job GitHub never started is re-run for you, and only that

Some `runs-on: xcode-27` jobs never get a runner. GitHub cancels them after a
wait, and the run goes red though nothing of it ran. Measured 2026-12-20 to
12-23, that was 55 of 366 macOS jobs (38 on pull requests, 14 on main, 2
nightly, 1 dispatched), half of them within 15 minutes of being queued.

`.github/workflows/rerun-unacquired-jobs.yml` now re-runs such a run's failed
jobs when it ends, at most twice. `Scripts/rerun-unacquired-jobs.sh` decides,
its header states every rule, and `Scripts/test-rerun-unacquired-jobs.sh`
holds it to recorded runs. What follows is what had to be learned to write it.

## What a never-acquired job looks like

```bash
gh api "repos/tylervick/waddle/actions/runs/<run>/attempts/<n>/jobs?per_page=100" \
  --jq '.jobs[] | [.id, .name, .conclusion, .runner_id, (.steps | length)] | @tsv'
gh api repos/tylervick/waddle/check-runs/<job id>/annotations --jq '.[].message'
```

- The job is `cancelled`, with `runner_id` 0, an empty `runner_name` and no
  steps, and one annotation: "The job was not acquired by Runner of type
  hosted even after multiple attempts".
- **The annotation is the only thing that tells it apart.** A job still
  queued when a newer push cancels the run ("Canceling since a higher
  priority waiting request for ci-refs/pull/742/merge exists", run
  51226471708) or when a person does ("The run was canceled by @…", run
  50711693951) is also `cancelled` with runner 0 and no steps.
- **The run concludes `failure`, not `cancelled`**, and the jobs behind the
  lost one are `skipped`. A `cancelled` run is one that somebody or something
  cancelled.
- A job that hit `timeout-minutes` is `cancelled` too, with a runner, steps
  and "The job has exceeded the maximum execution time of …".

## What the re-run does, and what it is not allowed to do

- **`gh run rerun --failed` re-runs every failed and cancelled job of the
  run**, not the one you had in mind. Over 2026-12-10 to 12-23, 7 of 42
  attempts with a never-acquired job also had a job that failed, hit its
  time limit or was cancelled for another reason (run 50108022527: two
  iPhone shards got no runner, both iPad shards ran past 1h50m). Those runs
  are left alone. `gh run rerun --job` would name one job, but each call is
  a new attempt and a run takes one at a time.
- **A re-run joins the run's concurrency group again.** On a pull request the
  group cancels what is in progress, so re-running a run that a newer push
  has superseded cancels the newer run. Elsewhere the group keeps one pending
  run, so a re-run arriving while a newer run is queued or running can
  replace the one waiting
  ([a concurrency group holds one pending run](a-concurrency-group-holds-one-pending-run.md)).
  The script looks for a newer run of the same workflow, event, branch and
  repository first; this applies to a re-run made by hand just as much.
- **A job that succeeded is not run again; its result and outputs carry
  over.** In CI run 50108022596 the archive job got no runner after the gate
  had answered ship. In attempt 2 the gate job's `started_at` is attempt 1's:
  it did not run again, so `Scripts/release-due.sh` was not asked again, and
  the archive job asks nothing of its own. A build that shipped during the
  wait (a `testflight.yml` dispatched by hand, which is what a person reaches
  for when a release is stuck, or a later merge's) is therefore not seen:
  the re-run uploads the same commit a second time, or an older commit as
  the newest build. So **a run whose lost job is the release's own is never
  re-run from here** (review of pull request 744). The script knows such a
  job by the " / " GitHub puts in a called workflow's job names
  ("testflight / Archive and upload"), not by those names. When a unit or
  helper leg was the job lost, the release had not started; its gate runs
  for the first time in the re-run and answers from the tags as they then
  are.
- **A `workflow_run` workflow is main's copy, with this repository's token,**
  also for a run a fork's pull request started. It must take nothing from
  that run: no checkout of its commit, no artifact. The script is handed two
  numbers and reads the rest from the API as data.

## What is still yours

- A lost TestFlight archive job. Look at the newest `build-*` tag first: if
  it is at or past the run's commit, there is nothing to re-run. Pressing
  re-run has the hazard above whoever presses it; a step in `testflight.yml`'s
  release job that asks `release-due.sh` again would end it, and has not been
  written.
- A third loss in a row. The limit is counted in attempts, so a re-run made
  by hand spends it too. The workflow's run carries a warning; re-run by hand.
- A never-acquired job beside a real failure or a time limit (above).
- A run left because a newer one stood in its group. The newer run covers
  the same branch.
- A reworded annotation. The script compares the sentence whole, so a change
  of GitHub's wording brings back the red run, not a wrong re-run. Fix the
  sentence in the script and record a new fixture
  (`Scripts/fixtures/rerun-unacquired-jobs/README.md`).
- `workflow_dispatch`-only workflows (`testflight.yml` by hand, the App Store
  ones) are not watched.

**Provenance:** 2026-12-23, the owner's decision after the survey above. A
change to the workflow or the script first runs for real once it is on main;
a pull request can only run the suite.
