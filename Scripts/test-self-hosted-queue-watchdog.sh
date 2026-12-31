#!/bin/bash
# Tests for Scripts/self-hosted-queue-watchdog.sh.
#
# Fully HERMETIC: the script runs behind a `gh` stub on a PATH that holds the
# stub, jq and sleep and nothing else, so no real gh, token or network is
# reachable, and WATCHDOG_POLL=0 so it never really waits. The stub answers
# the run and its jobs from numbered files, one per look (the last repeats),
# and writes down every cancel and re-run it is asked for. Nothing here is a
# recording: no run of this repository has had a self-hosted job yet, so the
# shapes are built with jq from the fields the script reads.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

SCRIPT="$ROOT/Scripts/self-hosted-queue-watchdog.sh"
REPO=owner/repo
JQ="$(command -v jq)" || fail "this suite needs jq"
SLEEP="$(command -v sleep)" || fail "this suite needs sleep"

# The only directories on the script's PATH.
TOOLS="$TMP/tools"; mkdir -p "$TOOLS"; ln -s "$JQ" "$TOOLS/jq"; ln -s "$SLEEP" "$TOOLS/sleep"
STUB="$TMP/stub"; mkdir -p "$STUB/bin"
CASE="$STUB/case"

# The gh stub. Bash builtins only, so it runs on the stripped PATH.
#   run            $CASE/run.<n>.json for the n-th look, the last one repeating;
#                  once a cancel was asked for, $CASE/run.cancelled.json
#   jobs           $CASE/jobs.<n>.json, likewise. The stub does not tie the
#                  two together: a case says what the run's status is and
#                  what its jobs are, each as GitHub was seen to answer
#   listing        $CASE/listing.json
#   cancel, rerun  appended to $STUB/actions, in the order asked
# A file $CASE/fail-<which> makes that call fail. Anything else is exit 64.
cat > "$STUB/bin/gh" <<EOF
#!/bin/bash
set -euo pipefail
numbered() { # which
    [ ! -e "$CASE/fail-\$1" ] || { echo "stub gh: HTTP 502" >&2; exit 1; }
    n=0
    if [ -f "$CASE/\$1.count" ]; then n="\$(<"$CASE/\$1.count")"; fi
    n=\$((n + 1)); echo "\$n" > "$CASE/\$1.count"
    while [ "\$n" -gt 1 ] && [ ! -f "$CASE/\$1.\$n.json" ]; do n=\$((n - 1)); done
    [ -f "$CASE/\$1.\$n.json" ] || { echo "stub gh: no fixture \$1.\$n.json" >&2; exit 64; }
    printf '%s\n' "\$(<"$CASE/\$1.\$n.json")"
}
if [ "\${1:-}" = api ] && [ "\$#" -eq 2 ]; then
    case "\$2" in
        repos/$REPO/actions/runs/77/attempts/1/jobs\\?per_page=100) numbered jobs ;;
        repos/$REPO/actions/runs/77)
            if [ -e "$STUB/cancel-asked" ] && [ -f "$CASE/run.cancelled.json" ]; then
                [ ! -e "$CASE/fail-run" ] || { echo "stub gh: HTTP 502" >&2; exit 1; }
                printf '%s\n' "\$(<"$CASE/run.cancelled.json")"
            else
                numbered run
            fi ;;
        repos/$REPO/actions/workflows/9/runs\\?event=push\\&per_page=100)
            [ ! -e "$CASE/fail-listing" ] || { echo "stub gh: HTTP 502" >&2; exit 1; }
            printf '%s\n' "\$(<"$CASE/listing.json")" ;;
        *) echo "stub gh: unhandled url: \$2" >&2; exit 64 ;;
    esac
elif [ "\${1:-}" = run ] && [ "\${2:-}" = cancel ] && [ "\$#" -eq 5 ] \\
        && [ "\$3" = 77 ] && [ "\$4" = --repo ] && [ "\$5" = $REPO ]; then
    [ ! -e "$CASE/fail-cancel" ] || { echo "stub gh: cannot cancel" >&2; exit 1; }
    echo cancel >> "$STUB/actions"; : > "$STUB/cancel-asked"
