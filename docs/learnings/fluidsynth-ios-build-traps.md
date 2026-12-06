# FluidSynth for iOS: two cmake traps, a submodule that downloads more, and a default it takes by itself

FluidSynth 2.6.3 builds for iOS as a static library with no source patch and
no glib (its default OS layer, `osal=cpp11`, is C++11). Getting there cost
four findings, measured on 2026-12-04 in the #596 spike and carried into
`Scripts/build-deps.sh` by #607 (the third corrected after review).

**1. Configure fails without `-DCMAKE_MACOSX_BUNDLE=OFF`.** On iOS CMake
makes every executable an app bundle, including FluidSynth's command-line
tool, which is built but never shipped, and its `install()` names no bundle
destination:

```console
CMake Error at src/CMakeLists.txt:614 (install):
  install TARGETS given no BUNDLE DESTINATION for MACOSX_BUNDLE executable
  target "fluidsynth".
```

**2. SF3 support disappears silently without
`-DCMAKE_FIND_PACKAGE_PREFER_CONFIG=ON`.** FluidSynth then finds libsndfile
through its pkg-config fallback, which cannot see the Xiph codecs when
cross-compiling. The build stays green, with one line in the log and one in
the summary:

```console
-- Cross-compiling without pkg-config - cannot check for external sndfile libraries.
Seems like libsndfile was compiled without OGG/Vorbis support.
Support for SF3 files:   no (libsndfile has no ogg vorbis support)
```

With the flag it uses libsndfile's own CMake config and reports `yes`.
Because the failure is silent, the build checks for it:
`build-deps.sh` refuses a FluidSynth whose `config.h` lacks
`#define LIBSNDFILE_HASVORBIS 1`, and `Scripts/test-build-deps.sh` case 8b
pins that refusal.

**3. A submodule can download more at configure time; nothing may.**
`git clone --depth 1` fetches no submodules, and FluidSynth's build needs
`gcem` (Apache-2.0, header-only constexpr maths for its synthesis tables).
Its other default-on submodule, `signalsmith-audio-basics`, is not
self-contained: its `CMakeLists.txt` runs `FetchContent` for three more
repositories (Signalsmith `linear` 0.3.1, `dsp` v1.7.1, `hilbert-iir` 1.0.0),
**by tag**, with no retry and nothing in this repo recording them. The first
version of #607 fetched it and so cloned all three on every cold configure,
and `signalsmith-dsp` (MIT, © 2021 Geraint Luff / Signalsmith Audio Ltd.) was
compiled into the binary without its licence (review of PR #613). It provides
only an optional limiter (`synth.limiter.active`, off by default) and an
optional fifth reverb engine (`"smith"`; the default is `"dat"`, FluidSynth's
own Dattorro code), neither of which `i_flmusic.c` selects, so it is now
configured out (`-Denable-signalsmith=OFF`) and its submodule not fetched.
Reverb was checked to still work: one note rendered with the engine's
settings left a tail 21× (TimGM6mb) and 34× (FluidR3_GM) stronger 0.5–2 s
after release with reverb on than off, through the `dat` engine.

Two guards keep it that way. Every configure in `build-deps.sh` (and the
engine's in `build-engine.sh`) passes `-DFETCHCONTENT_FULLY_DISCONNECTED=ON`.
That alone is not enough: CMake 4.5.1 does not fail a configure whose
`FetchContent` it skipped under the flag, it warns ("FETCHCONTENT_FULLY_DISCONNECTED
is set to true, which requires the source directory for dependency
signalsmith-linear to already be populated") and carries on, leaving a build
that fails later in a compile. So `build()` keeps each configure's output and
stops on that warning, and also stops if a `_deps/` directory appears.
`Scripts/test-build-deps.sh` cases 1b, 8c and 8d pin all three. `fetch_submodules`
fetches only the named submodules (`test/manual` is test data), with the
clone's retry. A test fixture that serves submodules over `file://` needs
`protocol.file.allow=always`, which git has refused by default since 2.38.1;
the test sets it through `GIT_CONFIG_COUNT` so it reaches the script's own
git calls.

**4. Compiled in with upstream's device order, FluidSynth becomes the default
without anyone choosing it.** Upstream lists `stream_fl_module` first in
`midi_modules` (`src/i_oalmusic.c`). A fresh config selects device 0, and
`I_SetMidiPlayer` falls back to the first module that initialises. Measured
with the spike build on a simulator:

| fresh `woof.cfg`, plus | device list starts | played |
|---|---|---|
| nothing | `SONiVOX EAS Wavetable` | EAS |
| a WAD with a `SNDFONT` lump | `FluidSynth: SNDFONT` | **FluidSynth** |
| a `.sf2` in the engine's soundfont folder | `FluidSynth: TimGM6mb.sf2` | **FluidSynth** |

A saved `midi_player_string "SONiVOX EAS Wavetable"` held (the engine
restores by name), so existing installs were safe; fresh ones were not. Moving
FluidSynth last, after OPL3, made EAS the result in all three rows. That is a
Waddle patch, recorded in `Engine/WOOF_UPSTREAM.md`. Anyone re-vendoring Woof
must keep it: a three-way merge that takes upstream's order back would bring
the silent switch back with it. `Scripts/check-midi-module-order.sh` (#608)
refuses that, run on every pull request through its suite.
