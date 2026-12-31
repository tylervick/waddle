#!/bin/bash
# Answers the one question testflight.yml's gate asks before it spends a macOS
# runner on a merge to main: has anything that goes into the binary changed
# since the last build shipped? And, first, is this commit even the newest
# thing main has: a commit behind a build that already shipped is `no`.
#
# Prints `yes` or `no` on stdout and exits 0 for BOTH. A merge that ships
# nothing is a normal answer, not a failure. A non-zero exit for "nothing to
# ship" would paint every docs merge red, and a red run nobody needs to act on
# is how the real ones stop being read.
#
# "Goes into the binary" is defined by exclusion, in NON_BINARY_PATHS below: a
# path not listed there is assumed to reach a tester, so a new top-level
# directory ships until someone says otherwise. The other default -- an
# allowlist of build inputs -- would quietly stop shipping the day a source
# directory was added or renamed, and nothing would be red.
#
# Exits non-zero only when the question cannot be answered at all: outside a
# git repository, against an unborn HEAD, or when build-* tags exist but none
# is reachable from HEAD.
#
# That last case is why this does not simply treat "no tag found" as a
# bootstrap. testflight.yml checks out with fetch-depth: 0 because a depth-1
# clone has neither the build-* tags nor the history behind them -- the trap
# already documented in that file for Scripts/whats-to-test.sh, which quietly
# takes its bootstrap fallback and ships the wrong notes. The equivalent
# silent fallback here would be worse: a `yes` every night forever, shipping a
# duplicate build each time while reporting success. So it fails closed.
#
# The measurement is `git describe`, which orders tags by ANCESTRY. Ranking
# them as text instead puts build-9 above build-10 and measures from the older
# tag -- see case 5 of Scripts/test-release-due.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# What does NOT reach a tester. Each entry is a git pathspec exclusion, applied
# on top of `.` in the diff below. Deliberately short and deliberately
# conservative: Scripts/ as a whole stays IN, because archive.sh, build-engine.sh,
# vendor-woof.sh and patches/ decide what the binary is, and only the suites
# and the CI guards are named out. mise.toml stays in for the same reason (it
# pins xcodegen and the toolchain); .config/mise.toml, which by its own rule
# pins only tools no build step runs, is out. Design/ is out because its rendered output
# is committed under App/, which is what ships.
#
# Note the ORDER of consequences when this list is wrong. An entry too broad
# means a code change ships one merge late (the next binary-touching merge
# carries it, since the range is measured from the tag, not from the previous
# merge). An entry too narrow means a build nobody needed. Both are cheap;
# neither is silent, because Scripts/test-release-due.sh pins the shape.
NON_BINARY_PATHS=(
    ':(exclude)docs/'
    ':(exclude)Design/'
    ':(exclude)App/Tests/'
    ':(exclude)App/UITests/'
    ':(exclude)Scripts/test-*.sh'
    ':(exclude)Scripts/check-*.sh'
    # This script. It decides WHETHER to ship and is no part of what ships; a
    # change to the gate must not, by itself, send testers a build identical
    # to the one they have.
    ':(exclude)Scripts/release-due.sh'
    ':(exclude)Scripts/fixtures/'
    # The icon pipeline. Like Design/, its output reaches a tester only once
    # it is committed under App/ (AppIcon.icon, the wordmark imageset), which
    # this diff sees; Scripts/check-icons-fresh.sh keeps the two in step. A
    # change here alone -- the Pillow pin and its lock, PR #473 -- changes
    # nothing that ships.
    ':(exclude)Scripts/build-mark.py'
    ':(exclude)Scripts/build-mark.py.lock'
    ':(exclude)Scripts/render-icons.sh'
    ':(exclude)Scripts/extract-freedoom-glyphs.py'
    # Draws the App Store creative assets into docs/app-store/. The store shows
    # them; no build reads them.
    ':(exclude)Scripts/build-creative-assets.py'
    ':(exclude)Scripts/build-creative-assets.py.lock'
    # The UI-test workflow's helpers. ui-tests.yml is their only caller: they
    # boot and settle the simulator, pick, shard and retry the UI tests, and
    # read the simulator log, after the build they test is made. None is read
    # by archive.sh or by App/project.yml, so none can change the archived
    # app. Named one by one, not by a `ui-test-*` pattern, so a new script in
    # Scripts/ still ships until someone classifies it (case 15 pins that).
    # Before this, merging #618 and #629 each made a build due with the app
    # unchanged.
    ':(exclude)Scripts/prepare-ui-test-simulator.sh'
    ':(exclude)Scripts/ui-test-infra-retry.sh'
    ':(exclude)Scripts/ui-test-launch-report.sh'
    ':(exclude)Scripts/ui-test-selection.sh'
    ':(exclude)Scripts/ui-test-shards.sh'
    ':(exclude)Scripts/ui-test-step-budget.sh'
    ':(exclude)Scripts/ui-test-watchdog.sh'
    # Re-runs a CI or UI Tests run whose job GitHub never gave a runner.
    # rerun-unacquired-jobs.yml is its only caller, on Ubuntu, after a run has
    # ended; nothing that builds or archives the app reads it.
    ':(exclude)Scripts/rerun-unacquired-jobs.sh'
    # Cancels and re-runs a CI run of main whose legs the self-hosted runner
    # did not take. self-hosted-queue-watchdog.yml is its only caller, on
    # Ubuntu, beside a run that is under way; nothing that builds or
    # archives the app reads it.
    ':(exclude)Scripts/self-hosted-queue-watchdog.sh'
    # The demo differential: a macOS command-line build of the engine that
    # replays upstream's regression demos. demo-differential.yml and a
    # developer are its only callers; archive.sh, build-engine.sh and
    # App/project.yml read none of it, so none of it can change the archived
    # app. (Its pin file is under Scripts/fixtures/, already out.)
    ':(exclude)Scripts/demo-differential.sh'
    ':(exclude)Scripts/demo-differential.py'
    ':(exclude)Scripts/demo-host/'
    # The mise config for tools that never reach the binary (uv). Only this
    # one file: mise.toml stays IN, and so does any other mise config, which
    # could pin a build tool.
    ':(exclude).config/mise.toml'
    # The crash report receiver (issue #753): a Cloudflare Worker with its own
    # deploy workflow. Nothing under it is read by a build, archive or engine
    # script, so nothing under it reaches the binary. Only this
    # directory and the next: anything else added under Server/ ships until
    # someone classifies it.
    ':(exclude)Server/crash-report-receiver/'
    # The help and privacy page at waddle.page: static files with their own
    # deploy workflow, by its full path for the same reason.
    ':(exclude)Server/support-page/'
    ':(exclude).github/'
    ':(exclude)*.md'
    ':(exclude)COPYING'
    ':(exclude)renovate.json'
    ':(exclude)orca.yaml'
)