elif [ "\${1:-}" = run ] && [ "\${2:-}" = rerun ] && [ "\$#" -eq 6 ] \\
        && [ "\$3" = 77 ] && [ "\$4" = --failed ] && [ "\$5" = --repo ] && [ "\$6" = $REPO ]; then
    [ ! -e "$CASE/fail-rerun" ] || { echo "stub gh: run cannot be rerun" >&2; exit 1; }
    echo rerun >> "$STUB/actions"
else
    echo "stub gh: unhandled args: \$*" >&2; exit 64
fi
EOF
chmod +x "$STUB/bin/gh"

MAP='{"iphone":"waddle-mini","duo":"waddle-mini"}'

# run_json <status> [conclusion] [attempt] [event] [branch] [path]
run_json() {
    jq -n --arg status "$1" --arg conclusion "${2:-}" --argjson attempt "${3:-1}" \
        --arg event "${4:-push}" --arg branch "${5:-main}" --arg path "${6:-.github/workflows/ci.yml}" \
        --arg repo "$REPO" '{
            id: 77, run_number: 500, workflow_id: 9, run_attempt: $attempt,
            status: $status, conclusion: (if $conclusion == "" then null else $conclusion end),
            event: $event, head_branch: $branch, path: $path,
            repository: { full_name: $repo } }'
}

# jobs_json <label>=<status>...: one job per argument.
jobs_json() {
    local list="[]" arg
    for arg in "$@"; do
        list="$(jq -c --arg label "${arg%%=*}" --arg status "${arg#*=}" \
            '. + [{ id: (length + 1), name: "job \(length + 1)", status: $status, labels: [$label] }]' <<< "$list")"
    done
    jq -n --argjson jobs "$list" '{ total_count: ($jobs | length), jobs: $jobs }'
}

# fresh: an empty case with a run of main in progress and nothing newer.
fresh() {
    rm -rf "$CASE" "$STUB/actions" "$STUB/cancel-asked"
    mkdir -p "$CASE"
    run_json in_progress > "$CASE/run.1.json"
    run_json completed cancelled > "$CASE/run.cancelled.json"
    echo '{"workflow_runs":[{"run_number":500,"head_branch":"main","status":"completed"}]}' > "$CASE/listing.json"
}

# watch [VAR=value...]: runs the script; OUT, ERR and RC are what it gave.
watch() {
    RC=0
    OUT="$(env -i PATH="$STUB/bin:$TOOLS" GH_TOKEN=stub GITHUB_REPOSITORY="$REPO" RUN_ID=77 \
        RUNNER_MAP="$MAP" WATCHDOG_POLL=0 WATCHDOG_IDLE_POLLS=3 WATCHDOG_ABSENT_POLLS=3 \
        WATCHDOG_PENDING_POLLS=40 WATCHDOG_MAX_POLLS=12 WATCHDOG_CANCEL_POLLS=3 "$@" \
        /bin/bash "$SCRIPT" 2> "$TMP/err")" || RC=$?
    ERR="$(cat "$TMP/err")"
}
actions() { if [ -f "$STUB/actions" ]; then tr '\n' ' ' < "$STUB/actions"; fi; }
expect() { # <verdict word> <what>
    [ "$RC" -eq 0 ] || fail "$2: exit $RC ($ERR)"
    case "$OUT" in "$1 - "*) ;; *) fail "$2: wanted '$1 - ...', got '$OUT' ($ERR)" ;; esac
}

# 1. The runner is gone: both legs wait and nothing on the label runs. After
#    the idle limit the run is cancelled, and only then re-run, in that order.
#    This is the case the script exists for (a Mac at its unlock screen).
fresh
jobs_json xcode-27=in_progress waddle-mini=queued waddle-mini=queued xcode-27=queued > "$CASE/jobs.1.json"
watch
expect fallback "a dead runner"
[ "$(actions)" = "cancel rerun " ] || fail "a dead runner: wanted cancel then rerun, got '$(actions)'"
[ "$(<"$CASE/jobs.count")" = 3 ] || fail "a dead runner: cancelled after $(<"$CASE/jobs.count") looks, not the 3 of the limit"
pass "legs nobody picks up for the idle limit: the run is cancelled, then re-run"

