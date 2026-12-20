#!/bin/bash
# Refuses a ci.yml in which a unit-test class is skipped by every leg of the
# `unit-tests` matrix, or in which any class but the ones listed below is
# skipped by any leg.
#
# Each leg runs all of WaddleTests on its own simulator. HeroCaptionFitTests
# is the exception since 2026-12-19: it is 11 to 14 minutes of a leg and lays
# out windows of fixed sizes whatever the device, so the owner had it run on
# one leg. The other legs carry `skip-testing: WaddleTests/<class>` in the
# matrix. Nothing in a green run says that a class ran nowhere, which is how
# a skipped UI test once did (docs/learnings/a-test-in-a-skipped-class-runs-nowhere.md).
#
# The skip is on the legs that do NOT run the class, and no leg is told to
# run it, so a renamed class or leg runs more and not less. What is left to
# refuse, all reported in one run:
#   1. A class in ONE_LEG below that does not run on exactly one leg: the leg
#      that ran it was removed or given the skip too (it runs nowhere), or a
#      leg lost its skip or a leg was added without it (it runs twice).
#   2. A class in ONE_LEG that App/Tests does not declare: renamed or
#      deleted, so the skips match nothing and every leg runs it again.
#   3. A skip of anything else: another class, a single test, the bundle.
#      Everything but ONE_LEG runs on every leg.
#   4. A test step that does not use the matrix's value exactly as written
#      below, that selects tests any other way, or that has an `if:` or a
#      `continue-on-error:`; and a matrix `exclude:`. Each could undo 1 to 3
#      with the matrix's legs unchanged.
#   5. Any other line inside `matrix:`: only comments, `include:` and plain
#      `leg:`, `slug:` and `skip-testing:` keys are read. A quoted
#      "skip-testing" key is the same key to GitHub and was invisible here,
#      so the class ran nowhere and this guard said ok (review of PR #726).
#
# What it does NOT see: a test skipped from inside (XCTSkip), or by the
# scheme. Both apply to every leg alike.
#
# The parser reads ci.yml's own layout, as check-release-gate.sh does, and
# there is no skip path: a job, matrix or test step it cannot find is a
# failure.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Overridable so the suite can point the guard at fixtures. CI passes nothing.
CI_FILE="${UNIT_LEG_SKIPS_CI_FILE:-$ROOT/.github/workflows/ci.yml}"
TESTS_DIR="${UNIT_LEG_SKIPS_TESTS_DIR:-$ROOT/App/Tests}"

# The classes that run on one leg. Adding one gives up its coverage on the
# other devices, which is the owner's decision.
ONE_LEG="HeroCaptionFitTests"

violations=0
err() {
    echo "error: $1" >&2
    violations=$((violations + 1))
}

[ -r "$CI_FILE" ] || { echo "error: cannot read $CI_FILE" >&2; exit 1; }
[ -d "$TESTS_DIR" ] || { echo "error: no directory $TESTS_DIR" >&2; exit 1; }

