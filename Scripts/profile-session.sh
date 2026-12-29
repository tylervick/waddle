#!/bin/bash
# Records Instruments traces of one engine session on an attached iPhone, and
# refuses to record anything that could not be called a measurement.
#
# Issue #246: this project has no frame-time baseline of any kind, and the
# issue's Verification section lists what turns a trace into one -- a physical
# device, a Release build, a named WAD and map, at least two runs, an engine
# framework that matches its sources. Each of those is a thing a person
# forgets once. So each is either enforced here (the script exits non-zero,
# having recorded nothing) or written into conditions.json beside the traces,
# where a number cannot be separated from it.
#
#   Scripts/profile-session.sh                      # the attached iPhone
#   Scripts/profile-session.sh --template 'Time Profiler' --runs 3
#   Scripts/profile-session.sh --simulator-plumbing-check --device <sim UDID>
#   Scripts/profile-session.sh --signing development    # no Distribution identity here
#   Scripts/profile-session.sh --music fluidsynth --soundfont ~/sf/FluidR3_GM.sf2
#
# --music picks the MIDI device the session plays (issue #612): eas (the
# default, SONiVOX) or fluidsynth, which needs --soundfont <.sf2|.sf3>. The
# SoundFont is copied into the app's Library/Application Support/SoundFonts/
# and woof.cfg is given midi_player_string, fl_reverb and fl_chorus
# (--fl-effects on|off, default off). --reuse-soundfont skips the copy and
# plays the copy already on the device, so a cold read can be measured
# after a reboot. Each run's session report (music counters, memory) is
# copied beside its trace as run-N.session.json, and a run that played a
# different device from the one asked for is refused.
#
# On a phone, the app's woof.cfg (the player's own settings) is read back,
# changed in those three lines only, and written again. A read that fails
# stops the run, since devicectl reports a missing file and a failed read
# alike: writing three lines over a file that could not be read would lose
# every other setting. On a phone whose app has no woof.cfg yet (no game
# has been played since it was installed), --new-config says so and writes
# one holding only those three lines, after a listing of the app's files
# shows there is no woof.cfg (a woof.cfg there that could not be read is
# still refused).
#
# Before a first device run, on a phone where Waddle has never been
# launched, open the app and play any game once: that creates the app's
# folders and woof.cfg. Whether devicectl creates the SoundFonts/ and woof/
# folders itself on a copy into an app that never made them is unconfirmed.
#
# Nothing is put back afterwards: the phone's app is left playing the
# device and effects of the last run, with the SoundFont in its SoundFonts
# folder. Choose the music again in Waddle's Settings, and delete the
# SoundFont on the Files screen, to undo that.
#
# With --reuse-soundfont the SoundFont's size and SHA-1 in conditions.json
# are the local file's: the copy on the phone is not read back, so it is
# assumed to be that file. A missing copy is caught after the run (the
# engine falls back to SONiVOX and the run is refused); a different file
# under the same name is not.
#
# --signing: the Release configuration is pinned to the App Store distribution
# profile (App/project.yml), which lives on the CI runner and nowhere else.
# `development` builds the same Release binary signed with the Mac's Apple
# Development identity through automatic signing. The code is identical and
# the signature is not part of a frame time, but it is recorded in
# conditions.json as "signing" so a trace never has to be guessed at.
# On a phone the team's development profile does not list yet, that build
# registers the phone in the developer account (it cannot be removed until
# the membership year renews); the distribution build never does.
#
# The workload is a demo lump out of a Freedoom IWAD, played back
# through App/Sources/ProfileHarness.swift: recorded input driving a
# deterministic simulation, so every run renders the same tics from the same
# positions and nobody touches the phone. --mode playdemo (default) runs it in
# real time, the 35 Hz tic and the uncapped renderer exactly as a player gets
# them; --mode timedemo runs one tic per frame as fast as the device goes.
#
# The app bundles no game (issue #505), so the IWAD is put there: after the
# install and before the first run, the staged file
# (App/Resources/GameData/, from `mise run fetch-freedoom`) is copied into the
# app's Documents folder, where the app imports it at launch as it would a
# file dropped in through the Files app. The harness starts the demo only
# once that launch's import scan has finished, so the scan is never under the
# demo's frames; run 1 imports the file (or finds it already there) before
# its session, and later runs find nothing to import. It is the same Freedoom
# 0.13.0 the app's Get Freedoom tile downloads, and its SHA-256 is recorded.
#
# Processor Trace is the default template because it is the issue's first
# choice, but it needs iPhone 16-class hardware; --template picks another and
# the one used is recorded. A template this Xcode does not list is refused
# before anything is built.
#
# --instrument <name> records that one instrument on Instruments' Blank
# template instead of a template (it cannot be combined with --template).
# It exists for the Power Profiler: with Xcode 27.1 the 'Power Profiler'
# template makes xctrace crash while it saves the trace (SIGTRAP in its
# Network Connections modeller, issue #612's first battery runs), and the
# trace it leaves cannot be opened. --instrument 'Power Profiler' records the
# same power tables without that instrument. A recording xctrace died on is
# refused whichever way it was asked for.
#
# --simulator-plumbing-check runs the identical pipeline against a simulator
# so the launch seam, the workload and the capture can be exercised without
# hardware. Its output directory, conditions.json and a NOT-A-MEASUREMENT.txt
# all say so: simulator timings are the Mac's, not a phone's.
#
# Fails CLOSED: a device query that errors, a device that is not what the mode
# requires, or a run that leaves no .trace all refuse rather than continue.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

