#!/bin/bash
# Captures the game frame the App Store search-results image shows, into
# docs/app-store/creative-assets/source/ingame-frame.png.
#
# Apple holds creative assets to a 4+ rating whatever the app's own rating:
# no gore, and no weapon pointed at a person. Where E1M1 starts, a corpse lies
# in front of the player, so the 05-ingame screenshot cannot be used and must
# not be painted over. Instead the player starts somewhere clean. This script
# writes a WAD holding one Freedoom map in E1M1's slot with a single change,
# the player 1 start's position and angle, and the engine loads it through the
# existing WADDLE_TEST_PWAD_1 seam. Every pixel is the app drawing Freedoom.
#
# The shot is ScreenshotCaptureTests/testA_InGameScreens, the same test that
# takes 05-ingame, on a simulator of this script's own that it deletes.
#
# LOOK AT THE RESULT before committing it. Nothing here can tell that a frame
# holds no corpse and no monster.
#
# Usage:
#   Scripts/capture-screenshots.sh prepare     # once: builds the app and tests
#   Scripts/capture-creative-frame.sh
#   Scripts/build-creative-assets.py
#
# Env: WADDLE_CREATIVE_START   "MAP X Y ANGLE" of the start to use
#      WADDLE_CREATIVE_FRAME   where to write the frame
#      WADDLE_CREATIVE_IOS     the iOS runtime to use (default 27.0)
set -euo pipefail
cd "$(dirname "$0")/.."

# Freedoom 0.13.0's E1M8, at the foot of a stone stairway. Coordinates belong
# to that release: after a Freedoom bump, look again.
START="${WADDLE_CREATIVE_START:-E1M8 2504 304 180}"
OUT="${WADDLE_CREATIVE_FRAME:-docs/app-store/creative-assets/source/ingame-frame.png}"
IOS="${WADDLE_CREATIVE_IOS:-27.0}"
IWAD="App/Resources/GameData/freedoom1.wad"
DERIVED="App/build"
# The 6.9" size class, as in capture-screenshots.sh: 2868x1320.
DEVICE_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max"

[ -s "$IWAD" ] || { echo "error: $IWAD is missing; run: mise run fetch-freedoom" >&2; exit 1; }
[ -d "$DERIVED/Build/Products/Debug-iphonesimulator/Waddle.app" ] \
    || { echo "error: nothing built; run: Scripts/capture-screenshots.sh prepare" >&2; exit 1; }

TMP="$(mktemp -d)"; UDID=""
cleanup() {
    if [ -n "$UDID" ]; then
        xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
        xcrun simctl delete "$UDID" || echo "warning: could not delete simulator $UDID" >&2
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

# shellcheck disable=SC2086 # START is four words on purpose
python3 - "$IWAD" "$TMP/start.wad" $START <<'PYEOF'
import struct, sys
iwad, out, name, x, y, angle = sys.argv[1:]
data = open(iwad, "rb").read()
count, at = struct.unpack("<ii", data[4:12])
lumps = [struct.unpack("<ii8s", data[at + 16 * i:at + 16 * i + 16]) for i in range(count)]
first = [n.rstrip(b"\0").decode("latin1") for _, _, n in lumps].index(name)
body, directory = b"", b""
for k, (pos, size, lump) in enumerate(lumps[first:first + 11]):  # marker + THINGS ... BLOCKMAP
    blob = bytearray(data[pos:pos + size])
    if k == 0:
        lump = b"E1M1"                                          # what WADDLE_TEST_WARP starts
    if k == 1:
        starts = [i for i in range(0, len(blob), 10) if struct.unpack_from("<h", blob, i + 6)[0] == 1]
        if lump.rstrip(b"\0") != b"THINGS" or len(starts) != 1:
            sys.exit(f"error: {name} does not have exactly one player 1 start")
        struct.pack_into("<hhh", blob, starts[0], int(x), int(y), int(angle))
    directory += struct.pack("<ii8s", 12 + len(body), len(blob), lump)
    body += blob
open(out, "wb").write(struct.pack("<4sii", b"PWAD", 11, 12 + len(body)) + body + directory)
PYEOF

NAME="Waddle creative frame $$"
UDID="$(xcrun simctl create "$NAME" "$DEVICE_TYPE" "com.apple.CoreSimulator.SimRuntime.iOS-${IOS//./-}")"
# A simulator that has never booted spends minutes rendering wallpapers, and
# xcodebuild sits silent behind it (nine minutes, until it was killed, on the
# first run of this script). This boots it and waits that out.
Scripts/prepare-ui-test-simulator.sh "$NAME" "$IOS"

TEST_RUNNER_WADDLE_SCREENSHOT_CAPTURE=1 \
TEST_RUNNER_WADDLE_SCREENSHOT_START_WAD="$TMP/start.wad" \
xcodebuild test-without-building \
    -project App/Waddle.xcodeproj -scheme Waddle \
    -destination "platform=iOS Simulator,id=$UDID" \
    -only-testing:WaddleUITests/ScreenshotCaptureTests/testA_InGameScreens \
    -derivedDataPath "$DERIVED" -resultBundlePath "$TMP/shot.xcresult" -quiet

xcrun xcresulttool export attachments --path "$TMP/shot.xcresult" --output-path "$TMP/shots"
python3 - "$TMP/shots" "$TMP/frame.png" <<'PYEOF'
import json, os, shutil, sys
src, dst = sys.argv[1:]
found = [a["exportedFileName"] for t in json.load(open(os.path.join(src, "manifest.json")))
         for a in t.get("attachments", []) if a.get("suggestedHumanReadableName", "").startswith("05-ingame")]
if len(found) != 1:
    sys.exit(f"error: expected one 05-ingame shot, got {len(found)}")
shutil.copy(os.path.join(src, found[0]), dst)
PYEOF
# XCUIScreen can hand back a portrait buffer of a landscape screen.
turn=0
[ "$(sips -g pixelHeight "$TMP/frame.png" | awk '/pixelHeight/ {print $2}')" = 2868 ] && turn=270
mkdir -p "$(dirname "$OUT")"
xcrun swift Scripts/opaque-png.swift "$TMP/frame.png" "$OUT" "$turn"
echo "wrote $OUT -- look at it: no corpse, no blood, nobody in the sights"
