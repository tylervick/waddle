#!/bin/bash
# Watches one CI run of main whose unit-test legs were sent to a self-hosted
# runner, and when a leg sits unclaimed with that runner doing nothing, cancels
# the run and re-runs it, which puts every leg back on GitHub's runners.
#
# Why it exists: a job waiting for a self-hosted runner that is not there is
# not failed, it is queued, for up to 24 hours (GitHub's "Job queue time"
# limit for self-hosted runners). No `timeout-minutes` applies to a job that
# has not started, Scripts/rerun-unacquired-jobs.sh never sees it (the run has
# not ended, and its annotation is GitHub's own runners'), and main's runs
# share one concurrency group, so every later merge waits behind it. The
# runner is one Mac with FileVault on: after a power cut it sits at the
# unlock screen until a person arrives (docs/self-hosted-runner.md).
#
# The way out is in ci.yml: `runs-on` sends a leg to the self-hosted label
# only on a run's first attempt, so a re-run goes to GitHub's runners. This
# script is what presses cancel and re-run, so that nobody has to be awake.
#
# .github/workflows/self-hosted-queue-watchdog.yml starts it when a CI run is
# requested. It prints one line and exits 0 for all of these:
#   leave - <why>      nothing to watch: not a first attempt of ci.yml for a
#                      push to main, or the variable names no label
#   ok - <why>         every leg sent to the label was picked up and has
#                      finished, or the run ended by itself
#   fallback - <why>   the run was cancelled and its failed jobs re-run
#   cancelled - <why>  the run was cancelled and NOT re-run, because a newer
#                      run of main is queued or running and a re-run could
#                      take its place in the concurrency group
#                      (docs/learnings/a-concurrency-group-holds-one-pending-run.md)
#   gave-up - <why>    a watch limit passed, with a leg still waiting behind
#                      a busy runner or with the run still held behind an
#                      earlier one; nothing was cancelled
# It exits non-zero only when it cannot answer: gh or jq missing, a failed or
# unreadable query, a cancel or re-run GitHub refused.
#
# "The runner doing nothing" is read from the run's own jobs, because the
# list of runners needs an administrator's token and this has the job token:
# a leg is WAITING when its labels include one of the variable's labels and
# it is neither in progress nor completed, and the runner is BUSY when such a
# leg is in progress. One runner takes one job at a time, so legs wait behind
# each other for as long as a leg takes; that is not a fault and the count
# does not move. Only polls with a leg waiting and none in progress count,
# and WATCHDOG_IDLE_POLLS of them in a row is the verdict. Main's CI runs
# never overlap (their concurrency group), and nothing else uses the label,
# so no other run's job can be what the runner is busy with; a job that is
# (somebody wrote the label into another workflow) is treated as the runner
# being away, which for main's purposes it is.
#
# A RUN THAT HAS NOT STARTED IS WAITED FOR, NOT LEFT. This starts when the
# run is requested, and a run of main that arrives while another is going is
# held by the concurrency group with no jobs at all until the earlier one
# ends: 6 of the 40 pushes to main before 2026-12-30 had their first job made
# 6 to 112 minutes after the request (run 52090237878 the longest). The first
# version of this counted those empty looks as "this run sent nothing to the
# label" and exited after five, so the legs arrived later with nothing
# watching (review of pull request 803). A look that finds no job at all
# concludes nothing and counts against WATCHDOG_PENDING_POLLS alone.
#
# "STARTED" IS READ FROM THE JOB LIST, NEVER FROM THE RUN'S STATUS. GitHub
# calls a run `queued`, not `in_progress`, while it has jobs and (mostly) none
# is running: on 2026-12-31 run 52917037735 of main was `queued` 77 minutes
# after its first job, with two jobs finished and three waiting, and a
# pull-request run was `queued` with a job in progress. The second version
# of this took "not in_progress" to mean "held", read no jobs, and so was
# blind exactly when GitHub's own macOS jobs were waiting for a runner, which
# is most of the time here; with the Mac away it would have counted 180 looks
# and given up (second review of pull request 803). The status is used for
# one thing only, `completed`.
#
# Nor does it stop at the first look with every leg picked up. It stays until
# the legs it saw have finished and none has appeared for
# WATCHDOG_ABSENT_POLLS looks, so a leg GitHub makes late (a matrix whose
# `max-parallel` is under its number of legs) is still watched.
#
# After a fallback the run is on attempt 2, which is one of the two attempts
# Scripts/rerun-unacquired-jobs.sh will re-run by itself: a GitHub runner
# never acquired in the re-run is rescued once more, not twice.
#
# What it cannot do: tell a runner that is slow to come back from one that is
# gone, other than by the limit; or act before it is on main, since a
# `workflow_run` workflow is read from the default branch.
# Scripts/test-self-hosted-queue-watchdog.sh is what a pull request can run.
#
# Needs gh, jq, GH_TOKEN (actions: write, to cancel and re-run),
# GITHUB_REPOSITORY, RUN_ID and RUNNER_MAP (the value of the repository
# variable MAIN_UNIT_TEST_RUNNERS: a JSON object from a leg to a label, or to
# a list of labels).
# Environment, with the defaults the workflow uses:
#   WATCHDOG_POLL          seconds between looks (60)
#   WATCHDOG_IDLE_POLLS    looks in a row with a leg waiting and the runner
#                          idle before the run is cancelled (10)
#   WATCHDOG_ABSENT_POLLS  looks in a row at a run that has jobs, none of them
#                          a leg on the label waiting or running, before
#                          deciding there is nothing (more) to watch (5)
#   WATCHDOG_PENDING_POLLS looks at a run with no job yet before giving up
#                          (180: the longest wait seen was 112 minutes)
#   WATCHDOG_MAX_POLLS     looks at a run that has jobs before giving up
#                          (140)
#   WATCHDOG_CANCEL_POLLS  looks to wait for a cancelled run to end (15)
#   WATCHDOG_WATCHED_PATH, WATCHDOG_BRANCH
#                          the workflow and branch a run must be of; set only
#                          by the suite and by a proof on a throwaway branch
set -euo pipefail

