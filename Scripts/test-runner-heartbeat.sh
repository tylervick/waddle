#!/bin/bash
# Tests for Scripts/runner-heartbeat.sh.
#
# Fully HERMETIC: `date`, `sleep`, `sysctl` and `ps` are stubs on PATH. The
# clock is a list of epoch seconds the `date` stub hands out one at a time, so
# a late line is a jump in that list and nothing here really sleeps or reads
# this machine's load. (The `date` stub formats a given epoch with the real
# /bin/date, which reads no clock to do it.)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/Scripts/runner-heartbeat.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; [ ! -f "$TMP/out" ] || sed 's/^/    /' "$TMP/out" >&2; exit 1; }
pass() { echo "ok - $1"; }

mkdir -p "$TMP/bin"

# Strict stubs: anything but the calls the script makes is a loud failure.
cat > "$TMP/bin/date" <<'STUB'
#!/bin/bash
if [ "$*" = "-u +%s" ]; then
    # The first line of the clock file, which is then dropped. When one line
    # is left it is handed out again and again.
    line="$(/usr/bin/head -n 1 "$STUB_DIR/clock")"
    if [ "$(/usr/bin/wc -l < "$STUB_DIR/clock")" -gt 1 ]; then
        /usr/bin/tail -n +2 "$STUB_DIR/clock" > "$STUB_DIR/clock.next"
        /bin/mv "$STUB_DIR/clock.next" "$STUB_DIR/clock"
    fi
    echo "$line"
    exit 0
fi
if [ "$1" = -u ] && [ "$2" = -r ] && [ $# -eq 4 ]; then exec /bin/date -u -r "$3" "$4"; fi
echo "stub date: unhandled args: $*" >&2; exit 64
STUB
cat > "$TMP/bin/sleep" <<'STUB'
#!/bin/bash
echo "$*" >> "$STUB_DIR/sleeps"
STUB
cat > "$TMP/bin/sysctl" <<'STUB'
#!/bin/bash
[ -z "${STUB_FAIL:-}" ] || { echo "sysctl: unknown oid" >&2; exit 1; }
case "$*" in
    "-n vm.loadavg") echo "{ 526.83 635.97 699.23 }" ;;
    "-n kern.memorystatus_level") echo "56" ;;
    "-n vm.swapusage") echo "total = 1024.00M  used = 29.06M  free = 994.94M  (encrypted)" ;;
    *) echo "stub sysctl: unhandled args: $*" >&2; exit 64 ;;
esac
STUB
cat > "$TMP/bin/ps" <<'STUB'
#!/bin/bash
[ -z "${STUB_FAIL:-}" ] || { echo "ps: failed" >&2; exit 1; }
[ "$*" = "-axo pcpu=,comm=" ] || { echo "stub ps: unhandled args: $*" >&2; exit 64; }
cat <<'PS'
  0.0 /usr/libexec/logd
100.0 /Users/runner/Library/Developer/Xcode/DerivedData/Waddle/Build/Products/Debug-iphonesimulator/Waddle.app/Waddle
 12.5 /Applications/Xcode_27.1.app/Contents/Developer/usr/bin/xcodebuild
 36.8 /Users/runner/actions-runner/bin/Runner.Worker
  3.3 (mlhostd)
  9.0 /System/Library/CoreServices/ReportCrash Service
 61.0 /Library/Developer/CoreSimulator/Volumes/iOS_24A434/usr/libexec/geod
 40.5 /Library/Developer/CoreSimulator/Volumes/iOS_24A434/usr/libexec/chronod
  0.1 /usr/sbin/cfprefsd
  0.2 /usr/libexec/trustd
PS
STUB
chmod +x "$TMP/bin/date" "$TMP/bin/sleep" "$TMP/bin/sysctl" "$TMP/bin/ps"

