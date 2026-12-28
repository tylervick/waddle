#!/bin/bash
# Answers the one question ui-tests.yml's plan job asks before a push to main
# spends four macOS runners for eighty minutes each: has anything the UI tests
# can see changed since they last passed on main?
#
# The incident: measured over 2026-12-10 to 12-14, a push to main ran the full
# suite on both devices whatever the merge changed, about 320 runner-minutes
# a time on an account that runs five macOS jobs at once. Five of the nineteen
# merges in that window changed only the release path (archive.sh, the
# bundled-notices guard and its manifest, whats-to-test.sh, a README): the
# suite ran on a tree whose app, tests and workflow were the ones it had
# already passed on, while pull requests and the TestFlight archive waited an
# hour for a runner.
#
# Prints `yes` or `no` on stdout and exits 0 for BOTH, as release-due.sh does.
# `no` means: the newest green run of this workflow on main that really ran
# the shards tested a commit HEAD descends from, and nothing has changed
# since outside NOT_SEEN_BY_UI_TESTS below. The reason is on stderr.
#
# Measured from the last GREEN run that RAN THE SHARDS, not from the previous
# commit, for two reasons:
#   - main's runs share a concurrency group that keeps one pending run, so a
#     merge's run can be replaced before it starts (issue #590). Its changes
#     are then tested by nobody until a later run covers them, and "this merge
#     changed nothing" would skip that later run.
#   - a run this script answered `no` for is green and tested nothing. It
#     must never become the base of the next measurement.
# A red run is no base either: while main is red the suite keeps running, so
# the newest run on main shows the failure instead of a skip above it.
#
# "Can see" is defined by exclusion, like release-due.sh's list: a path not
# named in NOT_SEEN_BY_UI_TESTS is assumed to reach the UI tests, so a new
# directory or script runs the suite until someone says otherwise.
#
# Exits non-zero when the question cannot be answered: a failed query (a
# missing gh is one), not a git repository. The caller must then run the suite (ui-tests.yml
# does, with a warning); a failure here must never be read as `no`.
#
# Needs GH_TOKEN (actions: read), GITHUB_REPOSITORY, and the history back to
# the base commit (fetch-depth: 0). GITHUB_RUN_ID, when set, is the run asking
# and is never its own base.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

WORKFLOW_FILE=ui-tests.yml
# How many green runs to look back through for one that ran the shards. Runs
# that were answered `no` are green and have none, so several in a row is the
# normal case; past this many, run the suite.
LOOK_BACK=20

# What the UI tests cannot see. Each entry is a git pathspec exclusion applied
# on top of `.`; `glob` so that `*` stops at a `/` and `*.md` means the files
# at the top level only (App/ carries Markdown the app bundles).
#
# Scripts/ as a whole stays IN: ui-tests.yml, the setup-waddle-build action
# and App/project.yml run scripts from it, and those run others. Only what
# none of them reaches is named, one file at a time and never by a pattern
# wider than the suites, so a new script is seen until someone classifies it.
# Scripts/test-ui-tests-due.sh checks every name here against those three
# files and everything they reach, and refuses a name that no longer exists.
NOT_SEEN_BY_UI_TESTS=(
    ':(exclude,glob)docs/**'
    ':(exclude,glob)Design/**'
    ':(exclude,glob)*.md'
    ':(exclude,glob)COPYING'
    ':(exclude,glob)renovate.json'
    ':(exclude,glob)orca.yaml'
    ':(exclude,glob).coderabbit.yaml'
    ':(exclude,glob).revyl/**'
    # The shell suites. ci.yml's helper jobs run them; the UI tests do not.
    ':(exclude,glob)Scripts/test-*.sh'
    # The release path: archive, upload, the notes, and the gate that decides
    # whether a merge ships.
    ':(exclude,glob)Scripts/archive.sh'
    ':(exclude,glob)Scripts/upload.sh'
    ':(exclude,glob)Scripts/whats-to-test.sh'
    ':(exclude,glob)Scripts/release-due.sh'
    # The bundled-code notices guard and its manifest. ci.yml's unit-test
    # legs and archive.sh run it; the notices that ship are under App/, which
    # stays in.
    ':(exclude,glob)Scripts/check-bundled-notices.sh'
    ':(exclude,glob)Scripts/bundled-notices.tsv'
    # App Store Connect: TestFlight groups and feedback, the store listing,
    # its screenshots and the submission. Ubuntu workflows of their own.
    ':(exclude,glob)Scripts/asc-api.sh'
    ':(exclude,glob)Scripts/asc-jwt.sh'
    ':(exclude,glob)Scripts/promote-build.sh'
    ':(exclude,glob)Scripts/submit-for-review.sh'
    ':(exclude,glob)Scripts/update-store-listing.sh'
    ':(exclude,glob)Scripts/upload-screenshots.sh'
    ':(exclude,glob)Scripts/fetch-testflight-feedback.sh'
    ':(exclude,glob)Scripts/testflight-feedback-digest.sh'
    ':(exclude,glob)Scripts/apple-insights-digest.sh'
    # Re-runs a CI or UI Tests run whose job GitHub never gave a runner. A
    # workflow of its own runs it on Ubuntu after a run has ended; ui-tests.yml
    # never does.
    ':(exclude,glob)Scripts/rerun-unacquired-jobs.sh'
    # This script. It decides whether the suite runs and is no part of what
    # the suite tests; its own suite is what checks it.
    ':(exclude,glob)Scripts/ui-tests-due.sh'
)

