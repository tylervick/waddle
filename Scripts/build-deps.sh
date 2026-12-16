#!/bin/bash
# Builds SDL3, OpenAL Soft and the other native dependencies as static libs
# for iOS device + simulator.
set -euo pipefail
# The pins. Renovate opens a pull request when one falls behind: the
# `# renovate:` line above each pin is read by the custom regex manager in
# renovate.json and must stay DIRECTLY above its pin, in this exact shape, or
# that pin silently stops being watched (Scripts/check-deps-current.sh still
# reports it weekly). Those pull requests are never automerged -- every one
# of these libraries is linked into the shipped binary. A bump is this one
# line plus whatever the cold CI build then demands; nothing else records the
# version (the engine fingerprint and both CI cache keys hash this file). See
# "Renovate pull requests for the native pins" in Engine/WOOF_UPSTREAM.md.
# renovate: datasource=github-releases depName=libsdl-org/SDL versioning=regex:^release-(?<major>\d+)\.(?<minor>\d+)\.(?<patch>\d+)$
SDL_TAG="release-3.4.22"
# renovate: datasource=github-releases depName=kcat/openal-soft versioning=semver
OPENAL_TAG="1.25.2"
# renovate: datasource=github-tags depName=pedrolcl/sonivox versioning=semver
SONIVOX_TAG="v4.0.2"
# Streamed music (#196). libsndfile needs Ogg and Vorbis as EXTERNAL libraries
# for OGG support -- it vendors neither -- so this is three pins, not one.
# Build order below is load-bearing: vorbis needs ogg, sndfile needs both.
# renovate: datasource=github-releases depName=xiph/ogg versioning=semver
LIBOGG_TAG="v1.3.6"
# renovate: datasource=github-tags depName=xiph/vorbis versioning=semver
LIBVORBIS_TAG="v1.3.7"
# renovate: datasource=github-releases depName=libsndfile/libsndfile versioning=semver
LIBSNDFILE_TAG="1.2.2"
# libsndfile treats its external codecs as a SET: HAVE_EXTERNAL_XIPH_LIBS is
# one flag gating Ogg, Vorbis, FLAC and Opus together, with no per-codec
# option. Wanting OGG therefore costs FLAC and Opus too -- configure fails at
# target_link_libraries without them. All four are BSD-3-Clause; libsndfile
# itself is LGPL-2.1, conveyed under the GPL exactly as OpenAL Soft already is.
# renovate: datasource=github-releases depName=xiph/flac versioning=semver
LIBFLAC_TAG="1.5.0"
# renovate: datasource=github-tags depName=xiph/opus versioning=regex:^v(?<major>\d+)\.(?<minor>\d+)(?:\.(?<patch>\d+))?$
LIBOPUS_TAG="v1.6.1"
# FluidSynth (#596, #607): the opt-in MIDI synth for SoundFonts players
# import themselves. Compiled in, last in the engine's device order, and used
# only when a player chooses it; SONiVOX EAS stays the default. 2.6's default
# OS layer is C++11 (osal=cpp11), so unlike the 2.x releases #116 looked at it
# needs no glib. Its build needs one header-only git submodule (gcem), fetched
# by fetch_submodules below.
# renovate: datasource=github-releases depName=FluidSynth/fluidsynth versioning=semver
FLUIDSYNTH_TAG="v2.6.3"
IOS_DEPLOYMENT_TARGET="26.0"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Vendor/src"
OUT="$ROOT/Vendor/out"
mkdir -p "$SRC"

