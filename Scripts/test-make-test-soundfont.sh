#!/bin/bash
# Tests for Scripts/make-test-soundfont.py (issue #612).
#
# Hermetic: writes small SoundFonts into a temporary folder and reads them
# back with a SoundFont 2 reader written here, independently of the
# generator, against the specification's structure (RIFF sfbk; INFO, sdta,
# pdta lists; record sizes; terminal records; every index in range). What it
# cannot prove is that FluidSynth plays the file; a
# `Scripts/profile-session.sh --simulator-plumbing-check --music fluidsynth
# --soundfont <generated file>` run is that check, and its session report
# names the device that played.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GEN="$ROOT/Scripts/make-test-soundfont.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# Reads a SoundFont and prints facts about it, one per line, or exits 1 with
# the first structural fault it finds.
read_sf2() {
  python3 - "$1" <<'PY'
import struct, sys
data = open(sys.argv[1], "rb").read()
def die(msg):
    print("invalid: " + msg); sys.exit(1)
def chunks(buf, start, end):
    out, pos = [], start
    while pos < end:
        if pos + 8 > end: die("truncated chunk header at %d" % pos)
        tag, size = buf[pos:pos + 4], struct.unpack("<I", buf[pos + 4:pos + 8])[0]
        if pos + 8 + size > end: die("chunk %r overruns its parent" % tag)
        out.append((tag, pos + 8, size))
        pos += 8 + size + (size & 1)
    if pos != end: die("chunks do not fill their parent")
    return out
if data[:4] != b"RIFF" or data[8:12] != b"sfbk": die("not a RIFF sfbk file")
if struct.unpack("<I", data[4:8])[0] + 8 != len(data): die("RIFF size is not the file size")
lists = {}
for tag, start, size in chunks(data, 12, len(data)):
    if tag != b"LIST": die("top-level chunk %r is not a LIST" % tag)
    lists[data[start:start + 4]] = {t: data[s:s + n] for t, s, n in chunks(data, start + 4, start + size)}
if list(lists) != [b"INFO", b"sdta", b"pdta"]: die("lists are %r" % list(lists))
info, sdta, pdta = lists[b"INFO"], lists[b"sdta"], lists[b"pdta"]
if b"ifil" not in info or b"isng" not in info or b"INAM" not in info: die("INFO lacks ifil/isng/INAM")
if struct.unpack("<HH", info[b"ifil"]) [0] != 2: die("ifil major is not 2")
smpl_points = len(sdta[b"smpl"]) // 2
sizes = {b"phdr": 38, b"pbag": 4, b"pmod": 10, b"pgen": 4, b"inst": 22,
         b"ibag": 4, b"imod": 10, b"igen": 4, b"shdr": 46}
if list(pdta) != list(sizes): die("pdta sub-chunks are %r" % list(pdta))
recs = {}
for tag, size in sizes.items():
    if len(pdta[tag]) % size or len(pdta[tag]) < 2 * size and tag not in (b"pmod", b"imod"):
        die("%r is not whole records" % tag)
    recs[tag] = [pdta[tag][i:i + size] for i in range(0, len(pdta[tag]), size)]
phdr = [struct.unpack("<20sHHHIII", r) for r in recs[b"phdr"]]
pbag = [struct.unpack("<HH", r) for r in recs[b"pbag"]]
pgen = [struct.unpack("<HH", r) for r in recs[b"pgen"]]
inst = [struct.unpack("<20sH", r) for r in recs[b"inst"]]
ibag = [struct.unpack("<HH", r) for r in recs[b"ibag"]]
igen = [struct.unpack("<HH", r) for r in recs[b"igen"]]
shdr = [struct.unpack("<20sIIIIIBbHH", r) for r in recs[b"shdr"]]
if phdr[-1][0].rstrip(b"\0") != b"EOP" or inst[-1][0].rstrip(b"\0") != b"EOI" \
        or shdr[-1][0].rstrip(b"\0") != b"EOS":
    die("a terminal record is missing")
# Bag indices rise and end at the bag table's terminal record.
for table, bags in ((phdr, pbag), (inst, ibag)):
    ndx = [r[3] if len(r) == 7 else r[1] for r in table]
    if ndx != sorted(ndx) or ndx[-1] != len(bags) - 1: die("bag indices out of order or range")
for bags, gens in ((pbag, pgen), (ibag, igen)):
    g = [b[0] for b in bags]
    if g != sorted(g) or g[-1] != len(gens) - 1: die("generator indices out of order or range")
# Every preset zone ends in an instrument that exists; every instrument zone
# ends in a sample that exists, with keyRange first when present.
for b in range(len(pbag) - 1):
    zone = pgen[pbag[b][0]:pbag[b + 1][0]]
    if not zone or zone[-1][0] != 41 or zone[-1][1] >= len(inst) - 1: die("preset zone %d has no instrument" % b)
used = set()
for b in range(len(ibag) - 1):
    zone = igen[ibag[b][0]:ibag[b + 1][0]]
    if not zone or zone[-1][0] != 53 or zone[-1][1] >= len(shdr) - 1: die("instrument zone %d has no sample" % b)
    if any(op == 43 for op, _ in zone[1:]): die("keyRange is not first in zone %d" % b)
    used.add(zone[-1][1])
# Samples lie inside the sample chunk, in order, each followed by its 46
# guard points, with loops inside them.
prev_end, covered = 0, 0
for s in shdr[:-1]:
    _, start, end, ls, le, rate, *_ = s
    if not (prev_end <= start < end <= smpl_points and start <= ls < le <= end): die("sample out of range")
    if end + 46 > smpl_points: die("sample has no guard points")
    if any(sdta[b"smpl"][2 * end:2 * (end + 46)]): die("guard points are not zero")
    if rate == 0: die("sample rate 0")
    prev_end, covered = end + 46, covered + end - start
banks = sorted({(r[2], r[1]) for r in phdr[:-1]})
print("size %d" % len(data))
print("presets %d" % (len(phdr) - 1))
print("melodic %d" % sum(1 for b, _ in banks if b == 0))
print("drums %d" % sum(1 for b, _ in banks if b == 128))
print("samples %d" % (len(shdr) - 1))
print("unused_samples %d" % (len(shdr) - 1 - len(used)))
print("sample_share %.4f" % (2 * covered / len(data)))
print("silent %d" % (max(sdta[b"smpl"][:65536]) == 0))
PY
}
fact() { sed -n "s/^$1 //p" "$TMP/facts"; }