# 2. The legs are picked up and run to their end. Nothing is cancelled, and
#    the watch ends a few looks after the last one finishes, not at the first
#    look with every leg running: a leg GitHub makes later (case 2b) has to
#    find it still there.
fresh
jobs_json waddle-mini=queued waddle-mini=queued > "$CASE/jobs.1.json"
jobs_json waddle-mini=in_progress waddle-mini=in_progress > "$CASE/jobs.2.json"
jobs_json waddle-mini=completed waddle-mini=completed > "$CASE/jobs.5.json"
watch
expect ok "legs picked up"
[ -z "$(actions)" ] || fail "legs picked up: it asked for '$(actions)'"
[ "$(<"$CASE/jobs.count")" = 7 ] || fail "legs picked up: $(<"$CASE/jobs.count") looks, not the 4 while they ran and 3 after"
pass "legs that are picked up: nothing is cancelled, and the watch ends after they finish"

# 2b. A leg made late. With `max-parallel` under the number of legs GitHub
#     makes a leg when another ends; here the first runs and finishes, two
#     looks show nothing on the label, and then the second appears and the
#     runner, gone meanwhile, never takes it. A watch that had ended when the
#     first leg was picked up would have left it for 24 hours.
fresh
jobs_json waddle-mini=in_progress > "$CASE/jobs.1.json"
jobs_json waddle-mini=completed > "$CASE/jobs.2.json"
jobs_json waddle-mini=completed waddle-mini=queued > "$CASE/jobs.4.json"
watch
expect fallback "a leg made after another ended"
[ "$(actions)" = "cancel rerun " ] || fail "a leg made after another ended: got '$(actions)'"
pass "a leg that appears after another has finished is still watched"

# 2c. THE RUN HAS NOT STARTED. A run of main requested while another is
#     going is held by the concurrency group, `pending`, with no jobs, for as
#     long as the earlier run takes (45 and 112 minutes in runs 52226665856
#     and 52090237878). Ten empty looks here, far past the three that decide
#     "no leg on the label" for a run that has jobs. Then it starts, its
#     legs go to a runner that is away, and it must still be rescued. The
#     first version exited `ok` on the looks at the held run (review of pull
#     request 803). Whatever GitHub calls the run meanwhile and afterwards
#     must not matter: the job list is what is read.
for held in pending queued waiting requested in_progress; do
    for started in queued in_progress; do
        fresh
        run_json "$held" > "$CASE/run.1.json"
        run_json "$started" > "$CASE/run.11.json"
        jobs_json > "$CASE/jobs.1.json"
        jobs_json xcode-27=queued waddle-mini=queued > "$CASE/jobs.11.json"
        watch
        expect fallback "a run held as $held, then $started with the runner away"
        [ "$(actions)" = "cancel rerun " ] || fail "a run held as $held, then $started: got '$(actions)'"
        [ "$(<"$CASE/jobs.count")" = 13 ] || fail "a run held as $held, then $started: cancelled after $(<"$CASE/jobs.count") looks, not the 10 held and the 3 of the limit"
    done
done
pass "a run held behind an earlier one is waited for, and watched once it has jobs"

# 2d. Held, then started with a healthy runner: ok, nothing cancelled.
fresh
run_json pending > "$CASE/run.1.json"
run_json in_progress > "$CASE/run.8.json"
jobs_json > "$CASE/jobs.1.json"
jobs_json waddle-mini=in_progress > "$CASE/jobs.8.json"
jobs_json waddle-mini=completed > "$CASE/jobs.9.json"
watch
expect ok "a held run that then runs normally"
[ -z "$(actions)" ] || fail "a held run that then runs normally: it asked for '$(actions)'"
pass "a held run whose legs are then picked up is left alone"

# 2e. Held, then replaced by a newer merge (the group keeps one pending run):
#     it ends cancelled without ever starting.
fresh
run_json pending > "$CASE/run.1.json"
run_json completed cancelled > "$CASE/run.6.json"
jobs_json > "$CASE/jobs.1.json"
watch
expect ok "a held run that a newer one replaced"
[ -z "$(actions)" ] || fail "a held run that a newer one replaced: it asked for '$(actions)'"
pass "a held run that ends without starting is left"

