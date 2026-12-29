#!/bin/bash
# Tests for Scripts/profile-session.sh.
#
# Fully HERMETIC, bar case 14: the script runs from a throwaway repository
# with a stub check-engine-fresh.sh and a forty-line WAD, and `xcrun` and
# `xcodebuild` are stubs on PATH that log their arguments. No device, no
# simulator, no Xcode build and no Instruments recording is touched. The
# app's data container is a folder ($TMP/phone for the phone, reached by the
# devicectl stub; $TMP/container for the simulator), and the xctrace stub
# plays the app's part: it reads woof.cfg and writes the session report.
#
# What it cannot prove is that a real xctrace accepts these command lines on
# a real phone; --simulator-plumbing-check is the nearest thing to that.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# See docs/learnings/git-fixtures-inherit-signing-config.md.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

REPO="$TMP/repo"
mkdir -p "$REPO/Scripts" "$REPO/App/Waddle.xcodeproj" "$REPO/App/Resources/GameData" "$TMP/bin"
cp "$ROOT/Scripts/profile-session.sh" "$REPO/Scripts/"
printf 'settings:\n  base:\n    DEVELOPMENT_TEAM: STUBTEAM1\n' > "$REPO/App/project.yml"
# The guard's verdict is a file the cases flip; its own suite tests the guard.
cat > "$REPO/Scripts/check-engine-fresh.sh" <<'EOF'
#!/bin/bash
if [ -f "$(dirname "$0")/../.stale" ]; then echo "error: engine sources changed" >&2; exit 1; fi
EOF
# The same for the crash report address check: it says what it was asked,
# and refuses when a case sets STUB_LIVE.
cat > "$REPO/Scripts/check-crash-report-endpoint.sh" <<'EOF'
#!/bin/bash
echo "endpoint-check $*" >> "$CALLS"
if [ -n "${STUB_LIVE:-}" ]; then
  echo "check-crash-report-endpoint: this app's WaddleCrashReportURL is \"https://live.example.test/x\"" >&2; exit 1
fi
EOF
chmod +x "$REPO/Scripts/check-engine-fresh.sh" "$REPO/Scripts/check-crash-report-endpoint.sh"
# A one-lump IWAD: a vanilla 1.9 demo on skill 4 (stored 3), MAP07, 350 tics.
python3 - "$REPO/App/Resources/GameData/freedoom2.wad" <<'PY'
import struct, sys
demo = bytes([109, 3, 1, 7, 0, 0, 0, 0, 0, 1, 0, 0, 0]) + bytes(4 * 350) + b"\x80"
with open(sys.argv[1], "wb") as f:
    f.write(struct.pack("<4sii", b"IWAD", 1, 12 + len(demo)) + demo)
    f.write(struct.pack("<ii8s", 12, len(demo), b"DEMO1"))
PY
printf 'build/\n.stale\n' > "$REPO/.gitignore"
git -C "$REPO" init -q
git -C "$REPO" add -A
git -C "$REPO" commit -q -m fixture
COMMIT="$(git -C "$REPO" rev-parse HEAD)"

PHONE=00008130-000A1B2C3D4E001E
SIM=8E5EEA92-C1E0-4ACA-BB16-90F0E675602A
device() {  # udid reality name marketing product build
  printf '{"identifier":"%s","hardwareProperties":{"udid":"%s","reality":"%s","marketingName":"%s","productType":"%s"},"deviceProperties":{"name":"%s","osVersionNumber":"27.0","osBuildUpdate":"%s"},"connectionProperties":{"tunnelState":"connected"}}' \
    "$1" "$1" "$2" "$4" "$5" "$3" "$6"
}
# The apostrophe is deliberate: it is in most real device names.
IPHONE="$(device "$PHONE" physical "Tyler's iPhone" "iPhone 15 Pro" iPhone16,1 24A335)"
SIMDEV="$(device "$SIM" simulated "iPhone 17" "iPhone 17" iPhone18,3 24A999)"
echo "{\"result\":{\"devices\":[$IPHONE,$SIMDEV]}}" > "$TMP/both.json"
echo "{\"result\":{\"devices\":[$SIMDEV]}}" > "$TMP/sim-only.json"

