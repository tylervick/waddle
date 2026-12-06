#!/bin/bash
# Decides whether a failed UI test run may retry its failed tests once,
# because every failure in it is the simulator failing to launch, terminate
# or keep hold of the app, and never an assertion.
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
# normally. The survey in docs/learnings/ui-test-infrastructure-failures-
# retry-once.md counts this family across two weeks of runs: launch timeouts
# (issue 386), a launched app with no process ID (issue 396), terminate
# failures, and background-assertion timeouts. None of them is an answer
# about the code under test.
#
# Usage: Scripts/ui-test-infra-retry.sh <result.xcresult>
#
#   exit 0  every failed test failed only with a listed signature, and there
#           are at most UI_TEST_INFRA_RETRY_MAX of them (3). Prints one line
#           per test: <Bundle/Class/test> TAB <signature> TAB <message>.
#           The caller re-runs exactly those tests, once.
#   exit 1  no retry. Any failure message outside the list (an assertion, a
#           crash, an unlisted XCTest error), a failure not attached to a
#           test, a failed test with no message, no failed test at all, or
#           too many: the run's verdict stands. Says why on stderr.
#   exit 2  the bundle could not be read. Fails closed: no retry.
#
# The list is explicit and short on purpose. "Timed out while evaluating UI
# query" is NOT on it: an app whose main thread hangs produces it too, and
# that is a product bug a retry would hide.
set -euo pipefail

# One signature per line: a shell pattern for the WHOLE failure message
# once its optional "File.swift:NN: " location is taken off, so it is
# anchored at XCTest's own words. An assertion's message starts with
# "XCTAssert... failed", so one that merely quotes a signature in its
# description can never match. Add a line only with a run that shows the
# failure is the simulator's, and a row in the learning file above.
SIGNATURES='Failed to launch * via Xcode: Timed out while launching application via Xcode*
Application '"'"'com.tylervick.waddle'"'"' does not have a process ID*
Failed to terminate com.tylervick.waddle:*
Failed to get background assertion for target app with pid *: Timed out while acquiring background assertion*'

MAX="${UI_TEST_INFRA_RETRY_MAX:-3}"

if [ "$#" -ne 1 ]; then
    echo "usage: $0 <result.xcresult>" >&2
    exit 2
fi
bundle="$1"
if [ ! -d "$bundle" ]; then
    echo "error: no result bundle at $bundle" >&2
    exit 2
fi

if ! json="$(xcrun xcresulttool get test-results tests --path "$bundle")"; then
    echo "error: xcresulttool could not read $bundle" >&2
    exit 2
fi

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
