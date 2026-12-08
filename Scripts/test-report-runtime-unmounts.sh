#!/bin/bash
# Tests for Scripts/report-runtime-unmounts.sh.
#
# Fully HERMETIC: `log` is a stub on PATH that prints the daemon's lines from
# a fixture, and the crash reports are fixtures in a temp directory, shaped
# like the ones in run 48075415139's iPad result bundle. Nothing here reads
# the host's unified log or its real crash reports.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/Scripts/report-runtime-unmounts.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

epoch() { date -j -u -f '%Y-%m-%d %H:%M:%S' "$1" +%s; }
START="$(epoch '2026-12-08 14:45:29')"
END="$(epoch '2026-12-08 15:13:33')"

# A directory with a space in it, as the result bundle's diagnostics have:
# the report directories must not be split on spaces.
REPORTS="$TMP/iPad Pro 13-inch/DiagnosticReports"
mkdir -p "$REPORTS" "$TMP/bin"
LOG="$TMP/simdiskimaged.txt"

# Strict: anything but `log show` is a loud failure. It records its arguments
# and, like the real one, prints a header line before the events. It does not
# filter by time, so the script's own window is what case 1 tests.
cat > "$TMP/bin/log" <<'STUB'
#!/bin/bash
[ "${1:-}" = show ] || { echo "stub log: unhandled args: $*" >&2; exit 64; }
printf '%s\n' "$@" > "$STUB_DIR/log-args"
if [ -n "${STUB_LOG_FAIL:-}" ]; then echo "log: Could not open the log store" >&2; exit 1; fi
echo "Timestamp               Ty Process[PID:TID]"
cat "$STUB_LOG"
STUB
chmod +x "$TMP/bin/log"

cat > "$LOG" <<'LINES'
2026-12-08 14:33:36.172 I  simdiskimaged[412:1a2b] Unmounting /Library/Developer/CoreSimulator/Volumes/iOS_24B91016s, attempt=0, force=false
2026-12-08 14:45:56.649 I  simdiskimaged[412:1a2b] Unmounting /Library/Developer/CoreSimulator/Volumes/iOS_24B91016s, attempt=0, force=false
2026-12-08 14:46:00.668 I  simdiskimaged[412:1a2b] Unmounting /Library/Developer/CoreSimulator/Volumes/iOS_24B91016s, attempt=2, force=true
2026-12-08 14:46:27.187 I  simdiskimaged[412:1a2b] Unmounting /Library/Developer/CoreSimulator/Cryptex/Images/mnt/9B897F8E, attempt=0, force=false
LINES

crash_report() { # <file> <captureTime>
    cat > "$1" <<REPORT
{"app_name":"SimLaunchHost.arm64","bug_type":"309","name":"SimLaunchHost.arm64"}
{
  "captureTime" : "$2",
  "exception" : {"codes":"0x000000000000000a","type":"EXC_BAD_ACCESS","signal":"SIGBUS","subtype":"KERN_MEMORY_ERROR at 0x000000010527c000"},
  "ktriageinfo" : "VM - (arg = 0x0) Object has no pager because the backing vnode was force unmounted\n",
  "procName" : "SimLaunchHost.arm64"
}
REPORT
}

run() { # <report dirs> [args...]; output in $TMP/out, status in $status
    local dirs="$1"; shift
    status=0
    env PATH="$TMP/bin:/usr/bin:/bin" STUB_DIR="$TMP" STUB_LOG="$LOG" STUB_LOG_FAIL="${STUB_LOG_FAIL:-}" \
        RUNTIME_UNMOUNT_REPORT_DIRS="$dirs" "$SCRIPT" "$@" > "$TMP/out" 2>&1 || status=$?
}

# 1. The incident itself: the forced unmount and the SimLaunchHost crash both
#    land in the test step's window. The marker and the warning must appear,
#    the crash's signal and kernel reason must be printed, the login-time
#    unmount before the window and a staging unmount outside Volumes must not
#    be counted, and log show must be asked for the window in UTC.
crash_report "$REPORTS/SimLaunchHost.arm64-2026-12-08-144615.000.ips" "2026-12-08 14:46:09.1792 +0000"
run "$REPORTS" "$START" "$END"
[ "$status" -eq 0 ] || fail "1: exit $status"
grep -q '^WADDLE_RUNTIME_UNMOUNT_IN_WINDOW unmounts=2 simlaunchhost_crashes=1$' "$TMP/out" || { cat "$TMP/out"; fail "1: no marker, or wrong counts"; }
grep -q '^::warning::.*issue 641' "$TMP/out" || fail "1: no warning annotation"
grep -q 'SIGBUS  VM - (arg = 0x0) Object has no pager because the backing vnode was force unmounted' "$TMP/out" || fail "1: crash reason not printed"
! grep -q '14:33:36' "$TMP/out" || fail "1: an unmount before the window was printed"
! grep -q 'Cryptex/Images/mnt' "$TMP/out" || fail "1: a staging unmount outside Volumes was counted"
grep -qx '2026-12-08 14:45:29+0000' "$TMP/log-args" && grep -qx '2026-12-08 15:13:33+0000' "$TMP/log-args" \
    && grep -qx UTC "$TMP/log-args" \
    || { cat "$TMP/log-args"; fail "1: log show was not asked for the window in UTC"; }
