# Five macOS jobs run at once, oldest first, and a job waits longer than it runs

Every `runs-on: xcode-27` job competes for the same few runners. Measured on
2026-12-14 over the runs of 2026-12-10 to 12-14 (353 macOS jobs that got a
runner, 13,300 runner-minutes):

- **Five at a time.** The number of this repository's macOS jobs running was
  exactly five for 2,058 of 5,635 minutes and never more. Of 236 jobs that
  waited over two minutes, 217 started within 90 seconds of another one
  ending. GitHub documents five concurrent macOS jobs for Free, Pro and Team
  accounts (<https://docs.github.com/en/actions/reference/limits>); the
  account's plan was not read, so the cause is inferred from the fit.
- **Oldest first.** Of 139 delayed unit-test and helper jobs, 120 were the
  oldest job waiting when they started. There is no priority: a merge's jobs
  stand behind every pull-request job queued before them.
- **The waits.** A pull request's unit legs waited a median 26 to 32 minutes
  (p90 85 to 102) and ran 28. On `main`, the TestFlight archive waited a
  median 53 minutes for a 14-minute job.
- **Who asks.** A pull request asked for four macOS jobs at once (three unit
  legs, the helper suites: about 98 runner-minutes) and a fifth if it touched
  the app (the UI smoke, a median 66). A merge asked for those four, then the
  UI build and four shards (about 320 runner-minutes; main's UI runs were 39% of all
  macOS time in the window, pull requests' unit legs 24%), then the archive. The peak was 21 jobs wanted at once.
- **Where a unit leg's 28 minutes go.** About 2 compiling, 5.5 on the
  simulator's first boot, 17 to 23 of tests, of which `HeroCaptionFitTests`
  is 12 to 18 on each of the three devices.

What was done about it:

- `ci.yml`'s `helper-suites-linux` runs, on Ubuntu, the suites whose scripts
  workflows run on Ubuntu. Four of them left the macOS job; six stay in it
  as well, because a person is also told to run their scripts from a Mac
  (the first version of this change moved those too, and a review caught
  `fetch-testflight-feedback.sh --download` in the README). An Ubuntu job
  starts at once.
- `Scripts/ui-tests-due.sh` answers whether a push to `main` changed anything
  the UI tests can see since they last passed; `ui-tests.yml`'s plan job
  skips the build and the shards when it did not. Its header says why it
  measures from the last green run that ran the shards and not from the
  previous commit (see also
  [a concurrency group holds one pending run](a-concurrency-group-holds-one-pending-run.md)).
- A pull request's unit legs start two at a time (`max-parallel`), so its
  third queues behind a merge that arrived meanwhile.
- `HeroCaptionFitTests` runs on the Duo leg only (2026-12-19; one leg was the
  owner's decision, because it does trade coverage: of the iPad's 2x scale
  and the other two legs' runtime, iOS 27.0 then and 27.2 since 2026-12-20). `Scripts/check-unit-leg-skips.sh` refuses a
  matrix in which it runs nowhere or another class is skipped.

**Before adding a macOS job, or a leg to a matrix, count it against five.**
If its script runs on Ubuntu and on no Mac, a runner's or a person's, put it
there; grep the README, `docs/` and `.claude/skills` for the script first. A job that only decides
something (a plan, a gate) never belongs on macOS.

Not done, because each trades coverage or needs the owner: skipping a pull
request's unit legs when it changes nothing they read (the release gate
refuses an `if:` on a job `testflight` needs,
`Scripts/check-release-gate.sh` rule 5); `rebaseWhen: conflicted` for
Renovate; capping main's UI shards with `max-parallel`.
