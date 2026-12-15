#!/usr/bin/env -S uv run --quiet --script
# /// script
# requires-python = ">=3.12"
# dependencies = ["numpy==2.5.5", "pillow==13.0.0"]
# ///
"""Draw the App Store creative assets: the product page header and the
search-results image.

    Scripts/build-creative-assets.py                  both, into docs/app-store/creative-assets/
    Scripts/build-creative-assets.py --out-dir DIR    both, somewhere else
    Scripts/build-creative-assets.py --universal      also the 16:9 universal variant of the header

Offline: it reads Design/waddle-wordmark.png and Freedoom 0.13.0's
freedoom1.wad, which `mise run fetch-freedoom` stages (checksum checked) and
this file refuses at any other SHA-1. The header's wall and pool are that
WAD's BRICK9 texture and NUKAGE1 flat, through its own PLAYPAL and COLORMAP;
the automap's lines are in this file. The dependencies are locked in Scripts/build-creative-assets.py.lock; after changing a pin, run
`uv lock --script Scripts/build-creative-assets.py`.

Three rules this file exists to hold (sources, sizes and open questions are in
docs/learnings/app-store-creative-assets-are-held-to-4-plus.md):

  1. The wordmark and the lettering stay inside Apple's art safe area. `keep`
     fails the build when one does not. The map around the words may be
     cropped.
  2. Only Freedoom's art, no commercial game's: its map, its wall and its
     liquid. Freedoom is BSD-licensed, and clause 3 keeps its name out of
     the artwork; the app's NOTICES.md carries its notice.
  3. No alpha channel, and exact sizes: App Store Connect refuses the rest.
"""
import argparse
import hashlib
import struct
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs/app-store/creative-assets"
WORDMARK = ROOT / "Design/waddle-wordmark.png"  # 89x15, one source pixel per cell
GREEN = (119, 255, 111)  # the mark's tint
# The header's wall and pool are read from the Freedoom 0.13.0 the repo pins
# (Scripts/fetch-freedoom.sh stages it, checksum checked), and refused at any
# other SHA-1: the same one LibraryService and FreedoomRelease pin.
FREEDOOM1 = ROOT / "App/Resources/GameData/freedoom1.wad"
FREEDOOM1_SHA1 = "97bb88094a51457a8dcad98c58be22a2d0fa9a37"

# Canvas, and Apple's art safe area as (x, y, width, height).
HEADER = ((3840, 1646), (1097, 493, 1646, 661))
SEARCH = ((3840, 2560), (836, 765, 2168, 1030))
UNIVERSAL = ((5244, 2950), (1921, 660, 1402, 962))

# The automap of Freedoom's E1M1 where a new game starts, traced by hand from
# docs/app-store/screenshots/ipad-13/06-automap.png: pixels of that capture,
# measured from (1330, 650), in its own three line colours. The walkway's
# double lines are drawn as one.
ORANGE, PEACH, ROSE = (255, 128, 28), (255, 187, 147), (211, 116, 116)
AUTOMAP = [
    (ORANGE, [(297, 105), (220, 105), (220, 297), (257, 297), (257, 335), (797, 335), (910, 221), (910, 104),
              (834, 104)]),
    (ORANGE, [(297, 105), (297, 260), (411, 260)]),
    (ORANGE, [(750, 85), (834, 85)]),
    (ORANGE, [(182, 180), (182, 262)]),
    (PEACH, [(334, 260), (334, 181), (411, 181)]),
    (PEACH, [(728, 66), (752, 90), (752, 104), (680, 177), (416, 177), (416, 264), (719, 264), (838, 143),
             (838, 86), (861, 66)]),
    (PEACH, [(105, 125), (105, 163), (134, 163), (134, 104)]),
    (PEACH, [(105, 277), (134, 277), (134, 335)]),
    (ROSE, [(142, 104), (142, 143), (180, 143)]),
    (ROSE, [(142, 335), (142, 297), (180, 297)]),
    (ROSE, [(305, 67), (334, 67), (334, 105), (641, 105)]),
    (ROSE, [(220, 374), (411, 374)]),
    (ROSE, [(449, 411), (711, 411), (746, 374), (833, 374)]),
    (ROSE, [(939, 67), (939, 181), (977, 181)]),
    (ROSE, [(977, 335), (939, 335), (939, 374), (910, 374), (910, 460)]),
    (ROSE, [(1091, 163), (1091, 364)]),
    (PEACH, [(1034, 163), (1034, 192)]),
    (PEACH, [(1034, 221), (1034, 250)]),
    (PEACH, [(1091, 277), (1034, 277), (1034, 308)]),
    (PEACH, [(1091, 335), (1034, 335), (1034, 364)]),
]