CALLS="$TMP/calls.log"
cat > "$TMP/bin/xcrun" <<'EOF'
#!/bin/bash
echo "xcrun $*" >> "$CALLS"
case "$1 $2 ${3:-}" in
  "devicectl list devices")
    [ -z "${STUB_DEVICECTL_FAIL:-}" ] || { echo "devicectl: CoreDevice is unavailable" >&2; exit 1; }
    cp "$STUB_DEVICES" "$5"; exit 0 ;;
  "devicectl device install"|"simctl bootstatus "*|"simctl install "*) exit 0 ;;
  "devicectl device info")
    # A listing of the phone's app container, as JSON, one entry per file.
    [ -z "${STUB_LIST_FAIL:-}" ] || { echo "devicectl: the device is locked" >&2; exit 1; }
    out=""
    while [ $# -gt 0 ]; do [ "$1" = --json-output ] && out="$2"; shift; done
    python3 - "$STUB_PHONE_FS" "$out" <<'PY'
import json, os, sys
root, out = sys.argv[1], sys.argv[2]
files = [] if os.environ.get("STUB_LIST_EMPTY") else [
    {"path": os.path.relpath(os.path.join(d, f), root), "name": f}
    for d, _, fs in os.walk(root) for f in fs]
json.dump({"info": {"outcome": "success"}, "result": {"files": files}}, open(out, "w"))
PY
    exit 0 ;;
  "devicectl device copy")
    [ -z "${STUB_COPY_FAIL:-}" ] || { echo "devicectl: the device is locked" >&2; exit 1; }
    # The phone's app data container is the folder $STUB_PHONE_FS.
    dir="$4" src="" dst=""
    while [ $# -gt 0 ]; do
      case "$1" in --source) src="$2"; shift ;; --destination) dst="$2"; shift ;; esac
      shift
    done
    if [ "$dir" = to ]; then
      case "$dst" in *"${STUB_COPY_TO_FAIL:-//none//}"*) echo "devicectl: copy failed" >&2; exit 1 ;; esac
      mkdir -p "$STUB_PHONE_FS/$(dirname "$dst")"; cp "$src" "$STUB_PHONE_FS/$dst"
    else
      case "$src" in *"${STUB_COPY_FROM_FAIL:-//none//}"*) echo "devicectl: the device is locked" >&2; exit 1 ;; esac
      [ -f "$STUB_PHONE_FS/$src" ] || { echo "devicectl: no such file" >&2; exit 1; }
      cp "$STUB_PHONE_FS/$src" "$dst"
    fi
    exit 0 ;;
  "simctl get_app_container "*)
    [ -z "${STUB_COPY_FAIL:-}" ] || { echo "simctl: no such app" >&2; exit 1; }
    mkdir -p "$STUB_CONTAINER"; echo "$STUB_CONTAINER"; exit 0 ;;
  "xctrace list templates") printf '== Standard Templates ==\nProcessor Trace\nTime Profiler\nPower Profiler\n'; exit 0 ;;
  "xctrace list instruments") printf 'Power Profiler\nTime Profiler\n'; exit 0 ;;
  "xctrace record "*)
    fs="$STUB_PHONE_FS" label=""
    while [ $# -gt 0 ]; do
      if [ "$1" = --output ] && [ -z "${STUB_NO_TRACE:-}" ]; then mkdir -p "$2"; fi
      if [ "$1" = --device ] && [ "$2" = "$STUB_SIM" ]; then fs="$STUB_CONTAINER"; fi
      case "$1 ${2:-}" in "--env WADDLE_PROFILE_RUN="*) label="${2#WADDLE_PROFILE_RUN=}" ;; esac
      shift
    done
    # The app: plays the device woof.cfg names (or $STUB_PLAYED) and writes
    # its session report, labelled with its run, unless $STUB_NO_REPORT.
    if [ -z "${STUB_NO_REPORT:-}" ]; then
      played="${STUB_PLAYED:-$(sed -n 's/^midi_player_string *"\(.*\)"$/\1/p' "$fs/Library/Application Support/woof/woof.cfg")}"
      mkdir -p "$fs/Library/Caches"
      printf '{"run": "%s", "music_state": "dev=%s|fmt=MIDI|fallback=", "music": {"underruns": 0}}\n' \
        "$label" "$played" > "$fs/Library/Caches/profile-session.json"
    fi
    # Non-zero on purpose: a target that ends itself makes xctrace do this.
    # $STUB_XCTRACE_EXIT above 128 is xctrace dying on a signal instead.
    exit "${STUB_XCTRACE_EXIT:-54}" ;;
  "xctrace export "*)
    [ -z "${STUB_EXPORT_FAIL:-}" ] || exit 1
    exit 0 ;;
esac
echo "stub xcrun: unhandled args: $*" >&2; exit 64
EOF
cat > "$TMP/bin/xcodebuild" <<'EOF'
#!/bin/bash
echo "xcodebuild $*" >> "$CALLS"
sdk=iphoneos
case "$*" in *"id=8E5EEA92"*) sdk=iphonesimulator ;; esac
app="$STUB_REPO/build/profile-session/Build/Products/Release-$sdk/Waddle.app"
mkdir -p "$app"
plutil -create xml1 "$app/Info.plist"
plutil -insert CFBundleIdentifier -string cat.milo.waddle "$app/Info.plist"
EOF
chmod +x "$TMP/bin/xcrun" "$TMP/bin/xcodebuild"

