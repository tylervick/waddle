#!/bin/bash
# Prints one line about the machine every few seconds, for as long as it is
# left running, so a job log says what the runner was doing while a test step
# printed nothing.
#
# It is here for the stalls that began with the hosted runner image
# xcode-27-arm64 20261216.0451.1 (docs/learnings/a-silent-unit-leg-is-the-
# runner-not-a-test.md). A unit-test leg on the iPhone or the iPad goes silent
# once, for anything up to 71 minutes, and then carries on and passes (job
# 154015413894), or runs into its job's limit (154584981568), or GitHub gives
# the runner up as lost (155936915782). The log of such a leg has a hole in it
# and nothing says whether the machine was stopped, or running and starved, or
# what by: the report at the end of the leg is a single sample, taken after.
#
# Each line carries:
#   - the time, in UTC;
#   - late=<n>s, how much longer than the interval the line took to come.
#     A hole in the test output with on-time lines through it is a test or a
#     simulator that hung on a machine that was fine. A line that is itself
#     late is a machine that did not run this script either. Up to a minute
#     late is ordinary on these runners while a simulator boots, so only a
#     line more than 60 s late is marked WADDLE_HEARTBEAT_LATE; a hole has
#     lines minutes late;
#   - the load averages, the free memory percentage and the swap in use;
#   - cpu=<n>%, every process's CPU added up, where a core is 100. With the
#     load in the hundreds, a sum near the machine's cores is a machine
#     busy with its own work; a sum far under them is a machine that was
#     not given the time;
#   - the eight busiest processes by CPU. Eight, because in the first hole
#     this recorded (job 155992610915) the top four were all simulator
#     daemons at 35 to 65% and the test host was not among them, which
#     leaves open whether it was getting a little of a core or none.
#
# This is a measurement, not a guard. It never fails: a figure it could not
# read is printed as `unread`, never as zero. It calls no `simctl`, which
# waits for a simulator that is booting
# (docs/learnings/a-first-boot-blocks-every-coresimulator-client.md).
#
# It does not outlive a lost runner's log: when GitHub drops the log, these
# lines go with it. One lost leg of six kept its log (155894118450).
#
# Usage: Scripts/runner-heartbeat.sh [<interval-seconds>]      (default 30)
# Environment (for the suite): RUNNER_HEARTBEAT_BEATS, stop after that many
# lines; unset, it runs until it is killed.
set -euo pipefail

INTERVAL="${1:-30}"
case "$INTERVAL" in
    # 0* refuses 0 and a leading zero: bash reads 08 as bad octal and 00 as
    # no pause at all.
    ''|*[!0-9]*|0*) echo "usage: $0 [<interval-seconds>]" >&2; exit 2 ;;
esac
[ $# -le 1 ] || { echo "usage: $0 [<interval-seconds>]" >&2; exit 2; }
BEATS="${RUNNER_HEARTBEAT_BEATS:-}"

# Killed while asleep, it takes its sleep with it and leaves nothing behind.
sleeper=""
trap 'if [ -n "$sleeper" ]; then kill "$sleeper" 2>/dev/null; fi; exit 0' TERM INT

beat() { # <late-seconds>
    local late="$1" now stamp load free swap busiest mark=""
    if now="$(date -u +%s)" && stamp="$(date -u -r "$now" '+%Y-%m-%dT%H:%M:%SZ')"; then :; else stamp=unread; fi
    if load="$(sysctl -n vm.loadavg 2>/dev/null)" && [ -n "$load" ]; then
        load="$(printf '%s' "$load" | tr -d '{}' | awk '{ print $1 "," $2 "," $3 }')"
    else
        load=unread
    fi
    if free="$(sysctl -n kern.memorystatus_level 2>/dev/null)" && [ -n "$free" ]; then
        free="$free%"
    else
        free=unread
    fi
    if swap="$(sysctl -n vm.swapusage 2>/dev/null)" && [ -n "$swap" ]; then
        swap="$(printf '%s' "$swap" | awk '{ for (i = 1; i < NF; i++) if ($i == "used") print $(i + 2) }')"
        [ -n "$swap" ] || swap=unread
    else
        swap=unread
    fi
    # Names only, by CPU. sort and awk read everything ps wrote, so nothing
    # here closes a pipe early.
    if busiest="$(ps -axo pcpu=,comm= 2>/dev/null)" && [ -n "$busiest" ]; then
        busiest="$(printf '%s\n' "$busiest" | sort -rn | awk '
            { total += $1 }
            NR <= 8 { cpu = $1; $1 = ""; sub(/^ +/, ""); n = split($0, parts, "/")
                      out = out (NR > 1 ? ", " : "") parts[n] " " cpu "%" }
            END { printf "cpu=%.0f%% busiest: %s\n", total, out }')"
    else
        busiest="cpu=unread busiest: unread"
    fi
    if [ "$late" -gt 60 ]; then mark=" WADDLE_HEARTBEAT_LATE"; fi
    echo "WADDLE_HEARTBEAT $stamp late=${late}s load=$load free=$free swapused=$swap $busiest$mark"
}

count=0
last=""
while :; do
    late=0
    if now="$(date -u +%s)"; then
        if [ -n "$last" ]; then
            late=$((now - last - INTERVAL))
            if [ "$late" -lt 0 ]; then late=0; fi
        fi
        last="$now"
    fi
    beat "$late"
    count=$((count + 1))
    if [ -n "$BEATS" ] && [ "$count" -ge "$BEATS" ]; then exit 0; fi
    sleep "$INTERVAL" &
    sleeper=$!
    wait "$sleeper" || true
    sleeper=""
done