# One record per fact about the unit-tests job, tab-separated:
#   leg <n> <name>      the n-th entry of the matrix's include:
#   skip <n> <value>    its skip-testing:
#   exclude             the matrix has an exclude:
#   unread <line>       any other line inside the matrix
#   step <line>         each line of the step named "Run unit tests"
# Comment lines are dropped first, so a comment is never read as any of them.
facts() {
    awk '
        function value(s) {
            sub(/^[^:]*:[[:space:]]*/, "", s); sub(/[[:space:]]+#.*$/, "", s)
            gsub(/["\047]/, "", s); sub(/[[:space:]]+$/, "", s); return s
        }
        /^[[:space:]]*(#|$)/ { next }
        /^  [^ ]/ { injob = ($0 ~ /^  unit-tests:/); next }
        /^[^ ]/ { injob = 0; next }
        !injob { next }
        /^    [^ ]/ { insteps = ($0 ~ /^    steps:/); inmatrix = 0; instep = 0; next }
        !insteps && /^      [^ ]/ { inmatrix = ($0 ~ /^      matrix:/); next }
        inmatrix && /^        exclude:/ { print "exclude"; next }
        inmatrix && /^        include:[[:space:]]*(#.*)?$/ { next }
        inmatrix { line = $0 }
        inmatrix && /^          - / { n++; sub(/^          - /, "            ") }
        inmatrix && /^            leg:/ { printf "leg\t%d\t%s\n", n, value($0); next }
        inmatrix && /^            skip-testing:/ { printf "skip\t%d\t%s\n", n, value($0); next }
        inmatrix && /^            slug:/ { next }
        inmatrix { sub(/^[[:space:]]+/, "", line); printf "unread\t%s\n", line; next }
        insteps && /^      - / { instep = ($0 ~ /^      - name: Run unit tests[[:space:]]*$/) }
        instep { sub(/^[[:space:]]+/, ""); printf "step\t%s\n", $0 }
    ' "$CI_FILE"
}
FACTS="$(facts)"

legs="$(printf '%s\n' "$FACTS" | awk -F'\t' '$1 == "leg" { n++ } END { print n + 0 }')"
[ "$legs" -gt 0 ] || { echo "error: found no leg in the unit-tests matrix of $CI_FILE" >&2; exit 1; }
STEP="$(printf '%s\n' "$FACTS" | sed -n 's/^step	//p')"
[ -n "$STEP" ] || { echo "error: $CI_FILE has no \"Run unit tests\" step in the unit-tests job" >&2; exit 1; }

# 1 and 2.
for class in $ONE_LEG; do
    runs="$(printf '%s\n' "$FACTS" | awk -F'\t' -v want="WaddleTests/$class" '
        $1 == "leg" { name[$2] = $3 }
        $1 == "skip" && $3 == want { skipped[$2] = 1 }
        END { for (n in name) if (!(n in skipped)) { printf "%s%s", sep, name[n]; sep = ", " } }')"
    case "$runs" in
        '') err "$class runs on no leg: every leg of the unit-tests matrix skips it" ;;
        *,*) err "$class runs on more than one leg ($runs): give all but one of them skip-testing: WaddleTests/$class" ;;
    esac
    if ! grep -rqE --include='*.swift' "^([a-z@]+[[:space:]]+)*class[[:space:]]+${class}[[:space:]]*:[[:space:]]*XCTestCase" "$TESTS_DIR"; then
        err "$TESTS_DIR declares no test class $class: if it was renamed, rename it in ci.yml's matrix and in ONE_LEG in $(basename "$0")"
    fi
done

# 3.
while IFS= read -r skipped; do
    [ -n "$skipped" ] || continue
    class="${skipped#WaddleTests/}"
    case " $ONE_LEG " in
        *" $class "*) [ "$skipped" != "$class" ] || err "a leg skips \"$skipped\", which names no bundle: write WaddleTests/$class" ;;
        *) err "a leg skips \"$skipped\": every class but $ONE_LEG runs on every leg" ;;
    esac
done < <(printf '%s\n' "$FACTS" | awk -F'\t' '$1 == "skip" { print $3 }' | sort -u)

# 4. The literal text of the step, so nothing here is meant to expand.
# shellcheck disable=SC2016
for want in 'SKIP_TESTING: ${{ matrix.skip-testing }}' \
    '-only-testing:WaddleTests \' \
    '${SKIP_TESTING:+"-skip-testing:$SKIP_TESTING"} \'; do
    grep -Fxq -- "$want" <<< "$STEP" || err "the \"Run unit tests\" step has no line: $want"
done
selectors="$(grep -cE -- '-(only|skip)-testing:|-testPlan|-(only|skip)-test-configuration' <<< "$STEP" || true)"
[ "$selectors" -eq 2 ] || err "the \"Run unit tests\" step selects tests on $selectors lines; expected the two above"
assigned="$(grep -c 'SKIP_TESTING[:=]' <<< "$STEP" || true)"
# Two: the env: line, and the ${SKIP_TESTING:+...} that reads it.
[ "$assigned" -eq 2 ] || err "the \"Run unit tests\" step sets SKIP_TESTING somewhere other than its env: line"
if grep -qE '^(if|continue-on-error):' <<< "$STEP"; then
    err "the \"Run unit tests\" step has an if: or a continue-on-error:, so a leg could pass without its tests"
fi
if grep -qx exclude <<< "$FACTS"; then
    err "the unit-tests matrix has an exclude:, which can remove the leg a class runs on"
fi

# 5. Refused, not skipped: a line this cannot read may be a leg or a skip.
while IFS= read -r line; do
    [ -n "$line" ] || continue
    err "the unit-tests matrix has a line this guard cannot read: '$line' (write plain leg:, slug: and skip-testing: keys under include:)"
done < <(printf '%s\n' "$FACTS" | sed -n 's/^unread	//p')

if [ "$violations" -ne 0 ]; then
    echo "check-unit-leg-skips: $violations problem(s)" >&2
    exit 1
fi
echo "check-unit-leg-skips: ok - $legs legs; $ONE_LEG runs only on $runs, everything else on all of them"