# 5x7 letters drawn for this file, so no font licence is involved. Only the
# ones the caption uses.
LETTERS = {
    "A": "01110 10001 10001 11111 10001 10001 10001",
    "B": "11110 10001 10001 11110 10001 10001 11110",
    "D": "11110 10001 10001 10001 10001 10001 11110",
    "G": "01111 10000 10000 10011 10001 10001 01111",
    "I": "111 010 010 010 010 010 111",
    "N": "10001 11001 11001 10101 10011 10011 10001",
    "O": "01110 10001 10001 10001 10001 10001 01110",
    "R": "11110 10001 10001 11110 10100 10010 10001",
    "S": "01111 10000 10000 01110 00001 00001 11110",
    "U": "10001 10001 10001 10001 10001 10001 01110",
    "W": "10001 10001 10001 10101 10101 11011 10001",
    "Y": "10001 10001 01010 00100 00100 00100 00100",
    " ": "000 000 000 000 000 000 000",
}


def keep(what, box, safe):
    """Refuse artwork outside the safe area. `box` is left, top, right, bottom."""
    x, y, w, h = safe
    if box[0] < x or box[1] < y or box[2] > x + w or box[3] > y + h:
        raise SystemExit(f"error: {what} at {box} leaves the safe area {(x, y, x + w, y + h)}")


class Wad:
    """The few lumps of a Doom WAD the header needs: PLAYPAL, COLORMAP, wall
    textures (TEXTURE1, PNAMES and their patches) and flats."""

    def __init__(self, path):
        if not path.is_file():
            raise SystemExit(f"error: {path} is missing; run `mise run fetch-freedoom` first")
        self.data = path.read_bytes()
        digest = hashlib.sha1(self.data).hexdigest()
        if digest != FREEDOOM1_SHA1:
            raise SystemExit(f"error: {path} has SHA-1 {digest}, not Freedoom 0.13.0's {FREEDOOM1_SHA1}; "
                             "run `mise run fetch-freedoom`")
        count, offset = struct.unpack("<II", self.data[4:12])
        self.lumps = {}
        for i in range(count):
            at, size, name = struct.unpack("<II8s", self.data[offset + 16 * i:offset + 16 * i + 16])
            self.lumps.setdefault(name.split(b"\0")[0].decode().upper(), (at, size))
        self.palette = np.frombuffer(self.lump("PLAYPAL")[:768], np.uint8).reshape(256, 3)
        self.colormap = np.frombuffer(self.lump("COLORMAP"), np.uint8)[:34 * 256].reshape(34, 256)

    def lump(self, name):
        at, size = self.lumps[name]
        return self.data[at:at + size]

    def patch(self, name):
        """A patch as palette indices, -1 where it is transparent."""
        b = self.lump(name)
        w, h = struct.unpack("<HH", b[:4])
        out = np.full((h, w), -1, int)
        for x, at in enumerate(struct.unpack(f"<{w}I", b[8:8 + 4 * w])):
            while b[at] != 255:
                top, length = b[at], b[at + 1]
                out[top:top + length, x] = list(b[at + 3:at + 3 + length])
                at += length + 4
        return out

    def texture(self, name):
        names = self.lump("PNAMES")
        pnames = [names[4 + 8 * i:12 + 8 * i].split(b"\0")[0].decode().upper()
                  for i in range(struct.unpack("<I", names[:4])[0])]
        table = self.lump("TEXTURE1")
        count = struct.unpack("<I", table[:4])[0]
        for at in struct.unpack(f"<{count}I", table[4:4 + 4 * count]):
            tname, _, w, h, _, n = struct.unpack("<8sIHHIH", table[at:at + 22])
            if tname.split(b"\0")[0].decode().upper() != name:
                continue
            out = np.zeros((h, w), int)
            for j in range(n):
                px, py, p, _, _ = struct.unpack("<hhHHH", table[at + 22 + 10 * j:at + 32 + 10 * j])
                patch = self.patch(pnames[p])
                ys, xs = np.nonzero(patch >= 0)
                inside = (py + ys >= 0) & (py + ys < h) & (px + xs >= 0) & (px + xs < w)
                out[py + ys[inside], px + xs[inside]] = patch[ys[inside], xs[inside]]
            return out
        raise SystemExit(f"error: texture {name} is not in TEXTURE1")

    def flat(self, name):
        return np.frombuffer(self.lump(name)[:4096], np.uint8).reshape(64, 64).astype(int)


