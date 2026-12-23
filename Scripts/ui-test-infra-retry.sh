#!/bin/bash
# Decides whether a failed UI test run may retry its failed tests once,
# because every failure in it is the simulator failing to terminate the app,
# to grant it a background assertion or to say which apps are active, and
# never an assertion; then says, test by test, how that one retry went.
#
# Why it exists: on 2026-12-05 main went red at aedfbc7 (UI Tests run
# 47576578430, "UI tests (iPad, shard 2 of 2)") for one line:
#
#   SetupScreenOverlapTests testATouchOnADrawnSetupRowUnderUSEActsOnThe...:
#   Failed to terminate com.tylervick.waddle:54255: Failed to terminate
#   com.tylervick.waddle:0
#
# XCTest asked the simulator to end the app and gave up after 50 s; the test
# had passed every check it reached, and the next test launched the app
# normally. docs/learnings/ui-test-infrastructure-failures-retry-once.md has
# the two-week survey behind the list.
#
# Usage:
#   ui-test-infra-retry.sh select <result.xcresult>
#     exit 0  every failed test failed only with a listed signature, and
#             there are at most UI_TEST_INFRA_RETRY_MAX of them (3). Prints
#             one line per test: <Bundle/Class/test> TAB <signature> TAB
#             <message>. The caller re-runs exactly those tests, once.
#     exit 1  no retry. Any failure message outside the list (an assertion,
#             a crash, an unlisted XCTest error), a failure not attached to a
#             test, a failed test with no message, no failed test at all, or
#             too many: the run's verdict stands. Says why on stderr.
#     exit 2  the bundle could not be read. Fails closed: no retry.
#
#   ui-test-infra-retry.sh announce <selected>
#     Before the retry runs: a warning annotation and a log marker
#     (retry=started) per test, and the job summary's section. Written first
#     so that a retry the step's timeout kills is still on the record.
#
#   ui-test-infra-retry.sh report <selected> <retry.xcresult> <retry-status>
#     After it: each test's own outcome, read from the retry bundle, as a
#     marker (retry=passed|skipped|failed|missing), a warning and a summary
#     row. Exit 0 only when the retry exited 0 and every test passed or
#     skipped; a skip is labelled a skip, never a pass. A test the retry
#     bundle does not show as passed or skipped (not run, or the bundle
#     unreadable) is "missing", and missing fails.
#
# What is NOT on the list, and why:
# - "Timed out while evaluating UI query": an app whose main thread hangs
#   produces it too, and that is a product bug a retry would hide.
# - "Timed out while launching application via Xcode" (issue 386) and "does
#   not have a process ID" (issue 396): an app that crashes or hangs while
#   launching some of the time could produce either, and issue 386's
#   Definition of done forbids a retry that would hide a launch failing for a
#   real reason. Neither happened on a push, nightly or dispatch run in the
#   two weeks surveyed (review of pull request 629).
set -euo pipefail

# One signature per line: a shell pattern for the WHOLE failure message
# once its optional "File.swift:NN: " location is taken off, so it is
# anchored at XCTest's own words. An assertion's message starts with
# "XCTAssert... failed", so one that merely quotes a signature in its
# description can never match. Add a line only with a run that shows the
# failure is the simulator's, and a row in the learning file above.
#
# The third (issue 724) is a question XCTest puts to SpringBoard, not to the
# app: 1102 is the attribute asked for, not a pid. It carries no wildcard, so
# the same timeout from any other question stays red.
SIGNATURES='Failed to terminate com.tylervick.waddle:*
Failed to get background assertion for target app with pid *: Timed out while acquiring background assertion*
Failed to get list of active applications: Accessibility error kAXErrorIPCTimeout from AXUIElementCopyMultipleAttributeValues for 1102'

MAX="${UI_TEST_INFRA_RETRY_MAX:-3}"

usage() {
    echo "usage: $0 select <result.xcresult> | announce <selected> | report <selected> <retry.xcresult> <retry-status>" >&2
    exit 2
}

