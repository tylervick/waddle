# A step whose timeout outlives its job's leaves no evidence when it hangs

A pull request's smoke-only `UI tests` job (no UI tests changed, so no
selection budget) ran "Run UI tests" under the step's fallback of 180
minutes inside a job limited to 120. When the step hung, the job limit
stopped it first. Every step after it was skipped, "Describe the runner
after a cancel", "Collect the simulator log" and the uploads included, and
the job's own log was gone too: `actions/jobs/<id>/logs` answered
`BlobNotFound` for both attempts of pull request 719's run 50015227646
(jobs 154174722639 and 154273772497). All that was left was the annotation
"The job has exceeded the maximum execution time of 2h0m0s" and the step
times (about 105 minutes in "Run UI tests", against about 39 when it
passed).

## The rule

A step that can hang must time out before its job does, with room for the
steps that record why. `ui-tests.yml` gives the smoke-only job's test step
70 minutes; a selecting job's budget already came from its selection.

And a step that records a hang has to run when the step times out, which
is not a cancel. The runner marks a timed-out step failed and goes on with
the job (actions/runner, `StepsRunner.cs`), so `cancelled()` stays false and
a step under `if: cancelled()` is skipped. "Describe the runner after a
cancel" now runs on `cancelled() || (failure() && steps.run.outcome ==
'failure')`; the `failure()` is needed, or the implied `success()` skips it.

## The check

None yet: a guard that reads the workflow's timeouts would be the next
step. Full and filtered jobs still run their test step under 180 inside a
110 or 120 minute job.

**Provenance:** 2026-12-17, pull request 719 at 7e2126a0. The same five
classes passed on `main`'s phone shard 1 at 69ed0d21 and locally (25
minutes on an iPhone 18 Pro, iOS 27.0), so what hung is still unknown.
