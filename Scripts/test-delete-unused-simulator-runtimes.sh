#!/bin/bash
# Tests for Scripts/delete-unused-simulator-runtimes.sh.
#
# Fully HERMETIC: `xcrun` and `sudo` are stubs on PATH. The stub's runtime list
# is a state file the stub's own `runtime delete` edits, so a pass that
# deletes is seen by the next pass's list. Nothing here touches a real
# simulator runtime.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/Scripts/delete-unused-simulator-runtimes.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

IOS0=com.apple.CoreSimulator.SimRuntime.iOS-27-0
IOS1=com.apple.CoreSimulator.SimRuntime.iOS-27-1
mkdir -p "$TMP/bin"

# State: one line per image, "<id> <identifier> <build> <state>". `runtime
# delete <id>` removes the line, unless the id is listed in $STUB_DIR/busy
# (refused once, then removed from busy) or $STUB_DIR/stuck (always refused).
# An id in $STUB_DIR/reappear comes back once after its delete, as the
# daemon's next scan re-registers a duplicate.
cat > "$TMP/bin/xcrun" <<'STUB'
#!/bin/bash
S="$STUB_DIR"
if [ "$*" = "simctl runtime list -j" ]; then
    [ -z "${STUB_LIST_FAIL:-}" ] || { echo "simctl: CoreSimulator is not available" >&2; exit 1; }
    awk 'BEGIN { printf "{" } { printf "%s\"%s\": {\"runtimeIdentifier\": \"%s\", \"build\": \"%s\", \"state\": \"%s\"}", (NR > 1 ? ", " : ""), $1, $2, $3, $4 } END { print "}" }' "$S/state"
    exit 0
