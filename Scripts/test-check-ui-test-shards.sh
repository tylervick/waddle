#!/bin/bash
# Tests for Scripts/check-ui-test-shards.sh and Scripts/ui-test-shards.sh.
#
# Fully HERMETIC for the discrimination cases: each builds its own test
# sources, shard list and workflow under $TMP and points the guard at them
# with the UI_TEST_SHARDS_* overrides. Nothing there reads the repository.
#
# The last case is the deliberate exception, on the model of
# test-check-simulator-pins.sh: it runs the guard against the REAL tree, so a
# UI test class added without a shard line fails CI on its own pull request
# instead of silently dropping out of every full run.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

GUARD="$ROOT/Scripts/check-ui-test-shards.sh"
READER="$ROOT/Scripts/ui-test-shards.sh"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# A passing tree in $1. Each case then changes one thing. The sources carry
# the shapes a loose match would get wrong: an extension that adds tests to a
# class (no line of its own), a helper class that is not a test class, a
# `class var` and a `class func`, an attribute before `final class`, a module-
# qualified superclass, and a class in a subfolder.
make_fixture() { # dir
    mkdir -p "$1/UITests/Nested"
    cat > "$1/UITests/AlphaTests.swift" <<'SWIFT'
import XCTest

final class AlphaTests: XCTestCase {
    class var label: String { "alpha" }
    class func make() {}
    func testOne() {}
}
SWIFT
    cat > "$1/UITests/AlphaMoreTests.swift" <<'SWIFT'
extension AlphaTests {
    func testTwo() {}
}
SWIFT
    cat > "$1/UITests/BetaTests.swift" <<'SWIFT'
@MainActor
final class BetaTests: XCTest.XCTestCase {
    func testOne() {}
}
final class Walker: NSObject {}
SWIFT
    cat > "$1/UITests/Nested/GammaTests.swift" <<'SWIFT'
@MainActor final class GammaTests: XCTestCase {}
SWIFT
    cat > "$1/UITests/RealTests.swift" <<'SWIFT'
final class RealTests: XCTestCase {}
SWIFT
    cat > "$1/shards.txt" <<'LIST'
# comment line, and a blank one below

1 AlphaTests
1 BetaTests
2 GammaTests
none RealTests
LIST
    cat > "$1/ui-tests.yml" <<'WF'
jobs:
  ui-tests:
    steps:
      - run: |
          ARGS+=(-skip-testing:WaddleUITests/RealTests)
WF
}

run_guard() { # dir -> status; output in $1/out
    local status=0
    UI_TEST_SHARDS_FILE="$1/shards.txt" UI_TEST_SHARDS_SOURCES="$1/UITests" \
        UI_TEST_SHARDS_WORKFLOW="$1/ui-tests.yml" "$GUARD" > "$1/out" 2>&1 || status=$?
    return "$status"
}

expect_pass() { # dir name
    run_guard "$1" || { cat "$1/out" >&2; fail "$2: guard refused a valid tree"; }
    pass "$2"
}

expect_fail() { # dir name pattern
    if run_guard "$1"; then
        cat "$1/out" >&2
        fail "$2: guard passed"
    fi
    grep -q -- "$3" "$1/out" || { cat "$1/out" >&2; fail "$2: output does not say \"$3\""; }
    pass "$2"
}

# 1. The baseline passes: extensions, helpers, class members, attributes, a
#    qualified superclass and a subfolder are all read correctly.
d="$TMP/c1"; make_fixture "$d"
expect_pass "$d" "a tree with every class in one shard passes"
grep -q "4 UI test classes" "$d/out" || { cat "$d/out" >&2; fail "1: expected 4 test classes (not Walker, not label/make)"; }

# 2. The failure this guard exists for: a new test class nobody listed.
d="$TMP/c2"; make_fixture "$d"
printf 'final class DeltaTests: XCTestCase {}\n' > "$d/UITests/DeltaTests.swift"
expect_fail "$d" "a test class in no shard is refused" "DeltaTests is a UI test class in no shard"