# A checkout may be reused only when it is the ROOT of a real work tree whose
# HEAD is the commit tagged $2. A bare repo, an interrupted clone, a stray
# directory, and a checkout left at some other tag all read as false, so each
# gets replaced rather than silently built.
#
# Compare COMMITS, not `git describe --exact-match`: several tags can point at
# one commit, and describe would then report a name other than the one asked
# for. The requested tag is usually absent outright from a clone made at the
# previous pin (`--depth 1 --branch` fetches only that one tag), which is the
# ordinary bumped-pin case and is handled by the same rev-parse failing.
at_pin() { # dir tag
    local dir="$1" tag="$2" top head want
    [ "$(git -C "$dir" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || return 1
    # --is-inside-work-tree is not sufficient on its own: Vendor/src lives
    # inside this repo's own work tree, so a plain `mkdir Vendor/src/SDL`
    # answers "true" and then reports Waddle's HEAD. Require the work tree's
    # root to be $dir itself. `pwd -P` matches the physical path git prints.
    top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || return 1
    [ "$top" = "$(cd "$dir" && pwd -P)" ] || return 1
    head="$(git -C "$dir" rev-parse HEAD 2>/dev/null)" || return 1
    want="$(git -C "$dir" rev-parse --verify --quiet "refs/tags/$tag^{commit}")" || return 1
    [ "$head" = "$want" ]
}

# Guarding the clone on directory existence alone let a bumped SDL_TAG or
# OPENAL_TAG rebuild the OLD sources on any machine that had built once --
# no error, no warning, and a framework that did not match the pin.
fetch() { # dir url tag
    local dir="$SRC/$1"
    if [ -e "$dir" ] && ! at_pin "$dir" "$3"; then
        echo "$1: checkout is not at $3 -- replacing it"
        rm -rf "$dir"
    fi
    if [ ! -d "$dir" ]; then
        clone "$dir" "$2" "$3"
    fi
    apply_patches "$1" "$3"
}

# A transient resolve or connect failure on the runner used to fail the whole
# cold build (issue #531), so a clone is tried 3 times, 5 s apart. git cannot
# tell a network blip from a tag that does not exist, so a bad pin is retried
# too and fails about 10 s later with git's own message. Whatever a failed
# attempt left behind is removed first, so a retry is a clean clone.
#
# git has no overall timeout, so a clone that connects and then stalls would
# hang until the job's. GIT_HTTP_LOW_SPEED_LIMIT/TIME (http.lowSpeedLimit and
# http.lowSpeedTime) abandon it after 30 s under 1000 bytes/s -- the same
# guard Scripts/fetch-freedoom.sh gives curl, for the same reason -- and the
# loop retries it. Set in the environment, not with `git -c`, so the guard
# reaches git however the clone is spelled.
clone() { # dir url tag
    local n
    for n in 1 2 3; do
        if GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=30 \
               git clone --depth 1 --branch "$3" "$2" "$1"; then
            return 0
        fi
        rm -rf "$1"
        if [ "$n" -lt 3 ]; then
            echo "$(basename "$1"): clone of $3 failed (attempt $n of 3) -- retrying in 5s" >&2
            sleep 5
        fi
    done
    echo "$(basename "$1"): clone of $3 from $2 failed 3 times" >&2
    return 1
}

# A dependency whose build needs some of its git submodules: FluidSynth needs
# gcem (Apache-2.0, header-only constexpr maths that computes its DSP tables).
# Only the named ones are fetched. FluidSynth's other two are deliberately
# not: test/manual is test data, and signalsmith-audio-basics is configured
# out (see the FluidSynth build below for why). `git clone --depth 1` fetches
# no submodules, and a checkout reused across runs keeps the ones it has, so
# on a warm checkout
# this is a no-op that needs no network. Retried like clone(), for the same
# reason (#531): it is a network fetch on a cold runner.
fetch_submodules() { # dep submodule-path...
    local dir="$SRC/$1" n
    shift
    for n in 1 2 3; do
        if GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=30 \
               git -C "$dir" submodule update --init --depth 1 -- "$@"; then
            return 0
        fi
        if [ "$n" -lt 3 ]; then
            echo "$(basename "$dir"): submodule fetch failed (attempt $n of 3) -- retrying in 5s" >&2
            sleep 5
        fi
    done
    echo "$(basename "$dir"): submodule fetch of $* failed 3 times" >&2
    return 1
}

# Fixes taken from upstream commits that no release we can pin yet contains,
# as files under Scripts/patches/<dep>/, each carrying its provenance above
# the diff. There are none at present: the first, SDL's iOS 27 orientation
# fix (issue #291), was deleted when release-3.4.20 shipped it (#489), and an
# absent directory is the ordinary state. Applied with git apply
# on top of the pinned checkout, which stays at the pinned commit, so at_pin
# above still recognises it. A patch that is already in (a re-run over the
# same checkout) is detected in reverse and skipped. One that applies
# neither way -- the usual reason is a pin bump that moved the context, or a
# release that now contains the fix -- stops the build and names the file:
# dropping it silently would ship the bug it fixes.
apply_patches() { # dep tag
    local dir="$SRC/$1" p
    for p in "$ROOT/Scripts/patches/$1"/*.patch; do
        [ -e "$p" ] || continue
        if git -C "$dir" apply --check "$p" 2>/dev/null; then
            echo "$1: applying $(basename "$p")"
            git -C "$dir" apply "$p"
        elif git -C "$dir" apply --reverse --check "$p" 2>/dev/null; then
            : # already applied
        else
            echo "error: $1: $(basename "$p") applies neither forward nor in reverse to the checkout at $2." >&2
            echo "       This is what a pin bump looks like when a local patch no longer fits. Do one of:" >&2
            echo "       1. $2 already contains the fix. The patch's header names the upstream commit it" >&2
            echo "          backports; compare the patch's '+' lines with the same files under" >&2
            echo "          Vendor/src/$1. If they are there: git rm Scripts/patches/$1/$(basename "$p")" >&2
            echo "       2. It does not. Re-base the patch on $2 (apply it by hand in Vendor/src/$1," >&2
            echo "          regenerate the diff, keep the header and update its 'applies unchanged to' line)." >&2
            echo "       Commit that to the same pull request as the pin bump, and never delete a patch" >&2
            echo "       just to get a green build: without it the bug it fixes ships." >&2
            echo "       See 'Renovate pull requests for the native pins' in Engine/WOOF_UPSTREAM.md." >&2
            exit 1
        fi
    done
}
fetch SDL https://github.com/libsdl-org/SDL.git "$SDL_TAG"
fetch openal-soft https://github.com/kcat/openal-soft.git "$OPENAL_TAG"
fetch sonivox https://github.com/pedrolcl/sonivox.git "$SONIVOX_TAG"
fetch ogg https://github.com/xiph/ogg.git "$LIBOGG_TAG"
fetch vorbis https://github.com/xiph/vorbis.git "$LIBVORBIS_TAG"
fetch flac https://github.com/xiph/flac.git "$LIBFLAC_TAG"
fetch opus https://github.com/xiph/opus.git "$LIBOPUS_TAG"
fetch libsndfile https://github.com/libsndfile/libsndfile.git "$LIBSNDFILE_TAG"
fetch fluidsynth https://github.com/FluidSynth/fluidsynth.git "$FLUIDSYNTH_TAG"
fetch_submodules fluidsynth gcem

build() { # srcdir platform extra-cmake-args...
    local src="$1" platform="$2"
    shift 2
    local bdir="$ROOT/Vendor/build/$(basename "$src")-$platform"
    # A cache seeded from another checkout makes cmake refuse to configure
    # (issue #72); clear it here, at the point of use, so ordering cannot
    # defeat the check the way a setup-time delete was defeated.
    "$ROOT/Scripts/ensure-native-cmake-cache.sh" "$bdir"
    # FETCHCONTENT_FULLY_DISCONNECTED=ON: no configure step may download
    # anything. Every source this build compiles is cloned above, at a pin
    # this repo records and Renovate and check-deps-current.sh track. A
    # dependency's own FetchContent_Declare (signalsmith-audio-basics had
    # three, by tag, unretried and untracked; review of PR #613) would
    # otherwise clone from GitHub mid-configure. CMake 4 does not fail on a
    # declared fetch it skips under this flag -- it warns and configures on
    # (measured with 4.5.1) -- so the configure output is kept and checked
    # below, and a skipped fetch stops the build.
    mkdir -p "$bdir"
    cmake -S "$src" -B "$bdir" -G Ninja \
        -DFETCHCONTENT_FULLY_DISCONNECTED=ON \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_OSX_SYSROOT="$platform" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_DEPLOYMENT_TARGET" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$OUT/$platform" \
        -DCMAKE_PREFIX_PATH="$OUT/$platform" \
        -DCMAKE_FIND_ROOT_PATH="$OUT/$platform" \
        "$@" 2>&1 | tee "$bdir/waddle-configure.log"
    if grep -q 'FETCHCONTENT_FULLY_DISCONNECTED is set to true' "$bdir/waddle-configure.log"; then
        echo "error: $(basename "$bdir"): its CMake declares a FetchContent download" >&2
        echo "       (skipped, see $bdir/waddle-configure.log). Nothing may be" >&2
        echo "       downloaded at configure time; vendor it as a pin in this script," >&2
        echo "       or configure the feature that needs it out." >&2
        exit 1
    fi
    # And the other way a fetch shows: FetchContent populates _deps/ in the
    # build directory, so its presence means something was downloaded.
    if [ -d "$bdir/_deps" ]; then
        echo "error: $(basename "$bdir"): configure fetched sources into $bdir/_deps." >&2
        echo "       Nothing may be downloaded at configure time; vendor it as a pin" >&2
        echo "       in this script, or configure the feature that needs it out." >&2
        echo "       A _deps/ left by a local build from before this check (FluidSynth" >&2
        echo "       with signalsmith on) fails here too; delete that build directory" >&2
        echo "       and build again: rm -rf \"$bdir\"" >&2
        exit 1
    fi
    cmake --build "$bdir"
    cmake --install "$bdir"
}

for platform in iphoneos iphonesimulator; do
    # SDL_TEST_LIBRARY (the SDL3_test helper lib) defaults ON independently
    # of SDL_TESTS; nothing here links it, so don't build or install it.
    # SDL_CAMERA=OFF: Waddle has no camera feature, but SDL's camera subsystem
    # links AVCaptureDevice, which makes App Store validation demand an
    # NSCameraUsageDescription purpose string (ITMS-90683). Disabling it drops
    # the API reference entirely so no unused-camera permission is declared.
    build "$SRC/SDL" "$platform" \
        -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
        -DSDL_TEST_LIBRARY=OFF -DSDL_CAMERA=OFF
    # Pre-seed the check_cxx_compiler_flag() cache variable that OpenAL Soft's
    # CMakeLists.txt (~line 276/409) uses to gate -Werror=function-effects.
    # Xcode 26.2's clang has a false positive in alc/backends/coreaudio.cpp
    # (lines 646, 824): "attribute 'nonblocking' should not be added via type
    # conversion" under -Wfunction-effects, which OpenAL Soft 1.25.2 promotes
    # to -Werror for Clang 17+. check_cxx_compiler_flag() only runs its probe
    # if the result variable isn't already defined, so seeding it to OFF here
    # skips the probe and disables both the warning and the -Werror escalation
    # without touching the vendored source.
    build "$SRC/openal-soft" "$platform" \
        -DLIBTYPE=STATIC -DALSOFT_REQUIRE_COREAUDIO=ON \
        -DALSOFT_UTILS=OFF -DALSOFT_EXAMPLES=OFF -DALSOFT_EMBED_HRTF_DATA=ON \
        -DHAVE_WFUNCTION_EFFECTS=OFF
    # SONiVOX EAS: the wavetable synth the predecessor per-game apps used, so
    # its instruments are the ones long-time players know every track by (#116,
    # docs/superpowers/specs/2026-08-17-midi-wavetable-design.md).
    #
    # USE_44KHZ=OFF and USE_16BITS_SAMPLES=OFF are the two options that decide
    # what a player hears: together they select the 22 kHz 8-bit bank the
    # predecessor shipped. Scripts/check-eas-bank.sh refuses a pin bump that
    # changes either those options or the instrument bank itself.
    #
    # NEW_HOST_WRAPPER=ON is load-bearing, not a preference: it supplies the
    # EAS_FILE {handle, readAt, size} reader, which is how the engine hands EAS
    # a music lump straight out of a WAD with no file on disk. Without it the
    # music module cannot be written at all.
    #
    # SF2 and ZLIB off keep this dependency from pulling in anything else --
    # with both off it needs no external library, not even -lm on Apple.
    # Streamed music (#196), in dependency order: vorbis needs ogg, and
    # libsndfile needs all four. CMAKE_POLICY_VERSION_MINIMUM=3.5 is required
    # for vorbis and libsndfile: both declare a cmake_minimum_required below
    # 3.5, which CMake 4 (pinned at 4.4.2 in mise.toml) refuses outright.
    build "$SRC/ogg" "$platform" \
        -DBUILD_SHARED_LIBS=OFF -DINSTALL_DOCS=OFF
    build "$SRC/vorbis" "$platform" \
        -DBUILD_SHARED_LIBS=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    build "$SRC/flac" "$platform" \
        -DBUILD_SHARED_LIBS=OFF -DBUILD_CXXLIBS=OFF -DBUILD_PROGRAMS=OFF \
        -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF -DBUILD_DOCS=OFF \
        -DINSTALL_MANPAGES=OFF -DWITH_OGG=ON
    build "$SRC/opus" "$platform" \
        -DBUILD_SHARED_LIBS=OFF -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_BUILD_TESTING=OFF
    build "$SRC/libsndfile" "$platform" \
        -DBUILD_SHARED_LIBS=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
        -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF \
        -DENABLE_MPEG=OFF -DENABLE_CPACK=OFF
    # A libsndfile without the Xiph codecs still builds, installs and links --
    # it just cannot decode the one format this dependency exists for. Today a
    # missing codec fails configure outright (measured), so this is belt and
    # braces rather than a live hole; it is here because the failure it guards
    # is silent by nature, and the whole point of #196 was a silent one.
    sndcfg="$ROOT/Vendor/build/libsndfile-$platform/src/config.h"
    if ! grep -q '^#define HAVE_EXTERNAL_XIPH_LIBS 1' "$sndcfg"; then
        echo "error: libsndfile for $platform was configured without the Xiph" >&2
        echo "       codecs -- it cannot decode Ogg, which is why it is here." >&2
        echo "       check that ogg/vorbis/flac/opus installed to $OUT/$platform" >&2
        exit 1
    fi
    # FluidSynth (#607), after libsndfile because SF3 SoundFonts carry Vorbis
    # samples that FluidSynth decodes through it. Everything that would open
    # its own audio or MIDI device, a socket, a shell or a thread pool is off:
    # the engine pulls samples from it with fluid_synth_write_float into its
    # own OpenAL stream, exactly as it does from SONiVOX.
    # enable-signalsmith=OFF: signalsmith-audio-basics provides only an
    # optional limiter (synth.limiter.active, default off) and an optional
    # fifth reverb engine (synth.reverb.engine "smith"; the default is "dat"),
    # neither of which the engine's i_flmusic.c ever selects, and its CMake
    # downloads three more repositories at configure time. Reverb and chorus
    # are FluidSynth's own code and unaffected.
    # Two flags are not about features
    # (docs/learnings/fluidsynth-ios-build-traps.md):
    #  - CMAKE_MACOSX_BUNDLE=OFF: CMake makes every iOS executable a bundle,
    #    including FluidSynth's command-line tool (built, never shipped), and
    #    its install() has no BUNDLE DESTINATION, so configure fails.
    #  - CMAKE_FIND_PACKAGE_PREFER_CONFIG=ON: without it FluidSynth finds
    #    libsndfile through its pkg-config fallback, which cannot see the
    #    Xiph codecs when cross-compiling, prints a one-line note, and builds
    #    without SF3 support -- green, and silently missing a format.
    build "$SRC/fluidsynth" "$platform" \
        -DBUILD_SHARED_LIBS=OFF -DCMAKE_MACOSX_BUNDLE=OFF \
        -DCMAKE_FIND_PACKAGE_PREFER_CONFIG=ON -Denable-framework=OFF \
        -Dosal=cpp11 -Denable-libsndfile=ON -Denable-signalsmith=OFF \
        -Denable-coreaudio=OFF -Denable-coremidi=OFF -Denable-sdl3=OFF \
        -Denable-network=OFF -Denable-ipv6=OFF -Denable-ladspa=OFF \
        -Denable-readline=OFF -Denable-openmp=OFF -Denable-aufile=OFF \
        -Denable-dbus=OFF -Denable-jack=OFF -Denable-pulseaudio=OFF \
        -Denable-pipewire=OFF -Denable-alsa=OFF -Denable-oss=OFF \
        -Denable-midishare=OFF -Denable-portaudio=OFF -Denable-threads=OFF
    # The second flag's failure is silent, so it is checked: FluidSynth's
    # generated config says whether it found libsndfile WITH Vorbis.
    flcfg="$ROOT/Vendor/build/fluidsynth-$platform/config.h"
    if ! grep -q '^#define LIBSNDFILE_HASVORBIS 1' "$flcfg"; then
        echo "error: FluidSynth for $platform was configured without SF3 support" >&2
        echo "       (no LIBSNDFILE_HASVORBIS in $flcfg): it found libsndfile" >&2
        echo "       but not its Vorbis codec. Check CMAKE_FIND_PACKAGE_PREFER_CONFIG" >&2
        echo "       and that libsndfile installed its CMake config to $OUT/$platform." >&2
        exit 1
    fi
    build "$SRC/sonivox" "$platform" \
        -DBUILD_SHARED_LIBS=OFF \
        -DUSE_44KHZ=OFF -DUSE_16BITS_SAMPLES=OFF \
        -DNEW_HOST_WRAPPER=ON \
        -DSF2_SUPPORT=OFF -DZLIB_SUPPORT=OFF \
        -DEAS_WT_SYNTH=ON -DEAS_FM_SYNTH=OFF \
        -DBUILD_TESTING=OFF -DBUILD_APPLICATION=OFF
done
echo "Deps installed under $OUT/{iphoneos,iphonesimulator}"