# Settle the repository question before interpreting any later failure as "no
# tag". Without this, `git describe` failing outside a repository is
# indistinguishable from it failing in a repository that has never shipped --
# and those two want opposite answers.
if ! git rev-parse --verify -q HEAD >/dev/null 2>&1; then
    echo "error: no HEAD commit to measure from -- not a git repository, or one with no commits yet" >&2
    exit 1
fi

# Is this commit BEHIND a build that already shipped? Then there is nothing to
# ship from it, whatever it changed: answer `no`, and say why on stderr.
#
# This is what makes re-running an old run safe. `main` run for commit A has a
# test job cancelled (issue #415), so its release is skipped. Merge B lands,
# goes green and ships build-307. Someone then re-runs A's failed job, and
# GitHub re-runs the release behind it, at A. Measured by ancestry alone, as
# below, build-307 is not reachable from A, so the nearest tag is build-306,
# "main moved", and A would be archived and uploaded as build 308: an older
# tree than 307, delivered to testers as the newest build. (Review of pull
# request 448; reproduced there in a scratch repository.)
#
# The newest build is the highest NUMBER, the same reading testflight.yml's
# build-number step takes, and `--sort=-v:refname` so that build-10 is above
# build-9. Only "HEAD is strictly behind it" is refused. A newest tag that is
# on neither side of HEAD (a retry tagged off the main line) is left to the
# measurement below, because refusing that would stop every release for good
# while printing `no`, which reads exactly like a quiet week.
if ! all_build_tags="$(git tag --list 'build-*' --sort=-v:refname)"; then
    echo "error: could not list tags to find the newest shipped build" >&2
    exit 1
