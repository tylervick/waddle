#!/bin/bash
# Tests for Scripts/ui-test-infra-retry.sh.
#
# Fully HERMETIC: stubs `xcrun` on a controlled PATH and hands it a JSON
# fixture in the shape `xcresulttool get test-results tests` prints (copied
# from the real bundles of UI Tests runs 47576578430 and 47495920489). Never
# reads a real result bundle.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

JQ="$(command -v jq)" || fail "jq is needed to run this suite"
mkdir -p "$TMP/bin" "$TMP/bundle.xcresult" "$TMP/retry.xcresult"
ln -s "$JQ" "$TMP/bin/jq"
cat > "$TMP/bin/xcrun" <<'STUB'
#!/bin/bash
if [ "$1" = xcresulttool ] && [ "$2" = get ] && [ "$3" = test-results ] && [ "$4" = tests ] && [ "$5" = --path ]; then
    [ -n "${STUB_XCRESULT_FAIL:-}" ] && { echo "stub: cannot read" >&2; exit 1; }
    case "$6" in
        *retry.xcresult) cat "$STUB_RETRY_FIXTURE" ;;
        *) cat "$STUB_FIXTURE" ;;
    esac
    exit 0
fi
echo "stub xcrun: unhandled args: $*" >&2
exit 64
STUB
chmod +x "$TMP/bin/xcrun"

# A Test Case node. $3 is a JSON array of its children.
tcase() { # class/test() result children
    printf '{"name":"%s","nodeIdentifier":"%s","nodeType":"Test Case","result":"%s","children":%s}' \
        "${1#*/}" "$1" "$2" "$3"
}
# shellcheck disable=SC2016  # '$m' is jq's variable, not the shell's
msg() { printf '{"name":%s,"nodeType":"Failure Message"}' "$("$JQ" -Rn --arg m "$1" '$m')"; }
warn() { printf '{"name":"Adding a view is not supported","nodeType":"Runtime Warning"}'; }
# A whole result: the cases given, inside a bundle, inside a plan.
fixture() { # file case...
    local file="$1"; shift
    local cases; cases="$(IFS=,; echo "$*")"
    printf '{"devices":[],"testPlanConfigurations":[],"testNodes":[{"name":"Waddle","nodeType":"Test Plan","result":"Failed","children":[{"name":"WaddleUITests","nodeType":"UI test bundle","result":"Failed","children":[%s]}]}]}' \
        "$cases" > "$file"
}
run() { # fixture [env...]
    local f="$1"; shift
    env PATH="$TMP/bin:/usr/bin:/bin" STUB_FIXTURE="$f" "$@" \
        "$ROOT/Scripts/ui-test-infra-retry.sh" select "$TMP/bundle.xcresult"
}

TERM_MSG='Failed to terminate com.tylervick.waddle:54255: Failed to terminate com.tylervick.waddle:0'
LAUNCH_MSG='FilesScreenTests.swift:11: Failed to launch <XCUIApplicationImpl: 0x109a77580 com.tylervick.waddle at /x/Waddle.app> via Xcode: Timed out while launching application via Xcode.'
PID_MSG="Application 'com.tylervick.waddle' does not have a process ID"
ASSERTION_BG_MSG='BackgroundSuspendTests.swift:32: Failed to get background assertion for target app with pid 21004: Timed out while acquiring background assertion.'
ACTIVE_APPS_MSG='Failed to get list of active applications: Accessibility error kAXErrorIPCTimeout from AXUIElementCopyMultipleAttributeValues for 1102'
ASSERT_MSG='SwipedPanelTests.swift:79: XCTAssertGreaterThan failed: ("738.0") is not greater than ("832.0") - the bar stops short'

# 1. The aedfbc7 failure: one test, one terminate failure -> retry exactly
#    that test, named the way -only-testing takes it (no trailing "()").
fixture "$TMP/f1" \
    "$(tcase 'QuitGameTests/testQuit()' Passed '[]')" \
    "$(tcase 'SetupScreenOverlapTests/testATouch()' Failed "[$(msg "$TERM_MSG")]")"
