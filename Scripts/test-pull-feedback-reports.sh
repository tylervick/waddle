#!/bin/bash
# Tests for Scripts/pull-feedback-reports.sh.
#
# Fully HERMETIC: `xcrun` is a stub on a controlled PATH that plays devicectl
# from fixture files, and the reports land in a temporary folder. Nothing here
# touches a phone, a simulator, or ~/Waddle Feedback Reports.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Resolved, because the script prints the destination with symlinks resolved
# (/var is /private/var on macOS).
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# The stub reads its scenario from $STUB_DIR:
#   lock.json / lock.rc     what `device info lockState` writes and returns
#   apps-count              how many apps match the bundle id (default 1)
#   no-feedback             the Diagnostics listing has no Feedback folder
#   phone/                  the Feedback folder `copy from` copies
#   copy-fails-after-one    copy one report, then fail as a lost link would
#   copy-nests              put the folder inside --destination, not at it
# and logs every call to $STUB_DIR/calls.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/xcrun" <<'STUB'
#!/bin/bash
S="$STUB_DIR"
echo "$*" >> "$S/calls"
[ "$1" = devicectl ] || { echo "stub xcrun: unhandled args: $*" >&2; exit 64; }
json="" dest="" src=""
prev=""
for a in "$@"; do
    case "$prev" in
        --json-output) json="$a" ;;
        --destination) dest="$a" ;;
        --source) src="$a" ;;
    esac
    prev="$a"
done
[ -n "$json" ] || { echo "stub: no --json-output" >&2; exit 64; }
ok() { printf '{"info":{"outcome":"success"},"result":%s}\n' "$1" > "$json"; exit 0; }
case "$2 $3 $4" in
"device info lockState")
    if [ -f "$S/lock.json" ]; then cp "$S/lock.json" "$json"; exit "$(cat "$S/lock.rc")"; fi
    ok '{"passcodeRequired":false,"unlockedSinceBoot":true}' ;;
"device info apps")
    case " $* " in *" --bundle-id com.tylervick.waddle "*) ;; *) echo "stub: wrong bundle id: $*" >&2; exit 64 ;; esac
    if [ "$(cat "$S/apps-count" 2>/dev/null || echo 1)" = 0 ]; then ok '{"apps":[]}'; fi
    if [ -e "$S/apps-unexpected" ]; then ok '{"applications":"unexpected-shape"}'; fi
    ok '{"apps":[{"bundleIdentifier":"com.tylervick.waddle","name":"Waddle"}]}' ;;
"device info files")
    case " $* " in *" --subdirectory Library/Application Support/Diagnostics "*) ;; *) echo "stub: wrong subdirectory: $*" >&2; exit 64 ;; esac
    if [ -e "$S/no-feedback" ]; then
        ok '{"files":[{"name":"breadcrumbs.log"},{"name":"Metrics/"}]}'
    fi
    ok '{"files":[{"name":"breadcrumbs.log"},{"name":"Feedback/"},{"name":"Metrics/"}]}' ;;
"device copy from")
    [ "$src" = "Library/Application Support/Diagnostics/Feedback" ] || { echo "stub: wrong source: $src" >&2; exit 64; }
    [ -n "$dest" ] || { echo "stub: no destination" >&2; exit 64; }
    if [ -e "$S/copy-nests" ]; then mkdir -p "$dest"; dest="$dest/Feedback"; fi
    mkdir -p "$dest"
    if [ -e "$S/copy-fails-after-one" ]; then
        first="$(ls "$S/phone" | head -n 1)"
        cp -R "$S/phone/$first" "$dest/"
        echo "ERROR: The connection to the device was lost." >&2
        printf '{"error":{"code":4,"userInfo":{"NSLocalizedDescription":{"string":"The connection to the device was lost."}}},"info":{"outcome":"failed"}}\n' > "$json"
        exit 1
    fi
    cp -R "$S/phone/." "$dest/"
    ok '{}' ;;
esac
echo "stub xcrun: unhandled args: $*" >&2
exit 64
STUB
chmod +x "$TMP/bin/xcrun"

