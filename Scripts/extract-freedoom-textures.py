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

The WAD is read through `Scripts/freedoom_wad.py`, the reader
`build-creative-assets.py` shares: it refuses any WAD but the Freedoom 0.13.0
`freedoom1.wad` that `FreedoomRelease` pins (App/Sources/Library/GetFreedoom.swift),
so the committed images can only come from the release the app already
credits, and it looks lumps up as the engine does.

Freedoom is BSD-licensed; NOTICES.md's Freedoom entry names these textures.

    Scripts/extract-freedoom-textures.py
"""
import argparse, json, sys
from pathlib import Path
from PIL import Image

from freedoom_wad import DEFAULT_WAD, Wad

ROOT = Path(__file__).resolve().parent.parent

# The light levels WallBackdrop draws. The wall: 9 at the lamp to 21 away from
# it, 24 for the course edge at the horizon, each of those whole steps darker
# for a menu that asks (#710, #711: 9 steps), and never past COLORMAP's darkest
# level, 31, where WallBackdropComposer stops too. The pool: 0 near to 7 far.
DARKEST_LEVEL = 31
WALL_LEVELS = range(9, DARKEST_LEVEL + 1)
POOL_LEVELS = range(0, 8)

WALL = "BRICK9"
FLATS = ("NUKAGE1", "NUKAGE2", "NUKAGE3")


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
    ap.add_argument("--wad", default=str(DEFAULT_WAD))
    ap.add_argument("--out", default=str(ROOT / "App/Assets.xcassets"),
                    help="the asset catalogue to write the image sets into")
    a = ap.parse_args()

    wad = Wad.open_pinned(Path(a.wad))
    palette, colormap = wad.palette(), wad.colormap()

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
