# A step whose timeout outlives its job's leaves no evidence when it hangs

"Run UI tests" in `ui-tests.yml` had a 180-minute limit inside jobs limited
to 110 (a shard) or 120 (a smoke job), so the job's limit always came first.
After that limit GitHub gives the later steps about five minutes. Usually
they got nothing done, and the job's own log was lost too
(`actions/jobs/<id>/logs` answers `BlobNotFound`):

- pull request 719's smoke job, twice (run 50015227646), about 105 minutes
  into a step that takes about 39;
- both iPad shards of the nightly of 2026-12-19 (run 50492237245), 91 and 77
  minutes into it, after settling for 17 and 32.

## What the later steps were doing

In six of the seven jobs looked at, "Describe the runner after a cancel" had
started and was still running when the five minutes ended, so nothing after
it ran. It takes 22 s when it works. Stopping the tests earlier would only
have moved that hang. So the steps that record a failure need limits too,
and the upload that matters most goes first.

## What one job that did leave its log shows

Job 154506585700 (iPad shard 2, 2026-12-17) was stopped the same way and
kept its log. Its first test started 63 minutes into the step, where 1 to 2
is normal; 50 of them passed between the step printing its class list and
xcodebuild printing its first line. The load average was 520 over the last
minute at the settle, and 387, 475 and 596 (1, 5 and 15 minutes) at the end,
on three cores. The 18 tests it finished
took about 8% longer than in a fast run. That runner was starved; its tests
were neither hung nor much slower. What starved it is not known, nor whether
the jobs without a log were the same.

Its result bundle was uploaded but cannot be opened (a `Staging` folder and
no `Info.plist`): xcodebuild was killed before it finished writing. After a
timeout, expect the job log and the simulator log to say which test was
running, and not the bundle.

## The rule

- A step that can hang must end before its job does, with room for the steps
  that record why. Where an earlier step's time varies (the settle took 5 to
  67 minutes), work the limit out from the time left:
  `Scripts/ui-test-step-budget.sh` does, and its header has the reserve.
- Every step after it has its own `timeout-minutes`.
- A step that records a hang has to run when the step times out, which is
  not a cancel. The runner marks a timed-out step failed and goes on with the
  job (actions/runner, `StepsRunner.cs`), so `cancelled()` stays false. Use
  `cancelled() || (failure() && steps.run.outcome == 'failure')`; without
  `failure()` the implied `success()` skips it.

A runner starved badly enough can still lose the evidence: these limits are
kept by the same machine.

## The check

`Scripts/test-ui-test-step-budget.sh` refuses a `ui-tests.yml` whose test
step does not take the worked-out limit, or with a later step that has none.

**Provenance:** 2026-12-17 and 2026-12-19, pull request 720.