# 1. The size asked for is the size written, and the file is a SoundFont a
#    reader of the specification accepts, with nothing in it unused.
for mb in 1 3 25; do
  "$GEN" --size "$mb" --output "$TMP/$mb.sf2"
  read_sf2 "$TMP/$mb.sf2" > "$TMP/facts" || { cat "$TMP/facts" >&2; fail "$mb MB: not a valid SoundFont"; }
  [ "$(fact size)" = "$(( mb * 1000000 ))" ] || fail "$mb MB: wrote $(fact size) bytes"
  [ "$(fact unused_samples)" = 0 ] || fail "$mb MB: $(fact unused_samples) samples no zone plays"
done
pass "--size N writes a valid SoundFont of exactly N x 10^6 bytes"

# 2. Every General MIDI program and the drum kit is a preset, so any song
#    selects one, and nearly all of the file is sample data those presets
#    play: the point of the file is what loading it costs.
[ "$(fact melodic)" = 128 ] || fail "expected 128 melodic presets, got $(fact melodic)"
[ "$(fact drums)" = 1 ] || fail "expected the bank-128 drum kit, got $(fact drums)"
python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) > 0.99 else 1)' "$(fact sample_share)" \
  || fail "only $(fact sample_share) of a 25 MB file is sample data"
[ "$(fact silent)" = 0 ] || fail "the sample data is silence, which the memory compressor shrinks"
pass "every GM program and the drum kit play samples filling the file"

# 3. Standard output is the issue's own usage (`> /tmp/big.sf2`), and the
#    bytes are the same on every run, so a recorded SHA-1 means one file.
"$GEN" --size 3 > "$TMP/stdout.sf2"
cmp -s "$TMP/stdout.sf2" "$TMP/3.sf2" || fail "standard output differs from --output, or a run differs from the last"
pass "standard output and --output write the same bytes, every run"

# 4. Sizes it cannot honour are refused, writing nothing.
for bad in 0 -5 4001 1.5 ten ""; do
  rm -f "$TMP/bad.sf2"
  if "$GEN" --size "$bad" --output "$TMP/bad.sf2" 2> "$TMP/err"; then fail "--size '$bad' was accepted"; fi
  [ ! -e "$TMP/bad.sf2" ] || fail "--size '$bad' still wrote a file"
done
if "$GEN" > /dev/null 2>&1; then fail "no --size was accepted"; fi
pass "a missing, fractional, non-numeric or out-of-range size is refused"

# 5. The reader above is not a rubber stamp: a file with its sample headers'
#    terminal record cut off, or a size field that lies, is refused.
python3 - "$TMP/1.sf2" "$TMP/cut.sf2" "$TMP/lie.sf2" <<'PY'
import struct, sys
data = bytearray(open(sys.argv[1], "rb").read())
i = data.rfind(b"EOS")
cut = data[:i] + b"XOS" + data[i + 3:]
open(sys.argv[2], "wb").write(cut)
lie = bytearray(data); lie[4:8] = struct.pack("<I", len(data))
open(sys.argv[3], "wb").write(lie)
PY
if read_sf2 "$TMP/cut.sf2" > /dev/null; then fail "the reader accepted a file with no EOS record"; fi
if read_sf2 "$TMP/lie.sf2" > /dev/null; then fail "the reader accepted a wrong RIFF size"; fi
pass "the reader refuses a broken SoundFont"

echo "All make-test-soundfont tests passed."
