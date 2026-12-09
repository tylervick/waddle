#!/usr/bin/env python3
"""Write a valid SoundFont 2 file of a chosen size, for profiling (issue #612).

    Scripts/make-test-soundfont.py --size 500 > /tmp/big.sf2
    Scripts/make-test-soundfont.py --size 30 --output build/test-30.sf2

The memory-limit run (issue #612, budget B6) needs a SoundFont near the
size of the largest a player could import, and no third-party file should
be needed to make one. This makes it: exactly --size megabytes
(10^6 bytes), the same bytes on every run, with no file read.

Built so that it costs what its size says once any music plays:

- One instrument, whose 64 zones split the keyboard and each play one of 64
  samples that between them fill the whole sample chunk.
- Every General MIDI program (bank 0, programs 0-127) and the drum kit
  (bank 128, program 0) is a preset holding that one instrument.

FluidSynth's dynamic sample loading (on in this port, #608) loads only the
samples the selected presets use. Here every preset uses every sample, so
the first program change loads all of them. The sample data is quiet
noise (about -48 dBFS) rather than silence, so the memory compressor cannot
shrink what was loaded into almost nothing.

Refuses a size below 1 MB or above 4000 MB (a RIFF chunk size is 32 bits).
"""
import argparse
import random
import struct
import sys

MB = 1_000_000
SAMPLES = 64          # zones of the one instrument, and samples
GUARD = 46            # zero sample points SF2 requires after each sample
SAMPLE_RATE = 44100
NOISE_BLOCK = 1 << 20  # bytes of noise generated once, then repeated


def chunk(tag, body):
    assert len(tag) == 4 and len(body) % 2 == 0
    return tag + struct.pack("<I", len(body)) + body


def zstr(text, size):
    raw = text.encode("ascii")[: size - 1]
    return raw + b"\0" * (size - len(raw))


def info_list(size_mb):
    name = zstr("Waddle test SoundFont %d MB" % size_mb, 40)
    body = (b"INFO" + chunk(b"ifil", struct.pack("<HH", 2, 1))
            + chunk(b"isng", zstr("EMU8000", 8))
            + chunk(b"INAM", name))
    return chunk(b"LIST", body)


def pdta_list(sample_lengths):
    """The preset, instrument and sample tables for SAMPLES samples laid end
    to end, each followed by GUARD zero points."""
    presets = [(p, 0) for p in range(128)] + [(0, 128)]
    phdr = b"".join(
        zstr("Program %d" % p if bank == 0 else "Drums", 20)
        + struct.pack("<HHHIII", p, bank, i, 0, 0, 0)
        for i, (p, bank) in enumerate(presets))
    phdr += zstr("EOP", 20) + struct.pack("<HHHIII", 0, 0, len(presets), 0, 0, 0)
    # One zone per preset: generator 0 of that zone is instrument (41) = 0.
    pbag = b"".join(struct.pack("<HH", i, 0) for i in range(len(presets) + 1))
    pmod = b"\0" * 10
    pgen = struct.pack("<HH", 41, 0) * len(presets) + b"\0" * 4
    inst = zstr("Test instrument", 20) + struct.pack("<H", 0)
    inst += zstr("EOI", 20) + struct.pack("<H", SAMPLES)
    # Three generators per zone: keyRange (43) first, sampleModes (54) =
    # loop, sampleID (53) last, as the specification orders them.
    ibag = b"".join(struct.pack("<HH", 3 * i, 0) for i in range(SAMPLES + 1))
    imod = b"\0" * 10
    keys_per_zone = 128 // SAMPLES
    igen = b""
    for i in range(SAMPLES):
        lo = i * keys_per_zone
        igen += struct.pack("<HBB", 43, lo, lo + keys_per_zone - 1)
        igen += struct.pack("<HH", 54, 1)
        igen += struct.pack("<HH", 53, i)
    igen += b"\0" * 4
    shdr = b""
    start = 0
    for i, length in enumerate(sample_lengths):
        end = start + length
        shdr += zstr("Sample %d" % i, 20) + struct.pack(
            "<IIIIIBbHH", start, end, start + 8, end - 8, SAMPLE_RATE, 60, 0, 0, 1)
        start = end + GUARD
    shdr += zstr("EOS", 20) + struct.pack("<IIIIIBbHH", 0, 0, 0, 0, 0, 0, 0, 0, 0)
    body = (b"pdta" + chunk(b"phdr", phdr) + chunk(b"pbag", pbag)
            + chunk(b"pmod", pmod) + chunk(b"pgen", pgen) + chunk(b"inst", inst)
            + chunk(b"ibag", ibag) + chunk(b"imod", imod) + chunk(b"igen", igen)
            + chunk(b"shdr", shdr))
    return chunk(b"LIST", body)


