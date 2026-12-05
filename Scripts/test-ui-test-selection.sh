#!/bin/bash
# Tests for Scripts/ui-test-selection.sh.
#
# HERMETIC, on real compiled objects: the cases compile a small module named
# WaddleUITests with swiftc (debug, as the UI test target is built) and hand
# the script its objects, its output file map, and an enumeration written
# here. Nothing here builds the app, boots a simulator or reads the real
# App/UITests. Needs Xcode's swiftc, nm and otool, so it runs on the macOS
# helper job of ci.yml.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/Scripts/ui-test-selection.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

SRC="$TMP/src"
UIT="$SRC/App/UITests"
OBJ="$TMP/build/Objects-normal/arm64"
mkdir -p "$UIT/Fixtures" "$OBJ"

# Three "test classes" (NSObject stands in for XCTestCase: the script reads
# only what the build defines and refers to), and the shapes WaddleUITests
# uses between files:
#   Alpha       declares AlphaTests; calls helperA() by symbol
#   AlphaMore   `extension AlphaTests` adding one test
#   Beta        declares BetaTests; calls sharedTap(), an @objc category
#               method, which is a selector send, not a symbol reference
#   Gamma       declares GammaTests; calls helperB() -> helperC(), two files
#               away; names the fixture "blob"
#   Helpers     helperA() and the category, like XCTestCase+UIHelpers.swift
#   Middle/Deep the helper chain
#   Base/Delta  DeltaTests subclasses BaseTests and inherits its one test,
#               which the build defines only as BaseTests.testInherited
#   Tweak       TweakTests calls tweakLaunchArguments() in Helpers.swift: a
#               helper whose mangled name contains "weak", which a parser
#               reading nm's text instead of its fields took for a weak
#               definition (PR #618's review)
cat > "$UIT/Alpha.swift" <<'EOF'
import Foundation
class AlphaTests: NSObject {
    @objc func testOne() { helperA() }
}
EOF
cat > "$UIT/AlphaMore.swift" <<'EOF'
import Foundation
extension AlphaTests {
    @objc func testTwo() {}
}
EOF
cat > "$UIT/Beta.swift" <<'EOF'
import Foundation
class BetaTests: NSObject {
    // Launch settings come from arguments, not from an Info.plist.
    @objc func testSelector() { sharedTap(); _ = ProcessInfo.processInfo }
}
EOF
cat > "$UIT/Gamma.swift" <<'EOF'
import Foundation
/// Reads Fixtures/blob.dat. Its helpers are in Middle.swift, and it once read
/// Fixtures/middle.txt (comments naming files, which cases 5f and 8b must not
/// take for readers).
class GammaTests: NSObject {
    @objc func testDeep() { helperB(); _ = Bundle.main.url(forResource: "blob", withExtension: "dat") }
}
EOF
cat > "$UIT/Helpers.swift" <<'EOF'
import Foundation
func helperA() {}
func tweakLaunchArguments() {}
extension NSObject {
    @objc func sharedTap() {}
}
EOF
cat > "$UIT/Middle.swift" <<'EOF'
func helperB() { helperC() }
EOF
cat > "$UIT/Deep.swift" <<'EOF'
func helperC() {}
EOF
cat > "$UIT/Base.swift" <<'EOF'
import Foundation
class BaseTests: NSObject {
    @objc func testInherited() {}
}
EOF
cat > "$UIT/Delta.swift" <<'EOF'
class DeltaTests: BaseTests {}
EOF
cat > "$UIT/Tweak.swift" <<'EOF'
import Foundation
class TweakTests: NSObject {
    @objc func testTweak() { tweakLaunchArguments() }
}
EOF
: > "$UIT/Fixtures/blob.dat"
: > "$UIT/Fixtures/orphan.bin"

python3 -I - "$UIT" "$OBJ" > "$OBJ/WaddleUITests-OutputFileMap.json" <<'PY'
import json, os, sys
uit, obj = sys.argv[1], sys.argv[2]
m = {"": {"swift-dependencies": os.path.join(obj, "primary.swiftdeps")}}
for name in sorted(os.listdir(uit)):
    if name.endswith(".swift"):
        m[os.path.join(uit, name)] = {"object": os.path.join(obj, name[:-6] + ".o")}