fi
if [ "${1:-} ${2:-} ${3:-}" = "simctl runtime delete" ] && [ $# -eq 4 ]; then
    id="$4"; echo "$id" >> "$S/deleted"
    if grep -qx "$id" "$S/stuck" 2>/dev/null; then echo "Attempting to delete image: $id (Please retry in 179s, if the image is not removed)"; exit 24; fi
    if grep -qx "$id" "$S/busy" 2>/dev/null; then
        grep -vx "$id" "$S/busy" > "$S/busy.new" || true; mv "$S/busy.new" "$S/busy"
        echo "Attempting to delete image: $id (Please retry in 179s, if the image is not removed)"; exit 24
    fi
    line="$(grep "^$id " "$S/state")"
    grep -v "^$id " "$S/state" > "$S/state.new" || true; mv "$S/state.new" "$S/state"
    if grep -qx "$id" "$S/reappear" 2>/dev/null; then
        grep -vx "$id" "$S/reappear" > "$S/reappear.new" || true; mv "$S/reappear.new" "$S/reappear"
        echo "$line" | sed "s/^$id /$id-again /" >> "$S/state"
    fi
    exit 0
fi
echo "stub xcrun: unhandled args: $*" >&2
exit 64
STUB
cat > "$TMP/bin/sudo" <<'STUB'
#!/bin/bash
echo "$*" >> "$STUB_DIR/sudo-calls"
exec "$@"
STUB
chmod +x "$TMP/bin/xcrun" "$TMP/bin/sudo"

# The runner's list in probe run 48121134549, trimmed to its shapes: the two
# kept iOS runtimes, the iPhone19-4 iOS 27.2 build whose identifier starts
# like a kept one, and the tvOS duplicate pair.
reset() {
    rm -f "$TMP"/state "$TMP"/busy "$TMP"/stuck "$TMP"/reappear "$TMP"/deleted "$TMP"/sudo-calls
    cat > "$TMP/state" <<STATE
19A53068 $IOS0 24A434 Ready
A4188E85 $IOS1 24A94425 Ready
20E62361 com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4 24B91016s Ready
4D9D7F5E com.apple.CoreSimulator.SimRuntime.tvOS-27-0 24J360 Ready
43D8391E com.apple.CoreSimulator.SimRuntime.tvOS-27-0 24J360 Unusable
STATE
}

run() { # [args...]; output in $TMP/out, status in $status
    status=0
    env PATH="$TMP/bin:/usr/bin:/bin" STUB_DIR="$TMP" STUB_LIST_FAIL="${STUB_LIST_FAIL:-}" \
        RUNTIME_DELETE_DELAY=0 RUNTIME_DELETE_DEADLINE="${DEADLINE:-60}" \
        "$SCRIPT" "$@" > "$TMP/out" 2>&1 || status=$?
}

# 1. The runner's case: every runtime but the two kept ones is deleted, the
#    kept ones never are, and the iOS 27.2 build whose identifier shares the
#    kept ones' prefix is not mistaken for one.
reset
run "$IOS0" "$IOS1"
[ "$status" -eq 0 ] || { cat "$TMP/out"; fail "1: exit $status"; }
grep -q '^only the kept runtimes are left' "$TMP/out" || { cat "$TMP/out"; fail "1: no all-clear line"; }
[ "$(cut -d' ' -f2 "$TMP/state" | sort | tr '\n' ' ')" = "$IOS0 $IOS1 " ] || { cat "$TMP/state"; fail "1: wrong runtimes left"; }
! grep -qE '19A53068|A4188E85' "$TMP/deleted" || fail "1: a kept runtime was deleted"
grep -qx 20E62361 "$TMP/deleted" || fail "1: the iPhone19-4 runtime was kept"
grep -q '^simctl runtime delete' "$TMP/sudo-calls" || grep -q '^xcrun simctl runtime delete' "$TMP/sudo-calls" || fail "1: delete not run under sudo"
pass "1: unused runtimes are deleted and the kept ones are not"

# 2. A delete refused while the daemon is busy ("Please retry in 179s") is
#    tried again on the next pass, and the script waits for it rather than
#    reporting done after the first pass.
reset
echo 4D9D7F5E > "$TMP/busy"
run "$IOS0" "$IOS1"
[ "$status" -eq 0 ] || fail "2: exit $status"
[ "$(grep -cx 4D9D7F5E "$TMP/deleted")" -eq 2 ] || fail "2: the refused delete was not retried"
! grep -q 4D9D7F5E "$TMP/state" || fail "2: the refused runtime is still there"
grep -q 'Please retry in 179s' "$TMP/out" || fail "2: the refusal was not printed"
grep -q 'after 2 deleting pass(es)' "$TMP/out" || { cat "$TMP/out"; fail "2: expected two passes"; }
pass "2: a refused delete is retried"

# 3. A duplicate the daemon registers again after its delete is deleted on
#    the next pass: the script lists again instead of trusting its deletes.
reset
echo 43D8391E > "$TMP/reappear"
run "$IOS0" "$IOS1"
[ "$status" -eq 0 ] || fail "3: exit $status"
grep -qx 43D8391E-again "$TMP/deleted" || { cat "$TMP/state"; fail "3: the re-registered duplicate was not deleted"; }
pass "3: a re-registered duplicate is deleted again"

# 4. A kept runtime that is not installed: a wrong pin. Nothing is deleted,
#    and it fails, so the pin is fixed instead of the tests' runtime going.
reset
run "$IOS0" com.apple.CoreSimulator.SimRuntime.iOS-27-9
[ "$status" -eq 1 ] || fail "4: exit $status"
[ ! -e "$TMP/deleted" ] || fail "4: something was deleted"
grep -q 'not installed, so nothing was deleted: com.apple.CoreSimulator.SimRuntime.iOS-27-9' "$TMP/out" || fail "4: missing pin not named"
pass "4: a kept runtime that is not installed deletes nothing"

# 5. A list that cannot be read fails closed: an unread list is not an empty
#    one, and nothing is deleted on its say-so.
reset
STUB_LIST_FAIL=1 run "$IOS0" "$IOS1"
[ "$status" -eq 1 ] || fail "5: exit $status"
[ ! -e "$TMP/deleted" ] || fail "5: something was deleted"
grep -q 'could not list the simulator runtimes: simctl: CoreSimulator is not available' "$TMP/out" || fail "5: the failure was not named"
pass "5: an unreadable list fails closed"

# 6. A runtime that cannot be deleted before the deadline is a warning that
#    names it, not a failure: the tests can still run. A deadline already
#    past still gets one pass, so the others are deleted.
reset
echo 4D9D7F5E > "$TMP/stuck"
DEADLINE=0 run "$IOS0" "$IOS1"
[ "$status" -eq 0 ] || fail "6: exit $status"
grep -q '^::warning::1 unused simulator runtime(s) still installed' "$TMP/out" || { cat "$TMP/out"; fail "6: no warning at the deadline"; }
grep -q '^4D9D7F5E ' "$TMP/out" || fail "6: the leftover runtime was not named"
[ "$(wc -l < "$TMP/state" | tr -d ' ')" -eq 3 ] || { cat "$TMP/state"; fail "6: the deletable ones were not deleted in the one pass"; }
pass "6: the deadline is a named warning"

# 7. No runtime to keep is a usage error: it would delete everything.
reset
run
[ "$status" -eq 2 ] || fail "7: exit $status"
[ ! -e "$TMP/deleted" ] || fail "7: something was deleted"
pass "7: no arguments deletes nothing"

echo "All delete-unused-simulator-runtimes tests passed."