out="$(run "$TMP/f1")" || fail "refused a terminate-only failure"
[ "$(printf '%s\n' "$out" | cut -f1)" = "WaddleUITests/SetupScreenOverlapTests/testATouch" ] \
    || fail "wrong test selected: $out"
printf '%s' "$out" | cut -f3 | grep -qF "$TERM_MSG" || fail "the message is not reported: $out"
pass "a test that failed only to terminate the app is selected for one retry"

# 2. The background-assertion signature, with and without XCTest's
#    "File.swift:N: " location in front, is recognised.
for m in "$ASSERTION_BG_MSG" "Failed to get background assertion for target app with pid 7: Timed out while acquiring background assertion."; do
    fixture "$TMP/f2" "$(tcase 'FilesScreenTests/testFiles()' Failed "[$(msg "$m")]")"
    run "$TMP/f2" > /dev/null || fail "did not recognise: $m"
done
pass "a background-assertion timeout is recognised"

# 2b. A launch that times out (issue 386) or leaves no process ID (issue
#     396) is NOT retried: an app that crashes or hangs while launching could
#     produce either, and issue 386's Definition of done forbids hiding that
#     (review of pull request 629).
for m in "$LAUNCH_MSG" "$PID_MSG" "FilesScreenTests.swift:20: $PID_MSG"; do
    fixture "$TMP/f2b" "$(tcase 'FilesScreenTests/testFiles()' Failed "[$(msg "$m")]")"
    if run "$TMP/f2b" > /dev/null 2>&1; then fail "retried a launch failure: $m"; fi
done
pass "a launch timeout or a missing process ID is never retried"

# 2c. SpringBoard not answering XCTest's question which apps are active (issue
#     724, the message as run 50537281638's bundle has it) is recognised, for
#     the test it hit.
fixture "$TMP/f2c" "$(tcase 'QuitGameTests/testQuit()' Failed "[$(msg "$ACTIVE_APPS_MSG"),$(warn)]")"
out="$(run "$TMP/f2c")" || fail "did not recognise: $ACTIVE_APPS_MSG"
[ "$(printf '%s\n' "$out" | cut -f1)" = "WaddleUITests/QuitGameTests/testQuit" ] \
    || fail "wrong test selected: $out"
pass "SpringBoard not answering for the active applications is recognised"

# 2d. The same test failing because quitting is broken stays red: each of its
#     own assertions, a query the app does not answer, an assertion beside the
#     signature, and one that quotes it. So does the signature's near miss: the
#     same timeout from another question, which the app may be the one not
#     answering, or the same question failing another way or for another attribute.
QUIT_MSG='QuitGameTests.swift:104: XCTAssertTrue failed - session 2: the session did not end after confirming Quit Game: pad=x menu=4'
for m in "$QUIT_MSG" \
    'QuitGameTests.swift:106: XCTAssertEqual failed: ("Engine exited: 1") is not equal to ("Engine exited: 0") - session 1: quit should exit 0' \
    'Failed to get matching snapshots: Timed out while evaluating UI query.' \
    "QuitGameTests.swift:104: XCTAssertTrue failed - $ACTIVE_APPS_MSG" \
    'Failed to get matching snapshot: Accessibility error kAXErrorIPCTimeout from AXUIElementCopyMultipleAttributeValues for 1102' \
    'Failed to get list of active applications: Accessibility error kAXErrorServerNotFound from AXUIElementCopyMultipleAttributeValues for 1102' \
    'Failed to get list of active applications: Accessibility error kAXErrorIPCTimeout from AXUIElementCopyMultipleAttributeValues for 1103'; do
    fixture "$TMP/f2d" "$(tcase 'QuitGameTests/testQuit()' Failed "[$(msg "$m")]")"
    if run "$TMP/f2d" > /dev/null 2>&1; then fail "retried: $m"; fi