# xcresulttool's tree for a bundle, or exit 2.
read_bundle() { # bundle
    if [ ! -d "$1" ]; then
        echo "error: no result bundle at $1" >&2
        exit 2
    fi
    if ! json="$(xcrun xcresulttool get test-results tests --path "$1")"; then
        echo "error: xcresulttool could not read $1" >&2
        exit 2
    fi
}

select_tests() { # bundle
bundle="$1"
read_bundle "$bundle"

# Every Failure Message, with the failed Test Case it belongs to (or none)
# and the test bundle above it. Runtime warnings and skips are other node
# types and are not failures. A failed Test Case with no message is reported
# with an empty message, which no signature matches.
if ! rows="$(printf '%s' "$json" | jq -r '
    def walk_nodes($bundle; $case):
      . as $n
      | (if $n.nodeType == "UI test bundle" or $n.nodeType == "Unit test bundle"
           then $n.name else $bundle end) as $b
      | (if $n.nodeType == "Test Case" then $n else $case end) as $c
      | (if $n.nodeType == "Test Case" and $n.result == "Failed"
              and ([$n.children[]? | select(.nodeType == "Failure Message")] | length) == 0
           then [$b, ($n.nodeIdentifier // $n.name), ""] else empty end),
        (if $n.nodeType == "Failure Message" and $c != null and $c.result == "Failed"
           then [$b, ($c.nodeIdentifier // $c.name), $n.name]
         elif $n.nodeType == "Failure Message" and $c == null
           then ["", "", $n.name]
         else empty end),
        ($n.children[]? | walk_nodes($b; $c));
    [.testNodes[]? | walk_nodes(""; null)] | .[] | @tsv
')"; then
    echo "error: could not parse xcresulttool output for $bundle" >&2
    exit 2
fi

if [ -z "$rows" ]; then
    echo "no retry: the bundle has no failed test" >&2
    exit 1
fi

# Not a pipeline-fed loop (bash 3.2: an abort in a piped loop is silent).
selected=""
count=0
seen=" "
while IFS=$'\t' read -r tbundle test message; do
    if [ -z "$test" ]; then
        echo "no retry: a failure is not attached to any test: $message" >&2
        exit 1
    fi
    if [ -z "$message" ]; then
        echo "no retry: $test failed with no failure message" >&2
        exit 1
    fi
    # The location XCTest prefixes when it knows one: "Name.swift:12: ".
    body="$message"
    if [[ "$body" =~ ^[A-Za-z0-9_+.-]+\.swift:[0-9]+:\ (.*)$ ]]; then
        body="${BASH_REMATCH[1]}"
    fi
    matched=""
    while IFS= read -r sig; do
        # Unquoted on purpose: $sig is a pattern, not a literal.
        # shellcheck disable=SC2254
        case "$body" in
            $sig) matched="$sig"; break ;;
        esac
    done <<< "$SIGNATURES"
    if [ -z "$matched" ]; then
        echo "no retry: $test failed with something other than an infrastructure signature: $message" >&2
        exit 1
    fi
    id="${tbundle}/${test%()}"
    case "$seen" in
        *" $id "*) continue ;;
    esac
    seen="$seen$id "
    count=$((count + 1))
    selected="$selected$id"$'\t'"$matched"$'\t'"$message"$'\n'
done <<< "$rows"

if [ "$count" -gt "$MAX" ]; then
    echo "no retry: $count tests failed with infrastructure signatures, more than $MAX; a simulator that fails this often is not a flake to retry past" >&2
    exit 1
fi

printf '%s' "$selected"
}

SUMMARY_TITLE="UI test retried after an infrastructure failure"

# The summary file, or /dev/null outside Actions.
summary() { echo "${GITHUB_STEP_SUMMARY:-/dev/null}"; }

announce() { # selected
    [ -r "$1" ] || { echo "error: cannot read $1" >&2; exit 2; }
    {
        echo "### $SUMMARY_TITLE: not a clean run"
        echo
        echo "The first attempt failed only with a listed simulator signature, so these tests run once more, into \`UITestResults-retry.xcresult\`. If no outcome table follows, the retry did not finish (the step's timeout, or a cancel)."
        echo
        echo "| Test | Signature | First attempt's message |"
        echo "|---|---|---|"
    } >> "$(summary)"
    while IFS=$'\t' read -r test sig message; do
        [ -n "$test" ] || continue
        echo "WADDLE_UI_TEST_INFRA_RETRY test=$test retry=started signature=$sig"
        echo "::warning title=$SUMMARY_TITLE::$test is being retried once. First attempt: $message"
        echo "| \`$test\` | \`$sig\` | ${message//|/\\|} |" >> "$(summary)"
    done < "$1"
}

report() { # selected retry-bundle retry-status
    [ -r "$1" ] || { echo "error: cannot read $1" >&2; exit 2; }
    local selected="$1" retry_bundle="$2" retry_status="$3"
    # Each test case's result in the retry bundle, as <Bundle/Class/test> TAB
    # <result>. An unreadable bundle leaves this empty, so every test is
    # missing, which fails.
    local results=""
    if [ -d "$retry_bundle" ] && json="$(xcrun xcresulttool get test-results tests --path "$retry_bundle" 2>/dev/null)"; then
        if ! results="$(printf '%s' "$json" | jq -r '
            def walk_nodes($bundle):
              . as $n
              | (if $n.nodeType == "UI test bundle" or $n.nodeType == "Unit test bundle"
                   then $n.name else $bundle end) as $b
              | (if $n.nodeType == "Test Case"
                   then [($b + "/" + (($n.nodeIdentifier // $n.name) | sub("\\(\\)$"; ""))), ($n.result // "")]
                   else empty end),
                ($n.children[]? | walk_nodes($b));
            [.testNodes[]? | walk_nodes("")] | .[] | @tsv')"; then
            results=""
        fi
    fi
    local ok=0 test sig message result outcome
    {
        echo
        echo "| Test | Outcome of the retry |"
        echo "|---|---|"
    } >> "$(summary)"
    while IFS=$'\t' read -r test sig message; do
        [ -n "$test" ] || continue
        result="$(printf '%s\n' "$results" | awk -F'\t' -v t="$test" '$1 == t { print $2; exit }')"
        case "$result" in
            Passed) outcome=passed ;;
            Skipped) outcome=skipped ;;
            Failed|"Expected Failure") outcome=failed; ok=1 ;;
            *) outcome=missing; ok=1 ;;
        esac
        echo "WADDLE_UI_TEST_INFRA_RETRY test=$test retry=$outcome signature=$sig"
        case "$outcome" in
            passed) echo "::warning title=$SUMMARY_TITLE::$test passed on the retry. First attempt: $message" ;;
            skipped) echo "::warning title=$SUMMARY_TITLE::$test SKIPPED on the retry, so it was not exercised on this device. First attempt: $message" ;;
            failed) echo "::error title=$SUMMARY_TITLE::$test FAILED again on the retry. First attempt: $message" ;;
            missing) echo "::error title=$SUMMARY_TITLE::$test has no result in the retry bundle (not run, or the bundle is unreadable). First attempt: $message" ;;
        esac
        echo "| \`$test\` | $outcome |" >> "$(summary)"
    done < "$selected"
    if [ "$retry_status" != 0 ]; then
        echo "the retry exited $retry_status" >&2
        ok=1
    fi
    return "$ok"
}

[ "$#" -ge 1 ] || usage
cmd="$1"; shift
case "$cmd" in
    select) [ "$#" -eq 1 ] || usage; select_tests "$1" ;;
    announce) [ "$#" -eq 1 ] || usage; announce "$1" ;;
    report) [ "$#" -eq 3 ] || usage; report "$1" "$2" "$3" ;;
    *) usage ;;
esac