run() { # <beats> <clock lines...> -- [args...]; output in $TMP/out, status in $status
    local beats="$1"; shift
    : > "$TMP/clock"; : > "$TMP/sleeps"
    while [ $# -gt 0 ] && [ "$1" != -- ]; do echo "$1" >> "$TMP/clock"; shift; done
    [ $# -eq 0 ] || shift
    status=0
    env PATH="$TMP/bin:/usr/bin:/bin" STUB_DIR="$TMP" STUB_FAIL="${STUB_FAIL:-}" \
        RUNNER_HEARTBEAT_BEATS="$beats" "$SCRIPT" "$@" > "$TMP/out" 2>&1 || status=$?
}

# 1. Lines that come on time. Each beat reads the clock twice (once for the
#    lateness, once for its stamp). The line must carry the time in UTC, the
#    three load averages, the free percentage, the swap in use, the CPU of all ten
#    processes added up and the eight
#    busiest of them by CPU, busiest first, by name and not by path
#    -- a name with a space in it whole, and a name ps gives
#    with no path ("(mlhostd)") without a space in front of it. A beat 31 s after the last, on a 30 s
#    interval, is one second late and is not marked.
T=1797534166
run 2 "$T" "$T" "$((T + 31))" "$((T + 31))" -- 30
[ "$status" -eq 0 ] || fail "1: exited $status"
[ "$(grep -c '^WADDLE_HEARTBEAT ' "$TMP/out")" -eq 2 ] || fail "1: expected two lines"
first="$(sed -n 1p "$TMP/out")"
want="WADDLE_HEARTBEAT $(/bin/date -u -r "$T" '+%Y-%m-%dT%H:%M:%SZ') late=0s load=526.83,635.97,699.23 free=56% swapused=29.06M cpu=263% busiest: Waddle 100.0%, geod 61.0%, chronod 40.5%, Runner.Worker 36.8%, xcodebuild 12.5%, ReportCrash Service 9.0%, (mlhostd) 3.3%, trustd 0.2%"
[ "$first" = "$want" ] || fail "1: the first line was not \"$want\""
sed -n 2p "$TMP/out" | grep -q ' late=1s ' || fail "1: the second line did not say late=1s"
! grep -q WADDLE_HEARTBEAT_LATE "$TMP/out" || fail "1: an on-time line was marked late"
[ "$(cat "$TMP/sleeps")" = 30 ] || fail "1: it did not sleep the interval once between two lines"
pass "on-time lines carry the time, load, memory, swap and the busiest eight"

# 2. The machine did not run the script for 57 minutes (the hole in job
#    154015413894): the next line says how late it is and carries the marker,
#    and the one after it is on time again and does not.
run 3 "$T" "$T" "$((T + 30 + 3420))" "$((T + 30 + 3420))" "$((T + 60 + 3420))" -- 30
[ "$status" -eq 0 ] || fail "2: exited $status"
sed -n 2p "$TMP/out" | grep -q ' late=3420s .* WADDLE_HEARTBEAT_LATE$' || fail "2: the late line was not marked late=3420s"
sed -n 3p "$TMP/out" | grep -q ' late=0s ' || fail "2: the line after the late one was not on time"
[ "$(grep -c WADDLE_HEARTBEAT_LATE "$TMP/out")" -eq 1 ] || fail "2: expected one late marker"
pass "a line that came late says by how much and is marked"

# 2b. Where the marker starts. Up to a minute late is ordinary while a
#     simulator boots (55 s on a leg with no hole, job 155992610926), so a
#     line late by the interval, or by exactly 60 s, is not marked, and one
#     61 s late is.
run 4 "$T" "$T" "$((T + 60))" "$((T + 60))" "$((T + 150))" "$((T + 150))" "$((T + 241))" "$((T + 241))" -- 30
[ "$status" -eq 0 ] || fail "2b: exited $status"
sed -n 2p "$TMP/out" | grep -q ' late=30s .*[^E]$' || fail "2b: a line late by the interval was marked, or not late=30s"
sed -n 3p "$TMP/out" | grep -q ' late=60s .*[^E]$' || fail "2b: a line 60 s late was marked, or not late=60s"
sed -n 4p "$TMP/out" | grep -q ' late=61s .* WADDLE_HEARTBEAT_LATE$' || fail "2b: a line 61 s late was not marked"
pass "the marker starts past a minute, not at the interval"

# 3. A figure that cannot be read is `unread`, not zero and not the end of
#    the heartbeat: a measurement that dies on a busy machine is no use on it.
STUB_FAIL=1 run 2 "$T" "$T" "$((T + 30))" "$((T + 30))" -- 30
[ "$status" -eq 0 ] || fail "3: exited $status"
[ "$(grep -c ' load=unread free=unread swapused=unread cpu=unread busiest: unread$' "$TMP/out")" -eq 2 ] \
    || fail "3: unreadable figures were not printed as unread on both lines"
pass "unreadable figures are printed as unread and the lines keep coming"

# 4. The interval defaults to 30 s, and anything but a positive whole number
#    of seconds is a usage error, not a tight loop.
run 2 "$T" "$T" "$((T + 30))" "$((T + 30))" --
[ "$status" -eq 0 ] && [ "$(cat "$TMP/sleeps")" = 30 ] || fail "4: the default interval was not 30 s"
for bad in 0 00 08 -5 1.5 soon; do
    run 1 "$T" -- "$bad"
    [ "$status" -eq 2 ] || fail "4: interval \"$bad\" exited $status, not 2"
    ! grep -q WADDLE_HEARTBEAT "$TMP/out" || fail "4: interval \"$bad\" printed a line"
done
pass "the interval defaults to 30 s and a bad one is refused"

# 5. Killed while it sleeps, as the test step does when xcodebuild ends: it
#    exits 0 and takes its sleep with it. The real sleep, here only.
mkdir -p "$TMP/real"
cp "$TMP/bin/date" "$TMP/bin/sysctl" "$TMP/bin/ps" "$TMP/real/"
echo "$T" > "$TMP/clock"
env PATH="$TMP/real:/usr/bin:/bin" STUB_DIR="$TMP" "$SCRIPT" 300 > "$TMP/out" 2>&1 &
pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if grep -q WADDLE_HEARTBEAT "$TMP/out" && pgrep -P "$pid" -x sleep > /dev/null; then break; fi
    /bin/sleep 0.5
done
child="$(pgrep -P "$pid" -x sleep || true)"
[ -n "$child" ] || fail "5: the heartbeat never reached its sleep"
kill "$pid"
status=0; wait "$pid" || status=$?
[ "$status" -eq 0 ] || fail "5: killed, it exited $status"
# The sleep is signalled, not waited for, so it is given ten seconds to go:
# on a busy runner it was still there the instant after (the first run of
# this suite in CI). Left alone it would last 300.
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if ! kill -0 "$child" 2>/dev/null; then break; fi
    /bin/sleep 0.5
done
! kill -0 "$child" 2>/dev/null || fail "5: its sleep outlived it"
pass "killed in its sleep, it exits 0 and leaves no sleep behind"

echo "All runner-heartbeat tests passed."
