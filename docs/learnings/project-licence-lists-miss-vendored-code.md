# A project-level licence list misses the code vendored inside each project

`Scripts/check-bundled-notices.sh` refuses the shape; this file records why
it exists and what it does not cover.

`App/Resources/Licenses/NOTICES.md` listed every project Waddle links: Woof,
SDL 3, OpenAL Soft, SONiVOX, libsndfile and the Xiph codecs. It listed none of
the code those projects vendor in turn, which is compiled into the same
binary under licences of its own. Several of those licences (BSD, MIT, the
FFTPACK licence) require their notice in binary redistributions, so every
TestFlight and App Store build up to issue #614 shipped without notices it
owed.

## How it was found, and what the first audit still missed

The review of PR #613 asked for a licence re-audit. Issue #614 measured it
from the build: `ninja -t deps` lists every source and header each object was
compiled from, and grepping those files' heads for copyright lines found 17
components, from miniz and yyjson in `Engine/woof/third-party/` to ALAC,
GSM 06.10 and G.72x in `Vendor/src/libsndfile/src/`.

That audit grouped files by directory, and the fix's own pass found nine
more that a directory view cannot see, because they sit next to the
project's own files:

- In Woof's `src/`: the DECORATE parser (BSD-3-Clause), the gyro and flick
  stick code, `nano_bsp` and Project Nayuki's sRGB transform (MIT).
- In libsndfile's `src/`: Xiph.Org code in `ogg.c`, `ogg_opus.c` and
  `ogg_vorbis.c` (BSD-3-Clause).
- In OpenAL Soft: the compressor and vocal morpher effects (BSD-3-Clause),
  and the MIT KEMAR HRTF data, which is not source at all but an input the
  build embeds (`ninja -t inputs` shows it; `-t deps` does not).
- In libvorbis's `lib/lpc.c`: a preserved GSM 06.10 notice.
- In libopus: files by Parrot, Vidyo, Google and Arm, holders its COPYING
  does not name.

So a reviewed list of directories is not enough. The check works per file:
every file compiled into a shipped library falls under a manifest row, a
directory carrying its own licence file needs a row of its own (that is how
a newly vendored library shows up), and every copyright line near the top of
a compiled file must name a holder the manifest knows for that path (that is
how third-party code inside an already-listed directory shows up).

## Traps the check itself hit

- **Some compiled inputs are binary.** woof.pk3's lumps and the HRTF data
  are inputs to the libraries. macOS awk in a UTF-8 locale aborts on them
  with `towc: multibyte conversion failure`, and under `set -e` that ended the
  script silently, before any verdict. The scan runs under `LC_ALL=C` and a
  failed scan is an error, not an empty answer.
- **Woof puts its holders on the next line.** `Copyright (C) 1999 by` is
  followed by `id Software, Chi Hoang, Lee Killough...`. A line ending in
  "by" is joined to the next before it is judged.
- **Code present is not code compiled.** SDL's `imKStoUCS.c` is in the
  dependency list with an X11 notice, but its body is inside
  `#if SDL_VIDEO_DRIVER_X11 || SDL_VIDEO_DRIVER_WAYLAND`. The manifest records
  such files as `none` with the reason, so the judgement is written down where
  the next pin move will see it. The Khronos Vulkan headers were the other
  way round: only declarations, but SDL's Vulkan support is compiled against
  them on iOS, so the notice ships anyway.

## What it does not cover

- Build trees exist in CI only on an engine-cache miss, and SDL and the
  libsndfile stack's trees only on a deps-cache miss. On a hit the check
  prints `skip -` for what it could not see. Both cache keys hash every file
  that could change the answer, so a skipped run is one whose compiled code is
  byte-identical to a run that was checked; the weekly cold build runs it with
  `--require-build`.
- Only the first 60 lines of each file are scanned for copyright lines. A
  notice buried deeper (spng.c's libpng notice is at line 6149) is caught only
  if the file's head names a holder the manifest does not know.
- Whether a notice is reproduced *correctly* is a reviewer's job: the check
  only knows a section exists.
- ZIPFoundation is a Swift package, not part of the engine, and is outside
  the check.