POLL="${WATCHDOG_POLL:-60}"
IDLE_POLLS="${WATCHDOG_IDLE_POLLS:-10}"
ABSENT_POLLS="${WATCHDOG_ABSENT_POLLS:-5}"
PENDING_POLLS="${WATCHDOG_PENDING_POLLS:-180}"
MAX_POLLS="${WATCHDOG_MAX_POLLS:-140}"
CANCEL_POLLS="${WATCHDOG_CANCEL_POLLS:-15}"
WATCHED_PATH="${WATCHDOG_WATCHED_PATH:-.github/workflows/ci.yml}"
BRANCH="${WATCHDOG_BRANCH:-main}"

err() { echo "error: $1" >&2; exit 1; }
leave() { echo "leave - $1"; exit 0; }

[ $# -eq 0 ] || { echo "usage: self-hosted-queue-watchdog.sh" >&2; exit 2; }
command -v gh >/dev/null 2>&1 || err "gh is not on PATH"
command -v jq >/dev/null 2>&1 || err "jq is not on PATH"
[ -n "${GITHUB_REPOSITORY:-}" ] || err "GITHUB_REPOSITORY is not set"
case "${RUN_ID:-}" in ''|*[!0-9]*) err "RUN_ID must be a run's number, got '${RUN_ID:-}'" ;; esac
for knob in "$POLL" "$IDLE_POLLS" "$ABSENT_POLLS" "$PENDING_POLLS" "$MAX_POLLS" "$CANCEL_POLLS"; do
    case "$knob" in ''|*[!0-9]*) err "the WATCHDOG_* settings must be whole numbers, got '$knob'" ;; esac
done
[ "$IDLE_POLLS" -ge 1 ] || err "WATCHDOG_IDLE_POLLS must be at least 1"
[ "$ABSENT_POLLS" -ge 1 ] || err "WATCHDOG_ABSENT_POLLS must be at least 1"

REPO="$GITHUB_REPOSITORY"

# The labels the variable can send a leg to. A value may be one label or a
# list of them (`runs-on` takes either, and a leg sent to a list that this
# did not read would be a leg nobody watched); a job counts when it carries
# any of them. An unset variable and one that names nothing are both
# "nothing to watch". So is one that is not a JSON
# object: ci.yml cannot evaluate it either, the run fails before a leg is
# made, and there is nothing queued to rescue.
[ -n "${RUNNER_MAP:-}" ] || leave "MAIN_UNIT_TEST_RUNNERS is unset, so no leg of run $RUN_ID left GitHub's runners"
if ! LABELS="$(printf '%s' "$RUNNER_MAP" | jq -c '
        if type == "object"
        then [ .[] | (if type == "array" then .[] else . end)
               | select(type == "string" or type == "number") | tostring | select(. != "") ] | unique
        else error("not an object") end' 2>/dev/null)"; then
    leave "MAIN_UNIT_TEST_RUNNERS is not a JSON object; ci.yml cannot read it either, so run $RUN_ID fails by itself and has nothing queued"
