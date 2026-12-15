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

Offline: it reads Design/waddle-wordmark.png and the captured frame that
Scripts/capture-creative-frame.sh wrote, and nothing else. The dependencies
are locked in Scripts/build-creative-assets.py.lock; after changing a pin, run
`uv lock --script Scripts/build-creative-assets.py`.

Three rules this file exists to hold (sources, sizes and open questions are in
docs/learnings/app-store-creative-assets-are-held-to-4-plus.md):

  1. The wordmark, the lettering and the phone stay inside Apple's art safe
     area. `keep` fails the build when one does not.
  2. The frame in the phone is the capture, scaled and placed and nothing
     more. The blurred backdrop behind it is a decoration made from it.
  3. No alpha channel, and exact sizes: App Store Connect refuses the rest.
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs/app-store/creative-assets"
WORDMARK = ROOT / "Design/waddle-wordmark.png"  # 89x15, one source pixel per cell
FRAME = OUT / "source/ingame-frame.png"
FRAME_SIZE = (2868, 1320)

# Canvas, and Apple's art safe area as (x, y, width, height).
HEADER = ((3840, 1646), (1097, 493, 1646, 661))
SEARCH = ((3840, 2560), (836, 765, 2168, 1030))
UNIVERSAL = ((5244, 2950), (1921, 660, 1402, 962))

# The pool and the wall, darkest to lightest; the last is the mark's own tint.
GREENS = np.array([(7, 9, 9), (10, 16, 12), (13, 27, 16), (18, 42, 20), (24, 62, 27),
                   (33, 88, 36), (46, 120, 48), (66, 158, 64), (90, 202, 86), (119, 255, 111)])

# 5x7 letters drawn for this file, so no font licence is involved. Only the
# ones the caption uses.
LETTERS = {
    "A": "01110 10001 10001 11111 10001 10001 10001",
    "C": "01111 10000 10000 10000 10000 10000 01111",
    "E": "11111 10000 10000 11110 10000 10000 11111",
    "H": "10001 10001 10001 11111 10001 10001 10001",
    "I": "111 010 010 010 010 010 111",
    "L": "10000 10000 10000 10000 10000 10000 11111",
    "O": "01110 10001 10001 10001 10001 10001 01110",
    "R": "11110 10001 10001 11110 10100 10010 10001",
    "S": "01111 10000 10000 01110 00001 00001 11110",
    "T": "11111 00100 00100 00100 00100 00100 00100",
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
    image.paste((0, 0, 0), (0, 0), edge.filter(ImageFilter.MaxFilter(29)))
    face = Image.new("RGB", ink.size, (240, 246, 238))
    face.paste((201, 206, 199), (0, int(ink.height * .57), ink.width, ink.height))
    image.paste(face, (x, y), ink)


def phone(frame, width):
    """The frame, scaled, in a plain phone outline."""
    height, rim, radius = round(width * frame.height / frame.width), round(width * .014), round(width * .062)
    body = Image.new("RGBA", ((width + 4 * rim) * 2, (height + 4 * rim) * 2))
    draw = ImageDraw.Draw(body)
    draw.rounded_rectangle((0, 0, body.width - 1, body.height - 1), (radius + 2 * rim) * 2, fill=(92, 96, 100, 255))
    draw.rounded_rectangle((rim, rim, body.width - rim, body.height - rim), (radius + rim) * 2, fill=(6, 6, 8, 255))
    body = body.resize((width + 4 * rim, height + 4 * rim), Image.LANCZOS)
    corners = Image.new("L", (width * 2, height * 2))
    ImageDraw.Draw(corners).rounded_rectangle((0, 0, width * 2 - 1, height * 2 - 1), radius * 2, fill=255)
    body.paste(frame.resize((width, height), Image.LANCZOS), (2 * rim, 2 * rim),
               corners.resize((width, height), Image.LANCZOS))
    return body


def search_scene(canvas, safe):
    width, height = canvas
    frame = Image.open(FRAME).convert("RGB")
    if frame.size != FRAME_SIZE:
        raise SystemExit(f"error: {FRAME.name} is {frame.size}, expected {FRAME_SIZE}")

    # Backdrop: the part of the frame above the weapon and between the
    # buttons, enlarged, blurred and darkened towards the middle. It starts
    # below the capture's black edge rows, which enlarge into a visible line.
    crop_y, crop_h = 8, 727
    crop_w = round(crop_h * width / height)
    x = FRAME_SIZE[0] // 2 - crop_w // 2
    scene = frame.crop((x, crop_y, x + crop_w, crop_y + crop_h)).resize(canvas, Image.NEAREST)
    scene = ImageEnhance.Brightness(scene.filter(ImageFilter.GaussianBlur(7))).enhance(.62)
    shade = Image.new("L", canvas)
    ImageDraw.Draw(shade).ellipse((width * .16, height * .02, width * .84, height * .98), fill=150)
    scene.paste((4, 10, 6), (0, 0), shade.filter(ImageFilter.GaussianBlur(300)))

    device = phone(frame, 1620)
    px, py = (width - device.width) // 2, 955
    keep("the phone", (px, py, px + device.width, py + device.height), safe)
    halo = Image.new("L", canvas)
    ImageDraw.Draw(halo).rounded_rectangle((px - 20, py - 20, px + device.width + 20, py + device.height + 20),
                                           140, fill=170)
    scene.paste((70, 190, 66), (0, 0), halo.filter(ImageFilter.GaussianBlur(110)))
    scene.paste(device, (px, py), device)
    caption(scene, "CLASSIC SHOOTERS", 22, 770, safe)
    return scene


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--out-dir", type=Path, default=OUT)
    parser.add_argument("--universal", action="store_true", help="also write universal.png (5244x2950)")
    args = parser.parse_args()
    args.out_dir.mkdir(parents=True, exist_ok=True)

    images = {"product-page-header": (wordmark_scene(*HEADER, cell=18), HEADER),
              "search-results": (search_scene(*SEARCH), SEARCH)}
    if args.universal:
        images["universal"] = (wordmark_scene(*UNIVERSAL, cell=15), UNIVERSAL)
    for name, (image, (canvas, _)) in images.items():
        if image.size != canvas or image.mode != "RGB":
            raise SystemExit(f"error: {name} is {image.size} {image.mode}, expected {canvas} RGB")
        image.save(args.out_dir / f"{name}.png", optimize=True)
        print(f"wrote {args.out_dir / name}.png")


if __name__ == "__main__":
    main()
