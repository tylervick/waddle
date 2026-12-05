# A sharded UI leg runs only the classes its list names

Before issue #599 a full leg of `ui-tests.yml` ran `-only-testing:WaddleUITests`,
so a new test class ran on the next push to `main` without anyone doing
anything. A full leg now runs as shard jobs, each given its classes by
`.github/ui-test-shards.txt`, and a class that is in no line runs in no shard
while every shard stays green: the same way a suite no workflow named ran
nowhere (`a-suite-no-workflow-names-runs-nowhere.md`).

**`Scripts/check-ui-test-shards.sh` is the check**, for this and for the
order trap below, in two modes. With `--built`, every full shard runs it on
the tests its own build contains (`xcodebuild -enumerate-tests`), so a class
counts however it is declared; that is the authority. Without it, the plan
job and `ci.yml`'s helper job run it on the Swift sources before any build, as
an early warning only: a one-line scan cannot see a class behind
`@available(...)` or `@objc(Name)`, with its superclass on the next line, or
derived through a `typealias`, and PR #600's review proved each. When you add
a class to `App/UITests`, add a line for it; tests added in an `extension` of
an existing class need none.

## Things that were measured while building it, so nobody re-measures them

- **An artifact drops executable bits and symlinks.** `upload-artifact` zips
  the files and every one comes back `644`, which leaves an `.app` that will
  not launch. The shared build goes up as one tar, which keeps both (probe
  run 47432874422: a `755` file and a symlink survived the round trip).
- **A re-run of a failed shard can use the build it did not re-run.**
  `gh run rerun --failed` re-runs only the failed jobs; the build job keeps
  its attempt-1 result, and `download-artifact` in attempt 2 finds the
  attempt-1 artifact by name (same probe, attempt 2). Uploading a result
  bundle under the same name in attempt 2 also succeeds. So the "CI failed
  on main" automation's re-run of a launch flake still works per shard.
- **Build for every simulator, or the iPad shards run an iPhone build.** The
  shared build uses `-destination 'generic/platform=iOS Simulator'` with
  `ARCHS=arm64` (`generic-simulator-destination-adds-x86_64.md`), so one
  product serves the phone and the iPad legs.
- **`-enumerate-tests` lists the built bundle without running it**, in about
  a minute on a booted simulator, and refuses to overwrite an existing
  `-test-enumeration-output-path`. An `@objc(Name)` class is listed, and
  must be sharded, under its runtime name. `import Testing` does not resolve
  in this UI test target, and neither does a `package` declaration, so
  neither can hide a test here.
- **An empty `-only-testing` list is the whole suite.** A shard number with no
  classes would run everything, and pass. `Scripts/ui-test-shards.sh` refuses
  to print an empty shard, and the check refuses a gap in the numbers.

## The classes are not independent, so a shard is a slice of their order

Many classes launch without `WADDLE_RESET_STORE` and start from the store the
class before them left. A first layout, balanced by time alone, gave
`OversizedDiskIconTests` `LegacySaveLoadTests` as its predecessor instead of
main's `MenuStateAcrossSessionsTests`, and 29 tests in that shard failed (64
assertion failures) on a shelf with no Freedoom tile (run 47433922913, job 145395486394; issue #602). Nothing in the
tests said so; every one of them passes on `main`.

So each shard is one contiguous run of the class order (xcodebuild runs a
bundle's classes in byte order of the name), and the check refuses any other
layout. Every class then follows the class it follows on `main`, except a
shard's first, which starts on a fresh simulator as a whole leg's first class
does. The cost is balance: the only sensible cut, after `PlayTabTests`, gives
the iPad 59.3 / 39.6 minutes of tests where a time-balanced cut gave 49.4 /
49.4. Revisit it only once #602 makes the classes independent.

A shard also pays about 15 minutes of simulator settling
(`ui-test-launch-flakes-and-the-wallpaper-gallery.md`), and the account runs
five macOS jobs at once (`a-concurrency-group-holds-one-pending-run.md`), so
more shards stop paying off quickly. To move the cut, take per-class times
from a full run:

```bash
gh api --allow-escape-sequences repos/tylervick/waddle/actions/jobs/<job>/logs |
  grep -A1 -E "Test Suite '[A-Za-z]+Tests' (passed|failed)" |
  grep -oE "Test Suite '[A-Za-z]+'|\([0-9.]+\) seconds"
```

**Provenance:** 2026-12-04, issue #599.
