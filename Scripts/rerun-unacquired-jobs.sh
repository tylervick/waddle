#!/bin/bash
# Re-runs a finished CI or UI Tests run whose only trouble is that GitHub never
# gave one of its jobs a runner, and leaves every other red run alone.
#
# The incident: measured 2026-12-20 to 12-23, 55 of 366 macOS jobs ended
# `cancelled` with no runner, no step and the one annotation "The job was not
# acquired by Runner of type hosted even after multiple attempts", half of them
# within 15 minutes of being queued (UI Tests runs 51185919890 and 51090205914,
# "Build for UI tests"; CI run 50108022596, the TestFlight archive). Each
# painted a pull request or main red for a reason that was not the code, and a
# person had to notice and press re-run.
#
# .github/workflows/rerun-unacquired-jobs.yml runs this when a CI or UI Tests
# run completes. It prints one line, `rerun - <why>` or `leave - <why>`, and
# exits 0 for BOTH; after `rerun` it has asked GitHub to re-run the run's
# failed jobs (`gh run rerun <id> --failed`), unless --dry-run was given.
#
# `rerun` needs every one of these, and anything else is `leave`:
#   - the run is a completed attempt of ci.yml or ui-tests.yml in this
#     repository, and still the attempt the caller was told about;
#   - at least one job was never acquired: `cancelled`, no runner, no step,
#     and no annotation but the sentence above, word for word. The annotation
#     is the discriminator. A queued job cancelled by a newer push or by a
#     person has no runner and no step either (fixtures concurrency-cancel
#     and human-cancel); only its annotation differs;
#   - every other job succeeded or was skipped. `--failed` re-runs all of a
#     run's failed and cancelled jobs, so beside a real failure, a time limit
#     or a cancel it would re-run those too. Such a run is red for a reason a
#     person has to read anyway, and it is left whole for them;
#   - no never-acquired job belongs to a called workflow, which here means
#     the TestFlight release (ci.yml's `testflight` job calls testflight.yml,
#     and GitHub names a called job "<caller> / <job>"). When the archive job
#     is the one lost, the gate before it has already answered ship, and a
#     re-run of the failed jobs carries that answer over: release-due.sh is
#     not asked again, and the archive job asks nothing. If a build shipped
#     during the wait (a testflight.yml dispatched by hand, or a later
#     merge's), the re-run would upload the same commit a second time, or an
#     older commit as the newest build. So that run is left for a person,
#     who can look at the build-* tags first (review of pull request 744).
#     A unit or helper job lost is different: the release had not started,
#     so its gate runs for the first time in the re-run;
#   - the attempt is one of the first MAX_AUTO_RERUNS, so a run is re-run by
#     this at most that many times and cannot loop. Attempts are counted, not
#     this script's own re-runs: one a person made spends the budget too;
#   - no newer run of the same workflow, event, branch and repository stands
#     where the re-run could hurt it. A re-run joins the run's concurrency
#     group again. On a pull request the group cancels what is in progress,
#     so re-running a superseded run would cancel the newer push's run; any
#     newer run means `leave`. Elsewhere the group keeps one pending run, so
#     a re-run arriving while a newer run is queued or running could replace
#     the one waiting (docs/learnings/a-concurrency-group-holds-one-pending-
#     run.md); a newer run that has not completed means `leave`.
#
# A reworded annotation, a new job shape, or anything else this does not
# recognise is `leave`: the cost is the red run a person re-runs by hand, as
# before. Exits non-zero only when the question cannot be answered (gh or jq
# missing, a failed or unreadable query, a failed re-run request); nothing is
# re-run on a guess.
#
# Everything it decides on comes from the API, by run id. Names, branches and
# annotation text are data: read by jq, compared as strings, never evaluated
# and never put in a URL. The three values that do reach a URL are checked to
# be a number or a lower-case event name first.
#
# Needs gh, jq, GH_TOKEN (actions: write to re-run; checks: read for the
# annotations), GITHUB_REPOSITORY, RUN_ID and RUN_ATTEMPT (the attempt whose
# completion the caller is reacting to).
set -euo pipefail

