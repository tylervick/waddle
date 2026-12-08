#!/bin/bash
# Deletes every simulator runtime on a CI runner except the ones named, so the
# runner's disk-image daemon has nothing left to unmount while tests run
# (issue 641).
#
# The xcode-27 hosted image registers some runtimes twice: a cryptex mount and
# a disk-image fallback under /Library/Developer/CoreSimulator/Volumes (tvOS
# 27.0, watchOS 27.0, and at times the iPhone19-4 build of iOS 27.2). About
# five and again about ten minutes after the job starts, simdiskimaged
# "prefers the cryptex variant" and unmounts the fallback; when the volume is
# busy it forces it, SimLaunchHost dies with SIGBUS ("backing vnode was force
# unmounted"), and a booted simulator can go down with it. Run 48075415139
# lost a unit test that way on attempt 1 (iPad) and attempt 3 (iPhone), each
# as "Test crashed with signal term.". None of those runtimes is one the jobs
# use.
#
# Deleting them while nothing is booted moves those crashes to a moment when
# they cost nothing. A delete can be refused while the daemon is busy with the
# image ("Please retry in 179s"), and a deleted duplicate can be registered
# again by the daemon's next scan, so it lists and deletes again until only
# the kept runtimes are left or the deadline passes.
#
# Refuses to delete anything when a kept runtime is not installed: a wrong pin
# would otherwise delete the runtime the tests need. Reaching the deadline
# with unused runtimes left is a ::warning::, not a failure: the job can still
# pass, and Scripts/report-runtime-unmounts.sh names it if it does not.
#
# A hung simctl or simdiskimaged must not leave this running, and deleting,
# while the simulator boots and the tests run: that is the hazard it exists to
# prevent. So every simctl call has its own time limit, a TERM stops the call
# in flight, and the CI steps go through --start and --finish, which keep the
# PID and stop the deleter when the wait for it runs out.
#
# Usage:
#   Scripts/delete-unused-simulator-runtimes.sh <runtime-identifier>...
#       e.g. com.apple.CoreSimulator.SimRuntime.iOS-27-0; deletes in the
#       foreground.
#   Scripts/delete-unused-simulator-runtimes.sh --start <dir> <runtime-identifier>...
#       starts the above in the background; <dir>/log, <dir>/pid and, when it
#       ends, <dir>/status.
#   Scripts/delete-unused-simulator-runtimes.sh --finish <dir> <seconds>
#       waits up to <seconds> for it and prints its log. If it is still
#       running then, stops it (TERM, then KILL, then any simctl delete left
#       under sudo) and warns. Exits 0 either way: the tests can still run.
# Environment: RUNTIME_DELETE_DEADLINE (seconds, default 420),
# RUNTIME_DELETE_DELAY (seconds between passes, default 20),
# RUNTIME_DELETE_CALL_LIMIT (seconds for one simctl call, default 120),
# RUNTIME_DELETE_STATUS_FILE (where to write the exit status),
# RUNTIME_DELETE_POLL and RUNTIME_DELETE_GRACE (--finish's poll interval and
# the wait between TERM and KILL, defaults 5 and 10).
set -euo pipefail

case "${1:-}" in
    --start)
        [ $# -ge 3 ] || { echo "usage: $0 --start <dir> <runtime-identifier>..." >&2; exit 2; }
        dir="$2"; shift 2
        mkdir -p "$dir"
        rm -f "$dir/status" "$dir/pid"
        RUNTIME_DELETE_STATUS_FILE="$dir/status" "$0" "$@" > "$dir/log" 2>&1 < /dev/null &
        echo $! > "$dir/pid"
        echo "started in the background (pid $!); log at $dir/log"
        exit 0
        ;;
    --finish)
        [ $# -eq 3 ] || { echo "usage: $0 --finish <dir> <seconds>" >&2; exit 2; }
        dir="$2"; limit="$3"
        poll="${RUNTIME_DELETE_POLL:-5}"; grace="${RUNTIME_DELETE_GRACE:-10}"
        waited=0
        while [ ! -f "$dir/status" ] && [ "$waited" -lt "$limit" ]; do
            sleep "$poll"; waited=$((waited + poll))
        done
        if [ ! -f "$dir/status" ]; then
            pid="$(cat "$dir/pid" 2>/dev/null || true)"
            echo "::warning::deleting the unused simulator runtimes was still running after ${waited} s; stopping it so it cannot unmount anything during the tests (issue 641)"
            if [ -n "$pid" ] && kill -TERM "$pid" 2>/dev/null; then
                waited=0
                while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt "$grace" ]; do sleep 1; waited=$((waited + 1)); done
                if kill -KILL "$pid" 2>/dev/null; then echo "it did not stop on TERM; killed it"; fi
            fi
            # A delete it started may outlive it under sudo.
            if sudo pkill -f 'simctl runtime delete'; then echo "stopped a simctl runtime delete left running"; fi
        fi
        cat "$dir/log" 2>/dev/null || echo "(no log at $dir/log)"
        status="$(cat "$dir/status" 2>/dev/null || echo "none")"
        [ "$status" = 0 ] || echo "::warning::deleting the unused simulator runtimes exited $status (issue 641); the tests run with any runtime it did not delete"
        exit 0
        ;;
