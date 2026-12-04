# A concurrency group holds one pending run, and `cancel-in-progress: false` does not protect it

`cancel-in-progress: false` stops a new run from cancelling the one that is
**running**. It says nothing about the one that is **waiting**: a group keeps
a single pending run, and a newer run arriving in the group replaces it. The
replaced run is cancelled within seconds and never gets a job, so it has no
log and no annotation to read.

`ui-tests.yml` paid for this twice (issue #590, measured 2026-11-30):

- **On `main`.** The header promised a run per merge, for attribution, and the
  block's comment said main's runs "are never cancelled". Three merges landed
  inside 67 seconds; the runs for `6cefc68` (46366158446) and `e6bb3b3`
  (46366226248) were cancelled 34 and 36 seconds after they were created, and
  only `d6cc364`'s ran. A red run on `main` can cover merges that never had a
  run of their own. `gh run list --workflow=ui-tests.yml --branch main` shows
  them: `cancelled`, with `updatedAt` seconds after `createdAt`.
- **On a branch.** The group was keyed on `github.ref` alone, and a dispatch
  runs one leg, so the two dispatches that make a full-suite branch signal
  (`-f leg=iPhone`, `-f leg=iPad`) shared a group. The iPad's run
  (46369869337) sat pending for 129 minutes until the iPhone's
  (46369865768) ended. The group now carries the leg for a dispatch.

**Before keying a group, list every way two runs can land in it**, and for
each ask whether the second should wait and whether a third may delete the
second. A run that must always happen needs a group no later run can share.

**A long wait is not always this.** Most of the queueing that day was the
account's limit of five concurrent macOS jobs, which was full for 546 of 745
minutes. A run held by its group has no job yet (`pending`); a run waiting
for a runner has a job whose `created_at` is long before its `started_at`
(`queued`):

```bash
gh api repos/tylervick/waddle/actions/runs/<id>/attempts/1/jobs \
  --jq '.jobs[] | [.name, .created_at, .started_at, .conclusion] | @tsv'
```

**Provenance:** 2026-11-30, issue #590.