# A report folder as FeedbackReportStore writes it.
make_report() { # phone-dir id note screen-json [created]
    mkdir -p "$1/$2"
    printf '%s' "PNG" > "$1/$2/screenshot.png"
    cat > "$1/$2/report.json" <<EOF
{
  "build" : { "appVersion" : "1.3", "branch" : "main", "builtAt" : "x", "commit" : "abc", "device" : "iPhone Duo", "iosVersion" : "27.1" },
  "createdAt" : "${5:-2026-12-14T19:03:07.250Z}",
  "note" : $3,
  "schema" : 1,
  "screen" : $4,
  "touch" : { "controlHints" : true, "layoutDiameters" : {}, "layoutOffsets" : {}, "scheme" : "classic", "tuning" : { "moveSensitivity" : 1, "stickDeadZone" : 0.1, "turnSpeed" : 1 }, "weaponSelector" : "wheel" },
  "window" : { "orientation" : "landscapeLeft", "safeArea" : { "bottom" : 0, "left" : 0, "right" : 0, "top" : 0 }, "size" : { "height" : 1398, "width" : 2034 } }
}
EOF
}

# Fresh scenario directory and pull folder for each case.
N=0
setup() {
    N=$((N + 1))
    S="$TMP/case$N"; OUTDIR="$TMP/pulled$N"
    mkdir -p "$S/phone"
}
run() { # args...
    set +e
    OUT="$(env PATH="$TMP/bin:/usr/bin:/bin" STUB_DIR="$S" HOME="$TMP/home" \
        WADDLE_FEEDBACK_PULL_DIR="${PULL_DIR:-$OUTDIR}" \
        "$ROOT/Scripts/pull-feedback-reports.sh" "$@" 2>&1)"
    RC=$?
    set -e
}
# Every call is a read: the script must never install, launch, remove or
# copy anything to the phone.
only_reads() {
    if grep -vE '^devicectl device (info (lockState|apps|files)|copy from) ' "$S/calls"; then
        fail "called something other than a read: $(cat "$S/calls")"
    fi
}
pulled_folders() {
    if [ ! -d "$OUTDIR" ]; then echo 0; return; fi
    find "$OUTDIR" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' '
}

SESSION='{ "gameState" : "level", "kind" : "session", "session" : "DOOM2" }'
LAUNCHER='{ "kind" : "launcher" }'

# 1. Two reports: both copied intact into one dated folder, newest first, each
#    with its folder, time, screen and the note's FIRST line only. A hidden
#    `.staging-` folder is a save in progress and is not a report.
setup
make_report "$S/phone" 20261214T190307Z-3fa9 '"Fire button sticks\nafter a turn"' "$SESSION"
make_report "$S/phone" 20261215T081500Z-00b1 '""' "$LAUNCHER" 2026-12-15T08:15:00.000Z
mkdir "$S/phone/.staging-20261215T090000Z-aaaa"
run "iPhone Duo"
[ "$RC" = 0 ] || fail "two reports: exit $RC: $OUT"
echo "$OUT" | grep -q "^Pulled 2 report(s) from 'iPhone Duo' to $OUTDIR/" || fail "two reports: no header: $OUT"
[ "$(pulled_folders)" = 1 ] || fail "two reports: expected one dated folder, got: $(ls -A "$OUTDIR")"
DEST="$OUTDIR/$(ls "$OUTDIR")"
[ -f "$DEST/20261214T190307Z-3fa9/screenshot.png" ] && [ -f "$DEST/20261215T081500Z-00b1/report.json" ] \
    || fail "two reports: the folders did not arrive intact: $(find "$DEST")"
lines="$(echo "$OUT" | grep '^2026')"
[ "$(echo "$lines" | sed -n 1p)" = "20261215T081500Z-00b1  2026-12-15T08:15:00.000Z  launcher  (no note)" ] \
    || fail "two reports: newest line wrong: $lines"
