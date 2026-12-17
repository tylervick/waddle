"""The one Doom WAD reader the Freedoom art scripts share (#707).

Imported, not run: `extract-freedoom-textures.py` (the menus' wall and liquid)
and `build-creative-assets.py` (the App Store header) both read Freedoom
0.13.0's freedoom1.wad through it, so the two cannot drift apart in how they
find a lump, compose a texture or check the pin. Standard library only, so
each script keeps its own locked dependencies.

Lookups follow the engine, which is what decides what a player sees:

  - A lump name resolves to the LAST lump of that name in the directory, as
    `W_GetNumForName` scans it (a later lump overrides an earlier one).
  - A flat resolves only between `F_START` and `F_END`, as `R_FlatNumForName`
    looks in the flats namespace; a lump of the same name elsewhere (a map
    lump, a patch) is not a flat.

In the pinned WAD no lump these scripts read has a duplicate name, so the
rules decide nothing today; they exist so a different reading cannot slip in.

Not engine-exact where the pinned WAD never goes: patch posts are cut at the
patch's height rather than the texture's, tall patches (DeePsea topdelta) are
not decoded, and a texture name resolves to its first TEXTURE1/TEXTURE2 entry
rather than its last. The committed outputs are byte-identical either way.

The pin is FreedoomRelease's (App/Sources/Library/GetFreedoom.swift): the
SHA-1 it lists for freedoom1.wad and the version in its download link. Any
other WAD is refused before a byte of it is parsed.
"""
import hashlib
import re
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PIN_SOURCE = ROOT / "App/Sources/Library/GetFreedoom.swift"
DEFAULT_WAD = ROOT / "App/Resources/GameData/freedoom1.wad"


def pinned() -> tuple[str, str]:
    """(version, freedoom1.wad's SHA-1) as FreedoomRelease pins them."""
    text = PIN_SOURCE.read_text()
    sha = re.search(r'"([0-9a-f]{40})",\s*//\s*freedoom1\.wad', text)
    version = re.search(r"releases/download/v([0-9.]+)/", text)
    if not sha or not version:
        raise SystemExit(f"error: no freedoom1.wad pin in {PIN_SOURCE}'s FreedoomRelease")
    return version.group(1), sha.group(1)


class Wad:
    def __init__(self, data: bytes):
        sig, count, offset = struct.unpack("<4sii", data[:12])
        if sig not in (b"IWAD", b"PWAD"):
            raise SystemExit(f"error: not a WAD (magic {sig!r})")
        self.data = data
        self.directory: list[tuple[str, int, int]] = []
        for i in range(count):
            at, size, name = struct.unpack("<ii8s", data[offset + 16 * i:offset + 16 * i + 16])
            self.directory.append((name.split(b"\0")[0].decode("ascii", "replace").upper(), at, size))

    @classmethod
    def open_pinned(cls, path: Path) -> "Wad":
        """The WAD at `path`, refused unless it is the freedoom1.wad FreedoomRelease pins."""
        path = Path(path)
        if not path.is_file():
            raise SystemExit(f"error: {path} is missing; run `mise run fetch-freedoom` first")
        data = path.read_bytes()
        version, want = pinned()
        got = hashlib.sha1(data).hexdigest()
        if got != want:
            raise SystemExit(f"error: {path} has SHA-1 {got}, not Freedoom {version}'s freedoom1.wad "
                             f"({want}) that FreedoomRelease pins; refusing to draw from another WAD")
        return cls(data)

    def _find(self, name: str, entries) -> bytes:
        for entry, at, size in reversed(entries):
            if entry == name:
                return self.data[at:at + size]
        raise SystemExit(f"error: {name} is absent from this WAD")

    def has(self, name: str) -> bool:
        return any(entry == name for entry, _, _ in self.directory)

    def lump(self, name: str) -> bytes:
        """The last lump of that name."""
        return self._find(name, self.directory)

    def palette(self) -> bytes:
        """PLAYPAL's first palette: 256 RGB triples."""
        playpal = self.lump("PLAYPAL")
        if len(playpal) < 768:
            raise SystemExit("error: PLAYPAL is truncated in this WAD")
        return playpal[:768]

    def colormap(self) -> bytes:
        """COLORMAP's 34 tables of 256 palette indices."""
        colormap = self.lump("COLORMAP")
        if len(colormap) < 34 * 256:
            raise SystemExit("error: COLORMAP is truncated in this WAD")
        return colormap[:34 * 256]

    def patch(self, name: str) -> tuple[int, int, list[int]]:
        """A DOOM patch (column posts) as palette indices, -1 where transparent."""
        b = self.lump(name)
        if b[:8] == b"\x89PNG\r\n\x1a\n":
            raise SystemExit(f"error: patch {name} is a PNG here; only DOOM patches are decoded")
        w, h = struct.unpack("<hh", b[:4])
        out = [-1] * (w * h)
        for x, at in enumerate(struct.unpack(f"<{w}I", b[8:8 + 4 * w])):
            while b[at] != 0xFF:
                top, length = b[at], b[at + 1]
                for i, c in enumerate(b[at + 3:at + 3 + length]):
                    if 0 <= top + i < h:
                        out[(top + i) * w + x] = c
                at += length + 4
        return w, h, out

    def texture(self, name: str) -> tuple[int, int, list[int]]:
        """A wall texture composed from its patches through TEXTURE1/TEXTURE2
        and PNAMES, later patches over earlier ones, as R_GenerateComposite does."""
        names = self.lump("PNAMES")
        (count,) = struct.unpack("<i", names[:4])
        pnames = [names[4 + 8 * i:12 + 8 * i].split(b"\0")[0].decode("ascii").upper() for i in range(count)]
        for table_name in ("TEXTURE1", "TEXTURE2"):
            if not self.has(table_name):
                continue
            table = self.lump(table_name)
            (m,) = struct.unpack("<i", table[:4])
            for at in struct.unpack(f"<{m}i", table[4:4 + 4 * m]):
                tname, _, w, h, _, n = struct.unpack("<8sihhih", table[at:at + 22])
                if tname.split(b"\0")[0].decode("ascii").upper() != name:
                    continue
                out = [0] * (w * h)
                for j in range(n):
                    ox, oy, p, _, _ = struct.unpack("<hhhhh", table[at + 22 + 10 * j:at + 32 + 10 * j])
                    pw, ph, px = self.patch(pnames[p])
                    for y in range(ph):
                        ty = oy + y
                        if not 0 <= ty < h:
                            continue
                        for x in range(pw):
                            c, tx = px[y * pw + x], ox + x
                            if c >= 0 and 0 <= tx < w:
                                out[ty * w + tx] = c
                return w, h, out
        raise SystemExit(f"error: texture {name} is in neither TEXTURE1 nor TEXTURE2")

    def flat(self, name: str) -> tuple[int, int, list[int]]:
        """A 64x64 flat from the flats namespace (between F_START and F_END)."""
        names = [entry for entry, _, _ in self.directory]
        if "F_START" not in names or "F_END" not in names:
            raise SystemExit("error: this WAD has no F_START/F_END flats namespace")
        start, end = names.index("F_START"), len(names) - 1 - names[::-1].index("F_END")
        b = self._find(name, self.directory[start + 1:end])
        if len(b) < 4096:
            raise SystemExit(f"error: flat {name} is {len(b)} bytes, not a 64x64 flat")
        return 64, 64, list(b[:4096])