# 2f. Held past the limit: say so, cancel nothing. The limit is its own, and
#     looks at a held run do not use up the looks for a run that has jobs.
fresh
run_json pending > "$CASE/run.1.json"
jobs_json > "$CASE/jobs.1.json"
watch
expect gave-up "a run held past the limit"
[ -z "$(actions)" ] || fail "a run held past the limit: it asked for '$(actions)'"
[ "$(<"$CASE/jobs.count")" = 40 ] || fail "a run held past the limit: $(<"$CASE/jobs.count") looks, not the 40 allowed"
case "$OUT" in *"has not started"*) ;; *) fail "a run held past the limit: it does not say the run never started ($OUT)" ;; esac
fresh
run_json pending > "$CASE/run.1.json"
run_json queued > "$CASE/run.31.json"
jobs_json > "$CASE/jobs.1.json"
jobs_json waddle-mini=queued > "$CASE/jobs.31.json"
watch
expect fallback "a run held for longer than the limit for a run that has jobs"
pass "a run held past its own limit is given up on, without cancelling"

# 2g. A RUN THAT GITHUB CALLS `queued` AND THAT HAS JOBS IS UNDER WAY. GitHub
#     reports `queued`, not `in_progress`, for a run whose jobs are (mostly)
#     not running: run 52917037735 of main was `queued` 77 minutes after its
#     first job, with two jobs finished and three waiting for a GitHub
#     runner. That is the usual state here, and it is the state when the Mac
#     is away and GitHub has no macOS runner either. The second version read
#     "not in_progress" as "held", looked at no job, and gave up after the
#     pending limit with the leg still waiting (second review of pull
#     request 803). Far more looks are served here than the pending limit of
#     40 would allow, were they counted as pending.
for called in queued pending waiting requested; do
    fresh
    run_json "$called" > "$CASE/run.1.json"
    jobs_json ubuntu-latest=completed xcode-27=queued xcode-27=queued waddle-mini=queued > "$CASE/jobs.1.json"
    watch
    expect fallback "a run called $called whose leg and hosted jobs all wait"
    [ "$(actions)" = "cancel rerun " ] || fail "a run called $called with jobs: got '$(actions)'"
    [ "$(<"$CASE/jobs.count")" = 3 ] || fail "a run called $called with jobs: cancelled after $(<"$CASE/jobs.count") looks, not the 3 of the limit"
done
pass "a run GitHub calls queued, with a leg nobody takes, is cancelled and re-run"

# 2h. The same status in the healthy case: the leg ran on the Mac and is
#     done, GitHub's own jobs are still waiting for a runner. Nothing is left
#     to watch; it must be `ok` after the absent looks, not a `gave-up`
#     warning hours later.
fresh
run_json queued > "$CASE/run.1.json"
jobs_json ubuntu-latest=completed xcode-27=queued waddle-mini=in_progress > "$CASE/jobs.1.json"
jobs_json ubuntu-latest=completed xcode-27=queued waddle-mini=completed > "$CASE/jobs.2.json"
watch
expect ok "a queued run whose leg has finished"
[ -z "$(actions)" ] || fail "a queued run whose leg has finished: it asked for '$(actions)'"
[ "$(<"$CASE/jobs.count")" = 4 ] || fail "a queued run whose leg has finished: $(<"$CASE/jobs.count") looks, not 1 running and 3 after"
pass "a run GitHub calls queued, whose leg has finished, is left after the absent looks"

# 2i. Time held and time with jobs are counted apart: 30 empty looks (under
#     the pending limit of 40), then a leg waiting behind a busy runner past
#     the limit of 12 for a run that has jobs. The verdict names the waiting
#     leg, and the looks are 30 and 12, not 40 in all.
fresh
run_json pending > "$CASE/run.1.json"
run_json queued > "$CASE/run.31.json"
jobs_json > "$CASE/jobs.1.json"
jobs_json waddle-mini=in_progress waddle-mini=queued > "$CASE/jobs.31.json"
watch
expect gave-up "a leg behind a busy runner past the limit, after a long hold"
[ "$(<"$CASE/jobs.count")" = 42 ] || fail "after a long hold: $(<"$CASE/jobs.count") looks, not 30 held and 12 with jobs"
case "$OUT" in *"1 job(s) waiting"*) ;; *) fail "after a long hold: the verdict does not name the waiting leg ($OUT)" ;; esac
[ -z "$(actions)" ] || fail "after a long hold: it asked for '$(actions)'"
pass "looks at a held run and looks at a run with jobs have separate limits"

