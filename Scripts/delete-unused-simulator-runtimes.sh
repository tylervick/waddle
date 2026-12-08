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
# Usage: Scripts/delete-unused-simulator-runtimes.sh <runtime-identifier>...
#   e.g. com.apple.CoreSimulator.SimRuntime.iOS-27-0
# Environment: RUNTIME_DELETE_DEADLINE (seconds, default 420),
# RUNTIME_DELETE_DELAY (seconds between passes, default 20).
set -euo pipefail

if [ $# -lt 1 ]; then
    echo "usage: $0 <runtime-identifier-to-keep>..." >&2
    exit 2
fi
DEADLINE="${RUNTIME_DELETE_DEADLINE:-420}"
DELAY="${RUNTIME_DELETE_DELAY:-20}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
printf '%s\n' "$@" > "$TMP/keep"

# list: writes "<image id> <runtime identifier> <build> <state>" per image to
# $TMP/images. Fails when simctl or the parse fails: an unread list is never
# read as an empty one.
list() {
    xcrun simctl runtime list -j > "$TMP/list.json" 2> "$TMP/list.err" || return 1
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
        echo "  deleting $id $identifier $build $state"
        if ! sudo xcrun simctl runtime delete "$id" > "$TMP/delete.out" 2>&1; then
            sed 's/^/    /' "$TMP/delete.out"
        fi
    done < "$TMP/unused"
    sleep "$DELAY"
    if ! list; then
        echo "error: could not list the simulator runtimes: $(head -3 "$TMP/list.err")" >&2
        exit 1
    fi
done