DEVICE="" TEMPLATE="" INSTRUMENT="" RUNS=2 WAD="freedoom2.wad" DEMO="demo1" MODE="playdemo"
TIME_LIMIT="" OUT="" PLUMBING=0 SIGNING_MODE="distribution"
MUSIC="eas" SOUNDFONT="" FL_EFFECTS="off" REUSE_SOUNDFONT=0 NEW_CONFIG=0
# Prints the introductory usage text to stdout.
usage() { awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0" | sed 's/^# \{0,1\}//'; }
# Prints the required first message and any continuation lines to stderr,
# then exits the script with status 1.
die() { echo "error: $1" >&2; shift; for l in "$@"; do echo "       $l" >&2; done; exit 1; }
while [ $# -gt 0 ]; do
  case "$1" in
    --simulator-plumbing-check) PLUMBING=1; shift ;;
    --reuse-soundfont) REUSE_SOUNDFONT=1; shift ;;
    --new-config) NEW_CONFIG=1; shift ;;
    --device|--template|--instrument|--runs|--wad|--demo|--mode|--time-limit|--output-dir|--signing|--music|--soundfont|--fl-effects)
      [ $# -ge 2 ] || die "$1 needs a value."
      case "$1" in
        --device) DEVICE="$2" ;; --template) TEMPLATE="$2" ;; --runs) RUNS="$2" ;;
        --instrument) INSTRUMENT="$2" ;;
        --wad) WAD="$2" ;; --demo) DEMO="$2" ;; --mode) MODE="$2" ;;
        --time-limit) TIME_LIMIT="$2" ;; --output-dir) OUT="$2" ;;
        --signing) SIGNING_MODE="$2" ;;
        --music) MUSIC="$2" ;; --soundfont) SOUNDFONT="$2" ;; --fl-effects) FL_EFFECTS="$2" ;;
      esac
      shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" "see: Scripts/profile-session.sh --help" ;;
  esac
done
case "$SIGNING_MODE" in
  distribution|development) ;;
  *) die "--signing takes 'distribution' (the project's Release profile) or 'development'." ;;
esac

case "$RUNS" in ''|*[!0-9]*) die "--runs must be a number, got '$RUNS'." ;; esac
if [ "$RUNS" -lt 2 ]; then
  die "--runs $RUNS: one run shows no run-to-run spread, and issue #246 does" \
      "not accept a single-run figure as a measurement. Ask for at least 2."
fi
case "$MODE" in playdemo|timedemo) ;; *) die "--mode must be playdemo or timedemo, got '$MODE'." ;; esac
# The shelf titles the app gives the two Freedoom 0.13.0 IWADs (IWADCatalog,
# by content); the app finds the game to start by this name.
case "$WAD" in
  freedoom1.wad) GAME="Freedoom Phase 1" ;;
  freedoom2.wad) GAME="Freedoom Phase 2" ;;
  *) die "--wad must be freedoom1.wad or freedoom2.wad: only the pinned" \
         "Freedoom IWADs are the same bytes on every machine, got '$WAD'." ;;
esac
# The music the session plays (issue #612). Every way to ask for a
# measurement of one synth and get another is refused here, before anything
# is built: the device named in woof.cfg is checked again after each run,
# against the one the session report says played.
case "$FL_EFFECTS" in
  on) FL_FLAG=1 ;; off) FL_FLAG=0 ;;
  *) die "--fl-effects takes 'on' or 'off', got '$FL_EFFECTS'." ;;
esac
# A SoundFont that is named must be one the engine would list. Each check
# guards its own condition only, so the one refusing FluidSynth without a
# SoundFont (below) is the only thing that does.
SF_NAME=""
if [ -n "$SOUNDFONT" ]; then
  [ -f "$SOUNDFONT" ] || die "--soundfont $SOUNDFONT: no such file."
  SF_NAME="$(basename "$SOUNDFONT")"
  case "$SF_NAME" in
    *.[sS][fF]2|*.[sS][fF]3) ;;
    *) die "--soundfont $SF_NAME: the engine lists only .sf2 and .sf3 files." ;;
  esac
  case "$SF_NAME" in
    .*|*'"'*) die "--soundfont $SF_NAME: a hidden name, or one with a double quote, cannot be a device." ;;
  esac
fi
case "$MUSIC" in
  eas)
    [ -z "$SOUNDFONT" ] || die "--soundfont is for --music fluidsynth; --music eas plays SONiVOX's own bank."
    [ "$REUSE_SOUNDFONT" = 0 ] || die "--reuse-soundfont is for --music fluidsynth."
    MIDI_PLAYER="SONiVOX EAS Wavetable" ;;
  fluidsynth)
    [ -n "$SOUNDFONT" ] || die "--music fluidsynth needs --soundfont <path to a .sf2 or .sf3>:" \
      "FluidSynth with no SoundFont plays SONiVOX instead, and the run would" \
      "be recorded as a FluidSynth measurement."
    MIDI_PLAYER="FluidSynth: $SF_NAME" ;;
  *) die "--music must be eas or fluidsynth, got '$MUSIC'." ;;
