#!/bin/bash
# Tests for Scripts/ui-test-step-budget.sh, and for ui-tests.yml's use of it.
#
# HERMETIC: the clock is UI_TEST_BUDGET_NOW. The last cases read the real
# workflow, because the arithmetic is worth nothing if the step ignores it.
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
    local got
    got="$(UI_TEST_BUDGET_NOW=$((1000000 + $3)) "$SCRIPT" 1000000 "$4" "${5:-}" 2> "$TMP/err")" \
        || fail "$1: exited $?: $(cat "$TMP/err")"
    [ "$got" = "$2" ] || fail "$1: got $got, want $2"
    pass "$1"
}

# 1. The nightly of 2026-12-19: shard 2 had 33.8 minutes gone, shard 1 19.2.
expect "a slow settle shortens the step" 68 2025 110
expect "a normal settle leaves more" 82 1150 110
# 2. The latest green shard: its tests began 18.8 minutes in and took 81.9.
expect "the slowest green shard still fits" 83 1130 110
# 3. The cap: a smoke job's 70, and the time left when that is less.
expect "the cap holds when there is time" 70 900 120 70
expect "the time left wins over the cap" 44 4080 120 70
# 4. A settle that ate the job (67 minutes were seen; here 105).
expect "never less than the floor" 5 6300 110
grep -q '^::warning::' "$TMP/err" || fail "the floor gave no warning"
pass "the floor warns"
# 5. Bad input fails; it must not print a number the workflow would use.
for args in "" "1000000" "x 110" "1000000 110m" "1000000 110 x" "9999999 110"; do
    # shellcheck disable=SC2086 # the words are the arguments
    if out="$(UI_TEST_BUDGET_NOW=1000060 "$SCRIPT" $args 2>/dev/null)"; then fail "accepted: '$args'"; fi
    [ -z "$out" ] || fail "printed '$out' for: '$args'"
done
pass "bad input is refused"

# wiring <workflow>: complains unless the test step takes this script's number
# and every step after it has a limit of its own. One of those hanging is
# what lost the evidence: "Describe the runner after a cancel" had started
# and never ended in six of the seven jobs looked at.
wiring() {
    awk '
        /^  [a-z-]+:$/ { job = ($0 == "  ui-tests:") }
        !job { next }
        /^      - / { finish(); name = $0; sub(/^ *- (name: )?/, "", name); limit = "" }
        /^        timeout-minutes: / { limit = $0; sub(/^ *timeout-minutes: /, "", limit) }
        function finish() {
            if (name == "Run UI tests") {
                seen = 1
                if (limit !~ /steps\.budget\.outputs\.minutes/) { print "Run UI tests does not use the budget: " limit; bad = 1 }
            } else if (seen && limit == "") { print "no timeout-minutes: " name; bad = 1 }
        }
        END { finish(); if (!seen) { print "no step named Run UI tests"; bad = 1 }; exit bad }
    ' "$1"
}
# 6. The real workflow.
wiring "$WORKFLOW" || fail "ui-tests.yml is not wired to the budget"
pass "ui-tests.yml: the test step uses the budget and every later step has a limit"
# 7. The check itself can fail: the limit put back to 180, and a later step
# that lost its limit.
sed 's/fromJSON(steps.budget.outputs.minutes)/180/' "$WORKFLOW" > "$TMP/fixed.yml"
if wiring "$TMP/fixed.yml" > /dev/null; then fail "a fixed 180 passed"; fi
awk '/- name: Describe the runner/ { d = 1 } d && /timeout-minutes/ { d = 0; next } { print }' "$WORKFLOW" > "$TMP/unbounded.yml"
if wiring "$TMP/unbounded.yml" > /dev/null; then fail "a later step with no limit passed"; fi
pass "the wiring check refuses both"
echo "All ui-test-step-budget tests passed."