# Runs the script; leaves its status in RC and its output in $TMP/out.
run() {
  : > "$CALLS"
  rm -rf "$REPO/build"
  if [ "${REUSE_OUTPUT:-}" != 1 ]; then rm -rf "$TMP/o"; fi
  if [ "${KEEP_APP_DATA:-}" != 1 ]; then
    rm -rf "$TMP/phone" "$TMP/container"
    # A phone whose app has played a game: it has its own woof.cfg.
    if [ "${NO_PHONE_CFG:-}" != 1 ]; then
      mkdir -p "$TMP/phone/Library/Application Support/woof"
      printf 'sfx_volume                          8\nscreenblocks 10\n' \
        > "$TMP/phone/Library/Application Support/woof/woof.cfg"
    fi
  fi
  mkdir -p "$TMP/phone"
  RC=0
  env PATH="$TMP/bin:/usr/bin:/bin" CALLS="$CALLS" STUB_REPO="$REPO" \
      STUB_DEVICES="${DEVICES:-$TMP/both.json}" STUB_DEVICECTL_FAIL="${DEVICECTL_FAIL:-}" \
      STUB_NO_TRACE="${NO_TRACE:-}" STUB_EXPORT_FAIL="${EXPORT_FAIL:-}" \
      STUB_COPY_FAIL="${COPY_FAIL:-}" STUB_CONTAINER="$TMP/container" \
      STUB_PHONE_FS="$TMP/phone" STUB_SIM="$SIM" STUB_PLAYED="${PLAYED:-}" \
      STUB_NO_REPORT="${NO_REPORT:-}" STUB_COPY_TO_FAIL="${COPY_TO_FAIL:-}" \
      STUB_COPY_FROM_FAIL="${COPY_FROM_FAIL:-}" STUB_LIST_FAIL="${LIST_FAIL:-}" \
      STUB_LIST_EMPTY="${LIST_EMPTY:-}" STUB_XCTRACE_EXIT="${XCTRACE_EXIT:-}" \
      "$REPO/Scripts/profile-session.sh" --output-dir "$TMP/o" "$@" > "$TMP/out" 2>&1 || RC=$?
}
refused() {  # label, expected message; nothing may have been built or recorded
  [ "$RC" -ne 0 ] || fail "$1: exited 0"
  grep -q "$2" "$TMP/out" || { cat "$TMP/out" >&2; fail "$1: no '$2' in the output"; }
  if grep -q "^xcodebuild\|xctrace record" "$CALLS"; then fail "$1: built or recorded anyway"; fi
  pass "$1"
}
json() { python3 -c 'import json,sys
v = json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."): v = v[k]
print(v)' "$TMP/o/conditions.json" "$1"; }

# 1. A stale engine refuses before any device is even queried.
touch "$REPO/.stale"; run; rm "$REPO/.stale"
refused "a stale engine is refused" "refusing to profile a stale engine"
[ ! -s "$CALLS" ] || fail "a stale engine still reached xcrun"

# 2. One run has no spread; the issue's "at least two" is not advisory.
run --runs 1
refused "--runs 1 is refused" "no run-to-run spread"

# 3. No phone attached. Simulators are in the list and must not be picked.
DEVICES="$TMP/sim-only.json" run
refused "no physical device is refused, not swapped for a simulator" "no physical iOS device is connected"

# 4. A simulator named outright is still not a measurement.
run --device "$SIM"
refused "a simulator is refused for a real run" "is a simulated device"

# 5. A device query that fails is not an empty device list.
DEVICECTL_FAIL=1 run
refused "a failed device query fails closed" "could not list devices"

# 6. A template this Xcode lacks is refused before the build, not after it.
run --template "Processor Tracing"
refused "an unknown template is refused" "no Instruments template named"

# 7. Uncommitted changes: the recorded commit would not be what was built.
echo x > "$REPO/untracked"; run; rm "$REPO/untracked"
refused "a dirty tree is refused" "uncommitted changes"

# 8. The plumbing mode cannot be pointed at a phone and mistaken for a run.
run --simulator-plumbing-check --device "$PHONE"
refused "the plumbing check refuses a physical device" "is for a simulator"

# 9. The device run: the command lines a phone will actually be given.
run
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "happy path exited $RC"; }
build="$(grep '^xcodebuild' "$CALLS")"
for want in "-configuration Release" "-destination id=$PHONE" "-allowProvisioningUpdates" \
            'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) WADDLE_PROFILE_HARNESS'; do
  case "$build" in *"$want"*) ;; *) fail "build command lacks: $want" ;; esac
done
grep -q "devicectl device install app --device $PHONE .*Release-iphoneos/Waddle.app" "$CALLS" \
  || fail "the Release device app was not installed"
[ "$(grep -c 'xctrace record' "$CALLS")" = 2 ] || fail "expected 2 recordings by default"
grep -q "xctrace record --template Processor Trace --device $PHONE --time-limit 70s --output $TMP/o/run-2.trace .*--env WADDLE_PROFILE_GAME=Freedoom Phase 2 --env WADDLE_PROFILE_DEMO=demo1 --env WADDLE_PROFILE_MODE=playdemo --env WADDLE_PROFILE_RUN=[0-9]*T[0-9]*Z-[0-9]*-2 --launch -- cat.milo.waddle" "$CALLS" \
  || { cat "$CALLS" >&2; fail "the record command line is not the expected one"; }
pass "a device run builds Release, installs, and records twice"

# 9b. --signing development: the same Release build, signed with the Mac's
#     development identity instead of the App Store profile, and said so.
#     The unknown value goes first and the default run last, so case 10 reads
#     the conditions.json of an ordinary device run.
run --signing adhoc
refused "an unknown --signing value is refused" "signing takes .distribution."
run --signing development
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "--signing development exited $RC"; }
build="$(grep '^xcodebuild' "$CALLS")"
for want in "-configuration Release" "CODE_SIGN_STYLE=Automatic" "CODE_SIGN_IDENTITY=Apple Development" \
            "PROVISIONING_PROFILE_SPECIFIER=" "DEVELOPMENT_TEAM=STUBTEAM1" \
            "-allowProvisioningUpdates" "-allowProvisioningDeviceRegistration"; do
  case "$build" in *"$want"*) ;; *) fail "development build command lacks: $want" ;; esac
done
[ "$(json signing)" = "development" ] || fail "conditions.json signing is '$(json signing)', wanted development"
run
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "default run after --signing exited $RC"; }
case "$(grep '^xcodebuild' "$CALLS")" in *CODE_SIGN_STYLE*) fail "the default build overrides signing" ;; esac
# Registering a phone changes the developer account for a year. Only the
# development build for a phone may: the distribution build's profile lists
# no devices, and a simulator is not one. Without the flag a phone new to the
# team stops the build ("isn't registered in your developer account").
case "$(grep '^xcodebuild' "$CALLS")" in
  *allowProvisioningDeviceRegistration*) fail "the distribution build may register a device" ;;
esac
[ "$(json signing)" = "distribution" ] || fail "conditions.json signing default is '$(json signing)', wanted distribution"
pass "--signing development swaps in automatic development signing and is recorded"