esac

# One instrument on the Blank template, or a template: never both, since
# conditions.json has to name what was recorded in one word.
if [ -n "$INSTRUMENT" ]; then
  [ -z "$TEMPLATE" ] || die "--instrument records one instrument on the Blank template;" \
                            "it cannot be combined with --template '$TEMPLATE'."
  TEMPLATE="Blank"
fi
if [ -z "$TEMPLATE" ]; then
  if [ "$PLUMBING" = 1 ]; then TEMPLATE="Time Profiler"; else TEMPLATE="Processor Trace"; fi
fi

# Profiling a framework that does not match the sources attributes the numbers
# to the wrong code. The guard prints its own rebuild guidance.
"$ROOT/Scripts/check-engine-fresh.sh" \
  || die "refusing to profile a stale engine (Scripts/check-engine-fresh.sh failed)."
[ -d "$ROOT/App/Waddle.xcodeproj" ] || die "App/Waddle.xcodeproj is missing." "run: mise run generate"
WAD_PATH="$ROOT/App/Resources/GameData/$WAD"
[ -f "$WAD_PATH" ] || die "$WAD_PATH is missing." "run: mise run fetch-freedoom"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Reads the demo lump's own header, so the map in conditions.json is the one
# the WAD actually plays rather than one somebody typed. Prints five lines:
# map, skill, tics, seconds at 35 Hz, lump sha256 ("unknown" where the format
# does not say). Reads WAD_PATH, DEMO and WAD; the last matching lump wins,
# ignoring case. Exits 3 when the WAD has no such lump; read and parse errors
# return a nonzero status. The caller converts either failure to script exit 1.
demo_facts() {
  python3 - "$WAD_PATH" "$DEMO" "$WAD" <<'PY'
import hashlib, struct, sys
path, lump, wad = sys.argv[1], sys.argv[2].upper().encode(), sys.argv[3]
with open(path, "rb") as f:
    _, count, offset = struct.unpack("<4sii", f.read(12))
    f.seek(offset)
    entries = [struct.unpack("<ii8s", f.read(16)) for _ in range(count)]
    found = [e for e in entries if e[2].rstrip(b"\0").upper() == lump]
    if not found:
        sys.exit(3)
    f.seek(found[-1][0])
    data = f.read(found[-1][1])
version = data[0] if data else 0
skill = episode = level = tics = None
if version <= 110 and len(data) > 13:           # vanilla 1.4-1.9
    skill, episode, level = data[1], data[2], data[3]
    players = sum(1 for b in data[9:13] if b) or 1
    tics = (len(data) - 14) // (4 * players)
elif 200 <= version <= 214 and len(data) > 10:  # Boom, MBF, MBF21
    skill, episode, level = data[8], data[9], data[10]
if level is None:
    print("unknown")
elif wad == "freedoom1.wad":
    print("E%dM%d" % (episode, level))
else:
    print("MAP%02d" % level)
print("unknown" if skill is None else skill + 1)
print("unknown" if tics is None else tics)
print("unknown" if tics is None else "%.1f" % (tics / 35.0))
print(hashlib.sha256(data).hexdigest())
PY
}
if demo_facts > "$TMP/demo.txt"; then :; else
  die "could not read lump '$DEMO' from $WAD (missing lump or unreadable WAD)."
fi
MAP="$(sed -n 1p "$TMP/demo.txt")"; SKILL="$(sed -n 2p "$TMP/demo.txt")"
TICS="$(sed -n 3p "$TMP/demo.txt")"; DEMO_SECONDS="$(sed -n 4p "$TMP/demo.txt")"
DEMO_SHA="$(sed -n 5p "$TMP/demo.txt")"
WAD_SHA="$(shasum -a 256 "$WAD_PATH" | cut -d' ' -f1)"
SF_SIZE="" SF_SHA1=""
if [ -n "$SOUNDFONT" ]; then
  SF_SIZE="$(wc -c < "$SOUNDFONT" | tr -d ' ')"
  SF_SHA1="$(shasum -a 1 "$SOUNDFONT" | cut -d' ' -f1)" || die "could not hash $SOUNDFONT."
fi
if [ -z "$TIME_LIMIT" ]; then
  # A backstop, not the stop: the app exits when the demo ends and that ends
  # the recording. Real-time playback gets its length plus launch slack.
  if [ "$TICS" != unknown ]; then TIME_LIMIT="$(( TICS / 35 + 60 ))s"; else TIME_LIMIT="300s"; fi
fi

COMMIT="$(git -C "$ROOT" rev-parse HEAD)" || die "could not read the app commit."
DIRTY=false
if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then DIRTY=true; fi
if [ "$DIRTY" = true ] && [ "$PLUMBING" = 0 ]; then
  die "the working tree has uncommitted changes, so no commit names what" \
      "would be measured. Commit or set them aside first."
fi

# One query, eight lines: status (ok|none|many|notfound), udid, reality, name,
# marketing name, product type, OS version, OS build. With no --device it
# picks the only connected PHYSICAL device; simulators are never auto-picked.
if xcrun devicectl list devices --json-output "$TMP/devices.json" > "$TMP/devicectl.log" 2>&1; then :; else
  cat "$TMP/devicectl.log" >&2
  die "xcrun devicectl could not list devices; refusing to guess at one."
