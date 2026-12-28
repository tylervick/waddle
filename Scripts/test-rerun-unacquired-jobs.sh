#!/bin/bash
# Tests for Scripts/rerun-unacquired-jobs.sh.
#
# HERMETIC but for the last case: the script runs behind a `gh` stub on a PATH
# that holds the stub and jq and nothing else, so no real gh, token or network
# is reachable. The stub answers from JSON files and writes down every re-run
# it is asked for. The last case reads the real workflow files.
#
# The JSON is RECORDED: Scripts/fixtures/rerun-unacquired-jobs/<case>/ holds
# what the API answered for a real run of this repository (README.md there
# says which, and how to record another). Cases that need a shape no run has
# left behind derive it from a recording with jq, and say so.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

SCRIPT="$ROOT/Scripts/rerun-unacquired-jobs.sh"
FIXTURES="$ROOT/Scripts/fixtures/rerun-unacquired-jobs"
REPO=tylervick/waddle   # the repository the recordings name
JQ="$(command -v jq)" || fail "this suite needs jq"

# The only directories on the script's PATH.
TOOLS="$TMP/tools"; mkdir -p "$TOOLS"; ln -s "$JQ" "$TOOLS/jq"
STUB="$TMP/stub"; mkdir -p "$STUB/bin"
CASE="$STUB/case"