fi
[ "$LABELS" != "[]" ] || leave "MAIN_UNIT_TEST_RUNNERS names no runner label"

# query <what, for the error> <path>: the response body on stdout. A failed
# call and a body that is not JSON both end the script: neither is an answer.
query() {
    local body
    if ! body="$(gh api "$2")"; then
        err "could not read $1 ($2)"
    fi
    if ! printf '%s' "$body" | jq -e . >/dev/null 2>&1; then
        err "$1 ($2) did not answer with JSON"
    fi
    printf '%s' "$body"
}

# Sets status, attempt, conclusion, run_number, workflow_id, event, branch,
# watched and run_repo from the run as it is now. `tostring` so a missing
# field arrives as the word null and fails the checks, not as "".
read_run() {
    local run fields
    run="$(query "run $RUN_ID" "repos/$REPO/actions/runs/$RUN_ID")"
    fields="$(printf '%s' "$run" | jq -r --arg path "$WATCHED_PATH" '
        [ (.status | tostring),
          (.run_attempt | tostring),
          (.conclusion | tostring),
          (.run_number | tostring),
          (.workflow_id | tostring),
          (.event | tostring),
          (if (.path | tostring) == $path then "watched" else "other" end),
          (.repository.full_name | tostring),
          (.head_branch | tostring)
        ] | join("\t")')"
    IFS=$'\t' read -r status attempt conclusion run_number workflow_id event watched run_repo branch <<< "$fields"
    case "$attempt$run_number$workflow_id" in
        ''|*[!0-9]*) err "unreadable run record for $RUN_ID: '$fields'" ;;
    esac
}

read_run
[ "$run_repo" = "$REPO" ] || leave "run $RUN_ID belongs to another repository"
[ "$watched" = watched ] || leave "run $RUN_ID is not a run of $WATCHED_PATH"
[ "$event" = push ] || leave "run $RUN_ID is a $event run; only a push to $BRANCH can reach a self-hosted label"
[ "$branch" = "$BRANCH" ] || leave "run $RUN_ID is for the branch $branch, not $BRANCH"
[ "$attempt" = 1 ] || leave "run $RUN_ID is on attempt $attempt, and only a first attempt is sent to a self-hosted label"

