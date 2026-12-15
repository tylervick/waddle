#!/usr/bin/env -S uv run --quiet --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow==13.0.0"]
# ///
"""Extract the menus' wall and liquid from Freedoom Phase 1 (#707).

Run rarely and deliberately: its output is committed to App/Assets.xcassets,
as `extract-freedoom-titlepic.py`'s is. An app build has no WAD
(`Scripts/fetch-freedoom.sh` stages one for tests and scripts only), so the
app never reads Freedoom at build time or at runtime; it draws these images.

What it writes, one image set per texture, each a vertical strip of the
texture repeated once per COLORMAP light level, lightest level at the top:

  BackdropBRICK9    the wall texture BRICK9, composed from its patches through
                    TEXTURE1 (or TEXTURE2) and PNAMES, at WALL_LEVELS
  BackdropNUKAGE1-3 the flats NUKAGE1, NUKAGE2 and NUKAGE3, at POOL_LEVELS

Every texel is already in colour (COLORMAP, then PLAYPAL's first palette), so
the app never reads PLAYPAL or COLORMAP itself. `WallBackdrop.swift` holds the
same level ranges; change them together.

The WAD must be the Freedoom 0.13.0 `freedoom1.wad` the app pins: its SHA-1
is read from `FreedoomRelease.wadSHA1s` in App/Sources/Library/GetFreedoom.swift,
and any other WAD is refused, so the committed images can only come from the
release the app already credits.

Freedoom is BSD-licensed; NOTICES.md's Freedoom entry names these textures.

    Scripts/extract-freedoom-textures.py
"""
import argparse, hashlib, json, re, struct, sys
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
PIN_SOURCE = ROOT / "App/Sources/Library/GetFreedoom.swift"

# The light levels WallBackdrop draws. The wall: 9 at the lamp to 21 away from
# it, 24 for the course edge at the horizon, and each of those up to
# WALL_MAX_DARKENING whole steps darker. The pool: 0 near to 7 far.
WALL_MAX_DARKENING = 4
WALL_LEVELS = range(9, 24 + WALL_MAX_DARKENING + 1)
POOL_LEVELS = range(0, 8)

WALL = "BRICK9"
FLATS = ("NUKAGE1", "NUKAGE2", "NUKAGE3")


def pinned_sha1() -> str:
    """freedoom1.wad's SHA-1 as FreedoomRelease pins it, so there is one pin."""
    text = PIN_SOURCE.read_text()
    m = re.search(r'"([0-9a-f]{40})",\s*//\s*freedoom1\.wad', text)
    if not m:
        sys.exit(f"error: no freedoom1.wad SHA-1 in {PIN_SOURCE.relative_to(ROOT)}'s FreedoomRelease.wadSHA1s")
    return m.group(1)


