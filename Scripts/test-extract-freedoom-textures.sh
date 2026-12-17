#!/bin/bash
# Tests for Scripts/extract-freedoom-textures.py, and for the images it drew
# into App/Assets.xcassets (#707): the menus' BRICK9 wall and NUKAGE liquid.
#
# Runs the real extractor into a temp dir against the pinned Freedoom 0.13.0
# freedoom1.wad. The WAD is gitignored, so it is fetched (checksum checked, by
# Scripts/fetch-freedoom.sh) when it is not already staged; nothing is
# skipped, since a guard that skips fails open. The committed image sets must
# be what it draws, pixel for pixel, and it must refuse any other WAD.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# Lock first, then the downloads, then the tests, so a failure says which it
# is; the same order as test-build-mark.sh.
LOCKED_SCRIPT=Scripts/extract-freedoom-textures.py
cd "$ROOT"
uv lock --check --offline --quiet --script "$LOCKED_SCRIPT" 2> "$TMP/lock.err" \
    || fail "$LOCKED_SCRIPT.lock does not match the script's metadata; run \`uv lock --script $LOCKED_SCRIPT\` and commit it: $(cat "$TMP/lock.err")"
uv sync --locked --quiet --script "$LOCKED_SCRIPT" 2> "$TMP/fetch.err" \
    || fail "FETCH FAILED, not a test failure: could not install the locked Pillow for $LOCKED_SCRIPT: $(cat "$TMP/fetch.err")"
PY_LOCKED="$(uv python find --script "$LOCKED_SCRIPT")" \
    || fail "uv python find gave no interpreter for $LOCKED_SCRIPT's environment"
pass "the locked Pillow is installed"

WAD=App/Resources/GameData/freedoom1.wad
if [ ! -f "$WAD" ]; then
    Scripts/fetch-freedoom.sh > "$TMP/freedoom.log" 2>&1 \
        || fail "FETCH FAILED, not a test failure: Scripts/fetch-freedoom.sh could not stage $WAD: $(tail -5 "$TMP/freedoom.log")"
fi
pass "Freedoom's freedoom1.wad is staged"

"$PY_LOCKED" "$LOCKED_SCRIPT" --wad "$WAD" --out "$TMP/drawn" > /dev/null || fail "the extractor exited non-zero"
pass "the extractor runs on the pinned WAD"

# 1. The comparison, kept in a file so the cases below can run it against
# tampered copies of the committed image sets.
cat > "$TMP/compare.py" <<'PY'
import sys
from pathlib import Path
from PIL import Image
drawn, committed = map(Path, sys.argv[1:])
# name: (texture width, height, light levels); WallBackdrop.swift slices the
# strips by the same numbers.
sets = {"BRICK9": (64, 128, 20), "NUKAGE1": (64, 64, 8), "NUKAGE2": (64, 64, 8), "NUKAGE3": (64, 64, 8)}
found = sorted(p.name for p in committed.glob("Backdrop*.imageset"))
if found != sorted(f"Backdrop{n}.imageset" for n in sets):
    sys.exit(f"FAIL: the catalogue's Backdrop image sets are {found}, expected one for each of {sorted(sets)}")