# 3. One runner, two legs: the second waits for as long as the first runs,
#    far past the idle limit. That is the queue working, not a fault. A
#    watchdog that counted it would cancel every healthy merge.
fresh
jobs_json waddle-mini=in_progress waddle-mini=queued > "$CASE/jobs.1.json"
jobs_json waddle-mini=completed waddle-mini=in_progress > "$CASE/jobs.9.json"
jobs_json waddle-mini=completed waddle-mini=completed > "$CASE/jobs.10.json"
watch
expect ok "a leg waiting behind a running one"
[ -z "$(actions)" ] || fail "a leg waiting behind a running one: it asked for '$(actions)'"
pass "a leg waiting behind a running leg does not count as idle"

# 4. The idle count is looks IN A ROW. Two idle looks, the runner takes a
#    leg, the leg ends, two more idle looks before the next clone is up:
#    four idle looks in all, never three together.
fresh
jobs_json waddle-mini=queued waddle-mini=queued > "$CASE/jobs.1.json"
jobs_json waddle-mini=in_progress waddle-mini=queued > "$CASE/jobs.3.json"
jobs_json waddle-mini=completed waddle-mini=queued > "$CASE/jobs.4.json"
jobs_json waddle-mini=completed waddle-mini=in_progress > "$CASE/jobs.6.json"
jobs_json waddle-mini=completed waddle-mini=completed > "$CASE/jobs.7.json"
watch
expect ok "idle looks that are not in a row"
[ -z "$(actions)" ] || fail "idle looks that are not in a row: it asked for '$(actions)'"
pass "idle looks are counted in a row, and a leg starting resets them"

# 5. A newer run of main is queued behind this one. The stuck run is still
#    cancelled (that is what frees the newer one), but not re-run: a re-run
#    would join the concurrency group and could replace the run waiting.
fresh
jobs_json waddle-mini=queued > "$CASE/jobs.1.json"
echo '{"workflow_runs":[{"run_number":501,"head_branch":"main","status":"queued"},{"run_number":500,"head_branch":"main","status":"completed"}]}' > "$CASE/listing.json"
watch
expect cancelled "a newer run waiting"
[ "$(actions)" = "cancel " ] || fail "a newer run waiting: wanted cancel alone, got '$(actions)'"
pass "with a newer run of main waiting, the run is cancelled and not re-run"

# 5b. A newer run that has finished, and a newer run of another branch, are
#     nothing a re-run could hurt.
fresh
jobs_json waddle-mini=queued > "$CASE/jobs.1.json"
echo '{"workflow_runs":[{"run_number":502,"head_branch":"other","status":"queued"},{"run_number":501,"head_branch":"main","status":"completed"}]}' > "$CASE/listing.json"
watch
expect fallback "a newer run that is finished"
[ "$(actions)" = "cancel rerun " ] || fail "a newer run that is finished: got '$(actions)'"
pass "a finished newer run, or another branch's, does not stop the re-run"

# 6. What is not watched at all: no gh call may be made for an unset or
#    unreadable variable, and a run that is not a first attempt of ci.yml
#    for a push to main is left after one read.
fresh
watch RUNNER_MAP=
expect leave "an unset variable"
[ ! -f "$CASE/run.count" ] || fail "an unset variable: it asked GitHub something"
for bad in 'not json' '["waddle-mini"]' '"waddle-mini"' '{}' '{"iphone":""}' '{"iphone":null}'; do
    fresh
    watch RUNNER_MAP="$bad"
    expect leave "the variable '$bad'"
    [ ! -f "$CASE/run.count" ] || fail "the variable '$bad': it asked GitHub something"
done
pass "an unset variable, or one that names no label, is left without a query"

