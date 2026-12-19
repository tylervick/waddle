#!/bin/bash
# Runs a command (xcodebuild) until a deadline, then stops it in a way that
# leaves a result bundle that opens.
#
# Why it exists: when a step reaches its timeout-minutes, or its job is
# cancelled, the runner signals only the step's shell. xcodebuild hears
# nothing and runs on, while the next step uploads the bundle it is still
# writing. The logs of three cancelled jobs end with "Terminate orphan
# process ... (xcodebuild)" (146469068630, 151835234519, 154506585700), and
# the last one's bundle does not open. So ui-tests.yml ends the tests here,
# shortly before the step's own limit, which is only the backstop.
#
# How it stops it. On SIGINT, xcodebuild records the running test as failed
# and then starts `simctl diagnose --timeout=600`, whose output goes into the
# bundle; until that ends the bundle is a Staging folder with no Info.plist.
# Measured on 2026-12-19 (Xcode 27.1, an iPhone 18 Pro simulator): still
# unfinished after 8 minutes, then closed within a second of ending that one
# child, and the bundle opened. So this ends that child each time it sees it;
# "Collect the simulator log" collects the simulator's log by itself. If
# xcodebuild is still there after UI_TEST_STOP_GRACE seconds (90) it gets
# SIGTERM, and SIGKILL 10 seconds later; the bundle may then not open.
#
# It does the same if the shell that started it dies, so a cancelled job does
# not leave xcodebuild behind either.
#
# Usage: Scripts/ui-test-watchdog.sh <deadline-epoch> -- <command> [args...]
#   Exits with the command's own status; 124 if it had to stop the command,
#   or if the deadline had passed before the start; 2 on bad usage.
set -uo pipefail

GRACE="${UI_TEST_STOP_GRACE:-90}"
deadline="${1:-}"
case "$deadline" in ''|*[!0-9]*) deadline="" ;; esac
if [ -z "$deadline" ] || [ "${2:-}" != -- ] || [ $# -lt 3 ]; then
    echo "usage: $0 <deadline-epoch> -- <command> [args...]" >&2
    exit 2
fi
shift 2

if [ "$(date +%s)" -ge "$deadline" ]; then
    echo "::error title=UI tests out of time::No time was left to start: $1"
    exit 124
fi

# Job control, for the start only: without it bash starts a background
# command with SIGINT ignored. It also gives the command its own process
# group, which the last resort below signals.
set -m
"$@" < /dev/null &
child=$!
set +m
# After a cancel nobody may be reading the output any more.
trap '' PIPE

running() { kill -0 "$child" 2>/dev/null; }

# wait_gone <seconds>: 0 once the command has ended.
wait_gone() {
    local until=$(($(date +%s) + $1))
    while running; do
        [ "$(date +%s)" -lt "$until" ] || return 1
        pkill -TERM -P "$child" -f 'simctl diagnose' 2>/dev/null
        sleep 1
    done
}

why=""
while running; do
    if [ "$(date +%s)" -ge "$deadline" ]; then why="their time was up"; break; fi
    if ! kill -0 "$PPID" 2>/dev/null; then why="the step was stopped"; break; fi
    sleep 1
done
if [ -z "$why" ]; then
    wait "$child"
    exit $?
fi

echo "::error title=UI tests stopped::The UI tests were stopped because $why. The test that was running is the last one started in this log, and is marked failed in the result bundle."
began=$(date +%s)
kill -INT "$child" 2>/dev/null
how="after SIGINT, so its result bundle should open"
if ! wait_gone "$GRACE"; then
    how="only after SIGTERM; its result bundle may not open"
    kill -TERM -- "-$child" 2>/dev/null
    if ! wait_gone 10; then
        how="only after SIGKILL; its result bundle may not open"
        kill -KILL -- "-$child" 2>/dev/null
    fi
fi
wait "$child" 2>/dev/null
echo "$1 ended $(($(date +%s) - began)) s later, $how."
exit 124
