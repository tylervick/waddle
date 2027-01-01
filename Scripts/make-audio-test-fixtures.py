#!/usr/bin/env python3
# /// script
# requires-python = ">=3.10"
# dependencies = ["numpy", "soundfile>=0.12"]
# ///
"""Writes the audio fixtures of WaddleUITests/AudioFormatDecodeTests (issue #779).

    uv run Scripts/make-audio-test-fixtures.py                 # into App/UITests/Fixtures
    uv run Scripts/make-audio-test-fixtures.py --silent DIR    # the same names, holding silence

Every file is made here from a generated sine tone or from notes written out
byte by byte; nothing is copied from a game or from anyone else's recording.
`soundfile` carries its own libsndfile, which encodes Ogg Vorbis, FLAC, Opus
and MP3, so no other encoder is needed. The encoders are not bit-reproducible
across versions: a regenerated file may differ in bytes and still be right.

`--silent` is for proving a test case discriminates: the same containers and
the same timing with every sample zero and every note removed. Copy one over
its namesake, run the suite, and that format's case must fail.
"""

import argparse
import io
import pathlib
import struct

import numpy as np
import soundfile as sf

ROOT = pathlib.Path(__file__).resolve().parent.parent
A4 = 69  # MIDI key of the 440 Hz the SoundFont's sample is recorded at


def tone(rate, seconds, hz, silent):
    t = np.arange(int(rate * seconds)) / rate
    wave = 0.5 * np.sin(2 * np.pi * hz * t)
    return (wave * (0.0 if silent else 1.0)).astype(np.float32)


def encoded(samples, rate, fmt, subtype):
    out = io.BytesIO()
    sf.write(out, samples, rate, format=fmt, subtype=subtype)
    return out.getvalue()


def midi(silent):
    """Format 0, 96 ticks a quarter at 120 bpm: program 0, A4 for one second."""
    note = b"" if silent else bytes([0x00, 0x90, A4, 0x7F])
    release = bytes([0x81, 0x40]) + (bytes([0xB0, 0x7B, 0x00]) if silent else bytes([0x80, A4, 0x00]))
    track = (bytes([0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20])  # 500,000 us a quarter
             + bytes([0x00, 0xC0, 0x00])                        # program 0
             + bytes([0x00, 0xB0, 0x07, 0x7F])                  # channel volume
             + note + release                                   # 192 ticks later
             + bytes([0x18, 0xFF, 0x2F, 0x00]))                 # end of track
    return b"MThd" + struct.pack(">IHHH", 6, 0, 1, 96) + b"MTrk" + struct.pack(">I", len(track)) + track


def mus(silent):
    """DMX MUS, 140 ticks a second: instrument 0, A4 at full volume for one second."""
    score = bytes([0x40, 0x00, 0x00])            # controller 0 (instrument) = 0
    if silent:
        score += bytes([0xC0, 0x03, 0x7F, 0x81, 0x0C])  # volume, then wait 140 ticks
    else:
        score += bytes([0x40, 0x03, 0x7F])              # controller 3 (volume) = 127
        score += bytes([0x90, 0x80 | A4, 0x7F, 0x81, 0x0C])  # play, then wait 140 ticks
        score += bytes([0x80, A4, 0x0E])                # release, then wait 14 ticks
    score += bytes([0x60])                       # score end
    instruments = struct.pack("<H", 0)
    start = 16 + len(instruments)
    header = b"MUS\x1a" + struct.pack("<HHHHHH", len(score), start, 1, 0, 1, 0)
    return header + instruments + score


def soundfont3(silent):
    """SoundFont 3: one preset (bank 0, program 0) whose one sample is an Ogg
    Vorbis stream, the compression FluidSynth reads through libsndfile."""
    rate = 22050
    vorbis = encoded(tone(rate, 1.0, 440, silent), rate, "OGG", "VORBIS")

    def chunk(tag, body):
        return tag + struct.pack("<I", len(body)) + body + (b"\0" if len(body) % 2 else b"")

    def riff_list(kind, chunks):
        return chunk(b"LIST", kind + b"".join(chunks))

    def name20(text):
        return text.encode().ljust(20, b"\0")

    info = riff_list(b"INFO", [chunk(b"ifil", struct.pack("<HH", 3, 1)),
                               chunk(b"isng", b"EMU8000\0"),
                               chunk(b"INAM", b"Waddle test SF3\0")])
    sdta = riff_list(b"sdta", [chunk(b"smpl", vorbis)])
    phdr = (name20("Tone") + struct.pack("<HHHIII", 0, 0, 0, 0, 0, 0)
            + name20("EOP") + struct.pack("<HHHIII", 0, 0, 1, 0, 0, 0))
    pbag = struct.pack("<HHHH", 0, 0, 1, 0)
    pgen = struct.pack("<HHHH", 41, 0, 0, 0)           # instrument 0; terminal
    inst = name20("Tone") + struct.pack("<H", 0) + name20("EOI") + struct.pack("<H", 1)
    ibag = struct.pack("<HHHH", 0, 0, 1, 0)
    igen = struct.pack("<HHHH", 53, 0, 0, 0)           # sampleID 0; terminal
    # For a compressed sample, start and end are byte offsets of its Ogg
    # stream in smpl, and type 0x11 is mono (1) with the Vorbis flag (0x10).
    shdr = (name20("Tone") + struct.pack("<IIIII", 0, len(vorbis), 0, 0, rate)
            + bytes([A4, 0]) + struct.pack("<HH", 0, 0x11)
            + name20("EOS") + struct.pack("<IIIII", 0, 0, 0, 0, 0) + bytes([0, 0])
            + struct.pack("<HH", 0, 0))
    pdta = riff_list(b"pdta", [chunk(b"phdr", phdr), chunk(b"pbag", pbag),
                               chunk(b"pmod", bytes(10)), chunk(b"pgen", pgen),
                               chunk(b"inst", inst), chunk(b"ibag", ibag),
                               chunk(b"imod", bytes(10)), chunk(b"igen", igen),
                               chunk(b"shdr", shdr)])
    body = b"sfbk" + info + sdta + pdta
    return b"RIFF" + struct.pack("<I", len(body)) + body


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--silent", action="store_true", help="write silence under the same names")
    parser.add_argument("out", nargs="?", type=pathlib.Path)
    args = parser.parse_args()
    if args.silent and args.out is None:
        parser.error("--silent needs a directory: it must not overwrite the real fixtures")
    out = args.out or ROOT / "App/UITests/Fixtures"
    out.mkdir(parents=True, exist_ok=True)

    music = tone(22050, 1.0, 440, args.silent)
    files = {
        "audio-music.ogg": encoded(music, 22050, "OGG", "VORBIS"),
        "audio-music.flac": encoded(music, 22050, "FLAC", "PCM_16"),
        # Opus has no 22,050 Hz mode.
        "audio-music.opus": encoded(tone(48000, 1.0, 440, args.silent), 48000, "OGG", "OPUS"),
        "audio-music.wav": encoded(music, 22050, "WAV", "PCM_16"),
        "audio-music.mp3": encoded(music, 22050, "MP3", "MPEG_LAYER_III"),
        "audio-music.mid": midi(args.silent),
        "audio-music.mus": mus(args.silent),
        "audio-sfx.wav": encoded(tone(11025, 0.25, 880, args.silent), 11025, "WAV", "PCM_16"),
        "audio-soundfont.sf3": soundfont3(args.silent),
    }
    for name, data in files.items():
        (out / name).write_bytes(data)
        print(f"{len(data):7d}  {out / name}")


if __name__ == "__main__":
    main()