fi
# Reads $TMP/devices.json and prints a selection status: ok, none, many or
# notfound. DEVICE matches a UDID, identifier or name exactly; when empty,
# selects only physical devices reported as connected or paired. An ok status
# is followed by seven lines: UDID, reality, name, model, product, OS version
# and OS build. Other statuses are followed by matching device summaries.
# Read or parse errors return a nonzero status; the caller exits the script.
pick_device() {
  python3 - "$TMP/devices.json" "$DEVICE" <<'PY'
import json, sys
wanted = sys.argv[2]
rows = []
for d in json.load(open(sys.argv[1])).get("result", {}).get("devices", []):
    hw, dev = d.get("hardwareProperties", {}), d.get("deviceProperties", {})
    conn = d.get("connectionProperties", {})
    rows.append({
        "udid": hw.get("udid") or d.get("identifier") or "unknown",
        "id": d.get("identifier"),
        "reality": hw.get("reality") or "unknown",
        "name": dev.get("name") or "unknown",
        "model": hw.get("marketingName") or "unknown",
        "product": hw.get("productType") or "unknown",
        "os": dev.get("osVersionNumber") or "unknown",
        "build": dev.get("osBuildUpdate") or "unknown",
        "connected": conn.get("tunnelState") == "connected"
                     or conn.get("pairingState") == "paired",
    })
if wanted:
    hits = [r for r in rows if wanted in (r["udid"], r["id"], r["name"])]
    status = "ok" if len(hits) == 1 else ("many" if hits else "notfound")
else:
    hits = [r for r in rows if r["reality"] == "physical" and r["connected"]]
    status = "ok" if len(hits) == 1 else ("many" if hits else "none")
print(status)
if status == "ok":
    for key in ("udid", "reality", "name", "model", "product", "os", "build"):
        print(hits[0][key])
else:
    for r in hits:
        print("%s  %s (%s)" % (r["udid"], r["name"], r["model"]))
PY
}
pick_device > "$TMP/device.txt" || die "could not parse the devicectl device list."
case "$(sed -n 1p "$TMP/device.txt")" in
  ok) ;;
  none) die "no physical iOS device is connected." \
            "Plug the iPhone in, unlock it, trust this Mac, and turn on" \
            "Settings > Privacy & Security > Developer Mode." ;;
  notfound) die "no device matches --device '$DEVICE' (xcrun devicectl list devices)." ;;
  *) sed -n '2,$p' "$TMP/device.txt" >&2
     die "more than one device matches; pick one with --device <UDID>." ;;
esac
UDID="$(sed -n 2p "$TMP/device.txt")"; REALITY="$(sed -n 3p "$TMP/device.txt")"
DEV_NAME="$(sed -n 4p "$TMP/device.txt")"; DEV_MODEL="$(sed -n 5p "$TMP/device.txt")"
DEV_PRODUCT="$(sed -n 6p "$TMP/device.txt")"; OS_VERSION="$(sed -n 7p "$TMP/device.txt")"
OS_BUILD="$(sed -n 8p "$TMP/device.txt")"
if [ "$PLUMBING" = 1 ]; then
  [ -n "$DEVICE" ] || die "--simulator-plumbing-check needs --device <simulator UDID>."
  [ "$REALITY" = simulated ] \
    || die "--simulator-plumbing-check is for a simulator; '$DEV_NAME' is $REALITY." \
           "Drop the flag to measure on it."
elif [ "$REALITY" != physical ]; then
  die "'$DEV_NAME' is a $REALITY device. A simulator runs on the Mac's CPU, so" \
      "a trace of it is not the measurement issue #246 asks for." \
      "(--simulator-plumbing-check exercises the pipeline there, labelled as such.)"
fi

if xcrun xctrace list templates > "$TMP/templates.txt" 2>&1; then :; else
  cat "$TMP/templates.txt" >&2
  die "xcrun xctrace could not list its templates."
fi
if [ -n "$INSTRUMENT" ]; then
  if xcrun xctrace list instruments > "$TMP/instruments.txt" 2>&1; then :; else
    cat "$TMP/instruments.txt" >&2
    die "xcrun xctrace could not list its instruments."
  fi
  grep -Fxq "$INSTRUMENT" "$TMP/instruments.txt" \
    || die "this Xcode has no instrument named '$INSTRUMENT'." \
           "see: xcrun xctrace list instruments"
  RECORD_WITH=(--instrument "$INSTRUMENT")
  RECORDING="$INSTRUMENT instrument"
else
  grep -Fxq "$TEMPLATE" "$TMP/templates.txt" \
    || die "this Xcode has no Instruments template named '$TEMPLATE'." \
           "see: xcrun xctrace list templates"
  RECORD_WITH=(--template "$TEMPLATE")
  RECORDING="$TEMPLATE"
fi

if [ "$PLUMBING" = 1 ]; then SDK_DIR=Release-iphonesimulator; else SDK_DIR=Release-iphoneos; fi
SLUG="$(printf '%s' "${INSTRUMENT:-$TEMPLATE}" | tr 'A-Z ' 'a-z-')"
if [ -z "$OUT" ]; then
  OUT="$ROOT/build/profiles/$(date -u +%Y%m%dT%H%M%SZ)-$SLUG"
  if [ "$PLUMBING" = 1 ]; then OUT="$ROOT/build/profiles/PLUMBING-NOT-A-MEASUREMENT-$(date -u +%Y%m%dT%H%M%SZ)"; fi