MAX_AUTO_RERUNS=2
UNACQUIRED_MESSAGE='The job was not acquired by Runner of type hosted even after multiple attempts'
# The workflows whose runs this may re-run, by the path the API reports.
WATCHED_PATHS='[".github/workflows/ci.yml", ".github/workflows/ui-tests.yml"]'
# How many of the workflow's newest runs of the same event to look through
# for one newer than this. One page; a run is judged minutes after it ends.
NEWER_RUNS_PAGE=100

dry_run=0
case "${1:-}" in
    --dry-run) dry_run=1 ;;
    '') ;;
    *) echo "usage: rerun-unacquired-jobs.sh [--dry-run]" >&2; exit 2 ;;
esac

err() { echo "error: $1" >&2; exit 1; }
leave() { echo "leave - $1"; exit 0; }

command -v gh >/dev/null 2>&1 || err "gh is not on PATH"
command -v jq >/dev/null 2>&1 || err "jq is not on PATH"
[ -n "${GITHUB_REPOSITORY:-}" ] || err "GITHUB_REPOSITORY is not set"
case "${RUN_ID:-}" in ''|*[!0-9]*) err "RUN_ID must be a run's number, got '${RUN_ID:-}'" ;; esac
case "${RUN_ATTEMPT:-}" in ''|*[!0-9]*) err "RUN_ATTEMPT must be a number, got '${RUN_ATTEMPT:-}'" ;; esac

REPO="$GITHUB_REPOSITORY"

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

# Assignments, not pipes, throughout: `query` ends the script from inside the
# substitution only because the assignment's status is tested by `set -e`.
run="$(query "run $RUN_ID" "repos/$REPO/actions/runs/$RUN_ID")"

# One read of everything the run-level rules need. `tostring` so a missing
# field arrives as the word null and fails the checks below, not as "".
run_fields="$(printf '%s' "$run" | jq -r --argjson watched "$WATCHED_PATHS" '
    [ (.status | tostring),
      (.run_attempt | tostring),
      (.run_number | tostring),
      (.workflow_id | tostring),
      (.event | tostring),
      (if .repository.full_name == .head_repository.full_name then "same" else "fork" end),
      (if (.path | tostring) as $p | $watched | index($p) then "watched" else "other" end),
      (.repository.full_name | tostring)
    ] | join(" ")')"
read -r status attempt run_number workflow_id event origin watched run_repo <<< "$run_fields"

case "$attempt$run_number$workflow_id" in
    ''|*[!0-9]*) err "unreadable run record for $RUN_ID: '$run_fields'" ;;
esac
case "$event" in
    ''|*[!a-z_]*) err "unreadable event for run $RUN_ID: '$event'" ;;
esac

[ "$run_repo" = "$REPO" ] || leave "run $RUN_ID belongs to another repository"
[ "$watched" = watched ] || leave "run $RUN_ID is not a CI or UI Tests run"
[ "$attempt" = "$RUN_ATTEMPT" ] \
    || leave "run $RUN_ID is on attempt $attempt, not the attempt $RUN_ATTEMPT that completed; someone has re-run it since"
[ "$status" = completed ] || leave "run $RUN_ID attempt $attempt is $status, not completed"

jobs="$(query "the jobs of run $RUN_ID attempt $attempt" \
    "repos/$REPO/actions/runs/$RUN_ID/attempts/$attempt/jobs?per_page=100")"
job_counts="$(printf '%s' "$jobs" | jq -r '"\(.total_count | tostring) \(.jobs | length)"')"
case "$job_counts" in
    *[!0-9\ ]*|' '*|*' '|'') err "unreadable job list for run $RUN_ID: '$job_counts'" ;;
esac
[ "${job_counts%% *}" = "${job_counts##* }" ] \
    || err "run $RUN_ID has ${job_counts%% *} jobs and one page held ${job_counts##* }; refusing to judge part of a run"

