# `runs-on` can read a variable, and a job for a runner that is away waits a day

`ci.yml`'s unit-test legs take their runner from the repository variable
`MAIN_UNIT_TEST_RUNNERS` on the first attempt of a push to `main`
([the runner](../self-hosted-runner.md)). What follows was measured on a
throwaway branch on 2026-12-30, with Ubuntu labels standing in for the two
kinds of runner, because the documentation says little of it.

- **`runs-on` evaluates `github`, `vars`, `matrix` and `fromJSON`.**
  `fromJSON(vars.X || '{}')[matrix.slug] || 'xcode-27'` routes each leg of a
  matrix by a JSON object and falls back for a leg the object does not name,
  for an unset variable, for JSON that is not an object and for an empty
  string (run 52890653130).
- **`&&` short-circuits.** A value that is not JSON behind a false test is
  never parsed, which is what keeps a mistyped variable away from pull
  requests.
- **A `runs-on` that cannot be evaluated makes no job at all.** The legs are
  never created, the run concludes `failure`, a job that `needs:` them is
  skipped, and `gh run view` shows no annotation saying why (run
  52890977945). It fails closed, quietly.
- **A number is passed on as a label.** `{"iphone":5}` asked for a runner
  labelled `5`, and waited.
- **A label no runner has does not fail. It queues**, for up to 24 hours on a
  self-hosted label, and no `timeout-minutes` counts meanwhile. On `main`
  every later merge waits behind it in the concurrency group, and
  `rerun-unacquired-jobs.sh` never sees it, because the run has not ended.
- **A run held in a concurrency group has no jobs to look at.** It is
  `pending` with an empty job list until the run ahead of it ends, and 6 of
  40 pushes to `main` in December waited like that, from 6 to 112 minutes.
  A watcher started by `workflow_run: requested` that reads "no jobs" as
  "nothing to watch" leaves before the legs exist, which the first version
  of the watchdog did (review of pull request 803).
- **A run's status does not say whether it has started.** A run with jobs
  is `queued`, not `in_progress`, while its jobs wait for runners, and was
  seen `queued` with two jobs finished (run 52917037735 of `main`,
  2026-12-31) and even with one running (run 52917228553). Only the job list tells a held run (no jobs)
  from one under way. The watchdog's second version trusted the status and
  would have watched nothing while GitHub's macOS jobs queued.
- **A re-run evaluates `runs-on` again**, with the new `github.run_attempt`,
  for `gh run rerun` and for `--failed` after a cancel alike. That is the way
  out: the expression tests `github.run_attempt == 1`, so cancel and re-run
  puts the legs on GitHub's runners (run 52892756497, attempts 1 and 2).
- **An ephemeral runner needs a new registration for every job**, and a
  registration token lives an hour. "A fresh machine per job" therefore
  means a standing credential that can mint them, with Administration write
  on the repository. The document weighs that against a runner registered
  once.
- **Nothing limits which workflow may ask for a repository's runner on a
  personal account.** The label is as good as public. What stands in front
  of a fork is the approval setting and nothing else.

The checks: `Scripts/check-runner-switch.sh` refuses any other road to the
runner and the expression with a test taken out;
`Scripts/self-hosted-queue-watchdog.sh` is what cancels and re-runs.

**Provenance:** 2026-12-30, the work that added the switch. No runner existed
yet; nothing here was measured on one.