[ "$(echo "$lines" | sed -n 2p)" = "20261214T190307Z-3fa9  2026-12-14T19:03:07.250Z  session DOOM2  Fire button sticks" ] \
    || fail "two reports: older line wrong: $lines"
[ "$(echo "$lines" | wc -l | tr -d ' ')" = 2 ] || fail "two reports: listed more than the reports: $lines"
echo "$OUT" | grep -q "after a turn" && fail "two reports: printed more than the note's first line: $OUT"
only_reads
pass "two reports are copied and summarised, newest first"

# 1b. devicectl may put the copied folder inside --destination rather than at
#     it (its help does not say); either way the reports are found.
setup
make_report "$S/phone" 20261214T190307Z-3fa9 '"nested"' "$LAUNCHER"
touch "$S/copy-nests"
run "iPhone Duo"
[ "$RC" = 0 ] || fail "nested copy: exit $RC: $OUT"
echo "$OUT" | grep -q "^20261214T190307Z-3fa9  .*  launcher  nested$" || fail "nested copy: not summarised: $OUT"
pass "a copy nested one level inside the destination is still found"

# 2. An empty Feedback folder: says so, succeeds, and leaves no dated folder
#    that looks like a pull.
setup
run "iPhone Duo"
[ "$RC" = 0 ] || fail "empty: exit $RC: $OUT"
echo "$OUT" | grep -q "Feedback folder on 'iPhone Duo' is empty" || fail "empty: wrong message: $OUT"
[ "$(pulled_folders)" = 0 ] || fail "empty: left something behind: $(ls -A "$OUTDIR")"
echo "$OUT" | grep -q "^Pulled" && fail "empty: printed a summary: $OUT"
only_reads
pass "an empty Feedback folder says so and succeeds"

# 2b. No Feedback folder at all: no report was ever saved. Said, and not
#     confused with an empty one; nothing is copied.
setup
touch "$S/no-feedback"
run "iPhone Duo"
[ "$RC" = 0 ] || fail "missing folder: exit $RC: $OUT"
echo "$OUT" | grep -q "has no Feedback folder" || fail "missing folder: wrong message: $OUT"
grep -q "copy from" "$S/calls" && fail "missing folder: copied anyway"
pass "a missing Feedback folder says so and copies nothing"

# 2c. The app is not installed: said, nothing else is asked of the phone.
setup
echo 0 > "$S/apps-count"
run "iPhone Duo"
[ "$RC" = 0 ] || fail "missing app: exit $RC: $OUT"
echo "$OUT" | grep -q "com.tylervick.waddle is not installed on 'iPhone Duo'" || fail "missing app: wrong message: $OUT"
grep -qE "info files|copy from" "$S/calls" && fail "missing app: went on to the files"
pass "a missing app says so"

# 2d. An app list of a shape the script does not know fails, and the message
#     carries what devicectl wrote: the file itself is gone once the script
#     has exited.
setup
touch "$S/apps-unexpected"
run "iPhone Duo"
[ "$RC" != 0 ] || fail "unexpected app list: exited 0: $OUT"
echo "$OUT" | grep -q 'has no result.apps; it wrote: .*unexpected-shape' || fail "unexpected app list: JSON not in the message: $OUT"
pass "an app list of an unknown shape fails and shows what devicectl wrote"