# 10. Every condition the issue lists is in conditions.json, read back from
#     the device and the WAD rather than echoed from the command line.
for pair in "measurement=True" "template=Processor Trace" "configuration=Release" \
            "device.name=Tyler's iPhone" "device.model=iPhone 15 Pro" "device.reality=physical" \
            "device.os_build=24A335" "app.commit=$COMMIT" "app.dirty=False" \
            "workload.wad=freedoom2.wad" "workload.map=MAP07" "workload.skill=4" \
            "workload.tics=350" "runs_requested=2"; do
  [ "$(json "${pair%%=*}")" = "${pair#*=}" ] || fail "conditions.json ${pair%%=*} is '$(json "${pair%%=*}")', wanted '${pair#*=}'"
done
[ "$(python3 -c 'import json,sys; print([r["xctrace_exit"] for r in json.load(open(sys.argv[1]))["runs"]])' "$TMP/o/conditions.json")" = "[54, 54]" ] \
  || fail "both runs, with xctrace's exit status, should be recorded"
[ ! -e "$TMP/o/NOT-A-MEASUREMENT.txt" ] || fail "a device run was stamped as not a measurement"
pass "conditions.json records device, OS build, commit, WAD, map, template and runs"

# 11. The template and run count are flags, and what was used is what is said.
run --template "Time Profiler" --runs 3 --mode timedemo
[ "$RC" -eq 0 ] || fail "--template/--runs run exited $RC"
[ "$(grep -c 'xctrace record --template Time Profiler .*WADDLE_PROFILE_MODE=timedemo' "$CALLS")" = 3 ] \
  || fail "expected 3 Time Profiler timedemo recordings"
[ "$(json template)" = "Time Profiler" ] || fail "the template used was not recorded"
pass "--template, --runs and --mode reach xctrace and the record"

# 11b. --instrument: one instrument on the Blank template, for the Power
#      Profiler, whose template makes Xcode 27.1's xctrace crash as it saves
#      (issue #612). xctrace must be given --instrument and no --template, and
#      conditions.json must say which it was: a trace recorded this way holds
#      different tables from the template's.
run --instrument "Power Profiler" --template "Time Profiler"
refused "--instrument with --template is refused" "cannot be combined with --template"
run --instrument "Battery Wizard"
refused "an unknown instrument is refused" "no instrument named"
run --instrument "Power Profiler"
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "--instrument run exited $RC"; }
[ "$(grep -c "xctrace record --instrument Power Profiler --device $PHONE " "$CALLS")" = 2 ] \
  || { cat "$CALLS" >&2; fail "expected 2 recordings of the Power Profiler instrument"; }
if grep -q "xctrace record .*--template" "$CALLS"; then fail "an --instrument recording also named a template"; fi
[ "$(json instrument)" = "Power Profiler" ] || fail "the instrument used was not recorded"
[ "$(json template)" = "Blank" ] || fail "an --instrument run's template is '$(json template)', wanted Blank"
run --template "Time Profiler"
[ "$(json instrument)" = "None" ] || fail "a template run names an instrument: '$(json instrument)'"
pass "--instrument records one instrument on the Blank template and says so"

# 11c. xctrace dying on a signal leaves a .trace folder that cannot be
#      opened. Both battery runs of issue #612 were first recorded as done
#      that way (exit 133, SIGTRAP), so such a run is refused by name.
XCTRACE_EXIT=133 run --template "Power Profiler"
[ "$RC" -ne 0 ] && grep -q "run 1: xctrace itself died (signal 5)" "$TMP/out" \
  || { cat "$TMP/out" >&2; fail "a recording xctrace crashed on was accepted"; }
[ "$(grep -c 'xctrace record' "$CALLS")" = 1 ] || fail "recording went on after xctrace crashed"
pass "a recording xctrace crashed on is refused"

# 12. A recording that leaves no trace fails the run instead of being counted.
NO_TRACE=1 run
[ "$RC" -ne 0 ] && grep -q "left no trace" "$TMP/out" || fail "a missing trace was not an error"
pass "a run with no trace fails"

# 12b. A reused directory must not make a failed recording look successful.
seed_stale_output() {
  for n in 1 2; do
    mkdir -p "$TMP/o/run-$n.trace"
    touch "$TMP/o/run-$n.trace/stale"
    echo stale > "$TMP/o/run-$n.toc.xml"
  done
}
seed_stale_output
REUSE_OUTPUT=1 NO_TRACE=1 run
[ "$RC" -ne 0 ] && grep -q "run 1 left no trace" "$TMP/out" \
  || fail "a stale trace masked a failed recording"
[ ! -e "$TMP/o/run-1.trace" ] && [ ! -e "$TMP/o/run-1.toc.xml" ] \
  || fail "failed recording left stale output"
pass "a stale trace cannot satisfy a new recording"

# 12c. Every run clears its old trace and TOC, even if TOC export fails.
seed_stale_output
REUSE_OUTPUT=1 EXPORT_FAIL=1 run
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "reused output run exited $RC"; }
for n in 1 2; do
  [ -d "$TMP/o/run-$n.trace" ] && [ ! -e "$TMP/o/run-$n.trace/stale" ] \
    || fail "run $n did not replace its stale trace"
  [ ! -e "$TMP/o/run-$n.toc.xml" ] || fail "run $n left a stale table of contents"
done
pass "each recording replaces stale output, including when TOC export fails"