# 3. A class in two shards would run twice in a leg.
d="$TMP/c3"; make_fixture "$d"
printf '2 AlphaTests\n' >> "$d/shards.txt"
expect_fail "$d" "a class in two shards is refused" "AlphaTests is listed more than once (1, 2)"

# 4. In a shard and also marked none is the same mistake.
d="$TMP/c4"; make_fixture "$d"
printf 'none BetaTests\n' >> "$d/shards.txt"
printf '          ARGS+=(-skip-testing:WaddleUITests/BetaTests)\n' >> "$d/ui-tests.yml"
expect_fail "$d" "a class in a shard and marked none is refused" "BetaTests is listed more than once"

# 5. A renamed or deleted class: -only-testing would match nothing.
d="$TMP/c5"; make_fixture "$d"
printf '2 RenamedAwayTests\n' >> "$d/shards.txt"
expect_fail "$d" "a line naming no test class is refused" "names RenamedAwayTests (shard 2), which is not a UI test class"

# 5b. A helper class is not a test class either.
d="$TMP/c5b"; make_fixture "$d"
printf '2 Walker\n' >> "$d/shards.txt"
expect_fail "$d" "a line naming a non-test class is refused" "names Walker (shard 2), which is not a UI test class"

# 6. A gap in the shard numbers is a shard with no classes, which xcodebuild
#    would run as the whole suite.
d="$TMP/c6"; make_fixture "$d"
sed -i.bak 's/^2 GammaTests$/3 GammaTests/' "$d/shards.txt"
expect_fail "$d" "a gap in the shard numbers is refused" "shard 2 has no classes, but shard 3 exists"

# 7. `none` without the workflow's skip is a false claim.
d="$TMP/c7"; make_fixture "$d"
printf 'jobs: {}\n' > "$d/ui-tests.yml"
expect_fail "$d" "a none class the workflow does not skip is refused" "RealTests is marked none, but"

# 7b. A skip of a longer name that starts with this one does not count.
d="$TMP/c7b"; make_fixture "$d"
sed -i.bak 's#WaddleUITests/RealTests)#WaddleUITests/RealTestsTwo)#' "$d/ui-tests.yml"
expect_fail "$d" "a skip of a different class with the same prefix does not count" "RealTests is marked none, but"

# 8. A subclass of a test class is a test class and needs its own line.
d="$TMP/c8"; make_fixture "$d"
printf 'class AlphaSubTests: AlphaTests {}\n' > "$d/UITests/AlphaSubTests.swift"
expect_fail "$d" "a subclass of a test class needs a line" "AlphaSubTests is a UI test class in no shard"

# 9. A line the reader cannot parse fails, rather than being skipped.
d="$TMP/c9"; make_fixture "$d"
printf '1 AlphaTests extra\n' >> "$d/shards.txt"
expect_fail "$d" "an unparseable line is refused" "expected \"<shard number or none> <class>\""

# 9b. So does a shard that is not a whole number.
d="$TMP/c9b"; make_fixture "$d"
printf '0 AlphaTests\n' >> "$d/shards.txt"
expect_fail "$d" "shard 0 is refused" "expected \"<shard number or none> <class>\""

# 10. Sources the pattern cannot read at all fail closed, not "0 classes, ok".
d="$TMP/c10"; make_fixture "$d"
rm -r "$d/UITests"; mkdir -p "$d/UITests"; printf 'struct S {}\n' > "$d/UITests/S.swift"
expect_fail "$d" "sources with no test class fail closed" "found no XCTestCase subclass"

# 11. The reader: the count, a shard's arguments, and a shard that has none.
d="$TMP/c11"; make_fixture "$d"
[ "$(UI_TEST_SHARDS_FILE="$d/shards.txt" "$READER" count)" = 2 ] || fail "11: count is not 2"
got="$(UI_TEST_SHARDS_FILE="$d/shards.txt" "$READER" args 1)"
want="$(printf '%s\n' -only-testing:WaddleUITests/AlphaTests -only-testing:WaddleUITests/BetaTests)"
[ "$got" = "$want" ] || fail "11: shard 1 args were: $got"
if UI_TEST_SHARDS_FILE="$d/shards.txt" "$READER" args 3 > /dev/null 2>&1; then
    fail "11: an empty shard printed arguments, which xcodebuild would read as the whole suite"