# 3. Unavailable devices: each says which, exits non-zero, and copies nothing.
#    The absent case is devicectl's measured error (CoreDeviceError 1000 for a
#    name it does not know); the others match on its description.
# Shaped as devicectl writes it (measured, see the learning): the error, plus
# the arguments, the command type and the device's name echoed back. Those
# carry "lockState" and whatever the phone is called, so a script that
# searched the whole file would read every failure as "locked".
device_error() { # code description [device]
    cat > "$S/lock.json" <<JSON
{
  "error" : {
    "code" : $1,
    "domain" : "com.apple.dt.CoreDeviceError",
    "userInfo" : {
      "DeviceName" : { "string" : "${3:-iPhone Duo}" },
      "NSLocalizedDescription" : { "string" : "$2" }
    }
  },
  "errorSignature" : "(com.apple.dt.CoreDeviceError $1)",
  "info" : {
    "arguments" : [ "devicectl", "device", "info", "lockState", "--device", "${3:-iPhone Duo}" ],
    "commandType" : "devicectl.device.info.lockState",
    "jsonVersion" : 5,
    "outcome" : "failed"
  }
}
JSON
    echo 1 > "$S/lock.rc"
}
check_unavailable() { # label expected-message
    [ "$RC" != 0 ] || fail "$1: exited 0: $OUT"
    echo "$OUT" | grep -q "$2" || fail "$1: message does not say which: $OUT"
    grep -q "copy from" "$S/calls" && fail "$1: copied anyway"
    [ "$(pulled_folders)" = 0 ] || fail "$1: left something behind"
    return 0
}
setup; device_error 1000 "The specified device was not found. (Name: Nope)"; run Nope
check_unavailable absent "device 'Nope' is absent"
grep -q "The specified device was not found" <<<"$OUT" || fail "absent: devicectl's own words were dropped: $OUT"
pass "an absent device says so and fails"

setup; device_error 3 "The device is not paired with this host."; run "iPhone Duo"
check_unavailable unpaired "is not paired with this Mac"
pass "an unpaired device says so and fails"

setup; device_error 4 "The device is locked and must be unlocked."; run "iPhone Duo"
check_unavailable "locked (error)" "is locked: unlock it"
pass "a device devicectl calls locked says so and fails"

setup
printf '{"info":{"outcome":"success"},"result":{"passcodeRequired":true,"unlockedSinceBoot":true}}\n' > "$S/lock.json"
echo 0 > "$S/lock.rc"
run "iPhone Duo"
check_unavailable "locked (state)" "is locked: unlock it"
pass "a device whose lock state needs the passcode says so and fails"

setup; device_error 9 "Something else went wrong."; run "iPhone Duo"
check_unavailable other "is unavailable: .*Something else went wrong"
pass "any other device failure fails closed with devicectl's words"

# 3b. Only the error's own fields classify it. A lost connection on a phone
#     whose name holds "lock" or "pair" is unavailable, not locked or
#     unpaired, although the JSON says "lockState" and the name throughout.
for name in "Lockpick" "Pair of Phones"; do
    setup; device_error 4 "The connection to the device ($name) was lost." "$name"; run "$name"
    check_unavailable "other ($name)" "device '$name' is unavailable: .*connection to the device"
done
pass "a failure is classified by the error, not by the arguments or the device's name"

# 4. devicectl fails half-way through the copy: the script fails, prints no
#    summary as if complete, and keeps neither the partial copy nor a dated
#    folder.
setup
make_report "$S/phone" 20261214T190307Z-3fa9 '"one"' "$LAUNCHER"
make_report "$S/phone" 20261215T081500Z-00b1 '"two"' "$LAUNCHER" 2026-12-15T08:15:00.000Z
touch "$S/copy-fails-after-one"
run "iPhone Duo"
[ "$RC" != 0 ] || fail "half-way: exited 0: $OUT"
echo "$OUT" | grep -q "failed part-way" || fail "half-way: did not say the copy failed: $OUT"
echo "$OUT" | grep -q "connection to the device was lost" || fail "half-way: devicectl's words dropped: $OUT"
echo "$OUT" | grep -qE "^Pulled|^2026" && fail "half-way: printed a summary: $OUT"
[ "$(pulled_folders)" = 0 ] || fail "half-way: kept a partial pull: $(ls -A "$OUTDIR")"
pass "a copy that fails half-way fails, with no summary and nothing kept"

