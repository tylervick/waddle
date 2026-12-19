#!/bin/bash
# Tests for Scripts/ui-test-step-budget.sh, and for ui-tests.yml's use of it
# and of Scripts/ui-test-watchdog.sh.
#
# HERMETIC: the clock is UI_TEST_BUDGET_NOW. The last cases read the real
# workflow, because the arithmetic is worth nothing if the steps ignore it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/Scripts/ui-test-step-budget.sh"
WORKFLOW="$ROOT/.github/workflows/ui-tests.yml"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# expect <name> <want> <seconds gone> <limit> [cap]
expect() {
    local got now=$((1000000 + $3))
    got="$(UI_TEST_BUDGET_NOW=$now "$SCRIPT" 1000000 "$4" "${5:-}" 2> "$TMP/err")" \
        || fail "$1: exited $?: $(cat "$TMP/err")"
    [ "$got" = "$(printf 'minutes=%s\ndeadline=%s\nstep=%s' "$2" $((now + $2 * 60)) $(($2 + 2)))" ] \
        || fail "$1: want $2 minutes, got: $got"
    pass "$1"
}

# 1. The slowest full shard whose tests finished (job 152820017220): they
# began 17.2 minutes in and needed 91.1. The limit is the workflow's own, so
# that lowering it there fails here.
shard_limit="$(sed -nE 's/^ *full\\ \*\) limit=([0-9]+) ;;$/\1/p' "$WORKFLOW")"
[ -n "$shard_limit" ] || fail "no full-shard limit in ui-tests.yml"
expect "the slowest full shard's budget" 98 1032 "$shard_limit"
minutes="$(UI_TEST_BUDGET_NOW=1001032 "$SCRIPT" 1000000 "$shard_limit" 2>/dev/null | sed -n 's/^minutes=//p')"
[ $((minutes * 10)) -gt 911 ] || fail "the slowest full shard needs 91.1 minutes and gets $minutes"
pass "the slowest full shard still fits"
# 2. The nightly of 2026-12-19: shard 2 had 33.8 minutes gone.
expect "a slow settle shortens the step" 82 2025 135
# 3. The cap: a smoke job's 70, and the time left when that is less.
expect "the cap holds when there is time" 70 900 120 70
expect "the time left wins over the cap" 33 4080 120 70
# 4. Too little time left: 5 minutes of tests are the least it starts.
expect "the last minute that still starts the tests" 5 6660 135
for gone in 6661 8000 9000; do
    rc=0; out="$(UI_TEST_BUDGET_NOW=$((1000000 + gone)) "$SCRIPT" 1000000 135 2> "$TMP/err")" || rc=$?
    [ "$rc" = 1 ] && [ -z "$out" ] || fail "$gone s gone: exit $rc, printed '$out'"
    grep -q '^::error title=UI tests not started::' "$TMP/err" || fail "$gone s gone: no message"
done
pass "too little time fails, with a message and no number"
# 5. Bad input fails; it must not print a number the workflow would use.
for args in "" "1000000" "x 110" "1000000 110m" "1000000 110 x" "9999999 110"; do
    rc=0
    # shellcheck disable=SC2086 # the words are the arguments
    out="$(UI_TEST_BUDGET_NOW=1000060 "$SCRIPT" $args 2>/dev/null)" || rc=$?
    [ "$rc" = 2 ] && [ -z "$out" ] || fail "exit $rc, printed '$out' for: '$args'"
done
pass "bad input is refused"

# wiring <workflow>: complains unless the test step takes this script's
# numbers, runs xcodebuild only through the watchdog, every later step has a
# limit of its own ("Describe the runner after a cancel" started and never
# ended in six of the seven jobs looked at), the limits of the steps that
# keep evidence fit the reserve with a minute over, and the steps that need
# the simulator to themselves ask whether xcodebuild ended by itself.
wiring() {
    awk -v reserve="$(sed -n 's/^RESERVE=//p' "$SCRIPT")" '
        function bad(why) { print why; failed = 1 }
        function finish() {
            if (name == "Run UI tests") {
                seen = 1
                if (limit !~ /steps\.budget\.outputs\.step/) bad("Run UI tests does not use the budget: " limit)
                if (body !~ /DEADLINE: \$\{\{ steps\.budget\.outputs\.deadline \}\}/) bad("Run UI tests has no deadline")
                if (body !~ /ui-test-watchdog\.sh "\$DEADLINE" -- "\$@"/) bad("Run UI tests does not use the watchdog")
                if (body !~ /\n            watched "\$@"/ || body !~ /\n            watched "\$\{retry\[@\]\}"/) bad("an xcodebuild runs outside the watchdog")
            } else if (seen) {
                if (limit == "") bad("no timeout-minutes: " name)
                # What is left is what runs after the tests ran out of time.
                if (cond !~ /!cancelled\(\)/ && cond !~ /steps\.ipad\./) sum += limit
                if ((name ~ /^List the selected/ || name ~ /^Check every built/) && cond !~ /steps\.run\.outputs\.finished == .true./)
                    bad("runs after stopped tests: " name)
            }
        }
        /^  [a-z-]+:$/ { job = ($0 == "  ui-tests:") }
        !job { next }
        /^      - / { finish(); name = $0; sub(/^ *- (name: )?/, "", name); limit = cond = body = "" }
        /^        timeout-minutes: / { limit = $0; sub(/^ *timeout-minutes: /, "", limit) }
        /^        if: / { cond = $0 }
        { body = body "\n" $0 }
        END {
            finish()
            if (!seen) bad("no step named Run UI tests")
            if (sum + 1 != reserve) bad("the evidence steps take " sum " minutes and 1 for clean-up; the reserve is " reserve)
            exit failed
        }
    ' "$1"
}
# 6. The real workflow.
wiring "$WORKFLOW" || fail "ui-tests.yml is not wired to the budget"
pass "ui-tests.yml: the limits, the reserve and the watchdog fit together"
# 7. The check itself can fail.
# refused <name> <sed expression>
refused() {
    sed -E "$2" "$WORKFLOW" > "$TMP/broken.yml"
    ! cmp -s "$WORKFLOW" "$TMP/broken.yml" || fail "$1: the edit changed nothing"
    if wiring "$TMP/broken.yml" > /dev/null; then fail "passed: $1"; fi
}
refused "a fixed limit" 's/fromJSON\(steps.budget.outputs.step\)/180/'
refused "a later step with no limit" '/- name: Describe the runner/{n;d;}'
refused "evidence steps longer than the reserve" '/- name: Collect the simulator log/{n;s/5/9/;}'
# shellcheck disable=SC2016 # the workflow's own text
refused "a retry outside the watchdog" 's/watched "\$\{retry/"${retry/'
refused "a shard check after stopped tests" "s/ && steps.run.outputs.finished == 'true'//"
pass "the wiring check refuses five broken workflows"
echo "All ui-test-step-budget tests passed."