fi
if UI_TEST_SHARDS_FILE="$d/shards.txt" "$READER" args none > /dev/null 2>&1; then
    fail "11: \"none\" was accepted as a shard"
fi
pass "the reader prints a shard's classes and refuses an empty shard"

# 12. A shard that is not one contiguous run of the class order gives some
#     class a different predecessor from main's; with classes that inherit
#     the store the one before them left, that failed 29 tests (run
#     47433922913). Alpha, Beta, Gamma run in that order: 1, 2, 1 is refused.
d="$TMP/c12"; make_fixture "$d"
sed -i.bak -e 's/^1 BetaTests$/2 BetaTests/' -e 's/^2 GammaTests$/1 GammaTests/' "$d/shards.txt"
expect_fail "$d" "a shard that is not contiguous in the class order is refused" "GammaTests is in shard 1 but runs after BetaTests in shard 2"

# 12b. And shards in the wrong order: 2, 2, 1 is refused too.
d="$TMP/c12b"; make_fixture "$d"
sed -i.bak -e 's/^1 AlphaTests$/2 AlphaTests/' -e 's/^1 BetaTests$/2 BetaTests/' -e 's/^2 GammaTests$/1 GammaTests/' "$d/shards.txt"
expect_fail "$d" "shards out of the class order are refused" "GammaTests is in shard 1 but runs after BetaTests in shard 2"

# --built: the classes come from the built bundle's test enumeration
# (`xcodebuild -enumerate-tests -test-enumeration-format json`), not from
# the source text. enumeration <dir> <identifier>... writes one in that
# shape, with a WaddleTests identifier mixed in that must be ignored.
enumeration() { # dir identifier...
    local d="$1"; shift
    {
        printf '{\n  "errors" : [\n\n  ],\n  "values" : [\n    {\n      "disabledTests" : [\n\n      ],\n      "enabledTests" : [\n'
        printf '        {\n          "identifier" : "WaddleTests/UnitTests/testUnit()"\n        }'
        for id in "$@"; do printf ',\n        {\n          "identifier" : "%s"\n        }' "$id"; done
        printf '\n      ],\n      "testPlan" : "Waddle"\n    }\n  ]\n}\n'
    } > "$d/enum.json"
}

run_built() { # dir -> status; output in $1/out
    local status=0
    UI_TEST_SHARDS_FILE="$1/shards.txt" UI_TEST_SHARDS_SOURCES="$1/nonexistent" \
        UI_TEST_SHARDS_WORKFLOW="$1/ui-tests.yml" "$GUARD" --built "$1/enum.json" > "$1/out" 2>&1 || status=$?
    return "$status"
}

BASE_IDS="WaddleUITests/AlphaTests/testOne() WaddleUITests/AlphaTests/testTwo() WaddleUITests/BetaTests/testOne() WaddleUITests/GammaTests/testOne() WaddleUITests/RealTests/testReal()"

# 13. The baseline enumeration passes, and needs no sources at all.
d="$TMP/c13"; make_fixture "$d"
# shellcheck disable=SC2086
enumeration "$d" $BASE_IDS
run_built "$d" || { cat "$d/out" >&2; fail "13: --built refused a valid enumeration"; }
grep -q "4 UI test classes" "$d/out" || { cat "$d/out" >&2; fail "13: expected 4 classes from the enumeration"; }
pass "--built passes when every enumerated class is in one shard"

# 14. PR #600's review: classes the source scan cannot see. Each of these
#     compiles in WaddleUITests and was enumerated from a real build
#     (2026-12-05); the source scan passed a tree holding all of them. The
#     @objc class is enumerated, and must be listed, under its runtime name.
d="$TMP/c14"; make_fixture "$d"
cat > "$d/UITests/Unseen.swift" <<'SWIFT'
@available(iOS 17.0, *) final class AvailTests: XCTestCase { func testA() {} }
@objc(RenamedTests) final class ObjcNamedTests: XCTestCase { func testA() {} }
final class MultiLineTests:
    XCTestCase { func testA() {} }