fresh; jobs_json waddle-mini=queued > "$CASE/jobs.1.json"
for shape in "in_progress '' 1 pull_request main" "in_progress '' 1 push some-branch" \
             "in_progress '' 2 push main" "in_progress '' 1 push main .github/workflows/ui-tests.yml"; do
    fresh; jobs_json waddle-mini=queued > "$CASE/jobs.1.json"
    eval "run_json $shape" > "$CASE/run.1.json"
    watch
    expect leave "a run that is '$shape'"
    [ -z "$(actions)" ] || fail "a run that is '$shape': it asked for '$(actions)'"
    [ ! -f "$CASE/jobs.count" ] || fail "a run that is '$shape': it read the jobs"
done
pass "a pull request's run, another branch's, a re-run and another workflow's are left"

# 7. The variable names a label and no job of the run carries it (a leg the
#    object does not name, or a workflow that no longer reads it). Queued
#    jobs for GitHub's own runners are not this script's business.
fresh
jobs_json xcode-27=queued xcode-27=queued ubuntu-24.04=in_progress > "$CASE/jobs.1.json"
watch
expect ok "no job on the label"
[ -z "$(actions)" ] || fail "no job on the label: it asked for '$(actions)'"
[ "$(<"$CASE/jobs.count")" = 3 ] || fail "no job on the label: $(<"$CASE/jobs.count") looks, not the 3 allowed"
pass "jobs queued for GitHub's runners are never counted"

# 8. Somebody cancels the run, or it fails, while a leg waits: it ended by
#    itself, and a cancel on top would be an error from GitHub.
fresh
jobs_json waddle-mini=queued > "$CASE/jobs.1.json"
run_json completed cancelled > "$CASE/run.2.json"
watch
expect ok "a run that ended by itself"
[ -z "$(actions)" ] || fail "a run that ended by itself: it asked for '$(actions)'"
pass "a run that ends while a leg waits is left as it ended"

# 8a. Somebody re-runs it in the last moment, between the look that reached
#     the idle limit and the cancel. `gh run cancel` takes a run, not an
#     attempt, so without one more look the healthy attempt 2 is what would
#     be cancelled. The run is read once before the watch and at each of the
#     three idle looks; the fifth read is that last look.
fresh
jobs_json waddle-mini=queued > "$CASE/jobs.1.json"
run_json in_progress '' 2 > "$CASE/run.5.json"
watch
expect ok "a run re-run just before the cancel"
[ "$(<"$CASE/jobs.count")" = 3 ] || fail "a run re-run just before the cancel: seen after $(<"$CASE/jobs.count") looks, so it was the watch that noticed and not the last look"
[ -z "$(actions)" ] || fail "a run re-run just before the cancel: it asked for '$(actions)'"
pass "a re-run made just before the cancel is not cancelled"

# 8b. Somebody re-runs it meanwhile: the re-run is already on GitHub's runners.
fresh
jobs_json waddle-mini=queued > "$CASE/jobs.1.json"
run_json in_progress '' 2 > "$CASE/run.2.json"
watch
expect ok "a run re-run by hand"
[ -z "$(actions)" ] || fail "a run re-run by hand: it asked for '$(actions)'"
pass "a run someone re-ran is left to that re-run"

# 9. The runner is busy for the whole watch with a leg behind it: give up,
#    say so, cancel nothing.
fresh
jobs_json waddle-mini=in_progress waddle-mini=queued > "$CASE/jobs.1.json"
watch
expect gave-up "a runner busy past the watch limit"
[ -z "$(actions)" ] || fail "a runner busy past the watch limit: it asked for '$(actions)'"
pass "past the watch limit behind a busy runner it gives up without cancelling"

# 10. A label written as a number reaches GitHub as text ("5" was a job's
#     label on the branch probe, run 52890653130), so it is matched as text.
fresh
jobs_json 5=queued > "$CASE/jobs.1.json"
watch RUNNER_MAP='{"iphone":5}'
expect fallback "a numeric label"
pass "a label given as a number is matched as GitHub passes it on"