def outlined_wordmark():
    """The wordmark with a hard near-black outline, one cell wide and two deep
    below, so it holds against the brick."""
    a = np.array(Image.open(WORDMARK).convert("RGBA"))
    h, w = a.shape[:2]
    a[..., 3] = np.where(a[..., 3] > 127, 255, 0)
    out = np.zeros((h + 3, w + 2, 4), "uint8")
    edge = np.zeros((h + 3, w + 2), bool)
    for dx, dy in ((0, 1), (2, 1), (1, 0), (1, 2), (1, 3), (2, 3), (2, 2)):
        edge[dy:dy + h, dx:dx + w] |= a[..., 3] > 0
    out[edge] = (7, 7, 7, 255)
    solid = a[..., 3] > 0
    out[1:1 + h, 1:1 + w][solid] = a[solid]
    return out


def pool(wad, w, rows, cx, eye=62, focal=110, near=0, far=7, ox=9, oy=20):
    """NUKAGE1 seen the way the engine draws a floor: one distance and one
    COLORMAP light step per row, darker with distance."""
    flat, cm = wad.flat("NUKAGE1"), wad.colormap
    out = np.zeros((rows, w), int)
    for r in range(rows):
        d = eye * focal / (eye + r)
        level = int(np.clip(round(near + (far - near) * (d / focal - .35) / .65), near, far))
        xs = ((np.arange(w) - cx) * d / focal).astype(int) + ox
        out[r] = cm[level][flat[int(-d + oy) % 64, xs % 64]]
    return out


def brick_wall(wad, w, h, cx, lamp, shore):
    """BRICK9 tiled across, lit in whole brick courses through COLORMAP: bright
    near the lamp row and the middle, darker away from them and just above the
    pool, the way sector light steps."""
    tex = wad.texture("BRICK9")
    th, tw = tex.shape
    bricks = tex[np.arange(shore) % th][:, (np.arange(w) + 12) % tw]
    course, (bright, dark), halves = 16, (5, 15), (44, 72, 104)
    out, y = bricks.copy(), 0
    while y < shore:
        y2 = min(shore, y + course)
        away = max(0, (y + y2) / 2 - lamp) / course
        above = (shore - y2) / course
        level = min(dark, bright + int(away * (dark - bright) / 3.2))
        level = min(level, dark - (4 if above < .6 else 2 if above < 1.6 else 0))
        far = min(dark, level + 6)
        levels = np.full(w, far)
        for k in range(len(halves) - 1, -1, -1):
            levels[max(0, cx - halves[k]):min(w, cx + halves[k])] = level + k * (far - level) // len(halves)
        for x in range(w):
            out[y:y2, x] = wad.colormap[levels[x]][bricks[y:y2, x]]
        y = y2
    out[shore - 1] = wad.colormap[24][out[shore - 1]]
    return out


