# FluidSynth for iOS: two cmake traps, two submodules, and a default it takes by itself

FluidSynth 2.6.3 builds for iOS as a static library with no source patch and
no glib (its default OS layer, `osal=cpp11`, is C++11). Getting there cost
four findings, measured on 2026-12-04 in the #596 spike and carried into
`Scripts/build-deps.sh` by #607.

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

**3. `git clone --depth 1` fetches no submodules, and two are needed.**
`gcem` (Apache-2.0, constexpr maths for the synthesis tables) and
`signalsmith-audio-basics` (MIT, limiter and reverb) are header-only, and
configure fails without them. The third submodule, `test/manual`, is test
data and is not fetched. `fetch_submodules` in `build-deps.sh` fetches exactly
the two, with the clone's retry, and `test-build-deps.sh` checks both halves.
A test fixture that serves submodules over `file://` needs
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
the silent switch back with it.