# 13. Plumbing mode: same pipeline, simulator build, stamped three ways.
run --simulator-plumbing-check --device "$SIM"
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "plumbing run exited $RC"; }
[ "$(json measurement)" = False ] || fail "plumbing output claims to be a measurement"
grep -q "NOT A MEASUREMENT" "$TMP/o/NOT-A-MEASUREMENT.txt" || fail "no NOT-A-MEASUREMENT.txt"
grep -q "NOT A MEASUREMENT" "$TMP/out" || fail "plumbing run did not say so on stdout"
grep -q "simctl install $SIM .*Release-iphonesimulator/Waddle.app" "$CALLS" || fail "no simulator install"
grep -q "xctrace record --template Time Profiler --device $SIM" "$CALLS" || fail "plumbing did not default to Time Profiler"
if grep -q "allowProvisioningUpdates" "$CALLS"; then fail "plumbing build asked for provisioning"; fi
cmp -s "$REPO/App/Resources/GameData/freedoom2.wad" "$TMP/container/Documents/freedoom2.wad" \
  || fail "plumbing did not put the IWAD in the simulator app's Documents"
pass "the plumbing check runs the pipeline on a simulator and says it is not a measurement"

# 13a. A simulator is not a device the developer account can hold: a
#      development-signed plumbing run must never ask to register one.
run --simulator-plumbing-check --device "$SIM" --signing development
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "development-signed plumbing run exited $RC"; }
if grep -q "allowProvisioningDeviceRegistration" "$CALLS"; then
  fail "a simulator build asked to register a device"
fi
pass "a development-signed simulator build never asks to register a device"

# 13b. The app bundles no game (#505): a run that could not hand the app
#      its IWAD records nothing.
COPY_FAIL=1 run
grep -q "devicectl device copy to --device $PHONE --domain-type appDataContainer --domain-identifier cat.milo.waddle --source $REPO/App/Resources/GameData/freedoom2.wad --destination Documents/freedoom2.wad" "$CALLS" \
  || fail "the phone was not handed the IWAD in the app's Documents"
[ "$RC" -ne 0 ] || fail "a failed IWAD copy to the phone was not refused"
if grep -q "xctrace record" "$CALLS"; then fail "recorded although the phone has no IWAD"; fi
COPY_FAIL=1 run --simulator-plumbing-check --device "$SIM"
[ "$RC" -ne 0 ] || fail "a failed IWAD copy to the simulator was not refused"
if grep -q "xctrace record" "$CALLS"; then fail "recorded although the simulator has no IWAD"; fi
pass "no recording without the IWAD in the app"

# 15. Music (issue #612). FluidSynth with no SoundFont plays SONiVOX, so a
#     run asking for it would be a SONiVOX trace labelled FluidSynth.
printf 'RIFF....sfbk' > "$TMP/Test GM.sf2"
printf 'not a soundfont' > "$TMP/notes.txt"
run --music fluidsynth
# Nothing built comes first: without the refusal the run would go on to
# build and record, so this case fails on the refusal, not on its wording.
if grep -q "^xcodebuild\|xctrace record" "$CALLS"; then fail "fluidsynth without a SoundFont was built or recorded"; fi
refused "fluidsynth without a SoundFont is refused" "needs --soundfont"
run --music fluidsynth --soundfont "$TMP/missing.sf2"
refused "a SoundFont that is not there is refused" "no such file"
run --music fluidsynth --soundfont "$TMP/notes.txt"
refused "a file the engine would not list is refused" "only .sf2 and .sf3"
run --music eas --soundfont "$TMP/Test GM.sf2"
refused "a SoundFont with --music eas is refused" "is for --music fluidsynth"
run --reuse-soundfont
refused "--reuse-soundfont without fluidsynth is refused" "reuse-soundfont is for --music fluidsynth"
run --music timidity
refused "an unknown --music is refused" "must be eas or fluidsynth"
run --music fluidsynth --soundfont "$TMP/Test GM.sf2" --fl-effects maybe
refused "an unknown --fl-effects is refused" "takes 'on' or 'off'"

# 16. A FluidSynth run: the SoundFont lands in the app's SoundFonts folder,
#     woof.cfg names it with the effects asked for, and conditions.json says
#     which device, which file (name, size, SHA-1) and which effects.
SF_SHA1="$(shasum -a 1 "$TMP/Test GM.sf2" | cut -d' ' -f1)"
mkdir -p "$TMP/phone/Library/Application Support/woof"
run --music fluidsynth --soundfont "$TMP/Test GM.sf2" --fl-effects on
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "a FluidSynth run exited $RC"; }
cmp -s "$TMP/Test GM.sf2" "$TMP/phone/Library/Application Support/SoundFonts/Test GM.sf2" \
  || fail "the SoundFont was not copied into the app's SoundFonts folder"
grep -q "devicectl device copy to --device $PHONE --domain-type appDataContainer --domain-identifier cat.milo.waddle --source $TMP/Test GM.sf2 --destination Library/Application Support/SoundFonts/Test GM.sf2" "$CALLS" \
  || fail "the SoundFont copy is not the expected devicectl command"
cfg="$TMP/phone/Library/Application Support/woof/woof.cfg"
grep -qx 'midi_player_string  *"FluidSynth: Test GM.sf2"' "$cfg" || fail "woof.cfg does not name the SoundFont's device"
grep -qx 'fl_reverb  *1' "$cfg" && grep -qx 'fl_chorus  *1' "$cfg" || fail "woof.cfg does not turn the effects on"
for pair in "music.device=fluidsynth" "music.midi_player_string=FluidSynth: Test GM.sf2" \
            "music.soundfont.name=Test GM.sf2" "music.soundfont.size_bytes=12" \
            "music.soundfont.sha1=$SF_SHA1" "music.soundfont.copied_this_session=True" \
            "music.fl_effects=on" "music.fl_reverb=1" "music.fl_chorus=1"; do
  [ "$(json "${pair%%=*}")" = "${pair#*=}" ] || fail "conditions.json ${pair%%=*} is '$(json "${pair%%=*}")', wanted '${pair#*=}'"