for name, (w, h, levels) in sets.items():
    folder = f"Backdrop{name}.imageset"
    for side in (drawn, committed):
        files = sorted(p.name for p in (side / folder).iterdir())
        if files != sorted(["Contents.json", f"{name.lower()}.png"]):
            sys.exit(f"FAIL: {side.name}/{folder} holds {files}")
    if (drawn / folder / "Contents.json").read_bytes() != (committed / folder / "Contents.json").read_bytes():
        sys.exit(f"FAIL: the committed {folder}/Contents.json is not what the extractor writes")
    images = []
    for side in (drawn, committed):
        try:
            image = Image.open(side / folder / f"{name.lower()}.png")
            image.load()
        except Exception as e:
            sys.exit(f"FAIL: {side.name}/{folder}/{name.lower()}.png does not decode: {e}")
        if image.format != "PNG" or image.mode != "RGB" or image.size != (w, h * levels) or "transparency" in image.info:
            sys.exit(f"FAIL: {side.name}/{folder}/{name.lower()}.png is {image.format} {image.mode} {image.size}, "
                     f"expected an opaque RGB PNG of {(w, h * levels)}")
        images.append(image.tobytes())
    # Exact: the extractor has no randomness and no resampling, so the pinned
    # WAD draws the same texels on any machine. Any tolerance would let an
    # edited texel through.
    off = sum(1 for i in range(0, len(images[0]), 3) if images[0][i:i + 3] != images[1][i:i + 3])
    if off:
        sys.exit(f"FAIL: the committed {name.lower()}.png is not what the extractor draws ({off} pixels differ); "
                 "run Scripts/extract-freedoom-textures.py and commit the result")
PY
mkdir "$TMP/committed"
cp -R App/Assets.xcassets/Backdrop*.imageset "$TMP/committed/"
"$PY_LOCKED" "$TMP/compare.py" "$TMP/drawn" "$TMP/committed" || exit 1
pass "the committed image sets are what the extractor draws"

# 2. The comparison refuses a committed strip with one pixel changed: an
# edited texel is the change it exists to catch.
for name in brick9 nukage1 nukage2 nukage3; do
    set_dir="Backdrop$(echo "$name" | tr '[:lower:]' '[:upper:]').imageset"
    rm -rf "$TMP/tampered" && cp -R "$TMP/committed" "$TMP/tampered"
    "$PY_LOCKED" - "$TMP/tampered/$set_dir/$name.png" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1])
r, g, b = image.getpixel((30, 40))
image.putpixel((30, 40), (r ^ 1, g, b))
image.save(sys.argv[1])
PY
    if "$PY_LOCKED" "$TMP/compare.py" "$TMP/drawn" "$TMP/tampered" 2> "$TMP/tampered.err"; then
        fail "a committed $name.png with one pixel changed was accepted"
    fi
    grep -q "$name.png is not what the extractor draws (1 pixels differ)" "$TMP/tampered.err" \
        || fail "the one-pixel change to $name.png was refused for another reason: $(cat "$TMP/tampered.err")"
done
pass "a committed strip with one pixel changed is refused"

# 3. One byte changed in the file: Pillow's CRC check or the pixels catch it.

