#!/bin/bash
# Plays upstream Woof's regression demos through the engine as the app
# compiles it -- the iOS patch set on, WOOF_IOS defined -- and fails if the
# game simulation comes out different from upstream's at the same pin.
#
#   Scripts/demo-differential.sh [--pristine] [--sessions] [--deps-prefix <dir>]
#
# Run it after any change under Engine/woof, and at every pin move
# (Engine/WOOF_UPSTREAM.md). What it plays, how, and what it compares with
# is described at the top of Scripts/demo-differential.py.
#
# No simulator and no Xcode project: the engine is built for this Mac by
# Scripts/demo-host/CMakeLists.txt and run from the command line. Nothing
# here is read by a build of the app, and everything it writes is under
# Vendor/build/demo-host (override with DEMO_DIFFERENTIAL_DIR).
#
#   --pristine           also fetch upstream at the pin in
#                        Scripts/vendor-woof.sh, build it unpatched, and play
#                        each demo through it. Shows the vendored expected
#                        files are what the pin produces; CI passes it.
#   --sessions           also play every demo as successive sessions of one
#                        process, as the app runs games one after another,
#                        and compare each with the same demo played alone.
#   --deps-prefix <dir>  use the SDL3 and OpenAL Soft installed under <dir>
#                        (for example "$(brew --prefix)") and skip building
#                        them. Without it they are built for macOS from the
#                        tags Scripts/build-deps.sh pins, once, about two
#                        minutes.
#
# Exit status: 0 every result matches; 1 a demo came out different, or an
# engine run failed; 2 the tool could not do its job (build, fetch, usage).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${DEMO_DIFFERENTIAL_DIR:-$ROOT/Vendor/build/demo-host}"
PRISTINE=0
SESSIONS=0
DEPS_PREFIX=""

die() { echo "error: $*" >&2; exit 2; }

while [ $# -gt 0 ]; do
    case "$1" in
        --pristine) PRISTINE=1 ;;
        --sessions) SESSIONS=1 ;;
        --deps-prefix)
            [ $# -ge 2 ] || die "--deps-prefix needs a directory"
            DEPS_PREFIX="$2"; shift ;;
        -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "unknown argument '$1' (try --help)" ;;
    esac
    shift
done

[ "$(uname -s)" = "Darwin" ] || die "needs macOS: the engine's iOS entry point includes mach-o headers"
for tool in cmake ninja git curl uv; do
    command -v "$tool" >/dev/null || die "$tool not found (mise install provides cmake, ninja and uv)"
done

# One pinned line each, read from the scripts that own the pins, so a pin
# move there is a pin move here.
pin() { # file variable
    local value
    value="$(sed -n "s/^$2=\"\\(.*\\)\"\$/\\1/p" "$ROOT/Scripts/$1")"
    [ -n "$value" ] && [ "$(printf '%s\n' "$value" | wc -l)" -eq 1 ] \
        || die "could not read one $2 from Scripts/$1"
    printf '%s\n' "$value"
}

# The engine's third-party CMake asks pkg-config for libebur128 and friends,
# and would link a Homebrew copy over the vendored source; the app's build
# closes that door the same way (Scripts/build-engine.sh).
export PKG_CONFIG_LIBDIR="" PKG_CONFIG_PATH=""

mkdir -p "$OUT"

# --- SDL3 and OpenAL Soft for this Mac -------------------------------------
if [ -n "$DEPS_PREFIX" ]; then
    [ -d "$DEPS_PREFIX" ] || die "--deps-prefix: no directory at $DEPS_PREFIX"
    DEPS="$DEPS_PREFIX"