done
pass "a FluidSynth run copies the SoundFont, sets woof.cfg and records device, file and effects"

# 16b. Each run's own session report is copied beside its trace and named
#      in conditions.json, with the device it says played.
for n in 1 2; do
  [ -f "$TMP/o/run-$n.session.json" ] || fail "run $n's session report was not copied beside its trace"
done
[ "$(python3 -c 'import json,sys; print([(r["session_report"], r["music_played"]) for r in json.load(open(sys.argv[1]))["runs"]])' "$TMP/o/conditions.json")" \
  = "[('run-1.session.json', 'FluidSynth: Test GM.sf2'), ('run-2.session.json', 'FluidSynth: Test GM.sf2')]" ] \
  || fail "conditions.json does not name each run's report and the device it played"
grep -q "devicectl device copy from --device $PHONE .*--source Library/Caches/profile-session.json --destination $TMP/o/run-2.session.json" "$CALLS" \
  || fail "the report is not copied out of the phone's app"
pass "each run's session report lands beside its trace"

# 16c. The default is SONiVOX with the effects off, said as plainly.
run
[ "$RC" -eq 0 ] || fail "a default run exited $RC"
[ "$(json music.woof_cfg)" = kept ] || fail "conditions.json does not say the phone's woof.cfg was kept"
[ "$(json music.device)" = eas ] && [ "$(json music.soundfont)" = None ] && [ "$(json music.fl_effects)" = off ] \
  && [ "$(json music.midi_player_string)" = "SONiVOX EAS Wavetable" ] || fail "the default music is not recorded as SONiVOX, no SoundFont, effects off"
grep -qx 'midi_player_string  *"SONiVOX EAS Wavetable"' "$TMP/phone/Library/Application Support/woof/woof.cfg" \
  || fail "a default run does not set SONiVOX in woof.cfg"
if grep -q "SoundFonts/" "$CALLS"; then fail "a SONiVOX run copied a SoundFont"; fi
pass "a default run plays SONiVOX and records it"

# 16d. The engine's own woof.cfg is kept: only the three lines change, each
#      once, even where the file held one twice.
mkdir -p "$TMP/phone/Library/Application Support/woof"
printf 'sfx_volume                          8\nmidi_player_string                  "OPL3 Emulation: GENMIDI"\nfl_reverb 0\nscreenblocks 10\nmidi_player_string "x"\n' \
  > "$TMP/phone/Library/Application Support/woof/woof.cfg"
KEEP_APP_DATA=1 run --music fluidsynth --soundfont "$TMP/Test GM.sf2"
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "a run over an existing woof.cfg exited $RC"; }
cfg="$TMP/phone/Library/Application Support/woof/woof.cfg"
grep -qx 'sfx_volume                          8' "$cfg" && grep -qx 'screenblocks 10' "$cfg" \
  || fail "woof.cfg lost a line the run does not set"
[ "$(grep -c '^midi_player_string ' "$cfg")" = 1 ] && [ "$(grep -c '^fl_reverb ' "$cfg")" = 1 ] \
  && [ "$(grep -c '^fl_chorus ' "$cfg")" = 1 ] || fail "woof.cfg does not hold each set key exactly once"
grep -qx 'fl_reverb  *0' "$cfg" || fail "--fl-effects off (the default) did not turn reverb off"
pass "woof.cfg keeps every other line and holds each set key once"

# 17. --reuse-soundfont: the copy already in the app plays, and none is made,
#     so a run after a reboot reads it cold.
mkdir -p "$TMP/phone/Library/Application Support/SoundFonts"
echo "already on the phone" > "$TMP/phone/Library/Application Support/SoundFonts/Test GM.sf2"
KEEP_APP_DATA=1 run --music fluidsynth --soundfont "$TMP/Test GM.sf2" --reuse-soundfont
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "a --reuse-soundfont run exited $RC"; }
if grep -q -- "--source $TMP/Test GM.sf2" "$CALLS"; then fail "--reuse-soundfont copied the SoundFont"; fi
grep -qx "already on the phone" "$TMP/phone/Library/Application Support/SoundFonts/Test GM.sf2" \
  || fail "--reuse-soundfont replaced the copy on the phone"
[ "$(json music.soundfont.copied_this_session)" = False ] || fail "conditions.json does not say the SoundFont was reused"
[ "$(json music.soundfont.sha1)" = "$SF_SHA1" ] || fail "a reused SoundFont is not identified by the file named"
pass "--reuse-soundfont does not copy, and says so"

# 17b. On a simulator, whose container is readable, there must be a copy to
#      reuse; once there is, it is left alone.
run --simulator-plumbing-check --device "$SIM" --music fluidsynth --soundfont "$TMP/Test GM.sf2" --reuse-soundfont
[ "$RC" -ne 0 ] && grep -q "has no Test GM.sf2 to reuse" "$TMP/out" || fail "a simulator with nothing to reuse was not refused"
if grep -q "xctrace record" "$CALLS"; then fail "recorded with nothing to reuse"; fi
mkdir -p "$TMP/container/Library/Application Support/SoundFonts"
echo "already in the simulator" > "$TMP/container/Library/Application Support/SoundFonts/Test GM.sf2"
KEEP_APP_DATA=1 run --simulator-plumbing-check --device "$SIM" --music fluidsynth --soundfont "$TMP/Test GM.sf2" --reuse-soundfont
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "a simulator --reuse-soundfont run exited $RC"; }
grep -qx "already in the simulator" "$TMP/container/Library/Application Support/SoundFonts/Test GM.sf2" \
  || fail "--reuse-soundfont replaced the simulator's copy"