polls=0
pending=0
idle=0
absent=0
sent=0
waiting=0
while :; do
    read_run
    [ "$attempt" = 1 ] || { echo "ok - run $RUN_ID was re-run by someone (attempt $attempt), which puts its legs on GitHub's runners"; exit 0; }
    if [ "$status" = completed ]; then
        echo "ok - run $RUN_ID ended by itself ($conclusion)"
        exit 0
    fi

    jobs="$(query "the jobs of run $RUN_ID" "repos/$REPO/actions/runs/$RUN_ID/attempts/1/jobs?per_page=100")"
    counts="$(printf '%s' "$jobs" | jq -r --argjson labels "$LABELS" '
        [ .jobs[] | select((.labels // []) | any(. as $l | $labels | index($l))) ] as $sent
        | [ (.total_count | tostring),
            (.jobs | length | tostring),
            ($sent | length | tostring),
            ($sent | map(select(.status == "in_progress")) | length | tostring),
            ($sent | map(select(.status != "in_progress" and .status != "completed")) | length | tostring)
          ] | join(" ")')"
    case "$counts" in
        *[!0-9\ ]*|' '*|*' '|'') err "unreadable job list for run $RUN_ID: '$counts'" ;;
    esac
    read -r total page sent busy waiting <<< "$counts"
    [ "$total" = "$page" ] \
        || err "run $RUN_ID has $total jobs and one page held $page; refusing to judge part of a run"

    # No job at all: held behind an earlier run of main (or in its first
    # second). Nothing about its legs can be read, so nothing is concluded.
    # The run's status is not asked: see the header.
    if [ "$total" -eq 0 ]; then
        pending=$((pending + 1))
        if [ "$pending" -ge "$PENDING_POLLS" ]; then
            echo "gave-up - run $RUN_ID still has no job after $pending looks (it is $status) and has not started; its legs are not being watched, and nothing was cancelled"
            exit 0
        fi
        sleep "$POLL"
        continue
    fi

    if [ "$waiting" -gt 0 ]; then
        absent=0
        if [ "$busy" -eq 0 ]; then
            idle=$((idle + 1))
            if [ "$idle" -ge "$IDLE_POLLS" ]; then break; fi
        else
            idle=0
        fi
    elif [ "$busy" -gt 0 ]; then
        # Every leg made so far is running. Stay: another may be made when
        # one ends.
        idle=0
        absent=0
    else
        # It has jobs, and no leg on the label is waiting or running: none was
        # sent, or those sent are done. Several looks in a row, because a
        # run's jobs are not all listed in its first seconds, and a held-back
        # leg is made a moment after another ends.
        idle=0
        absent=$((absent + 1))
        if [ "$absent" -ge "$ABSENT_POLLS" ]; then
            if [ "$sent" -gt 0 ]; then
                echo "ok - every job of run $RUN_ID sent to a self-hosted label was picked up and has finished ($sent sent)"
            else
                echo "ok - no job of run $RUN_ID asked for a self-hosted label in $absent looks at its jobs"
            fi
            exit 0
        fi
    fi

    polls=$((polls + 1))
    if [ "$polls" -ge "$MAX_POLLS" ]; then
        echo "gave-up - run $RUN_ID still has $waiting job(s) waiting for a self-hosted runner and $busy running after $polls looks; nothing was cancelled"
        exit 0
    fi
    sleep "$POLL"
done

why="$waiting job(s) of run $RUN_ID waited for a self-hosted runner through $idle looks ${POLL} s apart while it ran nothing"

# `gh run cancel` takes a run, not an attempt: look once more, so that a
# re-run someone made since the last look is not what gets cancelled. (A
# re-run in the second between this look and the cancel still would be.)
read_run
[ "$attempt" = 1 ] || { echo "ok - run $RUN_ID was re-run by someone (attempt $attempt), which puts its legs on GitHub's runners"; exit 0; }
if [ "$status" = completed ]; then
    echo "ok - run $RUN_ID ended by itself ($conclusion)"
    exit 0
fi
if ! gh run cancel "$RUN_ID" --repo "$REPO" >&2; then
    # It may have ended in the moment between the look and the cancel.
    read_run
    [ "$status" = completed ] || err "GitHub refused to cancel run $RUN_ID"
fi
waited=0
while :; do
    read_run
    if [ "$status" = completed ]; then break; fi
    waited=$((waited + 1))
    [ "$waited" -lt "$CANCEL_POLLS" ] \
        || err "run $RUN_ID was asked to cancel and is still $status after $waited looks; cancel and re-run it by hand"
    sleep "$POLL"
done
[ "$attempt" = 1 ] || { echo "ok - run $RUN_ID was re-run by someone (attempt $attempt) while this was cancelling it"; exit 0; }
if [ "$conclusion" = success ]; then
    echo "ok - run $RUN_ID finished green before the cancel reached it"
    exit 0
fi

# A re-run joins main's concurrency group again, and the group keeps one
# pending run: arriving while a newer run is queued or running, it could
# replace the one waiting. The newer run covers main, so this one is left
# cancelled. The same rule, for the same reason, as rerun-unacquired-jobs.sh.
listing="$(query "the newest push runs of workflow $workflow_id" \
    "repos/$REPO/actions/workflows/$workflow_id/runs?event=push&per_page=100")"
newer_active="$(printf '%s' "$listing" | jq -r --argjson number "$run_number" --arg branch "$BRANCH" '
    [ .workflow_runs[]
      | select(.run_number > $number and .head_branch == $branch and .status != "completed") ]
    | length | tostring')"
case "$newer_active" in ''|*[!0-9]*) err "unreadable run listing for workflow $workflow_id: '$newer_active'" ;; esac
if [ "$newer_active" -gt 0 ]; then
    echo "cancelled - $why; not re-run, because a newer run of $BRANCH is queued or running and covers it"
    exit 0
fi

if ! gh run rerun "$RUN_ID" --failed --repo "$REPO" >&2; then
    err "run $RUN_ID is cancelled and GitHub refused to re-run its failed jobs; re-run it by hand"
fi
echo "fallback - $why; cancelled and re-run, and the re-run's legs go to GitHub's runners"
