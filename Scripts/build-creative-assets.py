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

Offline: it reads Design/waddle-wordmark.png and nothing else; the automap's
lines are in this file. The dependencies are locked in Scripts/build-creative-assets.py.lock; after changing a pin, run
`uv lock --script Scripts/build-creative-assets.py`.

Three rules this file exists to hold (sources, sizes and open questions are in
docs/learnings/app-store-creative-assets-are-held-to-4-plus.md):

  1. The wordmark and the lettering stay inside Apple's art safe area. `keep`
     fails the build when one does not. The map around the words may be
     cropped.
  2. The map is Freedoom's, as the app draws it: no commercial game's map.
  3. No alpha channel, and exact sizes: App Store Connect refuses the rest.
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs/app-store/creative-assets"
WORDMARK = ROOT / "Design/waddle-wordmark.png"  # 89x15, one source pixel per cell
GREEN = (119, 255, 111)  # the mark's tint

# Canvas, and Apple's art safe area as (x, y, width, height).
HEADER = ((3840, 1646), (1097, 493, 1646, 661))
SEARCH = ((3840, 2560), (836, 765, 2168, 1030))
UNIVERSAL = ((5244, 2950), (1921, 660, 1402, 962))

# The pool and the wall, darkest to lightest.
GREENS = np.array([(7, 9, 9), (10, 16, 12), (13, 27, 16), (18, 42, 20), (24, 62, 27),
                   (33, 88, 36), (46, 120, 48), (66, 158, 64), (90, 202, 86), GREEN])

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


def noise(h, w, step, seed):
    rng = np.random.default_rng(seed)
    small = (rng.random((max(2, h // step[0] + 2), max(2, w // step[1] + 2))) * 255).astype("uint8")
    return np.array(Image.fromarray(small).resize((w, h), Image.BICUBIC)) / 255.0


def dither(h, w):
    cell = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) / 16
    return np.tile(cell, (h // 4 + 1, w // 4 + 1))[:h, :w]


def wordmark_scene(canvas, safe, cell):
    """The wordmark over a pool that reflects it, on a grid of `cell`-px pixels."""
    width, height = canvas
    w, h = width // cell + 2, height // cell + 2
    left = (w - 89) // 2
    top = (safe[1] + (safe[3] - 15 * cell) // 2 - 60) // cell
    shore = top + 20
    yy, xx = np.mgrid[0:h, 0:w].astype(float)
    glow = np.clip(1 - np.hypot((xx - w / 2) / (w * .40), (yy - top - 8) / (h * .50)), 0, 1) ** 1.3

    # The wall: staggered riveted panels lit by the wordmark.
    ph, pw = 10, 22
    ox, oy = (xx + ((yy // ph).astype(int) % 2) * 11) % pw, yy % ph
    light = .10 + .42 * glow + .10 * (noise(h, w, (2, 3), 4) - .5)
    light *= np.where((oy == 0) | (ox == 0), .35, 1)
    light += np.where((oy == 1) & (ox > 0), .07 * (glow + .25), 0)
    light *= np.where(((ox == 2) | (ox == pw - 2)) & ((oy == 2) | (oy == ph - 2)), .5, 1)

    # The pool.
    ripple = noise(h, w, (2, 16), 7) * .6 + noise(h, w, (3, 30), 8) * .4
    pool = .36 + .75 * (ripple - .5) + .30 * glow + .12 * np.clip((yy - shore) / (h - shore), 0, 1)
    pool = np.where(yy == shore, .95 * np.clip(.45 + glow, 0, 1), pool)
    light = np.where(yy >= shore, pool, light)

    # The wordmark's broken reflection.
    mark = Image.open(WORDMARK).convert("RGBA")
    px = np.array(mark).astype(float)
    solid, value = px[..., 3] / 255, px[..., :3].max(2) / 255
    rng = np.random.default_rng(3)
    for i in range(15):
        y = shore + 2 + i
        x = left + int(round(2.2 * np.sin(i * 1.25) + rng.integers(-1, 2)))
        if y >= h:
            break
        row = solid[14 - i] * value[14 - i] * (1 - i / 22) * .95
        light[y, x:x + 89] = np.maximum(light[y, x:x + 89], row)

    top_tone = len(GREENS) - 1
    tones = np.clip(np.floor(np.clip(light, 0, 1) * top_tone + dither(h, w) * .9), 0, top_tone).astype(int)
    scene = Image.fromarray(GREENS[tones].astype("uint8"))
    outline = Image.new("RGBA", mark.size, (4, 8, 6, 255))
    for dx, dy in ((1, 1), (0, 1), (1, 0), (-1, 0), (0, -1)):
        scene.paste(outline, (left + dx, top + dy), mark)
    scene.paste(mark, (left, top), mark)

    # Enlarge by whole pixels, then centre the wordmark exactly.
    shift = left * cell + 89 * cell // 2 - width // 2
    scene = scene.resize((w * cell, h * cell), Image.NEAREST).crop((shift, 0, shift + width, height))
    keep("the wordmark", (left * cell - shift, top * cell, (left + 89) * cell - shift, (top + 15) * cell), safe)
    return scene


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
    parser.add_argument("--universal", action="store_true", help="also write universal.png (5244x2950)")
    args = parser.parse_args()
    args.out_dir.mkdir(parents=True, exist_ok=True)

    images = {"product-page-header": (wordmark_scene(*HEADER, cell=18), HEADER),
              "search-results": (automap_scene(*SEARCH), SEARCH)}
    if args.universal:
        images["universal"] = (wordmark_scene(*UNIVERSAL, cell=15), UNIVERSAL)
    for name, (image, (canvas, _)) in images.items():
        if image.size != canvas or image.mode != "RGB":
            raise SystemExit(f"error: {name} is {image.size} {image.mode}, expected {canvas} RGB")
        image.save(args.out_dir / f"{name}.png", optimize=True)
        print(f"wrote {args.out_dir / name}.png")


if __name__ == "__main__":
    main()