run --simulator-plumbing-check --device "$SIM" --music fluidsynth --soundfont "$TMP/Test GM.sf2"
cmp -s "$TMP/Test GM.sf2" "$TMP/container/Library/Application Support/SoundFonts/Test GM.sf2" \
  || fail "the plumbing check did not copy the SoundFont into the simulator's app"
[ -f "$TMP/o/run-2.session.json" ] || fail "the plumbing check did not copy the simulator's report"
pass "the simulator path copies, reuses only what is there, and reads the report"

# 18. A run that played something else (a fallback to SONiVOX) is refused,
#     and conditions.json still says what happened.
PLAYED="SONiVOX EAS Wavetable" run --music fluidsynth --soundfont "$TMP/Test GM.sf2"
[ "$RC" -ne 0 ] && grep -q "run 1 played 'SONiVOX EAS Wavetable', not 'FluidSynth: Test GM.sf2'" "$TMP/out" \
  || { cat "$TMP/out" >&2; fail "a run that fell back to SONiVOX was not refused"; }
[ "$(grep -c 'xctrace record' "$CALLS")" = 1 ] || fail "kept recording after a run played the wrong device"
[ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["runs"][0]["music_played"])' "$TMP/o/conditions.json")" = "SONiVOX EAS Wavetable" ] \
  || fail "conditions.json does not record what the refused run played"
pass "a run that played other music is refused"

# 19. A report another launch left behind is not this run's: with the app
#     writing none, the stale one is not copied as if it were.
mkdir -p "$TMP/phone/Library/Caches"
echo '{"run": "20200101T000000Z-1-1", "music_state": "dev=SONiVOX EAS Wavetable|"}' > "$TMP/phone/Library/Caches/profile-session.json"
KEEP_APP_DATA=1 NO_REPORT=1 run
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "a run with no report exited $RC"; }
grep -q "run 1 left no session report" "$TMP/out" || fail "a missing report was not mentioned"
[ ! -e "$TMP/o/run-1.session.json" ] || fail "a stale report was kept as this run's"
[ "$(python3 -c 'import json,sys; print([r["session_report"] for r in json.load(open(sys.argv[1]))["runs"]])' "$TMP/o/conditions.json")" = "[None, None]" ] \
  || fail "conditions.json names a report the runs did not write"
pass "a stale report is never read as a run's own"

# 20. A SoundFont that cannot be copied stops the run before any recording.
COPY_TO_FAIL="SoundFonts/" run --music fluidsynth --soundfont "$TMP/Test GM.sf2"
[ "$RC" -ne 0 ] && grep -q "could not copy Test GM.sf2" "$TMP/out" || fail "a failed SoundFont copy was not refused"
if grep -q "xctrace record" "$CALLS"; then fail "recorded although the SoundFont is not in the app"; fi
pass "no recording without the SoundFont in the app"

# 21. The phone's woof.cfg holds the player's own settings. A read of it that
#     fails, after the WAD copy worked, must stop the run rather than write
#     three lines over a file it never saw: devicectl reports a failed read
#     and a missing file alike.
cfg="$TMP/phone/Library/Application Support/woof/woof.cfg"
COPY_FROM_FAIL="woof/woof.cfg" run --music fluidsynth --soundfont "$TMP/Test GM.sf2"
[ "$RC" -ne 0 ] && grep -q "could not read the app's woof.cfg" "$TMP/out" \
  || { cat "$TMP/out" >&2; fail "a failed woof.cfg read was not refused"; }
grep -q "devicectl device copy to .*--destination Documents/freedoom2.wad" "$CALLS" \
  || fail "the case did not reach the woof.cfg read after a good WAD copy"
[ "$(cat "$cfg")" = "$(printf 'sfx_volume                          8\nscreenblocks 10')" ] \
  || { cat "$cfg" >&2; fail "a failed read still rewrote the phone's woof.cfg"; }
if grep -q "copy to .*woof/woof.cfg" "$CALLS"; then fail "a failed read still wrote woof.cfg"; fi
if grep -q "xctrace record" "$CALLS"; then fail "recorded after a failed woof.cfg read"; fi
pass "a woof.cfg that cannot be read is never overwritten"

# 21b. With no woof.cfg on the phone the read fails the same way, so the run
#      stops unless --new-config says the app has none; then it writes one
#      with only the three lines, and says so.
NO_PHONE_CFG=1 run
[ "$RC" -ne 0 ] && grep -q "pass --new-config" "$TMP/out" || fail "a phone with no woof.cfg was written to unasked"
[ ! -e "$cfg" ] || fail "a refused run created woof.cfg"
NO_PHONE_CFG=1 run --new-config
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "--new-config exited $RC"; }
[ "$(grep -c . "$cfg")" = 3 ] && grep -qx 'midi_player_string  *"SONiVOX EAS Wavetable"' "$cfg" \
  || { cat "$cfg" >&2; fail "--new-config did not write exactly the three lines"; }
[ "$(json music.woof_cfg)" = new ] || fail "conditions.json does not say woof.cfg was new"
grep -q "devicectl device info files --device $PHONE --domain-type appDataContainer --domain-identifier cat.milo.waddle" "$CALLS" \
  || fail "--new-config did not list the app's files before writing"