print(json.dumps(m))
PY
(cd "$OBJ" && xcrun swiftc -c -Onone -parse-as-library -module-name WaddleUITests \
    -output-file-map "$OBJ/WaddleUITests-OutputFileMap.json" "$UIT"/*.swift) \
    || fail "the fixture module did not compile"

cat > "$TMP/enum.json" <<'EOF'
{"values": [{"enabledTests": [
  {"identifier": "WaddleUITests/AlphaTests/testOne"},
  {"identifier": "WaddleUITests/AlphaTests/testTwo"},
  {"identifier": "WaddleUITests/BaseTests/testInherited"},
  {"identifier": "WaddleUITests/BetaTests/testSelector"},
  {"identifier": "WaddleUITests/DeltaTests/testInherited"},
  {"identifier": "WaddleUITests/GammaTests/testDeep()"},
  {"identifier": "WaddleUITests/TweakTests/testTweak"}
]}]}
EOF

# Runs a selection for the changes given as arguments, one line each.
# Sets OUT (stdout), TESTS (the tests file) and STATUS.
select_for() {
    printf '%s\n' "$@" > "$TMP/changes"
    rm -f "$TMP/tests"
    STATUS=0
    UI_TEST_SELECTION_SOURCE_ROOT="$SRC" "$SCRIPT" select "$TMP/changes" "$TMP/build" "$TMP/enum.json" "$TMP/tests" \
        > "$TMP/out" 2> "$TMP/err" || STATUS=$?
    OUT="$(tr '\n' ' ' < "$TMP/out")"
    TESTS="$(tr '\n' ' ' < "$TMP/tests" 2>/dev/null || true)"
}
A="-only-testing:WaddleUITests/AlphaTests"
B="-only-testing:WaddleUITests/BetaTests"
G="-only-testing:WaddleUITests/GammaTests"
BASE="-only-testing:WaddleUITests/BaseTests"
D="-only-testing:WaddleUITests/DeltaTests"
T="-only-testing:WaddleUITests/TweakTests"
ALL="$A $BASE $B $D $G $T "

# 1. A class's own file selects every test of the class, including one an
#    extension file adds: its setUp and stored state live in that file.
select_for "M	App/UITests/Alpha.swift"
[ "$STATUS" -eq 0 ] || fail "1: exit $STATUS: $(cat "$TMP/err")"
[ "$OUT" = "$A " ] || fail "1: selected '$OUT'"
[ "$TESTS" = "AlphaTests/testOne AlphaTests/testTwo " ] || fail "1: tests '$TESTS'"
pass "1: a class's own file selects the whole class"

# 1b. A subclass's file selects the subclass, whose test the build defines
#     only on its superclass; and the superclass's file selects both.
select_for "M	App/UITests/Delta.swift"
[ "$OUT" = "$D " ] || fail "1b: selected '$OUT'"
[ "$TESTS" = "DeltaTests/testInherited " ] || fail "1b: tests '$TESTS'"
select_for "M	App/UITests/Base.swift"
[ "$OUT" = "$BASE $D " ] || fail "1b: base selected '$OUT'"
pass "1b: a subclass and its superclass select by declaration"

# 2. An extension file selects its class for the phone, and only its own
#    tests for the iPad's list (the KeptPanelTests.swift shape).
select_for "M	App/UITests/AlphaMore.swift"
[ "$OUT" = "$A " ] || fail "2: selected '$OUT'"
[ "$TESTS" = "AlphaTests/testTwo " ] || fail "2: tests '$TESTS'"
pass "2: an extension file selects its class, and its own tests"

# 3. A helper selects every class that uses it, by symbol (Alpha) and by an
#    @objc category selector (Beta). Drop either kind of edge and this fails.
select_for "M	App/UITests/Helpers.swift"
[ "$OUT" = "$A $B $T " ] || fail "3: selected '$OUT'"
pass "3: a helper selects the classes calling it by symbol and by selector"

# 3b. A helper whose name contains "weak" (tweakLaunchArguments) is a strong
#     definition like any other. Reading "weak" anywhere on nm's line, name
#     included, dropped it as an edge and left TweakTests out, silently.
select_for "M	App/UITests/Helpers.swift"
case "$OUT" in *"$T "*) ;; *) fail "3b: TweakTests not selected: '$OUT'" ;; esac
pass "3b: a helper named with 'weak' is still an edge"

# 4. Through another helper: Deep is used only by Middle, which Gamma uses.
select_for "M	App/UITests/Deep.swift"
[ "$OUT" = "$G " ] || fail "4: selected '$OUT'"
[ "$TESTS" = "GammaTests/testDeep " ] || fail "4: tests '$TESTS' (enumerated with '()', must match without)"
pass "4: a helper's users are followed transitively"

# 5. A Markdown file no Swift file names selects nothing, and exits 0: the
#    run is then the smoke subset alone. Nothing loads a document no test
#    names.
select_for "M	App/UITests/Fixtures/README.md"
[ "$STATUS" -eq 0 ] || fail "5: exit $STATUS"
[ -z "$OUT" ] && [ -z "$TESTS" ] || fail "5: selected '$OUT' / '$TESTS'"
pass "5: an unnamed Markdown file selects nothing"

# 5b. A deleted fixture still builds (the project takes the whole folder),
#     and the tests that read it at run time fail. The Swift text that still
#     names it selects them; a deleted fixture nothing names selects all.
select_for "D	App/UITests/Fixtures/blob.dat"
[ "$OUT" = "$G " ] || fail "5b: a deleted named fixture selected '$OUT'"
select_for "D	App/UITests/Fixtures/gone.bin"
[ "$OUT" = "$ALL" ] || fail "5b: a deleted unnamed fixture selected '$OUT'"
pass "5b: a deleted fixture selects its readers, or everything"

# 5c. A deleted Swift file selects everything: its callers can rebind to
#     another overload and still build, with no edge left to follow.
select_for "D	App/UITests/Gone.swift"
[ "$STATUS" -eq 0 ] && [ "$OUT" = "$ALL" ] || fail "5c: exit $STATUS, selected '$OUT'"
grep -q "every test: App/UITests/Gone.swift" "$TMP/err" || fail "5c: no reason given"

# 5f. A Swift file renamed to a name that is not Swift (switched off as
#     Middle.swift.disabled) leaves the build as a deletion does, so it
#     selects everything. Mapping the new name like a fixture found Gamma's
#     comment naming Middle.swift and narrowed to GammaTests.
select_for "R090	App/UITests/Middle.swift	App/UITests/Middle.swift.disabled"
[ "$OUT" = "$ALL" ] || fail "5f: a Swift file renamed away selected '$OUT'"
# Even to a name a Swift file names as a fixture.
select_for "R090	App/UITests/Middle.swift	App/UITests/Fixtures/middle.txt"
[ "$OUT" = "$ALL" ] || fail "5f: a Swift file renamed to a named fixture selected '$OUT'"
pass "5f: a Swift file renamed out of the build selects everything"
pass "5c: a deleted Swift file selects everything"

# 5d. Widen, never narrow: a path the script cannot map (a status it does
#     not know, a path git quoted) selects everything, alongside a change it
#     can map.
select_for "M	App/UITests/Alpha.swift" "X	App/UITests/Odd.swift"
[ "$OUT" = "$ALL" ] || fail "5d: an unknown status selected '$OUT'"
select_for "M	\"App/UITests/Caf\\303\\251Tests.swift\""
[ "$OUT" = "$ALL" ] || fail "5d: a quoted path selected '$OUT'"
grep -q "is a path git quoted" "$TMP/err" || fail "5d: a quoted path was not recognised as one"
pass "5d: a change the script cannot map widens the selection to everything"

# 5e. A fixture renamed away is a deletion of its old name: the files that
#     still name the old one fail at run time, so they are selected.
select_for "R100	App/UITests/Fixtures/blob.dat	App/UITests/Fixtures/notes.md"
[ "$OUT" = "$G " ] || fail "5e: selected '$OUT'"
pass "5e: a renamed fixture selects the readers of its old name"

# 6. A rename selects by its new path.
select_for "R087	App/UITests/Old.swift	App/UITests/Beta.swift"
[ "$OUT" = "$B " ] || fail "6: selected '$OUT'"
pass "6: a rename selects by its new path"

# 7. Fail closed: a Swift file the build does not know, and a fixture no Swift
#    file names, each select every test.
select_for "A	App/UITests/NotBuilt.swift"
[ "$STATUS" -eq 0 ] && [ "$OUT" = "$ALL" ] || fail "7a: exit $STATUS, selected '$OUT'"
grep -q "every test: App/UITests/NotBuilt.swift" "$TMP/err" || fail "7a: no reason given"
select_for "M	App/UITests/Fixtures/orphan.bin"
[ "$OUT" = "$ALL" ] || fail "7b: selected '$OUT'"
pass "7: an unknown Swift file or an unnamed fixture selects everything"

# 8b. A file under App/UITests that is not a fixture (an Info.plist, an
#     entitlements file, an xcconfig, a test plan) affects the whole bundle,
#     so it selects everything, even when a Swift file's text contains its
#     name: matching the stem "Info" found ProcessInfo in Beta.swift.
select_for "A	App/UITests/Info.plist"
[ "$OUT" = "$ALL" ] || fail "8b: Info.plist selected '$OUT' (Beta.swift names it in a comment)"
# A fixture is named by its full file name, not its stem: Fixtures/Process.wad
# is named by no Swift file, though "Process" is inside "ProcessInfo".
select_for "A	App/UITests/Fixtures/Process.wad"
[ "$OUT" = "$ALL" ] || fail "8b: a fixture matched by its stem selected '$OUT'"
pass "8b: a bundle-wide file selects everything, and a stem names nothing"

# 8. A fixture selects the files that name it.
select_for "M	App/UITests/Fixtures/blob.dat"
[ "$OUT" = "$G " ] || fail "8: selected '$OUT'"
pass "8: a fixture selects the classes whose files name it"

# 9. An enumeration with no WaddleUITests test fails rather than selecting
#    nothing, and so does one reporting errors.
echo '{"values": []}' > "$TMP/enum-empty.json"
printf 'M\tApp/UITests/Alpha.swift\n' > "$TMP/changes"
if UI_TEST_SELECTION_SOURCE_ROOT="$SRC" "$SCRIPT" select "$TMP/changes" "$TMP/build" "$TMP/enum-empty.json" "$TMP/tests" > /dev/null 2>&1; then
    fail "9a: an empty enumeration passed"
fi
echo '{"errors": ["boom"], "values": []}' > "$TMP/enum-err.json"
if UI_TEST_SELECTION_SOURCE_ROOT="$SRC" "$SCRIPT" select "$TMP/changes" "$TMP/build" "$TMP/enum-err.json" "$TMP/tests" > /dev/null 2>&1; then
    fail "9b: an enumeration reporting errors passed"
fi
pass "9: an empty or failed enumeration fails"

# 10. Two output file maps under the products: refuse to guess which build.
mkdir -p "$TMP/build/Other/Objects-normal/arm64"
cp "$OBJ/WaddleUITests-OutputFileMap.json" "$TMP/build/Other/Objects-normal/arm64/"
if UI_TEST_SELECTION_SOURCE_ROOT="$SRC" "$SCRIPT" select "$TMP/changes" "$TMP/build" "$TMP/enum.json" "$TMP/tests" > /dev/null 2>&1; then
    fail "10: two output file maps passed"
fi
rm -rf "$TMP/build/Other"
pass "10: two output file maps fail"

# 11. `skipped` lists the selected tests the phone skipped, and nothing else:
#     not a skipped test that was not selected, not a selected one that passed.
cat > "$TMP/results.json" <<'EOF'
{"testNodes": [{"nodeType": "Test Plan", "children": [{"nodeType": "UI test bundle", "children": [
  {"nodeType": "Test Suite", "name": "AlphaTests", "children": [
    {"nodeType": "Test Case", "result": "Skipped", "nodeIdentifierURL": "test://com.apple.xcode/Waddle/WaddleUITests/AlphaTests/testTwo"},
    {"nodeType": "Test Case", "result": "Passed", "nodeIdentifierURL": "test://com.apple.xcode/Waddle/WaddleUITests/AlphaTests/testOne"}]},
  {"nodeType": "Test Suite", "name": "BetaTests", "children": [
    {"nodeType": "Test Case", "result": "Skipped", "nodeIdentifierURL": "test://com.apple.xcode/Waddle/WaddleUITests/BetaTests/testSelector"}]}
]}]}]}
EOF
printf 'AlphaTests/testOne\nAlphaTests/testTwo\n' > "$TMP/wanted"
got="$("$SCRIPT" skipped "$TMP/wanted" "$TMP/results.json" | tr '\n' ' ')"
[ "$got" = "-only-testing:WaddleUITests/AlphaTests/testTwo " ] || fail "11: got '$got'"
pass "11: skipped lists only selected tests the phone skipped"

# 12. `skipped` refuses a file that is not test results, rather than
#     reporting that nothing needs an iPad.
echo '{"devices": []}' > "$TMP/bad.json"
if "$SCRIPT" skipped "$TMP/wanted" "$TMP/bad.json" > /dev/null 2>&1; then
    fail "12: a file with no testNodes passed"
fi
pass "12: skipped refuses something that is not test results"

echo "All ui-test-selection tests passed."