# The gh stub. Bash builtins only, so it runs on the stripped PATH. It answers
# the four reads the script makes from the files in $CASE, fails one where a
# file $CASE/fail-<which> says to, and appends a re-run request to
# $STUB/reruns. Anything else is exit 64.
cat > "$STUB/bin/gh" <<EOF
#!/bin/bash
set -euo pipefail
answer() { # which, file
    [ ! -e "$CASE/fail-\$1" ] || { echo "stub gh: HTTP 502" >&2; exit 1; }
    [ -f "\$2" ] || { echo "stub gh: no fixture \$2" >&2; exit 64; }
    printf '%s\n' "\$(<"\$2")"
}
if [ "\${1:-}" = api ] && [ "\$#" -eq 2 ]; then
    echo "\$2" >> "$STUB/calls"
    case "\$2" in
        repos/$REPO/actions/runs/*/attempts/*/jobs\\?per_page=100) answer jobs "$CASE/jobs.json" ;;
        repos/$REPO/actions/runs/*/*) echo "stub gh: unhandled url: \$2" >&2; exit 64 ;;
        repos/$REPO/actions/runs/*) answer run "$CASE/run.json" ;;
        repos/$REPO/check-runs/*/annotations)
            id="\${2#repos/$REPO/check-runs/}"; id="\${id%%/*}"
            answer annotations "$CASE/annotations-\$id.json" ;;
        repos/$REPO/actions/workflows/*/runs\\?event=*\\&per_page=100) answer listing "$CASE/listing.json" ;;
        *) echo "stub gh: unhandled url: \$2" >&2; exit 64 ;;
    esac
elif [ "\${1:-}" = run ] && [ "\${2:-}" = rerun ] && [ "\$#" -eq 6 ] \\
        && [ "\$4" = --failed ] && [ "\$5" = --repo ]; then
    [ ! -e "$CASE/fail-rerun" ] || { echo "stub gh: run cannot be rerun" >&2; exit 1; }
    echo "\$3 \$6" >> "$STUB/reruns"
else
    echo "stub gh: unhandled args: \$*" >&2; exit 64
fi
EOF
chmod +x "$STUB/bin/gh"

# load <fixture>: that recording becomes the case, with a run listing that
# holds the run alone (nothing newer). The listing is the one answer not
# recorded: it is the state of the queue at the moment the run ended.
load() {
    rm -rf "$CASE" "$STUB/reruns" "$STUB/calls"
    [ -d "$FIXTURES/$1" ] || fail "no fixture $1"
    cp -R "$FIXTURES/$1" "$CASE"
    jq '{workflow_runs: [{id, run_number, status, head_branch, head_repository}]}' \
        "$CASE/run.json" > "$CASE/listing.json"
    RUN_ID="$(jq -r .id "$CASE/run.json")"
    RUN_ATTEMPT="$(jq -r .run_attempt "$CASE/run.json")"
}

# edit <file in the case> <jq filter> [jq args]: derive a shape from the recording.
edit() {
    local f="$CASE/$1"; shift
    jq "$@" "$f" > "$f.new"; mv "$f.new" "$f"
}

# newer <status> [branch] [head repository]: put a newer run in the listing.
newer() {
    edit listing.json --arg s "$1" --arg b "${2:-}" --arg r "${3:-}" --slurpfile run "$CASE/run.json" \
        '.workflow_runs = [{id: ($run[0].id + 7), run_number: ($run[0].run_number + 1), status: $s,
            head_branch: (if $b == "" then $run[0].head_branch else $b end),
            head_repository: {full_name: (if $r == "" then $run[0].head_repository.full_name else $r end)}}]
          + .workflow_runs'
}

# Runs the script on the loaded case. Arguments are `env` settings, then
# after `--` the script's own arguments.
run() {
    local envs=() args=()
    while [ "$#" -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
    if [ "$#" -gt 0 ]; then shift; args=("$@"); fi
    RUN_OUT=""; RUN_STATUS=0
    RUN_OUT="$(env -i PATH="$STUB/bin:$TOOLS" GH_TOKEN=stub GITHUB_REPOSITORY="$REPO" \
        RUN_ID="$RUN_ID" RUN_ATTEMPT="$RUN_ATTEMPT" ${envs[@]+"${envs[@]}"} \
        "$SCRIPT" ${args[@]+"${args[@]}"} 2>"$TMP/stderr")" || RUN_STATUS=$?
    RUN_ERR="$(cat "$TMP/stderr")"
}

reruns() { if [ -f "$STUB/reruns" ]; then cat "$STUB/reruns"; fi; }

expect_rerun() { # what
    [ "$RUN_STATUS" -eq 0 ] || fail "$1: exited $RUN_STATUS ($RUN_ERR)"
    case "$RUN_OUT" in "rerun - "*) ;; *) fail "$1: expected a re-run, got '$RUN_OUT' ($RUN_ERR)" ;; esac
    [ "$(reruns)" = "$RUN_ID $REPO" ] || fail "$1: expected one re-run of $RUN_ID, GitHub was asked for: '$(reruns)'"
    pass "$1"
}

expect_leave() { # text the reason must contain, what
    [ "$RUN_STATUS" -eq 0 ] || fail "$2: exited $RUN_STATUS ($RUN_ERR)"
    case "$RUN_OUT" in "leave - "*"$1"*) ;; *) fail "$2: expected 'leave - ...$1...', got '$RUN_OUT' ($RUN_ERR)" ;; esac
    [ -z "$(reruns)" ] || fail "$2: said leave and asked for a re-run anyway: '$(reruns)'"
    pass "$2"
}

expect_error() { # text the error must contain, what
    [ "$RUN_STATUS" -ne 0 ] || fail "$2: exited 0 with '$RUN_OUT'"
    [ -z "$RUN_OUT" ] || fail "$2: printed '$RUN_OUT' as well as failing"
    case "$RUN_ERR" in *"$1"*) ;; *) fail "$2: error does not say '$1': $RUN_ERR" ;; esac
    [ -z "$(reruns)" ] || fail "$2: failed and asked for a re-run anyway: '$(reruns)'"
    pass "$2"
}

# 1. The reason this exists. UI Tests run 51185919890 on main: "Build for UI
#    tests" waited 25 minutes and was cancelled without a runner; the shards
#    behind it were skipped.
load never-acquired
run
expect_rerun "a run whose only unsettled job was never acquired is re-run"

# 1b. CI run 50108022596 on main: every test job green, the gate said ship,
#     and the archive job never got a runner. NOT re-run. The gate job
#     succeeded, so `--failed` would not run it again: the archive would act
#     on a `ship` given before the wait, and upload the commit a second time
#     if a hand-dispatched release shipped it meanwhile, or as the newest
#     build if a later merge's did (review of pull request 744).
load never-acquired-archive
[ "$(jq -r '.jobs[] | select(.name == "testflight / Anything to ship?") | .conclusion' "$CASE/jobs.json")" = success ] \
    || fail "1b: the recording's gate job is not a success; the case no longer shows what it says"
[ "$(jq -r '[.jobs[] | select(.conclusion != "success" and .conclusion != "skipped") | .name] | join(",")' "$CASE/jobs.json")" = "testflight / Archive and upload" ] \
    || fail "1b: the recording's one unsettled job is not the archive; the case no longer shows what it says"
run
expect_leave "lost a job of a called workflow (the TestFlight release)" \
    "a TestFlight archive job that was never acquired is left for a person"

# 1b'. Derived: it is the job's place in a called workflow that decides, not
#      this workflow's or this job's name, so a renamed caller or archive job
#      is left as well.
load never-acquired-archive
edit jobs.json '(.jobs[] | select(.name == "testflight / Archive and upload")).name = "release / Ship it"'
run
expect_leave "lost a job of a called workflow" "a called workflow's job under other names is left too"

# 1b''. Derived: the same run with a unit leg lost instead. The release had
#       not started (its caller job is skipped, as in the attempt-limit
#       recording), so the gate runs for the first time in the re-run and
#       release-due.sh answers from the tags as they then are. Re-run.
load never-acquired-archive
edit jobs.json '.jobs |= map(
    if .name == "Unit tests (iPad)" then .conclusion = "cancelled" | .runner_id = 0 | .runner_name = "" | .steps = []
    elif (.name | startswith("testflight / ")) then empty
    else . end)
  | .jobs += [{id: 1, name: "testflight", status: "completed", conclusion: "skipped", runner_id: null, runner_name: null, steps: []}]
  | .total_count = (.jobs | length)'
lost="$(jq -r '.jobs[] | select(.name == "Unit tests (iPad)") | .id' "$CASE/jobs.json")"
mv "$CASE"/annotations-*.json "$CASE/annotations-$lost.json"
run
expect_rerun "a unit leg lost on main, with the release not yet started, is re-run"

# 1c. --dry-run decides and asks GitHub for nothing.
load never-acquired
run -- --dry-run
[ "$RUN_STATUS" -eq 0 ] || fail "1c: exited $RUN_STATUS ($RUN_ERR)"
case "$RUN_OUT" in "rerun - "*"dry run"*) ;; *) fail "1c: got '$RUN_OUT'" ;; esac
[ -z "$(reruns)" ] || fail "1c: a dry run asked for a re-run"
pass "--dry-run prints the verdict and re-runs nothing"

# 2. A job that hit its time limit is cancelled too, but it had a runner and
#    ran steps (run 50804582669: two shards past 2h15m, two more red).
load time-limit
run
expect_leave "no job" "a job that hit its time limit is left alone"

# 3. A newer push to the pull request cancelled the run (51226471708). Its
#    queued jobs look exactly like a never-acquired one but for the
#    annotation: cancelled, no runner, no step.
load concurrency-cancel
[ "$(jq '[.jobs[] | select(.conclusion == "cancelled" and .runner_id == 0 and (.steps | length) == 0)] | length' "$CASE/jobs.json")" -ge 1 ] \
    || fail "3: the recording has no queued job that was cancelled; the case no longer shows what it says"
run
expect_leave "no job" "a run cancelled for a higher-priority request is left alone"

# 4. A person cancelled the run while its job was queued (50711693951): the
#    same no-runner, no-step shape again, annotated "The run was canceled by".
load human-cancel
[ "$(jq '[.jobs[] | select(.conclusion == "cancelled" and .runner_id == 0 and (.steps | length) == 0)] | length' "$CASE/jobs.json")" -eq 1 ] \
    || fail "4: the recording has no queued job that was cancelled; the case no longer shows what it says"
run
expect_leave "no job" "a run a person cancelled is left alone"

# 5. A real test failure (51231120928, xcodebuild exit 65).
load real-failure
run
expect_leave "no job" "a real failure is left alone"

# 6. The limit. Run 51270069822 lost "Unit tests (iPhone)" to the same thing
#    on its third attempt: two re-runs are spent, so a person decides.
load attempt-limit
run
expect_leave "limit of 2 automatic re-runs is spent" "a third attempt is not re-run"

# 6b. Derived: the same recording as attempt 2 is re-run, so it is the
#     attempt, and nothing else in that run, that case 6 refused.
load attempt-limit
edit run.json '.run_attempt = 2'; RUN_ATTEMPT=2
run
expect_rerun "the second attempt of the same run is re-run"

# 7. Never acquired BESIDE something else (50108022527: two iPhone shards got
#    no runner, both iPad shards hit their time limit). `--failed` would
#    re-run the timed-out shards as well, so the run is left whole.
load never-acquired-beside-time-limit
run
expect_leave "beside 2 that failed or were cancelled for another reason" \
    "a job never acquired beside one that hit its time limit is not re-run"

# 7b. Derived: beside a real failure. One job of the never-acquired recording
#     is made a failed job with a runner.
load never-acquired
edit jobs.json '(.jobs[] | select(.name == "Plan UI test jobs")) |= (.conclusion = "failure")'
run
expect_leave "beside 1 that failed" "a job never acquired beside a real failure is not re-run"

# 8. The annotation decides, and only when it is the whole story. Each is
#    derived from the never-acquired recording by changing one thing.
ann="annotations-$(jq -r '.jobs[] | select(.name == "Build for UI tests") | .id' "$FIXTURES/never-acquired/jobs.json").json"
load never-acquired; edit "$ann" '. = []'
run; expect_leave "no job" "8a: no annotation at all is not 'never acquired'"
load never-acquired; edit "$ann" '.[0].message += " (and then some)"'
run; expect_leave "no job" "8b: a reworded annotation is not 'never acquired'"
load never-acquired; edit "$ann" '. += [(.[0] | .message = "The run was canceled by @someone.")]'
run; expect_leave "no job" "8c: a second, different annotation is not 'never acquired'"
load never-acquired; edit "$ann" '{message: .[0].message}'
run; expect_leave "no job" "8d: an answer that is not a list of annotations is not 'never acquired'"
load never-acquired; edit jobs.json '(.jobs[] | select(.name == "Build for UI tests")) |= (.runner_id = 1000011068)'
run; expect_leave "no job" "8e: a job that had a runner is not 'never acquired', whatever its annotation"
load never-acquired; edit jobs.json '(.jobs[] | select(.name == "Build for UI tests")) |= (.steps = [{name: "Set up job", status: "completed", conclusion: "success", number: 1}])'
run; expect_leave "no job" "8f: a job that ran a step is not 'never acquired'"
load never-acquired; edit jobs.json '(.jobs[] | select(.name == "Build for UI tests")) |= (.conclusion = "failure")'
run; expect_leave "no job" "8g: a failed job is not 'never acquired'"

# 9. A pull request's run that a newer push has superseded. Its group has
#    cancel-in-progress, so the re-run would cancel the newer run. Derived
#    from the attempt-limit recording (a pull request's run) as attempt 1.
pr_case() { load attempt-limit; edit run.json '.run_attempt = 1'; RUN_ATTEMPT=1; }
pr_case; newer completed
run; expect_leave "superseded" "9a: a pull request run with a newer run on its branch is left, even a finished one"
pr_case; newer in_progress some/other-branch
run; expect_rerun "9b: a newer run on another branch does not count"
pr_case; newer in_progress "" someone/fork
run; expect_rerun "9c: a newer run from a fork's branch of the same name does not count"
pr_case; edit listing.json '.workflow_runs += [(.workflow_runs[0] | .run_number -= 5 | .id -= 5 | .status = "in_progress")]'
run; expect_rerun "9d: an OLDER run on the branch does not count"

# 10. On main the group keeps one pending run, so a re-run must not arrive
#     while a newer run is queued or running; once the newer run has ended
#     there is nothing to displace.
for status in queued in_progress pending waiting requested; do
    load never-acquired; newer "$status"
    run; expect_leave "queued or running" "10: a main run is left while a newer one is $status"
done
load never-acquired; newer completed
run; expect_rerun "10b: a main run is re-run once the newer run has completed"

# 11. Only the attempt that completed, and only once it has. A person who
#     re-ran the run first has it in hand.
load never-acquired; RUN_ATTEMPT=1; edit run.json '.run_attempt = 2 | .status = "in_progress"'
run; expect_leave "someone has re-run it since" "11a: a run already on a later attempt is left"
load never-acquired; edit run.json '.status = "in_progress" | .conclusion = null'
run; expect_leave "not completed" "11b: a run that is not completed is left"

# 12. Only CI and UI Tests, only this repository.
load never-acquired; edit run.json '.path = ".github/workflows/testflight.yml"'
run; expect_leave "not a CI or UI Tests run" "12a: another workflow's run is left"
load never-acquired; edit run.json '.repository.full_name = "someone/else"'
run; expect_leave "another repository" "12b: another repository's run is left"

# 13. Names are data. A branch, a run and a job named to be evaluated change
#     nothing: the verdict is the same and the one command run is the re-run,
#     with the id and the repository and nothing of theirs.
load never-acquired
evil='$(touch '"$TMP"'/pwned)`touch '"$TMP"'/pwned`"; touch '"$TMP"'/pwned; #'
edit run.json --arg e "$evil" '.head_branch = $e | .name = $e | .head_sha = $e'
edit listing.json --arg e "$evil" '.workflow_runs[].head_branch = $e'
edit jobs.json --arg e "$evil" '.jobs[].name = $e'
edit "$ann" --arg e "$evil" '.[0].title = $e | .[0].raw_details = $e'
run
expect_rerun "13: hostile branch, run and job names do not change the verdict"
[ ! -e "$TMP/pwned" ] || fail "13: a name was evaluated"
pass "13: and none of them is evaluated"
load never-acquired
edit run.json --arg e "$evil" '.event = $e'
run; expect_error "unreadable event" "13b: an event that is not a plain word never reaches a URL"
[ ! -e "$TMP/pwned" ] || fail "13b: the event was evaluated"

# 14. The caller's two values are numbers or nothing runs.
load never-acquired; run RUN_ID='1;touch x'
expect_error "RUN_ID must be" "14a: a RUN_ID that is not a number is refused"
load never-acquired; run RUN_ATTEMPT=
expect_error "RUN_ATTEMPT must be" "14b: an empty RUN_ATTEMPT is refused"
[ ! -e "$STUB/calls" ] || fail "14: gh was called before the arguments were checked"

# 15. A query that fails is not an answer: no verdict, no re-run, non-zero.
for which in run jobs annotations listing; do
    load never-acquired; : > "$CASE/fail-$which"
    run; expect_error "could not read" "15: a failed $which query fails closed"
done
load never-acquired; echo '<html>502</html>' > "$CASE/jobs.json"
run; expect_error "did not answer with JSON" "15b: a body that is not JSON fails closed"
load never-acquired; edit jobs.json '.total_count = 101'
run; expect_error "refusing to judge part of a run" "15c: a job list longer than the page fails closed"
load never-acquired; edit run.json 'del(.run_attempt)'
run; expect_error "unreadable run record" "15d: a run record without its attempt fails closed"

# 16. GitHub refusing the re-run is a failure, not a `rerun` line.
load never-acquired; : > "$CASE/fail-rerun"
run; expect_error "refused to re-run" "16: a refused re-run fails, and prints no verdict"

# 17. Without its tools it says so.
load never-acquired
RUN_OUT=""; RUN_STATUS=0
RUN_OUT="$(env -i PATH="$TOOLS" GITHUB_REPOSITORY="$REPO" RUN_ID="$RUN_ID" RUN_ATTEMPT=1 "$SCRIPT" 2>"$TMP/stderr")" || RUN_STATUS=$?
RUN_ERR="$(cat "$TMP/stderr")"
expect_error "gh is not on PATH" "17a: a missing gh fails closed"
RUN_OUT=""; RUN_STATUS=0
RUN_OUT="$(env -i PATH="$STUB/bin" GITHUB_REPOSITORY="$REPO" RUN_ID="$RUN_ID" RUN_ATTEMPT=1 "$SCRIPT" 2>"$TMP/stderr")" || RUN_STATUS=$?
RUN_ERR="$(cat "$TMP/stderr")"
expect_error "jq is not on PATH" "17b: a missing jq fails closed"

# 18. LIVE: the workflow that runs the script still watches the two
#     workflows the script accepts. `workflow_run` matches by NAME, so a
#     renamed workflow would stop being watched without anything going red;
#     and the script accepts runs by PATH.
cd "$ROOT"
WATCHER=.github/workflows/rerun-unacquired-jobs.yml
[ -f "$WATCHER" ] || fail "18: $WATCHER does not exist"
for wf in ci.yml ui-tests.yml; do
    name="$(sed -n 's/^name: *//p' ".github/workflows/$wf" | head -n 1)"
    [ -n "$name" ] || fail "18: .github/workflows/$wf has no name"
    grep -qE "^    workflows: \[.*\"$name\".*\]$" "$WATCHER" \
        || fail "18: $WATCHER does not watch \"$name\" (.github/workflows/$wf)"
    grep -qF "\".github/workflows/$wf\"" Scripts/rerun-unacquired-jobs.sh \
        || fail "18: the script does not accept runs of .github/workflows/$wf"
done
grep -qF 'Scripts/rerun-unacquired-jobs.sh' "$WATCHER" || fail "18: $WATCHER does not run the script"
pass "18: the watcher names CI and UI Tests as those workflows name themselves, and runs the script"

echo "All rerun-unacquired-jobs tests passed."