run --new-config
[ "$(json music.woof_cfg)" = kept ] && grep -qx 'screenblocks 10' "$cfg" \
  || fail "--new-config replaced a woof.cfg that could be read"
run --simulator-plumbing-check --device "$SIM"
[ "$RC" -eq 0 ] && [ "$(json music.woof_cfg)" = new ] || fail "a simulator with no woof.cfg needs no flag"
pass "--new-config is the only way a missing woof.cfg is written, and it is recorded"

# 21c. --new-config writes only where there is no woof.cfg. A woof.cfg that
#      is there but cannot be read (a locked phone) is still refused, and so
#      is a run whose listing of the app's files fails or shows nothing,
#      since then nothing shows the file is missing.
cfg="$TMP/phone/Library/Application Support/woof/woof.cfg"
seeded="$(printf 'sfx_volume                          8\nscreenblocks 10')"
COPY_FROM_FAIL="woof/woof.cfg" run --new-config --music fluidsynth --soundfont "$TMP/Test GM.sf2"
[ "$RC" -ne 0 ] && grep -q "the app has a woof.cfg, but it could not be read" "$TMP/out" \
  || { cat "$TMP/out" >&2; fail "--new-config overwrote a woof.cfg it could not read"; }
[ "$(cat "$cfg")" = "$seeded" ] || { cat "$cfg" >&2; fail "--new-config rewrote an unreadable woof.cfg"; }
if grep -q "xctrace record" "$CALLS"; then fail "recorded after refusing --new-config"; fi
NO_PHONE_CFG=1 LIST_FAIL=1 run --new-config
[ "$RC" -ne 0 ] && grep -q "could not list the app's files" "$TMP/out" || fail "--new-config went ahead without a listing"
[ ! -e "$cfg" ] || fail "--new-config wrote woof.cfg without a listing"
# A listing that does not even show the WAD just copied in proves nothing.
NO_PHONE_CFG=1 LIST_EMPTY=1 run --new-config
[ "$RC" -ne 0 ] && grep -q "does not show the freedoom2.wad just copied" "$TMP/out" \
  || { cat "$TMP/out" >&2; fail "--new-config trusted a listing that showed nothing"; }
[ ! -e "$cfg" ] || fail "--new-config wrote woof.cfg on an empty listing"
pass "--new-config never replaces a woof.cfg that is there, and needs a listing that shows it is not"

# 22. A profiling build is Release, with no loopback override for the crash
#     sheet, and is installed over whatever the device holds; on a simulator
#     that can be a payload a UI test planted (review of pull request 773).
#     It is built with the address explicitly empty, the built app is given
#     to the check before any install, and an app that carries an address is
#     never installed or recorded, on a phone or a simulator.
run
[ "$RC" -eq 0 ] || { cat "$TMP/out" >&2; fail "happy path exited $RC"; }
grep '^xcodebuild' "$CALLS" | grep -q ' WADDLE_CRASH_REPORT_URL= ' \
  || fail "the profiling build does not pass an empty WADDLE_CRASH_REPORT_URL: $(grep '^xcodebuild' "$CALLS")"
grep -q "^endpoint-check --dormant .*Release-iphoneos/Waddle.app$" "$CALLS" \
  || fail "the built device app was not given to the endpoint check"
[ "$(grep -n '^endpoint-check' "$CALLS" | head -1 | cut -d: -f1)" -lt "$(grep -n 'device install app' "$CALLS" | head -1 | cut -d: -f1)" ] \
  || fail "the endpoint check ran after the install"
STUB_LIVE=1 run
[ "$RC" -ne 0 ] && grep -q "carries a crash report address; it is not installed" "$TMP/out" \
  || { cat "$TMP/out" >&2; fail "a live device build was not refused"; }
if grep -q "device install\|xctrace record" "$CALLS"; then fail "a live device build was installed or recorded"; fi
STUB_LIVE=1 run --simulator-plumbing-check --device "$SIM"
[ "$RC" -ne 0 ] && grep -q "carries a crash report address; it is not installed" "$TMP/out" \
  || { cat "$TMP/out" >&2; fail "a live simulator build was not refused"; }
grep -q "^endpoint-check --dormant .*Release-iphonesimulator/Waddle.app$" "$CALLS" \
  || fail "the built simulator app was not given to the endpoint check"
if grep -q "simctl install\|xctrace record" "$CALLS"; then fail "a live simulator build was installed or recorded"; fi
pass "a profiling build is built without the crash report address and never installed with one"

# 14. LIVE, against this checkout: the seam is compiled in by exactly one
#     symbol, and only profile-session.sh may set it. If an archive, CI or
#     Revyl build ever passed it, a shipping app would auto-start a demo for
#     anyone who set three environment variables.
grep -q "WADDLE_PROFILE_HARNESS" "$ROOT/App/Sources/ProfileHarness.swift" \
  || fail "ProfileHarness.swift no longer reads WADDLE_PROFILE_HARNESS"
others="$(grep -rl "WADDLE_PROFILE_HARNESS" "$ROOT/Scripts" "$ROOT/.github" "$ROOT/.revyl" "$ROOT/App/project.yml" "$ROOT/mise.toml" 2>/dev/null \
  | grep -v "/Scripts/profile-session.sh$" | grep -v "/Scripts/test-profile-session.sh$" || true)"
[ -z "$others" ] || fail "WADDLE_PROFILE_HARNESS is set outside profile-session.sh: $others"
pass "only profile-session.sh compiles the profiling seam in"

echo "All profile-session tests passed."