nonisolated final class NonisoTests: XCTestCase { func testA() {} }
typealias UITestBase = XCTestCase
final class AliasTests: UITestBase { func testA() {} }
SWIFT
# shellcheck disable=SC2086
enumeration "$d" $BASE_IDS "WaddleUITests/AliasTests/testA()" "WaddleUITests/AvailTests/testA()" \
    "WaddleUITests/MultiLineTests/testA()" "WaddleUITests/NonisoTests/testA()" "WaddleUITests/RenamedTests/testA"
if run_built "$d"; then cat "$d/out" >&2; fail "14: --built passed classes in no shard"; fi
for c in AliasTests AvailTests MultiLineTests NonisoTests RenamedTests; do
    grep -q "$c is a UI test class in no shard" "$d/out" || { cat "$d/out" >&2; fail "14: --built did not name $c"; }
done
pass "--built refuses the classes a one-line source scan cannot see"

# 15. A test outside any class: no -only-testing:WaddleUITests/<class> runs it.
d="$TMP/c15"; make_fixture "$d"
# shellcheck disable=SC2086
enumeration "$d" $BASE_IDS "WaddleUITests/freeFunctionTest()"
if run_built "$d"; then cat "$d/out" >&2; fail "15: --built passed a test in no class"; fi
grep -q "WaddleUITests/freeFunctionTest() is a test in no class" "$d/out" || { cat "$d/out" >&2; fail "15: wrong message"; }
pass "--built refuses a test that is in no class"

# 16. A line for a class the build does not contain (renamed, deleted, or a
#     stale project that never compiled it).
d="$TMP/c16"; make_fixture "$d"
enumeration "$d" "WaddleUITests/AlphaTests/testOne()" "WaddleUITests/BetaTests/testOne()" "WaddleUITests/RealTests/testReal()"
if run_built "$d"; then cat "$d/out" >&2; fail "16: --built passed a line for a class not built"; fi
grep -q "names GammaTests (shard 2), which is not a UI test class in the built bundle" "$d/out" || { cat "$d/out" >&2; fail "16: wrong message"; }
pass "--built refuses a line for a class the build does not contain"

# 17. An enumeration that failed, or found nothing, proves nothing.
d="$TMP/c17"; make_fixture "$d"
printf '{ "errors" : [ "Failed to enumerate" ], "values" : [ ] }\n' > "$d/enum.json"
if run_built "$d"; then fail "17: --built passed an enumeration with errors"; fi
grep -q "the enumeration reports errors" "$d/out" || { cat "$d/out" >&2; fail "17: wrong message for errors"; }
enumeration "$d"
if run_built "$d"; then fail "17: --built passed an enumeration with no WaddleUITests test"; fi
grep -q "lists no WaddleUITests test" "$d/out" || { cat "$d/out" >&2; fail "17: wrong message for an empty enumeration"; }
printf 'not json\n' > "$d/enum.json"
if run_built "$d"; then fail "17: --built passed a file that is not JSON"; fi
pass "--built fails closed on errors, an empty enumeration and unreadable JSON"

# 17b. The other rules still apply in --built mode: a gap, and contiguity.
d="$TMP/c17b"; make_fixture "$d"
# shellcheck disable=SC2086
enumeration "$d" $BASE_IDS
sed -i.bak -e 's/^1 BetaTests$/2 BetaTests/' -e 's/^2 GammaTests$/1 GammaTests/' "$d/shards.txt"
if run_built "$d"; then cat "$d/out" >&2; fail "17b: --built passed a non-contiguous layout"; fi
grep -q "GammaTests is in shard 1 but runs after BetaTests in shard 2" "$d/out" || { cat "$d/out" >&2; fail "17b: wrong message"; }
pass "--built applies the contiguity rule to the enumerated classes"

# 18. LIVE: the real shard list covers the real UI test classes.
"$GUARD" > "$TMP/live" 2>&1 || { cat "$TMP/live" >&2; fail "18: the real .github/ui-test-shards.txt does not cover App/UITests"; }
pass "the real shard list covers every real UI test class once"

echo "All check-ui-test-shards tests passed."