# 10b. A leg sent to a LIST of labels, which `runs-on` accepts and the
#      expression passes on. Read as "names no label", the leg would be one
#      nobody watched.
fresh
jq -n '{ total_count: 1, jobs: [{ id: 1, name: "leg", status: "queued", labels: ["self-hosted", "waddle-mini"] }] }' > "$CASE/jobs.1.json"
watch RUNNER_MAP='{"iphone":["self-hosted","waddle-mini"]}'
expect fallback "a list of labels"
pass "a leg sent to a list of labels is watched"

# 11. Nothing is done on a guess. A failed read, half a job list, a refused
#     cancel and a refused re-run all exit non-zero with no verdict; only the
#     last has cancelled anything, and it says the run needs a hand.
fresh; jobs_json waddle-mini=queued > "$CASE/jobs.1.json"; : > "$CASE/fail-jobs"
watch
[ "$RC" -ne 0 ] && [ -z "$OUT" ] && [ -z "$(actions)" ] || fail "a failed job read: rc=$RC out='$OUT' actions='$(actions)'"
fresh; jobs_json waddle-mini=queued > "$CASE/jobs.1.json"; : > "$CASE/fail-run"
watch
[ "$RC" -ne 0 ] && [ -z "$OUT" ] && [ -z "$(actions)" ] || fail "a failed run read: rc=$RC out='$OUT' actions='$(actions)'"
fresh; jq '.total_count = 40' <(jobs_json waddle-mini=queued) > "$CASE/jobs.1.json"
watch
[ "$RC" -ne 0 ] && [ -z "$(actions)" ] || fail "half a job list: rc=$RC actions='$(actions)'"
case "$ERR" in *"refusing to judge part of a run"*) ;; *) fail "half a job list: wrong reason ($ERR)" ;; esac
fresh; jobs_json waddle-mini=queued > "$CASE/jobs.1.json"; : > "$CASE/fail-cancel"
watch
[ "$RC" -ne 0 ] && [ -z "$OUT" ] && [ -z "$(actions)" ] || fail "a refused cancel: rc=$RC out='$OUT' actions='$(actions)'"
fresh; jobs_json waddle-mini=queued > "$CASE/jobs.1.json"; : > "$CASE/fail-listing"
watch
[ "$RC" -ne 0 ] && [ "$(actions)" = "cancel " ] || fail "a failed listing: rc=$RC actions='$(actions)'"
fresh; jobs_json waddle-mini=queued > "$CASE/jobs.1.json"; : > "$CASE/fail-rerun"
watch
[ "$RC" -ne 0 ] && [ -z "$OUT" ] && [ "$(actions)" = "cancel " ] || fail "a refused re-run: rc=$RC out='$OUT' actions='$(actions)'"
case "$ERR" in *"re-run it by hand"*) ;; *) fail "a refused re-run: it does not say the run needs a hand ($ERR)" ;; esac
pass "a failed read, a partial list and a refused cancel or re-run exit non-zero with no verdict"

# 12. The cancel is asked for and the run never ends: an error, and no re-run
#     of a run that is still going.
fresh
jobs_json waddle-mini=queued > "$CASE/jobs.1.json"
run_json in_progress > "$CASE/run.cancelled.json"
watch
[ "$RC" -ne 0 ] && [ "$(actions)" = "cancel " ] || fail "a cancel that never lands: rc=$RC actions='$(actions)'"
pass "a run that does not end after the cancel is not re-run"

# 12b. The run went green in the moment before the cancel reached it.
fresh
jobs_json waddle-mini=queued > "$CASE/jobs.1.json"
run_json completed success > "$CASE/run.cancelled.json"
watch
expect ok "a run that finished green under the cancel"
[ "$(actions)" = "cancel " ] || fail "a run that finished green under the cancel: got '$(actions)'"
pass "a run that finished green before the cancel landed is not re-run"

# 13. Missing inputs are an error before anything is asked.
fresh
watch RUN_ID=abc
[ "$RC" -ne 0 ] && [ ! -f "$CASE/run.count" ] || fail "a run id that is not a number was accepted"
watch WATCHDOG_IDLE_POLLS=0
[ "$RC" -ne 0 ] || fail "an idle limit of zero was accepted"
pass "a bad run id or limit is refused before any query"

echo "All self-hosted-queue-watchdog tests passed."