done
fixture "$TMP/f2d" "$(tcase 'QuitGameTests/testQuit()' Failed "[$(msg "$ACTIVE_APPS_MSG"),$(msg "$QUIT_MSG")]")"
if run "$TMP/f2d" > /dev/null 2>&1; then fail "retried a quit failure beside the signature"; fi
pass "a real failure of the quit flow is never retried"

# 3. The SwipedPanel failure (run 47495920489): an assertion -> no retry.
fixture "$TMP/f3" "$(tcase 'PlayTabTests/testASheet()' Failed "[$(msg "$ASSERT_MSG")]")"
if run "$TMP/f3" > "$TMP/o3" 2> "$TMP/e3"; then fail "retried an assertion failure"; fi
[ -s "$TMP/o3" ] && fail "printed tests to retry for an assertion failure"
grep -q "something other than an infrastructure signature" "$TMP/e3" || fail "no reason given: $(cat "$TMP/e3")"
pass "an assertion failure is never retried"

# 4. One test with an assertion AND a terminate failure (1a0e43a's iPad job
#    had both kinds, in two tests): any non-infrastructure message anywhere
#    stops the retry, for both shapes.
fixture "$TMP/f4" "$(tcase 'A/testA()' Failed "[$(msg "$ASSERT_MSG"),$(msg "$TERM_MSG")]")"
if run "$TMP/f4" > /dev/null 2>&1; then fail "retried a test that also failed an assertion"; fi
fixture "$TMP/f4b" \
    "$(tcase 'A/testA()' Failed "[$(msg "$TERM_MSG")]")" \
    "$(tcase 'B/testB()' Failed "[$(msg "$ASSERT_MSG")]")"
if run "$TMP/f4b" > /dev/null 2>&1; then fail "retried while another test failed an assertion"; fi
pass "an assertion failure in the same test or in another test blocks the retry"

# 5. An assertion whose own description quotes a signature: anchoring at
#    XCTest's words means it cannot pass for an infrastructure failure.
fixture "$TMP/f5" "$(tcase 'A/testA()' Failed "[$(msg "A.swift:9: XCTAssertTrue failed - $TERM_MSG")]")"
if run "$TMP/f5" > /dev/null 2>&1; then fail "an assertion quoting a signature was retried"; fi
pass "an assertion that quotes a signature is not mistaken for one"

# 6. Nothing failed (the step failed for another reason, e.g. the build or
#    the runner) -> no retry: there is nothing to re-run.
fixture "$TMP/f6" "$(tcase 'A/testA()' Passed '[]')"
if run "$TMP/f6" > /dev/null 2> "$TMP/e6"; then fail "retried a bundle with no failed test"; fi
grep -q "no failed test" "$TMP/e6" || fail "wrong reason: $(cat "$TMP/e6")"
pass "a bundle with no failed test asks for no retry"

# 7. A failed test with no message (a crash reads like this) -> no retry.
fixture "$TMP/f7" "$(tcase 'A/testA()' Failed '[]')"
if run "$TMP/f7" > /dev/null 2>&1; then fail "retried a failed test with no message"; fi
pass "a failed test with no message is not retried"

# 8. A failure outside any test case (a suite-level failure) -> no retry.
cat > "$TMP/f8" <<EOF
{"testNodes":[{"name":"Waddle","nodeType":"Test Plan","result":"Failed","children":[{"name":"WaddleUITests","nodeType":"UI test bundle","result":"Failed","children":[$(msg "$TERM_MSG")]}]}]}
EOF
if run "$TMP/f8" > /dev/null 2>&1; then fail "retried a failure attached to no test"; fi
pass "a failure attached to no test is not retried"

# 9. A runtime warning beside the infrastructure failure is not a failure,
#    and a passed test's warnings and skip messages are ignored.
fixture "$TMP/f9" \
    "$(tcase 'A/testA()' Failed "[$(msg "$TERM_MSG"),$(warn)]")" \
    "$(tcase 'B/testB()' Skipped "[$(msg 'Test skipped - not here')]")"