fi
mkdir -p "$OUT"
: > "$TMP/runs.tsv"

# conditions.json is written before the first run and again after the last,
# so a session that dies half way still says what it was recording.
# Overwrites $OUT/conditions.json with the current profiling conditions and
# runs from $TMP/runs.tsv, whose wall times are in seconds. Read, conversion
# or write errors return a nonzero status and stop the script.
write_conditions() {
  # Values travel as environment, not interpolated into the program: a device
  # name is whatever its owner typed, quotes and backslashes included.
  P_PLUMBING="$PLUMBING" P_NOTE="$NOTE" P_TEMPLATE="$TEMPLATE" P_NAME="$DEV_NAME" \
  P_INSTRUMENT="$INSTRUMENT" \
  P_MODEL="$DEV_MODEL" P_PRODUCT="$DEV_PRODUCT" P_REALITY="$REALITY" \
  P_OS="$OS_VERSION" P_BUILD="$OS_BUILD" P_UDID="$UDID" P_COMMIT="$COMMIT" \
  P_DIRTY="$DIRTY" P_FP="$ENGINE_FP" P_WAD="$WAD" P_WAD_SHA="$WAD_SHA" \
  P_GAME="$GAME" P_DEMO="$DEMO" P_DEMO_SHA="$DEMO_SHA" P_MODE="$MODE" P_MAP="$MAP" \
  P_SKILL="$SKILL" P_TICS="$TICS" P_SECONDS="$DEMO_SECONDS" P_LIMIT="$TIME_LIMIT" \
  P_RUNS="$RUNS" P_NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)" P_SIGNING="$SIGNING_MODE" \
  P_MUSIC="$MUSIC" P_MIDI="$MIDI_PLAYER" P_SF="${SF_NAME:-}" P_SF_SIZE="$SF_SIZE" \
  P_SF_SHA1="$SF_SHA1" P_SF_REUSE="$REUSE_SOUNDFONT" P_FL="$FL_FLAG" P_CFG="${CFG_STATE:-}" \
  python3 - "$OUT/conditions.json" "$TMP/runs.tsv" <<'PY'
import json, os, sys
e = os.environ
runs = []
for line in open(sys.argv[2]):
    n, trace, status, seconds, toc, report, played = line.rstrip("\n").split("\t")
    runs.append({"run": int(n), "trace": trace, "xctrace_exit": int(status),
                 "wall_seconds": int(seconds), "toc": toc or None,
                 "session_report": report or None, "music_played": played or None})
json.dump({
    "measurement": e["P_PLUMBING"] != "1",
    "note": e["P_NOTE"],
    "recorded_utc": e["P_NOW"],
    "template": e["P_TEMPLATE"],
    # The one instrument recorded on the Blank template, or null: a template.
    "instrument": e["P_INSTRUMENT"] or None,
    "configuration": "Release",
    "signing": e["P_SIGNING"],
    "device": {"name": e["P_NAME"], "model": e["P_MODEL"],
               "product_type": e["P_PRODUCT"], "reality": e["P_REALITY"],
               "os_version": e["P_OS"], "os_build": e["P_BUILD"], "udid": e["P_UDID"]},
    "app": {"commit": e["P_COMMIT"], "dirty": e["P_DIRTY"] == "true"},
    "engine_fingerprint": e["P_FP"],
    "workload": {"wad": e["P_WAD"], "wad_sha256": e["P_WAD_SHA"], "game": e["P_GAME"],
                 "demo": e["P_DEMO"], "demo_sha256": e["P_DEMO_SHA"], "mode": e["P_MODE"],
                 "map": e["P_MAP"], "skill": e["P_SKILL"], "tics": e["P_TICS"],
                 "demo_seconds_at_35hz": e["P_SECONDS"],
                 "engine_arguments": ["-" + e["P_MODE"], e["P_DEMO"], "-nogui"]},
    "music": {"device": e["P_MUSIC"], "midi_player_string": e["P_MIDI"],
              "soundfont": {"name": e["P_SF"], "size_bytes": int(e["P_SF_SIZE"]),
                            "sha1": e["P_SF_SHA1"],
                            "copied_this_session": e["P_SF_REUSE"] != "1"}
                           if e["P_SF"] else None,
              "fl_effects": "on" if e["P_FL"] == "1" else "off",
              "fl_reverb": int(e["P_FL"]), "fl_chorus": int(e["P_FL"]),
              # "kept": the app's own woof.cfg, three lines changed; "new":
              # it had none, so it holds only those; null: not yet written.
              "woof_cfg": e["P_CFG"] or None},
    "time_limit": e["P_LIMIT"],
    "runs_requested": int(e["P_RUNS"]),
    "runs": runs,
}, open(sys.argv[1], "w"), indent=2)
PY
}
ENGINE_FP="$(cat "$ROOT/Vendor/out/WoofEngine.xcframework.fingerprint" 2>/dev/null || echo unknown)"
NOTE="Device measurement for issue #246."
if [ "$PLUMBING" = 1 ]; then
  NOTE="NOT A MEASUREMENT. Simulator plumbing check: these timings are the Mac's CPU, not an iPhone's."
  echo "$NOTE" > "$OUT/NOT-A-MEASUREMENT.txt"
  echo "*** $NOTE ***"