rm -rf "$TMP/tampered" && cp -R "$TMP/committed" "$TMP/tampered"
"$PY_LOCKED" - "$TMP/tampered/BackdropBRICK9.imageset/brick9.png" <<'PY'
import sys
path = sys.argv[1]
data = bytearray(open(path, "rb").read())
data[len(data) // 2] ^= 0x01
open(path, "wb").write(bytes(data))
PY
if "$PY_LOCKED" "$TMP/compare.py" "$TMP/drawn" "$TMP/tampered" 2> "$TMP/tampered.err"; then
    fail "a committed brick9.png with one byte changed was accepted"
fi
pass "a committed strip with one byte changed is refused"

# 4. Contents.json is generated too: "automatic" compression could let the
# catalogue re-encode the strips lossily, and the backdrop slices them by texel.

rm -rf "$TMP/tampered" && cp -R "$TMP/committed" "$TMP/tampered"
sed 's/"lossless"/"automatic"/' "$TMP/committed/BackdropNUKAGE2.imageset/Contents.json" \
    > "$TMP/tampered/BackdropNUKAGE2.imageset/Contents.json"
if "$PY_LOCKED" "$TMP/compare.py" "$TMP/drawn" "$TMP/tampered" 2> "$TMP/tampered.err"; then
    fail "a committed Contents.json that lets the catalogue compress lossily was accepted"
fi
pass "a committed Contents.json that differs is refused"

# The pin as the app's Swift source writes it, for the refusals below and
# case 7.
want="$(grep -Eo '"[0-9a-f]{40}",[[:space:]]*//[[:space:]]*freedoom1\.wad' App/Sources/Library/GetFreedoom.swift | grep -Eo '[0-9a-f]{40}')"
[ -n "$want" ] || fail "GetFreedoom.swift pins no freedoom1.wad SHA-1"

# 5. Another WAD is refused: the pinned one with one byte changed (same size,
# same lumps, so only the hash tells them apart), and nothing is written.
cp "$WAD" "$TMP/other.wad"
"$PY_LOCKED" - "$TMP/other.wad" <<'PY'
import sys
path = sys.argv[1]
data = bytearray(open(path, "rb").read())
data[-1] ^= 0x01
open(path, "wb").write(bytes(data))
PY
if "$PY_LOCKED" "$LOCKED_SCRIPT" --wad "$TMP/other.wad" --out "$TMP/other" > /dev/null 2> "$TMP/other.err"; then
    fail "a WAD whose SHA-1 is not the pinned freedoom1.wad's was accepted"
fi
grep -q "freedoom1.wad ($want) that FreedoomRelease pins" "$TMP/other.err" \
    || fail "the other WAD was refused for another reason: $(cat "$TMP/other.err")"
[ ! -e "$TMP/other" ] || fail "the refused WAD still wrote image sets"
pass "a WAD that is not the pinned freedoom1.wad is refused, and writes nothing"

# 6. A WAD with no lumps is refused by its hash before anything parses it.
printf 'PWAD\0\0\0\0\x0c\0\0\0' > "$TMP/empty.wad"
if "$PY_LOCKED" "$LOCKED_SCRIPT" --wad "$TMP/empty.wad" --out "$TMP/empty" > /dev/null 2> "$TMP/empty.err"; then
    fail "an empty PWAD was accepted"
fi
grep -q "freedoom1.wad ($want) that FreedoomRelease pins" "$TMP/empty.err" \
    || fail "the empty PWAD was refused for another reason: $(cat "$TMP/empty.err")"
pass "an empty PWAD is refused by its hash"

# 7. The pin is read from FreedoomRelease, so the two cannot drift apart: the
# script finds the same SHA-1 the app's Swift source pins.
got="$(shasum -a 1 "$WAD" | awk '{print $1}')"
[ "$want" = "$got" ] || fail "the staged $WAD ($got) is not the one FreedoomRelease pins ($want)"
pass "the staged WAD is the one FreedoomRelease pins"

# 8. The shared reader (Scripts/freedoom_wad.py, which build-creative-assets.py
# uses too) looks lumps up as the engine does: the LAST lump of a name, and a
# flat only between F_START and F_END. The pinned WAD has no duplicate that
# would show the difference, so a built PWAD does: a first-lump reader, or a
# flat taken from outside the namespace, fails here.
"$PY_LOCKED" - "$ROOT/Scripts" <<'PY' || fail "the shared WAD reader does not look lumps up as the engine does"
import struct, sys
sys.path.insert(0, sys.argv[1])
from freedoom_wad import Wad
lumps = [("PLAYPAL", b"first"), ("PLAYPAL", b"last"),
         ("NUKAGE1", b"\x01" * 4096),
         ("F_START", b""), ("NUKAGE1", b"\x02" * 4096), ("F_END", b""),
         ("NUKAGE2", b"\x03" * 4096)]
body, directory, at = b"", b"", 12
for name, data in lumps:
    directory += struct.pack("<ii8s", at, len(data), name.encode())
    body += data
    at += len(data)
wad = Wad(b"PWAD" + struct.pack("<ii", len(lumps), at) + body + directory)
assert wad.lump("PLAYPAL") == b"last", "a lump name must resolve to its last lump"
assert wad.flat("NUKAGE1")[2] == [2] * 4096, "a flat must come from between F_START and F_END"
try:
    wad.flat("NUKAGE2")
except SystemExit:
    pass
else:
    raise AssertionError("a lump outside F_START/F_END must not be a flat")
PY
pass "the shared reader takes the last lump of a name, and flats only from F_START..F_END"

echo "All extract-freedoom-textures tests passed."