out="$(run "$TMP/f9")" || fail "a runtime warning or a skip blocked the retry"
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] || fail "expected one test, got: $out"
pass "runtime warnings and skipped tests do not count as failures"

# 10. Two infrastructure messages on one test select it once.
fixture "$TMP/f10" "$(tcase 'A/testA()' Failed "[$(msg "$TERM_MSG"),$(msg "$ASSERTION_BG_MSG")]")"
out="$(run "$TMP/f10")" || fail "refused two infrastructure messages on one test"
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] || fail "a test was selected twice: $out"
pass "a test with two infrastructure messages is retried once"

# 11. More than the limit (3) -> no retry; the limit is a knob.
fixture "$TMP/f11" \
    "$(tcase 'A/testA()' Failed "[$(msg "$TERM_MSG")]")" \
    "$(tcase 'A/testB()' Failed "[$(msg "$TERM_MSG")]")" \
    "$(tcase 'A/testC()' Failed "[$(msg "$TERM_MSG")]")" \
    "$(tcase 'A/testD()' Failed "[$(msg "$TERM_MSG")]")"
if run "$TMP/f11" > /dev/null 2> "$TMP/e11"; then fail "retried four tests past a limit of three"; fi
grep -q "more than 3" "$TMP/e11" || fail "wrong reason: $(cat "$TMP/e11")"
out="$(run "$TMP/f11" UI_TEST_INFRA_RETRY_MAX=4)" || fail "the limit is not a knob"
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 4 ] || fail "expected four tests, got: $out"
pass "more failures than the limit are not retried"

# 12. The bundle cannot be read, or is not there -> exit 2, nothing printed.
set +e
run "$TMP/f1" STUB_XCRESULT_FAIL=1 > "$TMP/o12" 2>/dev/null; s=$?
set -e
[ "$s" = 2 ] || fail "an unreadable bundle exited $s, not 2"
[ -s "$TMP/o12" ] && fail "printed tests although the bundle could not be read"
set +e
env PATH="$TMP/bin:/usr/bin:/bin" STUB_FIXTURE="$TMP/f1" \
    "$ROOT/Scripts/ui-test-infra-retry.sh" select "$TMP/missing.xcresult" > /dev/null 2>&1; s=$?
set -e
[ "$s" = 2 ] || fail "a missing bundle exited $s, not 2"
pass "an unreadable or missing bundle fails closed"

# --- announce and report: what a retried run says about itself -----------

sub() { # subcommand args... (retry bundle fixture in STUB_RETRY_FIXTURE)
    env PATH="$TMP/bin:/usr/bin:/bin" STUB_FIXTURE=/dev/null GITHUB_STEP_SUMMARY="$TMP/summary.md" \
        STUB_RETRY_FIXTURE="${STUB_RETRY_FIXTURE:-/dev/null}" \
        "$ROOT/Scripts/ui-test-infra-retry.sh" "$@"
}
printf 'WaddleUITests/A/testA\tFailed to terminate com.tylervick.waddle:*\t%s\nWaddleUITests/B/testB\tFailed to terminate com.tylervick.waddle:*\t%s\n' \
    "$TERM_MSG" "$TERM_MSG" > "$TMP/selected.txt"

# 13. announce puts every test on the record before the retry runs: a
#     warning, a started marker and the summary rows. A retry the step's
#     timeout kills then still leaves them (review of pull request 629).
rm -f "$TMP/summary.md"
out="$(sub announce "$TMP/selected.txt")" || fail "announce failed"
[ "$(printf '%s\n' "$out" | grep -c '^::warning title=UI test retried after an infrastructure failure::')" = 2 ] \
    || fail "announce did not warn once per test: $out"
printf '%s\n' "$out" | grep -q '^WADDLE_UI_TEST_INFRA_RETRY test=WaddleUITests/B/testB retry=started ' \
    || fail "announce wrote no started marker: $out"