class Wad:
    def __init__(self, data: bytes):
        sig, n, off = struct.unpack("<4sii", data[:12])
        if sig not in (b"IWAD", b"PWAD"):
            sys.exit(f"error: not a WAD (magic {sig!r})")
        self.data = data
        self.dir: list[tuple[str, int, int]] = []
        for i in range(n):
            fp, sz, nm = struct.unpack("<ii8s", data[off + i * 16 : off + i * 16 + 16])
            self.dir.append((nm.rstrip(b"\0").decode("ascii", "replace").upper(), fp, sz))

    def lump(self, name: str, between: tuple[str, str] | None = None) -> bytes:
        """The last lump of that name, as the engine finds it; between markers if given."""
        entries = self.dir
        if between:
            names = [d[0] for d in entries]
            if between[0] not in names or between[1] not in names:
                sys.exit(f"error: this WAD has no {between[0]}/{between[1]} markers")
            entries = entries[names.index(between[0]) + 1 : names.index(between[1])]
        for nm, fp, sz in reversed(entries):
            if nm == name:
                return self.data[fp : fp + sz]
        sys.exit(f"error: {name} is absent from this WAD.")

    def has(self, name: str) -> bool:
        return any(d[0] == name for d in self.dir)

    def patch(self, name: str) -> tuple[int, int, dict[tuple[int, int], int]]:
        """A DOOM patch's opaque pixels as {(x, y): palette index}."""
        b = self.lump(name)
        if b[:8] == b"\x89PNG\r\n\x1a\n":
            sys.exit(f"error: patch {name} is a PNG here; this script decodes DOOM patches only.")
        w, h, _, _ = struct.unpack("<hhhh", b[:8])
        px = {}
        for x, p in enumerate(struct.unpack(f"<{w}I", b[8 : 8 + 4 * w])):
            while b[p] != 0xFF:
                top, length = b[p], b[p + 1]
                for i, c in enumerate(b[p + 3 : p + 3 + length]):
                    px[(x, top + i)] = c
                p += length + 4
        return w, h, px

    def texture(self, name: str) -> tuple[int, int, list[int]]:
        """A wall texture composed from its patches, the way R_GenerateComposite does."""
        pb = self.lump("PNAMES")
        (count,) = struct.unpack("<i", pb[:4])
        pnames = [pb[4 + 8 * i : 12 + 8 * i].rstrip(b"\0").decode("ascii").upper() for i in range(count)]
        for table in ("TEXTURE1", "TEXTURE2"):
            if not self.has(table):
                continue
            tb = self.lump(table)
            (m,) = struct.unpack("<i", tb[:4])
            for q in struct.unpack(f"<{m}i", tb[4 : 4 + 4 * m]):
                nm, _, w, h, _, pc = struct.unpack("<8sihhih", tb[q : q + 22])
                if nm.rstrip(b"\0").decode("ascii").upper() != name:
                    continue
                pixels = [0] * (w * h)
                for j in range(pc):
                    ox, oy, pi, _, _ = struct.unpack("<hhhhh", tb[q + 22 + 10 * j : q + 32 + 10 * j])
                    _, _, px = self.patch(pnames[pi])
                    for (x, y), c in px.items():
                        tx, ty = ox + x, oy + y
                        if 0 <= tx < w and 0 <= ty < h:
                            pixels[ty * w + tx] = c
                return w, h, pixels
        sys.exit(f"error: texture {name} is in neither TEXTURE1 nor TEXTURE2.")

    def flat(self, name: str) -> tuple[int, int, list[int]]:
        b = self.lump(name, between=("F_START", "F_END"))
        if len(b) < 4096:
            sys.exit(f"error: flat {name} is {len(b)} bytes, not a 64x64 flat.")
        return 64, 64, list(b[:4096])


def strip(texture: tuple[int, int, list[int]], levels: range, palette: bytes, colormap: bytes) -> Image.Image:
    """The texture once per light level, stacked top to bottom, in colour."""
    w, h, pixels = texture
    im = Image.new("RGB", (w, h * len(levels)))
    out = []
    for level in levels:
        table = colormap[level * 256 : level * 256 + 256]
        for c in pixels:
            i = table[c] * 3
            out.append(tuple(palette[i : i + 3]))
    im.putdata(out)
    return im


def contents(filename: str) -> str:
    """The image set's Contents.json: drawn at its own pixels, never re-encoded lossily."""
    return json.dumps({
        "images": [{"filename": filename, "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1},
        "properties": {"compression-type": "lossless", "template-rendering-intent": "original"},
    }, indent=2) + "\n"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--wad", default=str(ROOT / "App/Resources/GameData/freedoom1.wad"))
    ap.add_argument("--out", default=str(ROOT / "App/Assets.xcassets"),
                    help="the asset catalogue to write the image sets into")
    a = ap.parse_args()

    wad_path = Path(a.wad)
    if not wad_path.is_file():
        sys.exit(f"error: {wad_path} is missing; run `Scripts/fetch-freedoom.sh` first.")
    data = wad_path.read_bytes()
    want, got = pinned_sha1(), hashlib.sha1(data).hexdigest()
    if got != want:
        sys.exit(f"error: {wad_path} has SHA-1 {got}, not the freedoom1.wad FreedoomRelease pins ({want}); "
                 "refusing to draw the app's textures from another WAD.")
    wad = Wad(data)
    palette = wad.lump("PLAYPAL")[:768]
    colormap = wad.lump("COLORMAP")
    if len(palette) < 768 or len(colormap) < 34 * 256:
        sys.exit("error: PLAYPAL or COLORMAP is truncated in this WAD.")

    jobs = [(WALL, wad.texture(WALL), WALL_LEVELS)] + [(f, wad.flat(f), POOL_LEVELS) for f in FLATS]
    out = Path(a.out)
    for name, texture, levels in jobs:
        folder = out / f"Backdrop{name}.imageset"
        folder.mkdir(parents=True, exist_ok=True)
        filename = f"{name.lower()}.png"
        im = strip(texture, levels, palette, colormap)
        im.save(folder / filename, optimize=True)
        (folder / "Contents.json").write_text(contents(filename))
        print(f"  {name} {texture[0]}x{texture[1]}, levels {levels.start}-{levels.stop - 1} -> {folder / filename}")


if __name__ == "__main__":
    main()