fi
write_conditions
echo "profile-session: $RECORDING, $RUNS runs, Release, $WAD $DEMO ($MAP, -$MODE)"
echo "profile-session: music $MIDI_PLAYER, FluidSynth effects $FL_EFFECTS"
echo "profile-session: $DEV_NAME -- $DEV_MODEL ($DEV_PRODUCT), $OS_VERSION ($OS_BUILD), $REALITY"
echo "profile-session: app $COMMIT, output $OUT"

# Release, plus the one symbol that compiles the launch seam in. Quoted so
# the shell leaves \$(inherited) for xcodebuild: without it the override would
# replace Release's own conditions instead of extending them. ARCHS=arm64
# because Release builds every architecture and WoofEngine.xcframework has no
# x86_64 simulator slice to link (ci.yml's simulator builds pass the same).
DERIVED="$ROOT/build/profile-session"
SIGNING=()
if [ "$PLUMBING" = 0 ]; then SIGNING=(-allowProvisioningUpdates); fi
if [ "$SIGNING_MODE" = development ]; then
  # Same Release binary, the Mac's own development identity: automatic
  # signing with the project's team, and the manual profile name cleared so
  # xcodebuild does not go looking for the App Store one. The team is passed
  # explicitly because a command-line CODE_SIGN_STYLE reaches every target,
  # including the ZIPFoundation package product, which has no team of its own
  # and otherwise fails with "requires a development team".
  TEAM="$(sed -n 's/^ *DEVELOPMENT_TEAM: *\([A-Z0-9]*\).*/\1/p' "$ROOT/App/project.yml" | head -1)"
  [ -n "$TEAM" ] || die "--signing development needs DEVELOPMENT_TEAM in App/project.yml."
  SIGNING+=(CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development"
            PROVISIONING_PROFILE_SPECIFIER= DEVELOPMENT_TEAM="$TEAM")
  # A development profile lists the phones it may run on, and
  # -allowProvisioningUpdates alone does not add one: on a phone the team has
  # never built for, the build stops at "Device ... isn't registered in your
  # developer account" (issue #612's first device run). This lets xcodebuild
  # register the destination phone, and only that one. A registration lasts
  # until the membership year renews, so it is confined to a development-
  # signed build for a phone: never the simulator, never the distribution
  # build, whose App Store profile names no devices.
  if [ "$PLUMBING" = 0 ]; then SIGNING+=(-allowProvisioningDeviceRegistration); fi
fi
if xcodebuild -project "$ROOT/App/Waddle.xcodeproj" -scheme Waddle \
     -configuration Release -destination "id=$UDID" -derivedDataPath "$DERIVED" \
     ${SIGNING[@]+"${SIGNING[@]}"} \
     SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) WADDLE_PROFILE_HARNESS' \
     WADDLE_CRASH_REPORT_URL= \
     ARCHS=arm64 build> "$OUT/xcodebuild.log" 2>&1; then :; else
  grep -E "error:|BUILD FAILED" "$OUT/xcodebuild.log" | head -20 >&2 || true
  die "the Release build failed; full log: $OUT/xcodebuild.log"
fi
APP="$DERIVED/Build/Products/$SDK_DIR/Waddle.app"
[ -d "$APP" ] || die "the build left no app at $APP."
# A profiling build is Release, where the crash sheet has no loopback
# override, and it is installed over whatever the device already holds: on a
# simulator that can be the payload a UI test planted. With the receiver's
# address it could post that to the real receiver. It is built with none
# (above, and the project sets none); refuse to install one that has it.
"$ROOT/Scripts/check-crash-report-endpoint.sh" --dormant "$APP" > "$OUT/endpoint-check.log" 2>&1 \
  || { cat "$OUT/endpoint-check.log" >&2; die "the profiling build carries a crash report address; it is not installed."; }
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")" \
  || die "could not read the bundle identifier from $APP/Info.plist."

if [ "$PLUMBING" = 1 ]; then
  xcrun simctl bootstatus "$UDID" -b > "$OUT/install.log" 2>&1 || die "simulator $UDID did not boot; see $OUT/install.log"
  xcrun simctl install "$UDID" "$APP" >> "$OUT/install.log" 2>&1 || die "install failed; see $OUT/install.log"
else
  xcrun devicectl device install app --device "$UDID" "$APP" > "$OUT/install.log" 2>&1 \
    || die "install failed (is the phone unlocked and trusted?); see $OUT/install.log"
fi

# The app carries no game: hand it the IWAD, in Documents/, where the next
# launch imports it (or reports it as already in the library and removes the
# copy). A copy that fails would leave the app with nothing to play and the
# trace with nothing in it, so it refuses instead.
if [ "$PLUMBING" = 1 ]; then
  CONTAINER="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>> "$OUT/install.log")" \
    || die "could not find the app's data container on the simulator; see $OUT/install.log"
  [ -n "$CONTAINER" ] || die "simctl gave no data container for $BUNDLE_ID."
  mkdir -p "$CONTAINER/Documents"
  cp "$WAD_PATH" "$CONTAINER/Documents/$WAD" || die "could not copy $WAD into the simulator's app container."