if ! grep -q 'not a clean run' "$TMP/summary.md" || ! grep -q 'WaddleUITests/A/testA' "$TMP/summary.md"; then
    fail "announce wrote no summary: $(cat "$TMP/summary.md")"
fi
pass "announce records every retried test before the retry runs"

# 14. Each test gets its OWN outcome. One passed, one failed again, under one
#     xcodebuild exit status: the markers must say passed and failed, not
#     one status for both, and the verdict is red.
fixture "$TMP/r14" "$(tcase 'A/testA()' Passed '[]')" "$(tcase 'B/testB()' Failed "[$(msg "$ASSERT_MSG")]")"
if out="$(STUB_RETRY_FIXTURE="$TMP/r14" sub report "$TMP/selected.txt" "$TMP/retry.xcresult" 65 2>/dev/null)"; then
    fail "a test that failed again was reported green"
fi
printf '%s\n' "$out" | grep -q 'test=WaddleUITests/A/testA retry=passed ' || fail "testA not labelled passed: $out"
printf '%s\n' "$out" | grep -q 'test=WaddleUITests/B/testB retry=failed ' || fail "testB not labelled failed: $out"
pass "each retried test is labelled with its own outcome"

# 15. A test that SKIPS on the retry is a skip, not a pass (review of pull
#     request 629: a phone launch failure, then XCTSkip on the retry). The
#     verdict is green, as for a first-attempt skip, and the label says so.
fixture "$TMP/r15" "$(tcase 'A/testA()' Passed '[]')" "$(tcase 'B/testB()' Skipped "[$(msg 'Test skipped - not on a phone')]")"
out="$(STUB_RETRY_FIXTURE="$TMP/r15" sub report "$TMP/selected.txt" "$TMP/retry.xcresult" 0)" \
    || fail "a pass and a skip on the retry were reported red"
printf '%s\n' "$out" | grep -q 'test=WaddleUITests/B/testB retry=skipped ' || fail "the skip is not labelled a skip: $out"
printf '%s\n' "$out" | grep -q 'testB SKIPPED on the retry' || fail "the skip's warning does not say skipped: $out"
printf '%s\n' "$out" | grep 'testB' | grep -q 'passed' && fail "the skipped test is called passed: $out"
pass "a test that skips on the retry is reported as a skip"

# 16. A retried test with no result in the retry bundle is missing, and
#     missing is red even when xcodebuild exited 0; so is an unreadable
#     retry bundle.
fixture "$TMP/r16" "$(tcase 'A/testA()' Passed '[]')"
if out="$(STUB_RETRY_FIXTURE="$TMP/r16" sub report "$TMP/selected.txt" "$TMP/retry.xcresult" 0 2>/dev/null)"; then
    fail "a test missing from the retry bundle was reported green"
fi
printf '%s\n' "$out" | grep -q 'test=WaddleUITests/B/testB retry=missing ' || fail "testB not labelled missing: $out"
if sub report "$TMP/selected.txt" "$TMP/no-such.xcresult" 0 > /dev/null 2>&1; then
    fail "a missing retry bundle was reported green"
fi
pass "a test the retry bundle does not show is missing, and red"

# 17. Every test passed but xcodebuild still exited non-zero: red.
fixture "$TMP/r17" "$(tcase 'A/testA()' Passed '[]')" "$(tcase 'B/testB()' Passed '[]')"
if STUB_RETRY_FIXTURE="$TMP/r17" sub report "$TMP/selected.txt" "$TMP/retry.xcresult" 65 > /dev/null 2>&1; then
    fail "a non-zero retry exit was reported green"
fi
STUB_RETRY_FIXTURE="$TMP/r17" sub report "$TMP/selected.txt" "$TMP/retry.xcresult" 0 > /dev/null \
    || fail "two passes on a clean retry were reported red"
pass "the retry's own exit status still decides"

echo "All ui-test-infra-retry tests passed."