def wordmark_scene(wad, canvas, safe, cell):
    """The wordmark on Freedoom's BRICK9 wall over its NUKAGE1 pool, every
    texel one `cell`-px pixel."""
    width, height = canvas
    w, h = width // cell + 2, height // cell + 2
    mark = outlined_wordmark()
    mh, mw = mark.shape[:2]
    left = (w - mw) // 2
    top = (safe[1] + (safe[3] - mh * cell) // 2) // cell - 2
    shore = top + mh + 8
    cx = w // 2
    indices = np.concatenate([brick_wall(wad, w, shore, cx, top + 8, shore), pool(wad, w, h - shore, cx)])
    scene = wad.palette[indices].copy()
    solid = mark[..., 3] > 0
    scene[top:top + mh, left:left + mw][solid] = mark[solid][:, :3]

    # Enlarge by whole pixels, then centre the wordmark exactly.
    shift = left * cell + mw * cell // 2 - width // 2
    image = Image.fromarray(scene.astype("uint8")).resize((w * cell, h * cell), Image.NEAREST)
    image = image.crop((shift, 0, shift + width, height))
    keep("the wordmark", (left * cell - shift, top * cell, (left + mw) * cell - shift, (top + mh) * cell), safe)
    return image


def caption(image, words, cell, y, safe):
    """Centred pixel lettering, strokes widened by half a cell, with a black outline."""
    columns = []
    for letter in words:
        columns += [np.array([[int(c) for c in r] for r in LETTERS[letter].split()]), np.zeros((7, 1), int)]
    thin = np.kron(np.concatenate(columns[:-1], 1), np.ones((2, 2), int))
    bold = np.pad(thin, ((0, 0), (0, 1)))
    bold[:, 1:] |= thin
    half = cell // 2
    ink = Image.fromarray((bold * 255).astype("uint8"))
    ink = ink.resize((ink.width * half, ink.height * half), Image.NEAREST)
    x = (image.width - ink.width) // 2
    keep(f"the caption '{words}'", (x, y, x + ink.width, y + ink.height), safe)

    edge = Image.new("L", image.size)
    edge.paste(ink, (x, y))
    image.paste((0, 0, 0), (0, 0), edge.filter(ImageFilter.MaxFilter(45)))
    face = Image.new("RGB", ink.size, GREEN)
    face.paste(tuple(int(c * .84) for c in GREEN), (0, int(ink.height * .57), ink.width, ink.height))
    image.paste(face, (x, y), ink)


def automap_scene(canvas, safe):
    """The traced automap on a faint grid, with the caption over its courtyard."""
    width, height = canvas
    cell = 8
    w, h = width // cell, height // cell + 1
    scale = 3.35 / cell
    mid_y = height / cell / 2

    def place(point):  # (565, 232) is the middle of the traced map
        return (point[0] - 565) * scale + w / 2, (point[1] - 232) * scale + mid_y

    scene = Image.new("RGB", (w, h))
    draw = ImageDraw.Draw(scene)
    step = 76 * scale
    for k in range(-40, 40):
        draw.line((w / 2 + k * step, 0, w / 2 + k * step, h), fill=(20, 25, 22))
        draw.line((0, mid_y + k * step, w, mid_y + k * step), fill=(20, 25, 22))
    for colour, points in AUTOMAP:
        draw.line([place(p) for p in points], fill=colour, width=3, joint="curve")
    x, y = place((45, 221))  # the player, where the capture has them, drawn larger
    draw.polygon([(x - 13, y - 13 * .62), (x + 13, y), (x - 13, y + 13 * .62), (x - 13 * .55, y)], fill=GREEN)

    scene = scene.resize((w * cell, h * cell), Image.NEAREST).crop((0, 0, width, height))
    glow = np.array(scene.filter(ImageFilter.GaussianBlur(34))) * .9
    scene = Image.fromarray(np.clip(np.array(scene).astype(int) + glow, 0, 255).astype("uint8"))

    # Clear the walkway behind the words; a line left between two of them
    # reads as a hyphen.
    size, gap = 30, 90
    y = safe[1] + (safe[3] - 14 * size - gap) // 2
    clear = Image.new("L", canvas)
    ImageDraw.Draw(clear).rectangle((width / 2 - 30 * size, y - 30, width / 2 + 30 * size, y + 14 * size + gap + 30),
                                    fill=255)
    scene.paste((0, 0, 0), (0, 0), clear.filter(ImageFilter.GaussianBlur(24)))
    caption(scene, "BRING YOUR", size, y, safe)
    caption(scene, "OWN WADS", size, y + 7 * size + gap, safe)
    return scene


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--out-dir", type=Path, default=OUT)
    parser.add_argument("--wad", type=Path, default=FREEDOOM1, help="Freedoom 0.13.0's freedoom1.wad")
    parser.add_argument("--universal", action="store_true", help="also write universal.png (5244x2950)")
    args = parser.parse_args()
    args.out_dir.mkdir(parents=True, exist_ok=True)

    wad = Wad(args.wad)
    images = {"product-page-header": (wordmark_scene(wad, *HEADER, cell=18), HEADER),
              "search-results": (automap_scene(*SEARCH), SEARCH)}
    if args.universal:
        images["universal"] = (wordmark_scene(wad, *UNIVERSAL, cell=15), UNIVERSAL)
    for name, (image, (canvas, _)) in images.items():
        if image.size != canvas or image.mode != "RGB":
            raise SystemExit(f"error: {name} is {image.size} {image.mode}, expected {canvas} RGB")
        image.save(args.out_dir / f"{name}.png", optimize=True)
        print(f"wrote {args.out_dir / name}.png")


if __name__ == "__main__":
    main()