else
  xcrun devicectl device copy to --device "$UDID" --domain-type appDataContainer \
    --domain-identifier "$BUNDLE_ID" --source "$WAD_PATH" --destination "Documents/$WAD" \
    >> "$OUT/install.log" 2>&1 \
    || die "could not copy $WAD into the app on the phone; see $OUT/install.log"
fi

# Files in the app's data container, by container-relative path: the
# simulator's is a folder on this Mac, the phone's is reached by devicectl.
# Copies a local file into the app; returns nonzero when the copy fails.
to_app() {
  if [ "$PLUMBING" = 1 ]; then
    mkdir -p "$CONTAINER/$(dirname "$2")" && cp "$1" "$CONTAINER/$2"
  else
    xcrun devicectl device copy to --device "$UDID" --domain-type appDataContainer \
      --domain-identifier "$BUNDLE_ID" --source "$1" --destination "$2" >> "$OUT/install.log" 2>&1
  fi
}
# Copies a file out of the app; returns nonzero when there is none to copy.
from_app() {
  if [ "$PLUMBING" = 1 ]; then
    [ -f "$CONTAINER/$1" ] && cp "$CONTAINER/$1" "$2"
  else
    xcrun devicectl device copy from --device "$UDID" --domain-type appDataContainer \
      --domain-identifier "$BUNDLE_ID" --source "$1" --destination "$2" >> "$OUT/install.log" 2>&1
  fi
}

# The music (issue #612). The SoundFont goes in the one folder the engine
# lists SoundFonts from, under its own name, which is the device's name.
SF_DEST="Library/Application Support/SoundFonts/${SF_NAME:-}"
if [ "$MUSIC" = fluidsynth ] && [ "$REUSE_SOUNDFONT" = 0 ]; then
  echo "profile-session: copying $SF_NAME ($SF_SIZE bytes) into the app"
  to_app "$SOUNDFONT" "$SF_DEST" \
    || die "could not copy $SF_NAME into the app's SoundFonts folder; see $OUT/install.log"
elif [ "$MUSIC" = fluidsynth ]; then
  echo "profile-session: --reuse-soundfont: playing the $SF_NAME already in the app, not copying it"
  if [ "$PLUMBING" = 1 ] && [ ! -f "$CONTAINER/$SF_DEST" ]; then
    die "--reuse-soundfont: the simulator's app has no $SF_NAME to reuse." \
        "Run once without --reuse-soundfont first."
  fi
fi
# woof.cfg names the device and the effects. The engine's own file is kept,
# with only these three lines changed; without one (a fresh install) the
# engine fills in every other setting with its default at the first session.
CFG="Library/Application Support/woof/woof.cfg"
# A read that fails is never taken for a missing file (see the header): on
# a phone the two look alike, so only --new-config says there is none.
rm -f "$TMP/woof.cfg"
CFG_STATE=kept
if [ "$PLUMBING" = 1 ] && [ ! -e "$CONTAINER/$CFG" ]; then
  CFG_STATE=new
  : > "$TMP/woof.cfg"
elif from_app "$CFG" "$TMP/woof.cfg" && [ -f "$TMP/woof.cfg" ]; then
  :
elif [ "$PLUMBING" = 0 ] && [ "$NEW_CONFIG" = 1 ]; then
  # --new-config writes only where there is no woof.cfg, so the read's
  # failure must be because there is none, not a locked phone. The app's
  # container is listed to tell the two apart. The listing is read as text
  # (any shape of JSON names the file somewhere), and it must show the WAD
  # copied into Documents/ above, so an empty or unreadable listing can
  # never pass for "no woof.cfg".
  xcrun devicectl device info files --device "$UDID" --domain-type appDataContainer \
    --domain-identifier "$BUNDLE_ID" --json-output "$TMP/files.json" >> "$OUT/install.log" 2>&1 \
    || die "--new-config: could not list the app's files to check it has no woof.cfg; see $OUT/install.log."
  grep -qF "$WAD" "$TMP/files.json" 2> /dev/null \
    || die "--new-config: the listing of the app's files does not show the $WAD just copied" \
           "into it, so it cannot show that woof.cfg is missing; see $OUT/install.log."
  if grep -qF "woof.cfg" "$TMP/files.json"; then
    die "--new-config: the app has a woof.cfg, but it could not be read; see $OUT/install.log." \
        "It is not replaced: unlock the phone and run again, without --new-config."
  fi
  CFG_STATE=new
  rm -f "$TMP/woof.cfg"
  : > "$TMP/woof.cfg"
else
  die "could not read the app's woof.cfg; see $OUT/install.log." \
      "Rewriting it unread would replace every other setting in it with nothing." \
      "If the app has none yet (no game played since it was installed)," \
      "play one game once, or pass --new-config to write one with only the music."
fi
echo "profile-session: woof.cfg: $CFG_STATE"
P_MIDI="$MIDI_PLAYER" P_FL="$FL_FLAG" python3 - "$TMP/woof.cfg" <<'PY'
import os, sys
path = sys.argv[1]
want = {"midi_player_string": '"%s"' % os.environ["P_MIDI"],
        "fl_reverb": os.environ["P_FL"], "fl_chorus": os.environ["P_FL"]}