# Each job that did not succeed and was not skipped, one per line:
#   <id> <candidate|other> <called|own> <conclusion>
# A candidate is cancelled with no runner and no step; whether it was never
# acquired is the annotation's to say. `called` is a job of a called
# workflow, by the " / " GitHub puts between the caller's name and the job's.
unsettled="$(printf '%s' "$jobs" | jq -r '
    .jobs[]
    | select(.conclusion != "success" and .conclusion != "skipped")
    | [ (.id | tostring),
        (if .conclusion == "cancelled"
            and (.runner_id == 0 or .runner_id == null)
            and ((.runner_name // "") == "")
            and ((.steps // []) | length) == 0
         then "candidate" else "other" end),
        (if (.name | tostring | contains(" / ")) then "called" else "own" end),
        (.conclusion | tostring)
      ] | join(" ")')"

unacquired=0
unacquired_called=0
other=0
other_example=""
while read -r job_id shape origin_workflow conclusion; do
    if [ -z "$job_id" ]; then continue; fi
    case "$job_id" in *[!0-9]*) err "unreadable job id '$job_id' in run $RUN_ID" ;; esac
    verdict=other
    if [ "$shape" = candidate ]; then
        annotations="$(query "the annotations of job $job_id" "repos/$REPO/check-runs/$job_id/annotations")"
        # Never acquired: at least one annotation, and every one of them is
        # the sentence, whole.
        if printf '%s' "$annotations" | jq -e --arg want "$UNACQUIRED_MESSAGE" \
                'type == "array" and length > 0 and all(.[]; .message == $want)' >/dev/null; then
            verdict=unacquired
        fi
    fi
    if [ "$verdict" = unacquired ]; then
        unacquired=$((unacquired + 1))
        if [ "$origin_workflow" != own ]; then unacquired_called=$((unacquired_called + 1)); fi
    else
        other=$((other + 1))
        if [ -z "$other_example" ]; then other_example="job $job_id ($conclusion)"; fi
    fi
done <<< "$unsettled"

[ "$unacquired" -gt 0 ] || leave "no job of run $RUN_ID attempt $attempt was never acquired"
[ "$other" -eq 0 ] \
    || leave "run $RUN_ID attempt $attempt has $unacquired job(s) never acquired beside $other that failed or were cancelled for another reason (first: $other_example); a re-run of the failed jobs would re-run those too"
[ "$unacquired_called" -eq 0 ] \
    || leave "run $RUN_ID attempt $attempt lost a job of a called workflow (the TestFlight release), and a re-run would act on the answer its gate gave before the wait; check that no build has shipped since, then re-run it by hand"
[ "$attempt" -le "$MAX_AUTO_RERUNS" ] \
    || leave "run $RUN_ID attempt $attempt has $unacquired job(s) never acquired, and the limit of $MAX_AUTO_RERUNS automatic re-runs is spent; re-run it by hand"

# Newer runs that share this run's concurrency group, near enough: the same
# workflow, event, branch and head repository. (A dispatch's group also names
# its leg, so this can count a run of the other leg; that errs towards
# `leave`.) Printed as "<newer runs> <of them, not completed>".
listing="$(query "the newest $event runs of workflow $workflow_id" \
    "repos/$REPO/actions/workflows/$workflow_id/runs?event=$event&per_page=$NEWER_RUNS_PAGE")"
newer="$(printf '%s' "$listing" | jq -r --argjson run "$run" '
    [ .workflow_runs[]
      | select(.run_number > $run.run_number
               and .head_branch == $run.head_branch
               and .head_repository.full_name == $run.head_repository.full_name) ]
    | "\(length) \(map(select(.status != "completed")) | length)"')"
case "$newer" in
    *[!0-9\ ]*|' '*|*' '|'') err "unreadable run listing for workflow $workflow_id: '$newer'" ;;
esac
newer_total="${newer%% *}"
newer_active="${newer##* }"
if [ "$event" = pull_request ] || [ "$event" = pull_request_target ]; then
    [ "$newer_total" -eq 0 ] \
        || leave "run $RUN_ID has been superseded by a newer run for the same pull request branch, which a re-run would cancel"
else
    [ "$newer_active" -eq 0 ] \
        || leave "a newer $event run of the same workflow and branch is queued or running, and a re-run of run $RUN_ID could take its place in the queue"
fi

why="run $RUN_ID attempt $attempt: $unacquired job(s) never acquired by a runner and nothing else failed ($origin repository, $event)"
if [ "$dry_run" -eq 1 ]; then
    echo "rerun - $why (dry run, nothing asked of GitHub)"
    exit 0
fi
if ! gh run rerun "$RUN_ID" --failed --repo "$REPO" >&2; then
    err "GitHub refused to re-run the failed jobs of run $RUN_ID"
fi
echo "rerun - $why"