pass "1: unmount and SimLaunchHost crash in the window are named"

# 2. A crash outside the window (the login-time round, before any test ran)
#    is not this failure: no marker, and the crash is not listed.
rm -f "$REPORTS"/*.ips
crash_report "$REPORTS/SimLaunchHost.arm64-2026-12-08-143353.ips" "2026-12-08 14:33:53.0000 +0000"
run "$REPORTS" "$START" "$END"
[ "$status" -eq 0 ] || fail "2: exit $status"
! grep -q 'WADDLE_RUNTIME_UNMOUNT_IN_WINDOW' "$TMP/out" || fail "2: marker for a crash outside the window"
! grep -q '143353' "$TMP/out" || fail "2: a crash outside the window was listed"
grep -q '^no runtime unmount with a SimLaunchHost crash in the window$' "$TMP/out" || fail "2: no all-clear line"
pass "2: a crash outside the window is not counted"

# 3. Unmounts outside the window only, and no crash: both sections say
#    "(none)", not silence.
run "$REPORTS" "$(epoch '2026-12-08 15:00:00')" "$END"
grep -c '^(none)$' "$TMP/out" | grep -qx 2 || { cat "$TMP/out"; fail "3: expected two (none) sections"; }
pass "3: an empty window says (none) in both sections"

# 4. A unified log that cannot be read is reported as unread, never as no
#    unmounts, and the step still exits 0 (it is a measurement, not a guard).
crash_report "$REPORTS/SimLaunchHost.arm64-2026-12-08-144615.000.ips" "2026-12-08 14:46:09.1792 +0000"
STUB_LOG_FAIL=1 run "$REPORTS" "$START" "$END"
[ "$status" -eq 0 ] || fail "4: exit $status"
grep -q 'could not read the unified log: log: Could not open the log store; unmounts were not measured' "$TMP/out" || { cat "$TMP/out"; fail "4: unread log not reported"; }
! grep -q 'WADDLE_RUNTIME_UNMOUNT_IN_WINDOW' "$TMP/out" || fail "4: marker without a readable log"
pass "4: an unreadable log is reported as unread"

# 5. A crash report without a capture time is named, not silently dropped.
printf '{"app_name":"SimLaunchHost.arm64"}\n{ "procName" : "SimLaunchHost.arm64" }\n' > "$REPORTS/SimLaunchHost.arm64-broken.ips"
run "$REPORTS" "$START" "$END"
grep -q '(no capture time in .*SimLaunchHost.arm64-broken.ips)' "$TMP/out" || fail "5: report without capture time not named"
rm -f "$REPORTS/SimLaunchHost.arm64-broken.ips"
pass "5: a report without a capture time is named"

# 6. Several directories, one of them missing: the missing one is skipped
#    and the other is still read.
run "$TMP/nowhere:$REPORTS" "$START" "$END"
grep -q '^WADDLE_RUNTIME_UNMOUNT_IN_WINDOW' "$TMP/out" || fail "6: second directory not read"
pass "6: a missing report directory does not hide the others"

# 7. Bad arguments are a usage error, not a report.
run "$REPORTS"
[ "$status" -eq 2 ] || fail "7: no arguments gave exit $status"
run "$REPORTS" "yesterday"
[ "$status" -eq 2 ] || fail "7: a non-numeric window gave exit $status"
pass "7: bad arguments exit 2"

# 8. A crash report's time is the host's local time with its offset. On a
#    Mac at -0800, 06:46:09 is 14:46:09 UTC, inside the window; 14:46:09 is
#    22:46:09 UTC, outside it. Reading the clock time and dropping the offset
#    gets both wrong.
rm -f "$REPORTS"/*.ips
crash_report "$REPORTS/SimLaunchHost.arm64-local-in.ips" "2026-12-08 06:46:09.1792 -0800"
crash_report "$REPORTS/SimLaunchHost.arm64-local-out.ips" "2026-12-08 14:46:09.5000 -0800"
run "$REPORTS" "$START" "$END"
grep -q '^2026-12-08 14:46:09 UTC  SIGBUS .*SimLaunchHost.arm64-local-in.ips$' "$TMP/out" || { cat "$TMP/out"; fail "8: the -0800 crash inside the window was not placed in UTC"; }
! grep -q 'local-out' "$TMP/out" || fail "8: the -0800 crash outside the window was counted"
grep -q 'simlaunchhost_crashes=1$' "$TMP/out" || fail "8: wrong crash count"
pass "8: a crash time's offset is honoured"

# 9. A crash after the window's end is not counted either: the window has
#    two edges.
rm -f "$REPORTS"/*.ips
crash_report "$REPORTS/SimLaunchHost.arm64-after.ips" "2026-12-08 15:20:00.0000 +0000"
run "$REPORTS" "$START" "$END"
! grep -q 'after.ips' "$TMP/out" || fail "9: a crash after the window was counted"
! grep -q 'WADDLE_RUNTIME_UNMOUNT_IN_WINDOW' "$TMP/out" || fail "9: marker for a crash after the window"
pass "9: a crash after the window is not counted"

echo "All report-runtime-unmounts tests passed."