# --print-not-seen: the list above, one pathspec per line, for the suite.
if [ "${1:-}" = "--print-not-seen" ]; then
    printf '%s\n' "${NOT_SEEN_BY_UI_TESTS[@]}"
    exit 0
fi

note() { echo "ui-tests-due: $1" >&2; }

if ! head_sha="$(git rev-parse --verify -q 'HEAD^{commit}' 2>/dev/null)"; then
    echo "error: no HEAD commit to measure from -- not a git repository, or one with no commits yet" >&2
    exit 1
fi
if [ -z "${GITHUB_REPOSITORY:-}" ]; then
    echo "error: GITHUB_REPOSITORY is not set, so there is no repository to ask about its runs" >&2
    exit 1
fi

# The newest green push runs on main, newest first: "<run id> <head sha>".
# `status=success` selects by conclusion. A failed query is not an empty list.
if ! runs="$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$WORKFLOW_FILE/runs?branch=main&event=push&status=success&per_page=$LOOK_BACK" \
        --jq '.workflow_runs[] | "\(.id) \(.head_sha)"')"; then
    echo "error: could not list the green runs of $WORKFLOW_FILE on main" >&2
    exit 1
fi

base_sha=""
base_run=""
while read -r run_id run_sha; do
    if [ -z "$run_id" ]; then continue; fi
    if [ "$run_id" = "${GITHUB_RUN_ID:-}" ]; then continue; fi
    case "$run_id$run_sha" in
        *[!0-9a-f]*) echo "error: unreadable run record '$run_id $run_sha'" >&2; exit 1 ;;
    esac
    # "<shard jobs> <shard jobs that succeeded>" for the run's latest attempt.
    # The names are the ones ui-tests.yml's plan job gives a full leg's jobs.
    if ! shards="$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run_id/jobs?per_page=100" \
            --jq '[.jobs[] | select(.name | test("^UI tests \\(.*shard [0-9]+ of [0-9]+\\)$"))] | "\(length) \(map(select(.conclusion == "success")) | length)"')"; then
        echo "error: could not list the jobs of run $run_id" >&2
        exit 1
    fi
    total="${shards%% *}"
    green="${shards##* }"
    case "$total$green" in
        ''|*[!0-9]*) echo "error: unreadable shard count '$shards' for run $run_id" >&2; exit 1 ;;
    esac
    if [ "$total" -gt 0 ] && [ "$total" -eq "$green" ]; then
        base_sha="$run_sha"
        base_run="$run_id"
        break
    fi
done <<< "$runs"

if [ -z "$base_sha" ]; then
    note "none of the last $LOOK_BACK green runs on main ran the shards, so there is nothing to measure from"
    echo yes
    exit 0
fi

if ! git cat-file -e "$base_sha^{commit}" 2>/dev/null; then
    note "run $base_run tested $base_sha, which is not in this checkout (a shallow clone? check out with fetch-depth: 0)"
    echo yes
    exit 0
fi

# 0: the tested commit is HEAD or an ancestor of it. 1: it is not, so main was
# rewritten or this is an older commit's re-run. Anything else is git failing.
ancestor=0
git merge-base --is-ancestor "$base_sha" "$head_sha" || ancestor=$?
case "$ancestor" in
    0) ;;
    1)
        note "run $base_run tested $base_sha, which HEAD ($head_sha) does not descend from"
        echo yes
        exit 0 ;;
    *)
        echo "error: could not tell whether HEAD descends from $base_sha (git merge-base exited $ancestor)" >&2
        exit 1 ;;
esac

# An assignment, not a pipe: a failed diff must abort under `set -e` rather
# than read as "nothing changed".
changed="$(git diff --name-only "$base_sha" "$head_sha" -- . "${NOT_SEEN_BY_UI_TESTS[@]}")"
if [ -n "$changed" ]; then
    note "changed since run $base_run passed at $base_sha:"
    printf '%s\n' "$changed" | sed 's/^/ui-tests-due:   /' >&2
    echo yes
else
    note "nothing the UI tests can see has changed since run $base_run passed at $base_sha"
    echo no
fi
