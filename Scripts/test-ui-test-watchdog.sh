#!/bin/bash
# Tests for Scripts/ui-test-watchdog.sh.
#
# HERMETIC: the command is a stand-in that behaves as xcodebuild did when it
# was interrupted on 2026-12-19: it starts a long `simctl diagnose` child and
# closes its bundle only when that has ended.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/Scripts/ui-test-watchdog.sh"
TMP="$(mktemp -d)"
cleanup() { pkill -KILL -f "$TMP/" 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT

fail() { echo "FAIL: $1" >&2; [ ! -f "$TMP/out" ] || cat "$TMP/out" >&2; exit 1; }
pass() { echo "ok - $1"; }

# polite <bundle>: the stand-in for xcodebuild.
cat > "$TMP/polite" <<'STANDIN'
#!/bin/bash
mkdir -p "$1/Staging"
stop() {
    bash -c 'exec -a "/x/simctl diagnose -l -b --timeout=600" sleep 60' &
    wait $!
    rmdir "$1/Staging"; touch "$1/Info.plist"
    exit 75
}
trap 'stop "$1"' INT
echo $$ > "$1/pid"
while :; do sleep 0.2; done
STANDIN
# deaf <bundle>: one that answers neither SIGINT nor SIGTERM.
cat > "$TMP/deaf" <<'STANDIN'
#!/bin/bash
trap '' INT TERM
mkdir -p "$1"; echo $$ > "$1/pid"
while :; do sleep 0.2; done
STANDIN
chmod +x "$TMP/polite" "$TMP/deaf"

run() { local rc=0; "$SCRIPT" "$@" > "$TMP/out" 2>&1 || rc=$?; echo "$rc"; }
in_s() { echo $(($(date +%s) + $1)); }
gone() { ! kill -0 "$(cat "$1/pid")" 2>/dev/null; }

# 1. A command that ends by itself keeps its status and its words.
[ "$(run "$(in_s 60)" -- bash -c 'exit 0')" = 0 ] || fail "a pass did not pass"
# shellcheck disable=SC2016 # expanded by the inner bash
[ "$(run "$(in_s 60)" -- bash -c 'echo "$1"; exit 65' x 'two words')" = 65 ] || fail "lost the status 65"
grep -qx 'two words' "$TMP/out" || fail "lost an argument or the output"
pass "a command that ends in time keeps its status"

# 2. The deadline: interrupted, waited for, and the bundle closed long before
# the stand-in's diagnose child would have ended by itself.
t=$(date +%s)
[ "$(UI_TEST_STOP_GRACE=20 run "$(in_s 3)" -- "$TMP/polite" "$TMP/a")" = 124 ] || fail "a stopped command must exit 124"
[ -f "$TMP/a/Info.plist" ] && [ ! -d "$TMP/a/Staging" ] || fail "the bundle was not closed"
gone "$TMP/a" || fail "the command outlived the watchdog"
[ $(($(date +%s) - t)) -lt 20 ] || fail "waited for the diagnose child"
grep -q '^::error title=UI tests stopped::' "$TMP/out" || fail "no annotation"
grep -q 'after SIGINT' "$TMP/out" || fail "did not say how it ended"
pass "at the deadline the command closes its bundle and is gone"

# 3. One that answers nothing is killed, after a bounded wait.
[ "$(UI_TEST_STOP_GRACE=2 run "$(in_s 2)" -- "$TMP/deaf" "$TMP/b")" = 124 ] || fail "a killed command must exit 124"
gone "$TMP/b" || fail "a deaf command survived"
grep -q 'only after SIGKILL' "$TMP/out" || fail "did not say it was killed"
pass "a command that ignores signals is killed"

# 4. The step's shell dies, as at a cancel: the command is stopped too.
# Under job control, or bash would start it with SIGINT ignored.
set -m
bash -c '"$1" "$2" -- "$3" "$4"; true' x "$SCRIPT" "$(in_s 120)" "$TMP/polite" "$TMP/c" > "$TMP/out" 2>&1 &
shell=$!
set +m
for _ in $(seq 50); do [ -s "$TMP/c/pid" ] && break; sleep 0.2; done
[ -s "$TMP/c/pid" ] || fail "the stand-in did not start"
kill -TERM "$shell"; wait "$shell" 2>/dev/null || true
for _ in $(seq 20); do gone "$TMP/c" && break; sleep 1; done
gone "$TMP/c" || fail "the command outlived the step's shell"
[ -f "$TMP/c/Info.plist" ] || fail "the bundle was not closed after the shell died"
pass "a dead shell takes the command with it"

# 5. No time left: not started. Bad usage: not started, and not 124.
[ "$(run "$(in_s -1)" -- touch "$TMP/started")" = 124 ] || fail "a passed deadline must exit 124"
[ "$(run soon -- touch "$TMP/started")" = 2 ] || fail "accepted a bad deadline"
[ "$(run "" -- touch "$TMP/started")" = 2 ] || fail "accepted an empty deadline"
[ "$(run "$(in_s 60)" touch "$TMP/started")" = 2 ] || fail "accepted a missing --"
[ ! -e "$TMP/started" ] || fail "started a command it should not have"
pass "no time or bad usage starts nothing"
echo "All ui-test-watchdog tests passed."