# 5. Unreadable reports are listed as unreadable, and the rest are still
#    summarised: report.json that does not parse, one that is missing, and
#    one written by a build with a higher schema than the script knows.
setup
make_report "$S/phone" 20261214T190307Z-3fa9 '"readable"' "$SESSION"
mkdir -p "$S/phone/20261214T190400Z-dead"; printf '{"note": "cut off' > "$S/phone/20261214T190400Z-dead/report.json"
mkdir -p "$S/phone/20261214T190500Z-beef"; printf 'PNG' > "$S/phone/20261214T190500Z-beef/screenshot.png"
make_report "$S/phone" 20261214T190600Z-0002 '"later"' "$LAUNCHER"
sed -i '' 's/"schema" : 1/"schema" : 2/' "$S/phone/20261214T190600Z-0002/report.json"
run "iPhone Duo"
[ "$RC" = 0 ] || fail "unreadable: exit $RC: $OUT"
echo "$OUT" | grep -q "^Pulled 4 report(s)" || fail "unreadable: not all counted: $OUT"
echo "$OUT" | grep -q "^20261214T190400Z-dead  unreadable: report.json does not parse$" || fail "unreadable: damaged not listed: $OUT"
echo "$OUT" | grep -q "^20261214T190500Z-beef  unreadable: no report.json$" || fail "unreadable: missing not listed: $OUT"
echo "$OUT" | grep -q "^20261214T190600Z-0002  unreadable: schema 2 is newer" || fail "unreadable: newer schema not listed: $OUT"
echo "$OUT" | grep -q "^20261214T190307Z-3fa9  2026-12-14T19:03:07.250Z  session DOOM2  readable$" \
    || fail "unreadable: the readable one was not summarised: $OUT"
pass "an unreadable report.json is listed as unreadable and the rest are summarised"

# 6. Reports never go into the repository, or any git work tree: refused
#    before anything is asked of the phone or created on disk.
setup
PULL_DIR="$ROOT/feedback-pull-test-$$" run "iPhone Duo"
[ "$RC" != 0 ] || fail "in repo: exited 0: $OUT"
echo "$OUT" | grep -q "refusing to write reports inside the repository" || fail "in repo: wrong message: $OUT"
[ -e "$ROOT/feedback-pull-test-$$" ] && fail "in repo: created the folder"
[ -e "$S/calls" ] && fail "in repo: asked the phone anyway"
pass "a destination inside the repository is refused"

setup
mkdir -p "$TMP/other-repo"
git -C "$TMP/other-repo" init -q
PULL_DIR="$TMP/other-repo/reports" run "iPhone Duo"
[ "$RC" != 0 ] || fail "in work tree: exited 0: $OUT"
echo "$OUT" | grep -q "refusing to write reports inside a git work tree" || fail "in work tree: wrong message: $OUT"
[ -e "$TMP/other-repo/reports" ] && fail "in work tree: created the folder"
pass "a destination inside another git work tree is refused"

# 6b. With no WADDLE_FEEDBACK_PULL_DIR the reports go to
#     ~/Waddle Feedback Reports (HOME is a temporary folder here).
setup
make_report "$S/phone" 20261214T190307Z-3fa9 '"default"' "$LAUNCHER"
set +e
OUT="$(env -u WADDLE_FEEDBACK_PULL_DIR PATH="$TMP/bin:/usr/bin:/bin" STUB_DIR="$S" HOME="$TMP/home$N" \
    "$ROOT/Scripts/pull-feedback-reports.sh" "iPhone Duo" 2>&1)"
RC=$?
set -e
[ "$RC" = 0 ] || fail "default destination: exit $RC: $OUT"
echo "$OUT" | grep -q "^Pulled 1 report(s) from 'iPhone Duo' to $TMP/home$N/Waddle Feedback Reports/" \
    || fail "default destination: not under ~/Waddle Feedback Reports: $OUT"
ls "$TMP/home$N/Waddle Feedback Reports/"*/20261214T190307Z-3fa9/report.json >/dev/null \
    || fail "default destination: the report did not arrive there"
pass "the default destination is ~/Waddle Feedback Reports"

# 7. Usage: no device is a usage error, not a pull from whatever is plugged in.
setup
run
[ "$RC" = 2 ] || fail "usage: expected exit 2, got $RC: $OUT"
[ -e "$S/calls" ] && fail "usage: asked the phone anyway"
pass "no device argument is a usage error"

echo "All pull-feedback-reports tests passed."