def noise_block():
    """NOISE_BLOCK bytes of 16-bit little-endian samples in [-128, 127]:
    random low bytes, high bytes their sign extension."""
    low = random.Random(612).randbytes(NOISE_BLOCK // 2)
    sign = bytes(0xFF if b & 0x80 else 0x00 for b in range(256))
    block = bytearray(NOISE_BLOCK)
    block[0::2] = low
    block[1::2] = low.translate(sign)
    return bytes(block)


def plan(size_mb):
    """The INFO list, the pdta list and the sample lengths (in points) that
    make a file of exactly size_mb * MB bytes."""
    total = size_mb * MB
    info = info_list(size_mb)
    # The pdta list's length does not depend on the sample lengths.
    pdta_len = len(pdta_list([GUARD] * SAMPLES))
    smpl_bytes = total - 12 - len(info) - 12 - 8 - pdta_len
    points = smpl_bytes // 2 - SAMPLES * GUARD
    if smpl_bytes % 2 or points < SAMPLES * 64:
        raise ValueError("no layout of %d MB" % size_mb)
    lengths = [points // SAMPLES] * SAMPLES
    lengths[-1] += points - sum(lengths)
    return info, pdta_list(lengths), lengths, smpl_bytes


def write(out, size_mb):
    info, pdta, lengths, smpl_bytes = plan(size_mb)
    sdta_len = 4 + 8 + smpl_bytes
    riff_len = 4 + len(info) + 8 + sdta_len + len(pdta)
    out.write(b"RIFF" + struct.pack("<I", riff_len) + b"sfbk" + info)
    out.write(b"LIST" + struct.pack("<I", sdta_len) + b"sdta")
    out.write(b"smpl" + struct.pack("<I", smpl_bytes))
    block = noise_block()
    guard = b"\0" * (2 * GUARD)
    offset = 0
    for length in lengths:
        left = 2 * length
        while left:
            take = min(left, NOISE_BLOCK - offset)
            out.write(block[offset:offset + take])
            offset = (offset + take) % NOISE_BLOCK
            left -= take
        out.write(guard)
    out.write(pdta)


def main():
    parser = argparse.ArgumentParser(
        description="Write a valid SoundFont 2 file of exactly --size MB (10^6 bytes).")
    parser.add_argument("--size", required=True, type=int, metavar="MB",
                        help="file size in megabytes (10^6 bytes), 1 to 4000")
    parser.add_argument("--output", metavar="PATH",
                        help="file to write (default: standard output)")
    args = parser.parse_args()
    if not 1 <= args.size <= 4000:
        parser.error("--size must be from 1 to 4000 MB, got %d" % args.size)
    if args.output:
        with open(args.output, "wb") as out:
            write(out, args.size)
    else:
        if sys.stdout.isatty():
            parser.error("refusing to write a SoundFont to a terminal; redirect it or use --output")
        write(sys.stdout.buffer, args.size)
        sys.stdout.buffer.flush()


if __name__ == "__main__":
    main()
