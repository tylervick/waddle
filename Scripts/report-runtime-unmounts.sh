#!/bin/bash
# Prints what the runner's simulator disk-image daemon unmounted during a
# window, and any SimLaunchHost crash in it, so a test killed that way is named
# in the job log itself (issue 641).
#
# On the xcode-27 hosted runners, simdiskimaged registers some runtimes twice
# at login (a cryptex mount and a disk-image fallback under
# /Library/Developer/CoreSimulator/Volumes), and about ten minutes later its
# 600 s rescan force-unmounts the fallback. SimLaunchHost has those runtimes
# mapped, dies with SIGBUS ("backing vnode was force unmounted"), and takes the
# booted simulator's processes with it. In run 48075415139 that killed one unit
# test on attempt 1 (iPad) and one on attempt 3 (iPhone); the xcresult said
# only "Test crashed with signal term.", and the evidence was in a 90 MB
# artifact nobody opens.
#
# It prints:
#   - the window it read, in UTC;
#   - every "Unmounting /Library/Developer/CoreSimulator/Volumes/..." line the
#     daemon logged inside it;
#   - every SimLaunchHost crash report captured inside it, with its signal and
#     the kernel's reason;
# and, when both an unmount and a SimLaunchHost crash fall in the window, the
# marker WADDLE_RUNTIME_UNMOUNT_IN_WINDOW plus a ::warning:: annotation.
#
# This is a measurement, not a guard: it never fails the job. A log it could
# not read is reported as unread, never as "nothing happened".
#
# The daemon writes no log file on the runner; its lines are in the host's
# unified log, read here with `log show` (the /usr/bin one: bash has no
# builtin of that name). Crash reports are files.
#
# Usage: Scripts/report-runtime-unmounts.sh <window-start-epoch> [<window-end-epoch>]
# Environment (for the suite): RUNTIME_UNMOUNT_REPORT_DIRS (colon-separated
# crash-report directories).
set -euo pipefail

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    echo "usage: $0 <window-start-epoch> [<window-end-epoch>]" >&2
    exit 2
fi
START="$1"
END="${2:-$(date -u +%s)}"
case "$START$END" in *[!0-9]*) echo "usage: the window is two epoch seconds" >&2; exit 2 ;; esac

REPORT_DIRS="${RUNTIME_UNMOUNT_REPORT_DIRS:-$HOME/Library/Logs/DiagnosticReports:/Library/Logs/DiagnosticReports}"

# `log show --timezone UTC` prints UTC wall-clock strings that sort as text
# ("2026-12-08 14:45:56.649"). A crash report's captureTime is the host's
# local time with its offset ("2026-12-08 06:46:09.1792 -0800"); it is turned
# into epoch seconds with that offset, so a hand run on a Mac that is not on
# UTC places crashes where they happened.
utc() { date -u -r "$1" '+%Y-%m-%d %H:%M:%S'; }
FROM="$(utc "$START")"
TO="$(utc "$END")"
echo "window: $FROM to $TO UTC"

unmounts=0
echo "== Runtime unmounts by simdiskimaged in the window =="
TMPDIR_REPORT="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_REPORT"' EXIT
# log show takes the window with an explicit offset, so the host's own time
# zone cannot shift it; the awk below holds the lines to the window again.
if log show --info --style compact --timezone UTC \
        --start "$FROM+0000" --end "$TO+0000" \
        --predicate 'process == "simdiskimaged" AND eventMessage CONTAINS "Unmounting"' \
        > "$TMPDIR_REPORT/daemon.txt" 2> "$TMPDIR_REPORT/daemon.err"; then
    lines="$(awk -v from="$FROM" -v to="$TO" '
        substr($0, 1, 19) >= from && substr($0, 1, 19) <= to && index($0, "Unmounting /Library/Developer/CoreSimulator/Volumes/") { print }
    ' "$TMPDIR_REPORT/daemon.txt" | cut -c1-200)"
    if [ -n "$lines" ]; then
        printf '%s\n' "$lines"
        unmounts="$(printf '%s\n' "$lines" | wc -l | tr -d ' ')"
    else
        echo "(none)"
    fi
else
    echo "(could not read the unified log: $(head -1 "$TMPDIR_REPORT/daemon.err"); unmounts were not measured)"
fi

crashes=0
echo
echo "== SimLaunchHost crash reports captured in the window =="
IFS=: read -r -a dirs <<< "$REPORT_DIRS"
for dir in "${dirs[@]}"; do
    [ -d "$dir" ] || continue
    for report in "$dir"/SimLaunchHost*.ips; do
        [ -f "$report" ] || continue
        if [ ! -r "$report" ]; then
            echo "(could not read $report)"
            continue
        fi
        stamp="$(sed -nE 's/.*"captureTime"[[:space:]]*:[[:space:]]*"([0-9-]+ [0-9:]+)[.0-9]* ([+-][0-9]{4})".*/\1 \2/p' "$report" | head -1)"
        if [ -z "$stamp" ] || ! at="$(date -j -u -f '%Y-%m-%d %H:%M:%S %z' "$stamp" +%s 2>/dev/null)"; then
            echo "(no capture time in $report)"
            continue
        fi
        if [ "$at" -lt "$START" ] || [ "$at" -gt "$END" ]; then
            continue
        fi
        captured="$(utc "$at") UTC"
        signal="$(sed -nE 's/.*"signal"[[:space:]]*:[[:space:]]*"([A-Z]+)".*/\1/p' "$report" | head -1)"
        reason="$(sed -nE 's/.*"ktriageinfo"[[:space:]]*:[[:space:]]*"([^"\\]*).*/\1/p' "$report" | head -1)"
        echo "$captured  ${signal:-no signal}  ${reason:-no kernel reason}  $(basename "$report")"
        crashes=$((crashes + 1))
    done
done
[ "$crashes" -gt 0 ] || echo "(none)"

echo
if [ "$unmounts" -gt 0 ] && [ "$crashes" -gt 0 ]; then
    echo "WADDLE_RUNTIME_UNMOUNT_IN_WINDOW unmounts=$unmounts simlaunchhost_crashes=$crashes"
    echo "::warning::The runner force-unmounted simulator runtimes and SimLaunchHost crashed during this step ($unmounts unmount(s), $crashes crash(es)). A test that died with \"Test crashed with signal term.\" here is issue 641, not the code under test."
else
    echo "no runtime unmount with a SimLaunchHost crash in the window"
fi
