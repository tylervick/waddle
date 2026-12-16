#!/bin/bash
# Tests for Scripts/build-creative-assets.py, and for the two images it drew.
#
# Runs the real generator into a temp dir against the committed wordmark and
# the pinned Freedoom 0.13.0 freedoom1.wad, whose BRICK9 and NUKAGE1 are the
# header's wall and pool. The WAD is gitignored, so it is fetched (checksum
# checked, by Scripts/fetch-freedoom.sh) when it is not already staged; the
# header is never skipped, since a guard that skips fails open. The committed
# PNGs must be what it draws, at the sizes App Store
# Connect takes, with no alpha channel; and it must refuse artwork that leaves
# the safe area, because the store crops there without saying so.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# Lock first, then the download, then the tests, so a failure says which it
# is; the same order as test-build-mark.sh.
LOCKED_SCRIPT=Scripts/build-creative-assets.py
cd "$ROOT"
uv lock --check --offline --quiet --script "$LOCKED_SCRIPT" 2> "$TMP/lock.err" \
    || fail "$LOCKED_SCRIPT.lock does not match the script's metadata; run \`uv lock --script $LOCKED_SCRIPT\` and commit it: $(cat "$TMP/lock.err")"
uv sync --locked --quiet --script "$LOCKED_SCRIPT" 2> "$TMP/fetch.err" \
    || fail "FETCH FAILED, not a test failure: could not install the locked packages for $LOCKED_SCRIPT: $(cat "$TMP/fetch.err")"
PY_LOCKED="$(uv python find --script "$LOCKED_SCRIPT")" \
    || fail "uv python find gave no interpreter for $LOCKED_SCRIPT's environment"
pass "the locked packages are installed"

WAD=App/Resources/GameData/freedoom1.wad
if [ ! -f "$WAD" ]; then
    Scripts/fetch-freedoom.sh > "$TMP/freedoom.log" 2>&1 \
        || fail "FETCH FAILED, not a test failure: Scripts/fetch-freedoom.sh could not stage $WAD: $(tail -5 "$TMP/freedoom.log")"
fi
pass "Freedoom's freedoom1.wad is staged"

"$PY_LOCKED" "$LOCKED_SCRIPT" --out-dir "$TMP" --universal >/dev/null || fail "the generator exited non-zero"
pass "the generator runs, with every element inside its safe area"

# The comparison, kept in a file so the cases below can run it against
# tampered copies of the committed images.
cat > "$TMP/compare.py" <<'PY'
import sys
from pathlib import Path
import numpy as np
from PIL import Image
drawn, committed = map(Path, sys.argv[1:])
sizes = {"product-page-header": (3840, 1646), "search-results": (3840, 2560), "universal": (5244, 2950)}
for name, size in sizes.items():
    image = Image.open(drawn / f"{name}.png")
    if image.format != "PNG" or image.size != size or image.mode != "RGB" or "transparency" in image.info:
        sys.exit(f"FAIL: {name} is {image.format} {image.size} {image.mode}, expected an opaque {size} PNG")
    if name == "universal":
        continue  # drawn on request, not committed
    kept = Image.open(committed / f"{name}.png")
    if kept.format != "PNG" or kept.size != size or kept.mode != "RGB" or "transparency" in kept.info:
        sys.exit(f"FAIL: the committed {name}.png is {kept.format} {kept.size} {kept.mode}, "
                 f"expected an opaque {size} PNG")
    # Exact: the generator has no randomness and no dithering, so the same
    # pinned inputs and locked packages draw the same pixels on any machine.
    # Any tolerance would let a small edit to the artwork through.
    off = int((np.asarray(image) != np.asarray(kept)).any(2).sum())
    if off:
        sys.exit(f"FAIL: the committed {name}.png is not what the generator draws ({off} pixels differ); "
                 "run Scripts/build-creative-assets.py and commit the result")
PY
"$PY_LOCKED" "$TMP/compare.py" "$TMP" docs/app-store/creative-assets || exit 1
pass "the committed images are what it draws, at the store's sizes, with no alpha"

# The comparison refuses a committed image with one pixel changed, and one
# that is not a PNG under a .png name.
for name in product-page-header search-results; do
    rm -rf "$TMP/tampered" && mkdir "$TMP/tampered"
    cp docs/app-store/creative-assets/*.png "$TMP/tampered/"
    "$PY_LOCKED" - "$TMP/tampered/$name.png" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1])
r, g, b = image.getpixel((1000, 1000))
image.putpixel((1000, 1000), (r ^ 1, g, b))
image.save(sys.argv[1])
PY
    if "$PY_LOCKED" "$TMP/compare.py" "$TMP" "$TMP/tampered" 2> "$TMP/tampered.err"; then
        fail "a committed $name.png with one pixel changed was accepted"
    fi
    grep -q "$name.png is not what the generator draws (1 pixels differ)" "$TMP/tampered.err" \
        || fail "the one-pixel change to $name.png was refused for another reason: $(cat "$TMP/tampered.err")"
done
pass "a committed image with one pixel changed is refused"

rm -rf "$TMP/tampered" && mkdir "$TMP/tampered"
cp docs/app-store/creative-assets/*.png "$TMP/tampered/"
"$PY_LOCKED" -c 'import sys; from PIL import Image; Image.open(sys.argv[1]).save(sys.argv[1], "TIFF")' \
    "$TMP/tampered/search-results.png"
if "$PY_LOCKED" "$TMP/compare.py" "$TMP" "$TMP/tampered" 2> "$TMP/tampered.err"; then
    fail "a committed search-results.png that is not a PNG was accepted"
fi
grep -q "committed search-results.png is TIFF" "$TMP/tampered.err" \
    || fail "the non-PNG search-results.png was refused for another reason: $(cat "$TMP/tampered.err")"
pass "a committed image that is not a PNG is refused"

# The safe-area refusal, on a copy with the caption set too large to fit.
mkdir -p "$TMP/copy/Scripts" "$TMP/copy/Design"
cp Design/waddle-wordmark.png "$TMP/copy/Design/"
sed 's|size, gap = 30, 90|size, gap = 40, 90|' "$LOCKED_SCRIPT" > "$TMP/copy/$LOCKED_SCRIPT"
cmp -s "$LOCKED_SCRIPT" "$TMP/copy/$LOCKED_SCRIPT" && fail "the test could not enlarge the caption; update its sed"
# The copy imports the shared WAD reader from the real Scripts/, which also
# finds FreedoomRelease's pin in the real tree.
if PYTHONPATH="$ROOT/Scripts" "$PY_LOCKED" "$TMP/copy/$LOCKED_SCRIPT" --wad "$WAD" --out-dir "$TMP/large" > /dev/null 2> "$TMP/large.err"; then
    fail "a caption outside the safe area was accepted"
fi
grep -q "the caption .* leaves the safe area" "$TMP/large.err" || fail "refused for another reason: $(cat "$TMP/large.err")"
pass "artwork outside the safe area is refused"

# Any other WAD is refused, so the header cannot drift with a new Freedoom.
printf 'IWAD\0\0\0\0\14\0\0\0' > "$TMP/other.wad"
if "$PY_LOCKED" "$LOCKED_SCRIPT" --wad "$TMP/other.wad" --out-dir "$TMP/other" > /dev/null 2> "$TMP/other.err"; then
    fail "a WAD that is not Freedoom 0.13.0's freedoom1.wad was accepted"
fi
grep -q "not Freedoom 0.13.0's" "$TMP/other.err" || fail "refused for another reason: $(cat "$TMP/other.err")"
pass "a WAD other than the pinned freedoom1.wad is refused"

echo "all build-creative-assets tests passed"
