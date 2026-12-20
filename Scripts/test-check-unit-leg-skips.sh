#!/bin/bash
# Tests for Scripts/check-unit-leg-skips.sh.
#
# Case 1 is deliberately NOT hermetic: it runs the guard on the real ci.yml
# and the real App/Tests, so that losing HeroCaptionFitTests fails CI. The
# others copy the real ci.yml into $TMP, break it one way each, and assert
# that the guard then fails and says why, which is the proof that case 1 does
# not pass vacuously. An edit that changes nothing fails the case, so a
# reworded ci.yml cannot turn one into a no-op.
# The perl expressions and the messages are literal text.
# shellcheck disable=SC2016
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GUARD="$ROOT/Scripts/check-unit-leg-skips.sh"
REAL="$ROOT/.github/workflows/ci.yml"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; [ ! -f "$TMP/out" ] || sed 's/^/    /' "$TMP/out" >&2; exit 1; }
pass() { echo "ok - $1"; }

mkdir "$TMP/Tests"
DECL='final class HeroCaptionFitTests: XCTestCase {'
echo "$DECL" > "$TMP/Tests/A.swift"

guard() { # output in $TMP/out
    env UNIT_LEG_SKIPS_CI_FILE="$TMP/ci.yml" UNIT_LEG_SKIPS_TESTS_DIR="$TMP/Tests" \
        "$GUARD" > "$TMP/out" 2>&1
}

edit() { # name, perl expression over the whole file
    perl -0pe "$2" "$REAL" > "$TMP/ci.yml"
    ! cmp -s "$REAL" "$TMP/ci.yml" || fail "$1: the edit changed nothing in ci.yml"
}

refuses() { # name, perl expression, expected message
    edit "$1" "$2"
    if guard; then fail "$1: the guard passed"; fi
    grep -Fq -- "$3" "$TMP/out" || fail "$1: the output does not say \"$3\""
    pass "$1"
}

HERO='            skip-testing: WaddleTests/HeroCaptionFitTests\n'

# 1. LIVE: the real tree passes, and the class runs on one named leg.
"$GUARD" > "$TMP/out" 2>&1 || fail "1: the real ci.yml or App/Tests is refused"
grep -q 'HeroCaptionFitTests runs only on iPhone Duo,' "$TMP/out" || fail "1: the leg was not named"
pass "the real ci.yml runs the class on exactly one leg"

# 2. The silent loss: the leg that ran the class is removed, or skips it too.
refuses "the class's only leg removed is refused" \
    's/          - leg: iPhone Duo\n            slug: duo\n//' 'runs on no leg'
refuses "the skip on every leg is refused" \
    "s#(            slug: duo\\n)#\$1$HERO#" 'runs on no leg'

# 3. The class renamed or deleted in the sources. A mention in a comment, or
#    a longer name that starts the same, is not a declaration.
cp "$REAL" "$TMP/ci.yml"
printf '// %s\nfinal class HeroCaptionFitTestsTwo: XCTestCase {\n' "$DECL" > "$TMP/Tests/A.swift"
if guard; then fail "3: a renamed class passed"; fi
grep -q 'declares no test class HeroCaptionFitTests' "$TMP/out" || fail "3: wrong message"
echo "$DECL" > "$TMP/Tests/A.swift"
pass "a renamed class is refused"

# 3b. Renaming a leg costs nothing: no leg is told to run the class, so the
#     guard has no leg name to go stale.
edit "3b" 's/- leg: iPhone Duo\n/- leg: "Foldable" # renamed\n/'
guard || fail "3b: a renamed leg was refused"
grep -q 'runs only on Foldable,' "$TMP/out" || fail "3b: the renamed leg was not read"
pass "a renamed leg still runs the class"

# 4. The class back on two legs, by a lost skip or a new leg without one.
refuses "a leg that lost its skip is refused" \
    "s#(slug: ipad\\n)$HERO#\$1#" 'runs on more than one leg'
refuses "a fourth leg without the skip is refused" \
    's/(            slug: duo\n)/$1          - leg: iPad mini\n            slug: mini\n/' 'runs on more than one leg'

# 5. Anything else skipped: another class, one test of this one, the whole
#    bundle, and a value with no bundle, which matches nothing.
for other in WaddleTests/ThemeTests WaddleTests/HeroCaptionFitTests/testX WaddleTests HeroCaptionFitTests; do
    refuses "skipping $other is refused" \
        "s#(slug: duo\\n)#\$1            skip-testing: $other\\n#" "a leg skips \"$other\""
done

# 6. The test step: each way to lose the matrix's value or add a selection.
refuses "a step that does not read the matrix is refused" \
    's/\$\{\{ matrix\.skip-testing \}\}/WaddleTests\/HeroCaptionFitTests/' 'has no line: SKIP_TESTING'
refuses "a step that drops the argument is refused" \
    's/            \$\{SKIP_TESTING:\+[^\n]*\n//' 'has no line: ${SKIP_TESTING'
refuses "a second skip in the step is refused" \
    's/(            -only-testing:WaddleTests \\\n)/$1            -skip-testing:WaddleTests\/ThemeTests \\\n/' 'selects tests on 3 lines'
refuses "SKIP_TESTING set again in the script is refused" \
    's/(          # The start of the window the next step reads\.\n)/$1          SKIP_TESTING=WaddleTests\/HeroCaptionFitTests\n/' 'somewhere other than its env: line'
refuses "an if: on the test step is refused" \
    's/(      - name: Run unit tests\n)/$1        if: matrix.slug != "duo"\n/' 'has an if:'
refuses "a matrix exclude: is refused" \
    's/(      matrix:\n)/$1        exclude:\n          - leg: iPhone Duo\n/' 'has an exclude:'

# 6b. Matrix lines GitHub reads and a line pattern does not. The first two
#     make the class run nowhere; each passed before the review of PR #726.
refuses "a quoted skip-testing key is refused" \
    "s#(slug: duo\\n)#\$1            \"skip-testing\": WaddleTests/HeroCaptionFitTests\\n#" 'cannot read: '\''"skip-testing":'
refuses "a space before the key's colon is refused" \
    's#(slug: duo\n)#$1            skip-testing : WaddleTests/HeroCaptionFitTests\n#' "cannot read: 'skip-testing :"
refuses "a flow-style leg is refused" \
    's#(slug: duo\n)#$1          - { leg: iPad, slug: mini, skip-testing: WaddleTests/ThemeTests }\n#' "cannot read: '- { leg: iPad"
refuses "a base axis beside include: is refused" \
    's#(      matrix:\n)#$1        os: ["27.0", "27.1"]\n#' "cannot read: 'os:"

# 7. A workflow it cannot read fails closed, rather than finding nothing wrong.
refuses "a renamed job fails closed" 's/\n  unit-tests:\n/\n  tests:\n/' 'found no leg'
refuses "a renamed test step fails closed" 's/- name: Run unit tests\n/- name: Test\n/' 'has no "Run unit tests" step'
rm "$TMP/ci.yml"
if guard; then fail "7: a missing ci.yml passed"; fi
pass "a missing ci.yml fails closed"

echo "All check-unit-leg-skips tests passed."