esac

if [ $# -lt 1 ]; then
    echo "usage: $0 <runtime-identifier-to-keep>..." >&2
    exit 2
fi
DEADLINE="${RUNTIME_DELETE_DEADLINE:-420}"
DELAY="${RUNTIME_DELETE_DELAY:-20}"
CALL_LIMIT="${RUNTIME_DELETE_CALL_LIMIT:-120}"
STATUS_FILE="${RUNTIME_DELETE_STATUS_FILE:-}"
TMP="$(mktemp -d)"
CHILD=""
WATCHDOG=""

stop_call() {
    if [ -n "$WATCHDOG" ]; then kill "$WATCHDOG" 2>/dev/null || true; fi
    if [ -n "$CHILD" ]; then kill -TERM "$CHILD" 2>/dev/null || true; fi
}
on_exit() {
    local status=$?
    stop_call
    rm -rf "$TMP"
    if [ -n "$STATUS_FILE" ]; then echo "$status" > "$STATUS_FILE"; fi
}
trap on_exit EXIT
# fd 3 is the script's own output: a signal can land while a call's output
# is redirected to a file that is then thrown away.
exec 3>&1
trap 'echo "stopped by a signal" >&3; exit 143' TERM INT

# limited <seconds> <command>...: runs the command, and stops it (TERM, then
# KILL five seconds later) when it outlives the limit. Returns its status, or
# 124 when the limit stopped it.
limited() {
    local limit="$1" status=0; shift
    rm -f "$TMP/timed-out"
    "$@" &
    CHILD=$!
    # The watchdog takes its own sleep with it when it is stopped.
    ( sleep "$limit" & nap=$!
      trap 'kill "$nap" 2>/dev/null; exit 0' TERM
      wait "$nap"
      touch "$TMP/timed-out"
      kill -TERM "$CHILD" 2>/dev/null; sleep 5; kill -KILL "$CHILD" 2>/dev/null ) > /dev/null 2>&1 &
    WATCHDOG=$!
    wait "$CHILD" || status=$?
    kill "$WATCHDOG" 2>/dev/null || true
    CHILD=""; WATCHDOG=""
    if [ -f "$TMP/timed-out" ]; then
        echo "    (stopped after ${limit} s: $*)"
        return 124
    fi
    return "$status"
}

printf '%s\n' "$@" > "$TMP/keep"

# list: writes "<image id> <runtime identifier> <build> <state>" per image to
# $TMP/images. Fails when simctl or the parse fails: an unread list is never
# read as an empty one.
list() {
    limited "$CALL_LIMIT" xcrun simctl runtime list -j > "$TMP/list.json" 2> "$TMP/list.err" || return 1
    python3 -I -c '
import json, sys
for image_id, image in json.load(open(sys.argv[1])).items():
    print(image_id, image.get("runtimeIdentifier", "?"), image.get("build", "?"), image.get("state", "?").split(" ")[0])
' "$TMP/list.json" > "$TMP/images" 2>> "$TMP/list.err"
}

if ! list; then
    echo "error: could not list the simulator runtimes: $(head -3 "$TMP/list.err")" >&2
    exit 1
fi
missing=""
while IFS= read -r keep; do
    awk -v k="$keep" '$2 == k { found = 1 } END { exit !found }' "$TMP/images" || missing="$missing $keep"
done < "$TMP/keep"
if [ -n "$missing" ]; then
    echo "error: not installed, so nothing was deleted:$missing" >&2
    echo "installed:" >&2
    cat "$TMP/images" >&2
    exit 1
fi

start="$(date +%s)"
pass=0
while :; do
    awk 'NR == FNR { keep[$1] = 1; next } !($2 in keep)' "$TMP/keep" "$TMP/images" > "$TMP/unused"
    elapsed=$(( $(date +%s) - start ))
    if [ ! -s "$TMP/unused" ]; then
        echo "only the kept runtimes are left, after $pass deleting pass(es) and ${elapsed} s"
        break
    fi
    # At least one pass, whatever the deadline.
    if [ "$pass" -gt 0 ] && [ "$elapsed" -ge "$DEADLINE" ]; then
        echo "::warning::$(wc -l < "$TMP/unused" | tr -d ' ') unused simulator runtime(s) still installed after ${elapsed} s; the disk-image daemon may unmount them during the tests (issue 641):"
        cat "$TMP/unused"
        break
    fi
    pass=$((pass + 1))
    echo "pass $pass (${elapsed} s):"
    while read -r id identifier build state; do
        if [ "$pass" -gt 1 ] && [ $(( $(date +%s) - start )) -ge "$DEADLINE" ]; then break; fi
        echo "  deleting $id $identifier $build $state"
        if ! limited "$CALL_LIMIT" sudo xcrun simctl runtime delete "$id" > "$TMP/delete.out" 2>&1; then
            sed 's/^/    /' "$TMP/delete.out"
        fi
    done < "$TMP/unused"
    sleep "$DELAY"
    if ! list; then
        echo "error: could not list the simulator runtimes: $(head -3 "$TMP/list.err")" >&2
        exit 1
    fi
done