lines = open(path, encoding="utf-8", errors="surrogateescape").read().split("\n")
if lines and lines[-1] == "":
    lines.pop()
out, seen = [], set()
for line in lines:
    key = line.split(None, 1)[0] if line.strip() else ""
    if key in want:
        if key not in seen:
            out.append("%-35s %s" % (key, want[key]))
            seen.add(key)
        continue
    out.append(line)
out += ["%-35s %s" % (k, v) for k, v in want.items() if k not in seen]
open(path, "w", encoding="utf-8", errors="surrogateescape").write("\n".join(out) + "\n")
PY
to_app "$TMP/woof.cfg" "$CFG" || die "could not write the app's woof.cfg; see $OUT/install.log"
cp "$TMP/woof.cfg" "$OUT/woof.cfg"

# Each launch is told its run's label, and its report must carry it back:
# a report an earlier launch left in the app is never read as this run's.
RUN_LABEL="$(date -u +%Y%m%dT%H%M%SZ)-$$"
REPORT="Library/Caches/profile-session.json"
# Prints the device the report at $1 says played, after checking it is the
# report of run label $2; prints nothing and returns 1 for a stale or
# unreadable one.
report_device() {
  python3 - "$1" "$2" <<'PY'
import json, re, sys
try:
    r = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    sys.exit(1)
if not isinstance(r, dict) or r.get("run") != sys.argv[2]:
    sys.exit(1)
m = re.match(r"dev=([^|]*)", r.get("music_state") or "")
print(m.group(1) if m else "")
PY
}

n=1
while [ "$n" -le "$RUNS" ]; do
  trace="$OUT/run-$n.trace"
  # Only output from this recording may satisfy the trace check below.
  rm -rf "$trace" "$OUT/run-$n.toc.xml" "$OUT/run-$n.session.json"
  echo "profile-session: run $n of $RUNS -- recording (limit $TIME_LIMIT)"
  started="$(date +%s)"
  status=0
  # xctrace's status is recorded, not trusted: it exits non-zero for a target
  # that ends itself, which is how every run here ends. The trace is the proof.
  xcrun xctrace record "${RECORD_WITH[@]}" --device "$UDID" \
    --time-limit "$TIME_LIMIT" --output "$trace" --run-name "run-$n" --no-prompt \
    --env "WADDLE_PROFILE_GAME=$GAME" --env "WADDLE_PROFILE_DEMO=$DEMO" \
    --env "WADDLE_PROFILE_MODE=$MODE" --env "WADDLE_PROFILE_RUN=$RUN_LABEL-$n" \
    --launch -- "$BUNDLE_ID" > "$OUT/run-$n.xctrace.log" 2>&1 || status=$?
  seconds="$(( $(date +%s) - started ))"
  [ -d "$trace" ] || die "run $n left no trace (xctrace exit $status); see $OUT/run-$n.xctrace.log"
  # Above 128 the shell is reporting a signal: xctrace itself died, as it
  # does saving a 'Power Profiler' template recording with Xcode 27.1. It
  # leaves a .trace folder that nothing can open, which the check above
  # would take for a recording.
  if [ "$status" -gt 128 ]; then
    die "run $n: xctrace itself died (signal $(( status - 128 ))), so $trace is not a" \
        "complete recording; see $OUT/run-$n.xctrace.log. For the Power Profiler," \
        "record with --instrument 'Power Profiler' instead of --template."
  fi
  # The table of contents names the schemas a later `xctrace export --xpath`
  # can pull numbers from. Welcome when it works, never a reason to fail.
  toc=""
  if xcrun xctrace export --input "$trace" --toc --output "$OUT/run-$n.toc.xml" >> "$OUT/run-$n.xctrace.log" 2>&1; then
    toc="run-$n.toc.xml"
  else
    echo "profile-session: note: could not export a table of contents for run $n"
  fi
  # The session report. A run with none (the app was killed, as the
  # memory-limit run may be) is recorded as having none, not refused: the
  # trace still shows what happened. A run that played other music is.
  report="" played=""
  if from_app "$REPORT" "$OUT/run-$n.session.json" \
     && played="$(report_device "$OUT/run-$n.session.json" "$RUN_LABEL-$n")"; then
    report="run-$n.session.json"
  else
    rm -f "$OUT/run-$n.session.json"
    echo "profile-session: warning: run $n left no session report of its own (did the app exit early?)"
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$n" "run-$n.trace" "$status" "$seconds" "$toc" \
    "$report" "$played" >> "$TMP/runs.tsv"
  if [ -n "$report" ] && [ "$played" != "$MIDI_PLAYER" ]; then
    write_conditions
    die "run $n played '$played', not '$MIDI_PLAYER': it is not the measurement asked for." \
        "See $OUT/run-$n.session.json (music_state names any fallback)."
  fi
  echo "profile-session: run $n done in ${seconds}s (xctrace exit $status)${played:+, music: $played}"
  n=$(( n + 1 ))
done
write_conditions

if [ "$PLUMBING" = 1 ]; then echo "*** $NOTE ***"; fi
echo "profile-session: $RUNS traces and conditions.json in $OUT"