fi
newest_build="$(printf '%s\n' "$all_build_tags" | grep -E '^build-[0-9]+$' | head -n 1 || true)"
if [ -n "$newest_build" ]; then
    head_sha="$(git rev-parse HEAD)"
    # `^{commit}` so an annotated tag is compared as the commit it names.
    newest_sha="$(git rev-parse "$newest_build^{commit}")"
    if [ "$head_sha" != "$newest_sha" ]; then
        # 0: HEAD is an ancestor of the newest build. 1: it is not. Anything
        # else is git failing, which must not be read as either answer.
        behind=0
        git merge-base --is-ancestor "$head_sha" "$newest_sha" || behind=$?
        case "$behind" in
            0)
                echo "release-due: HEAD ($head_sha) is behind $newest_build, which has already shipped; nothing is shipped from an older commit. If this is a re-run of an old run, the build you want is the one main's newest run made." >&2
                echo no
                exit 0 ;;
            1) ;;
            *)
                echo "error: could not tell whether HEAD is behind $newest_build (git merge-base exited $behind)" >&2
                exit 1 ;;
        esac
    fi
fi

# `--match 'build-*'`: those are the only tags a release pushes. v* tags mark
# marketing versions and move on a different cadence, so matching every tag
# would measure from whichever happened to be newest.
#
# A failure here means no matching tag is reachable. The repository question is
# already settled above, so the non-zero status IS the answer rather than an
# error, and the `if` is what keeps `set -e` from treating it as fatal.
if last_build="$(git describe --tags --match 'build-*' --abbrev=0 HEAD 2>/dev/null)"; then
    # `--count` rather than a pipe to `wc -l`: an empty rev-list prints
    # nothing, and `wc -l` would answer 0 for both "no commits since" and a
    # walk that failed outright. This form aborts under `set -e` instead.
    ahead="$(git rev-list --count "$last_build..HEAD")"
    if [ "$ahead" -eq 0 ]; then echo no; exit 0; fi

    # main moved. Did any of it reach the binary? `git diff --name-only`
    # with pathspec exclusions lists what changed OUTSIDE the non-binary
    # paths; an empty list means every change since the tag was docs, tests,
    # workflow or tooling, and a tester holding this build could not tell it
    # from the last one. Captured as an assignment rather than piped to
    # `wc -l`, for the same reason as `--count` above: a failed diff must
    # abort under `set -e` rather than read as "nothing changed".
    changed="$(git diff --name-only "$last_build" HEAD -- . "${NON_BINARY_PATHS[@]}")"
    if [ -n "$changed" ]; then echo yes; else echo no; fi
    exit 0
fi

# No reachable build-* tag. Two very different situations arrive here and only
# one of them is safe to ship on, so the tag list is measured rather than
# assumed. Testing the status separately from the output is deliberate: a
# masked failure would read as an empty list, which is the permissive answer.
# See docs/learnings/masked-exit-status-fails-open.md.
if ! build_tags="$(git tag -l 'build-*')"; then
    echo "error: could not list tags to tell a bootstrap from a truncated history" >&2
    exit 1
fi

if [ -n "$build_tags" ]; then
    echo "error: build-* tags exist but none is reachable from HEAD; refusing to guess." >&2
    echo "error: a shallow clone looks exactly like this -- check out with fetch-depth: 0." >&2
    exit 1
fi

# Genuinely never shipped. The first release should not need a human.
echo yes