else
    SDL_TAG="$(pin build-deps.sh SDL_TAG)"
    OPENAL_TAG="$(pin build-deps.sh OPENAL_TAG)"
    DEPS="$OUT/deps"
    STAMP="SDL $SDL_TAG static, openal-soft $OPENAL_TAG shared"
    if [ "$(cat "$DEPS/.stamp" 2>/dev/null || true)" != "$STAMP" ]; then
        echo "Building SDL3 $SDL_TAG and OpenAL Soft $OPENAL_TAG for macOS..."
        rm -rf "$DEPS" "$OUT/deps-src" "$OUT/deps-build"
        mkdir -p "$OUT/deps-src"
        git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$SDL_TAG" \
            https://github.com/libsdl-org/SDL.git "$OUT/deps-src/SDL" \
            || die "could not fetch SDL $SDL_TAG"
        git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$OPENAL_TAG" \
            https://github.com/kcat/openal-soft.git "$OUT/deps-src/openal-soft" \
            || die "could not fetch openal-soft $OPENAL_TAG"
        {
            cmake -S "$OUT/deps-src/SDL" -B "$OUT/deps-build/SDL" -G Ninja \
                -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$DEPS" \
                -DSDL_SHARED=OFF -DSDL_STATIC=ON \
                -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF
            cmake --build "$OUT/deps-build/SDL" --target install
            # Shared, where the app's is static: OpenAL Soft is C++, and
            # upstream's C-only link would not bring the C++ runtime a
            # static copy needs.
            # HAVE_WFUNCTION_EFFECTS=OFF for the reason Scripts/build-deps.sh
            # gives beside the same flag: this clang's false positive in
            # OpenAL Soft's CoreAudio backend, promoted to an error.
            cmake -S "$OUT/deps-src/openal-soft" -B "$OUT/deps-build/openal-soft" -G Ninja \
                -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$DEPS" \
                -DLIBTYPE=SHARED -DALSOFT_UTILS=OFF -DALSOFT_EXAMPLES=OFF \
                -DALSOFT_TESTS=OFF -DALSOFT_INSTALL_CONFIG=OFF \
                -DALSOFT_INSTALL_HRTF_DATA=OFF -DALSOFT_INSTALL_AMBDEC_PRESETS=OFF \
                -DHAVE_WFUNCTION_EFFECTS=OFF
            cmake --build "$OUT/deps-build/openal-soft" --target install
        } > "$OUT/deps-build.log" 2>&1 \
            || { tail -40 "$OUT/deps-build.log" >&2; die "building SDL3 and OpenAL Soft failed (full log: $OUT/deps-build.log)"; }
        rm -rf "$OUT/deps-src" "$OUT/deps-build"
        printf '%s\n' "$STAMP" > "$DEPS/.stamp"
    fi
fi

# The engine options a headless replay needs nothing more than. Music
# backends are left out: -nosound never starts one, and each would be one
# more library to build for the host.
ENGINE_OPTIONS=(
    -G Ninja -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_PREFIX_PATH="$DEPS"
    -DFETCHCONTENT_FULLY_DISCONNECTED=ON
    -DWITH_SNDFILE=OFF -DWITH_FLUIDSYNTH=OFF -DWITH_XMP=OFF -DWITH_DISCORD_RPC=OFF
)

build() { # label source build-dir target [extra cmake args...]
    local label="$1" source="$2" bdir="$3" target="$4"
    shift 4
    echo "Building $label..."
    {
        cmake -S "$source" -B "$bdir" "${ENGINE_OPTIONS[@]}" "$@"
        cmake --build "$bdir" --target "$target"
    } > "$bdir.log" 2>&1 \
        || { tail -40 "$bdir.log" >&2; die "building $label failed (full log: $bdir.log)"; }
}

# --- The engine as the app compiles it --------------------------------------
build "the patched engine (WOOF_IOS on)" "$ROOT/Scripts/demo-host" "$OUT/host" woof-host \
    -DWOOF_SOURCE_DIR="$ROOT/Engine/woof"
RUNNER_ARGS=(--port "$OUT/host/woof/src/woof-host")

# --- Upstream at the same pin, unpatched ------------------------------------
if [ "$PRISTINE" -eq 1 ]; then
    WOOF_COMMIT="$(pin vendor-woof.sh WOOF_COMMIT)"
    SRC="$OUT/upstream-$WOOF_COMMIT"
    if [ ! -f "$SRC/.complete" ]; then
        echo "Fetching upstream Woof $WOOF_COMMIT..."
        rm -rf "$OUT"/upstream-* "$OUT/upstream-build"
        mkdir -p "$SRC"
        curl -fsSL --retry 5 --retry-delay 2 --retry-all-errors --connect-timeout 20 \
            --speed-limit 1000 --speed-time 30 \
            "https://github.com/fabiangreffrath/woof/archive/${WOOF_COMMIT}.tar.gz" \
            -o "$OUT/upstream.tar.gz" || die "could not fetch upstream Woof $WOOF_COMMIT"
        tar -xzf "$OUT/upstream.tar.gz" -C "$SRC" --strip-components=1
        rm -f "$OUT/upstream.tar.gz"
        touch "$SRC/.complete"
    fi
    build "upstream Woof ${WOOF_COMMIT:0:8}, unpatched" "$SRC" "$OUT/upstream-build" woof
    RUNNER_ARGS+=(--reference "$OUT/upstream-build/src/woof")
fi

[ "$SESSIONS" -eq 0 ] || RUNNER_ARGS+=(--sessions)

# The runner's own exit status is this script's: 1 is a difference, 2 a
# fixture or usage problem.
exec uv run --quiet --script "$ROOT/Scripts/demo-differential.py" \
    "${RUNNER_ARGS[@]}" \
    --demotest "$ROOT/Engine/woof/demotest" \
    --pins "$ROOT/Scripts/fixtures/demo-differential.sha256" \
    --cache "${DEMO_DIFFERENTIAL_CACHE:-$OUT/fixtures}" \
    --work "$OUT/work" \
    --jobs "${DEMO_DIFFERENTIAL_JOBS:-4}"
