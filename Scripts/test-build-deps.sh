#!/bin/bash
# Tests for Scripts/build-deps.sh's dependency-checkout guard (issue #13).
#
# Fully HERMETIC: no network, no real compiler. Throwaway upstream repos are
# built locally and the fixture's clone URLs are repointed at them, so every
# `git clone` the script runs is a file:// clone of a repo this test just made.
# Both rewrites assert they applied, so renaming a URL upstream turns this into
# a loud failure instead of a quiet network test.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/Scripts/build-deps.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# The fixture repos must not inherit the developer's git config.
# commit.gpgsign is the obvious half; tag.gpgSign is the one that bites, since
# it makes a plain `git tag v1` annotated and dies with "no tag message?" --
# an error naming neither signing nor config. See
# docs/learnings/git-fixtures-inherit-signing-config.md.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
# The FluidSynth fixture has submodules served over file://, which git (since
# 2.38.1) refuses for submodules unless protocol.file.allow says otherwise.
# Set through the environment so it reaches the script's own git calls too.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always

# --- fixture builders -------------------------------------------------

# Two commits, tagged v1 and v2, so a pin can be moved in either direction.
make_upstream() { # dir
    git init -q -b main "$1"
    echo one > "$1/f"; git -C "$1" add f; git -C "$1" commit -qm one; git -C "$1" tag v1
    echo two > "$1/f"; git -C "$1" add f; git -C "$1" commit -qm two; git -C "$1" tag v2
}
make_upstream "$TMP/upstream-sdl"
make_upstream "$TMP/upstream-openal"
make_upstream "$TMP/upstream-sonivox"
for dep in ogg vorbis flac opus libsndfile; do
    make_upstream "$TMP/upstream-$dep"
done
# FluidSynth (#607): the same two tags, plus three submodules recorded in both
# commits, as upstream has them: gcem, which its build needs, and
# signalsmith-audio-basics and test/manual, which must not be fetched.
for sub in gcem signalsmith testdata; do
    git init -q -b main "$TMP/sub-$sub"
    echo "$sub" > "$TMP/sub-$sub/s"; git -C "$TMP/sub-$sub" add s; git -C "$TMP/sub-$sub" commit -qm "$sub"
done
git init -q -b main "$TMP/upstream-fluidsynth"
git -C "$TMP/upstream-fluidsynth" submodule -q add "file://$TMP/sub-gcem" gcem
git -C "$TMP/upstream-fluidsynth" submodule -q add "file://$TMP/sub-signalsmith" signalsmith-audio-basics
git -C "$TMP/upstream-fluidsynth" submodule -q add "file://$TMP/sub-testdata" test/manual
echo one > "$TMP/upstream-fluidsynth/f"; git -C "$TMP/upstream-fluidsynth" add f
git -C "$TMP/upstream-fluidsynth" commit -qm one; git -C "$TMP/upstream-fluidsynth" tag v1
echo two > "$TMP/upstream-fluidsynth/f"; git -C "$TMP/upstream-fluidsynth" add f
git -C "$TMP/upstream-fluidsynth" commit -qm two; git -C "$TMP/upstream-fluidsynth" tag v2

# A copy of the REAL script with its two clone URLs repointed at those repos.
# file:// (not a bare path) is required: a local-path clone ignores --depth.
make_fixture() { # dest
    mkdir -p "$1/Scripts" "$1/bin"
    sed -e "s|https://github.com/libsdl-org/SDL.git|file://$TMP/upstream-sdl|" \
        -e "s|https://github.com/kcat/openal-soft.git|file://$TMP/upstream-openal|" \
        -e "s|https://github.com/pedrolcl/sonivox.git|file://$TMP/upstream-sonivox|" \
        -e "s|https://github.com/xiph/ogg.git|file://$TMP/upstream-ogg|" \
        -e "s|https://github.com/xiph/vorbis.git|file://$TMP/upstream-vorbis|" \
        -e "s|https://github.com/xiph/flac.git|file://$TMP/upstream-flac|" \
        -e "s|https://github.com/xiph/opus.git|file://$TMP/upstream-opus|" \
        -e "s|https://github.com/libsndfile/libsndfile.git|file://$TMP/upstream-libsndfile|" \
        -e "s|https://github.com/FluidSynth/fluidsynth.git|file://$TMP/upstream-fluidsynth|" \
        "$SCRIPT" > "$1/Scripts/build-deps.sh"
    chmod +x "$1/Scripts/build-deps.sh"
    # build() runs the foreign-cache guard from its own Scripts/ (#72); the
    # fixture is that root, so it needs the real guard beside the copy.
    cp "$ROOT/Scripts/ensure-native-cmake-cache.sh" "$1/Scripts/"
    grep -q "file://$TMP/upstream-sdl" "$1/Scripts/build-deps.sh" \
        || fail "fixture did not repoint the SDL clone URL -- this test would hit the network"
    grep -q "file://$TMP/upstream-openal" "$1/Scripts/build-deps.sh" \
        || fail "fixture did not repoint the openal-soft clone URL -- this test would hit the network"
    grep -q "file://$TMP/upstream-sonivox" "$1/Scripts/build-deps.sh" \
        || fail "fixture did not repoint the sonivox clone URL -- this test would hit the network"
    for dep in ogg vorbis flac opus libsndfile fluidsynth; do
        grep -q "file://$TMP/upstream-$dep" "$1/Scripts/build-deps.sh" \
            || fail "fixture did not repoint the $dep clone URL -- this test would hit the network"
    done
    # The checkout guard is under test, not the build. Stub cmake out entirely.
    # The checkout guard is under test, not the build -- but build-deps.sh now
    # asserts the libsndfile it configured actually has the Xiph codecs
    # (#196), reading src/config.h from the build dir. The stub emits that
    # file so the assertion sees a well-formed configure, and
    # SNDFILE_XIPH_VALUE lets a case below emit a codec-less one instead.
    cat > "$1/bin/cmake" <<'CMAKESTUB'
#!/bin/sh
bdir="" args="$*"
while [ $# -gt 0 ]; do
    case "$1" in
        -B) bdir="$2"; shift 2 ;;
        *)  shift ;;
    esac
done
# Every configure (`-S`) is logged with its arguments, so a test can check
# what each dependency was configured with. --build/--install are not.
case " $args " in
    *" -S "*) printf '%s\n' "$args" >> "${CMAKE_STUB_LOG:-/dev/null}" ;;
esac
case "$bdir" in
    *libsndfile-*)
        mkdir -p "$bdir/src"
        printf '#define HAVE_EXTERNAL_XIPH_LIBS %s\n' "${SNDFILE_XIPH_VALUE:-1}" \
            > "$bdir/src/config.h"
        ;;
    *fluidsynth-*)
        # FluidSynth's generated config says whether it found libsndfile
        # with Vorbis, i.e. whether SF3 works (#607). FLUID_SF3_VALUE=0
        # emits the silent-failure shape instead.
        mkdir -p "$bdir"
        # STUB_FETCH: the two ways a configure-time download shows. "warn"
        # prints what CMake 4.5.1 prints for a FetchContent it skips under
        # FETCHCONTENT_FULLY_DISCONNECTED; "deps" leaves the _deps/ a
        # populated FetchContent leaves.
        case "${STUB_FETCH:-}" in
            warn) echo "  FETCHCONTENT_FULLY_DISCONNECTED is set to true, which requires the source" ;;
            deps) mkdir -p "$bdir/_deps/signalsmith-dsp-src" ;;
        esac
        if [ "${FLUID_SF3_VALUE:-1}" = 1 ]; then
            printf '#define LIBSNDFILE_HASVORBIS 1\n' > "$bdir/config.h"
        else
            printf '/* #undef LIBSNDFILE_HASVORBIS */\n' > "$bdir/config.h"
        fi
        ;;
esac
exit 0
CMAKESTUB
    chmod +x "$1/bin/cmake"
}

# Rewrites the pin the way a developer bumping it would: in the file itself.
set_pin() { # fixture var tag
    sed -i.bak "s|^$2=.*|$2=\"$3\"|" "$1/Scripts/build-deps.sh"
    rm -f "$1/Scripts/build-deps.sh.bak"
    grep -qx "$2=\"$3\"" "$1/Scripts/build-deps.sh" \
        || fail "fixture pin rewrite for $2=$3 did not apply"
}

run_deps() { # fixture
    PATH="$1/bin:$PATH" "$1/Scripts/build-deps.sh" > "$TMP/run.log" 2>&1 \
        || { cat "$TMP/run.log" >&2; fail "build-deps.sh exited non-zero"; }
}

# Asserts $1 is a real work tree rooted at itself, checked out at $3 of $2.
assert_at() { # dir upstream tag msg
    local got want top
    [ "$(git -C "$1" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] \
        || fail "$4: not a work tree"
    top="$(git -C "$1" rev-parse --show-toplevel)"
    [ "$top" = "$(cd "$1" && pwd -P)" ] || fail "$4: work tree root is $top, not the checkout dir"
    [ -f "$1/f" ] || fail "$4: sources are missing"
    got="$(git -C "$1" rev-parse HEAD)"
    want="$(git -C "$2" rev-parse "$3^{commit}")"
    [ "$got" = "$want" ] || fail "$4: at $got, wanted $3 ($want)"
}

# --- 1. cold clone ----------------------------------------------------
A="$TMP/a"; make_fixture "$A"
set_pin "$A" SDL_TAG v1; set_pin "$A" OPENAL_TAG v1; set_pin "$A" SONIVOX_TAG v1
for v in LIBOGG_TAG LIBVORBIS_TAG LIBFLAC_TAG LIBOPUS_TAG LIBSNDFILE_TAG FLUIDSYNTH_TAG; do set_pin "$A" "$v" v1; done
run_deps "$A"
assert_at "$A/Vendor/src/SDL" "$TMP/upstream-sdl" v1 "cold clone of SDL"
assert_at "$A/Vendor/src/openal-soft" "$TMP/upstream-openal" v1 "cold clone of openal-soft"
assert_at "$A/Vendor/src/sonivox" "$TMP/upstream-sonivox" v1 "cold clone of sonivox"
# The codec stack (#196). Five pins, because libsndfile gates Ogg, Vorbis,
# FLAC and Opus behind one build flag and refuses to configure without all of
# them -- so a checkout silently left behind on any one of them breaks the
# build of the library that needs it, not just its own.
for dep in ogg vorbis flac opus libsndfile fluidsynth; do
    assert_at "$A/Vendor/src/$dep" "$TMP/upstream-$dep" v1 "cold clone of $dep"
done
pass "clones each dep at its pinned tag when nothing exists yet"

# FluidSynth's build needs one of its submodules; `clone --depth 1` fetches
# none. signalsmith-audio-basics is configured out (its CMake downloads three
# more repositories at configure time) and test/manual is test data, so
# neither may be fetched.
[ "$(cat "$A/Vendor/src/fluidsynth/gcem/s" 2>/dev/null)" = gcem ] \
    || fail "the gcem submodule was not fetched"
[ ! -e "$A/Vendor/src/fluidsynth/signalsmith-audio-basics/s" ] \
    || fail "the signalsmith-audio-basics submodule was fetched, but it is configured out"
[ ! -e "$A/Vendor/src/fluidsynth/test/manual/s" ] \
    || fail "the test/manual submodule was fetched, but nothing builds from it"
pass "fetches FluidSynth's gcem submodule and neither of the other two"

# --- 1b. no configure step may reach the network (review of PR #613) ----
# Every configure passes FETCHCONTENT_FULLY_DISCONNECTED=ON, so a dependency's
# own FetchContent cannot clone mid-build; and FluidSynth's configure turns
# signalsmith (the one that declares three such downloads) off.
: > "$TMP/cmake-args.log"
CMAKE_STUB_LOG="$TMP/cmake-args.log" run_deps "$A"
configures="$(wc -l < "$TMP/cmake-args.log" | tr -d ' ')"
[ "$configures" -ge 16 ] \
    || fail "expected a configure per dependency per platform (16+), saw $configures"
if grep -v -- '-DFETCHCONTENT_FULLY_DISCONNECTED=ON' "$TMP/cmake-args.log" > "$TMP/connected.log"; then
    fail "a configure ran without FETCHCONTENT_FULLY_DISCONNECTED=ON: $(head -1 "$TMP/connected.log")"
fi
[ "$(grep -c -- '-B [^ ]*/fluidsynth-' "$TMP/cmake-args.log")" -eq 2 ] \
    || fail "expected one FluidSynth configure per platform"
if grep -- '-B [^ ]*/fluidsynth-' "$TMP/cmake-args.log" | grep -v -q -- '-Denable-signalsmith=OFF'; then
    fail "FluidSynth was configured without -Denable-signalsmith=OFF"
fi
pass "configures every dependency fully disconnected, and FluidSynth without signalsmith"

# --- 2. the bug in #13: a bumped pin under an existing checkout --------
set_pin "$A" SDL_TAG v2
run_deps "$A"
assert_at "$A/Vendor/src/SDL" "$TMP/upstream-sdl" v2 "bumped SDL_TAG left the old checkout"
assert_at "$A/Vendor/src/openal-soft" "$TMP/upstream-openal" v1 "untouched pin re-fetched anyway"
assert_at "$A/Vendor/src/sonivox" "$TMP/upstream-sonivox" v1 "untouched pin re-fetched anyway"
pass "re-fetches when the pin is bumped under an existing checkout"

# --- 3. a matching checkout is reused, not re-cloned -------------------
# A sentinel that only survives if the directory was left alone -- asserting
# the tag alone would pass even if the guard re-cloned on every single run.
touch "$A/Vendor/src/SDL/.sentinel"
run_deps "$A"
[ -f "$A/Vendor/src/SDL/.sentinel" ] || fail "re-cloned a checkout that already matched the pin"
pass "leaves a checkout alone when it already matches the pin"

# --- 4. a pin that moves backward ------------------------------------
# A "fetch something newer" shaped fix would pass case 2 and fail here.
set_pin "$A" SDL_TAG v1
run_deps "$A"
assert_at "$A/Vendor/src/SDL" "$TMP/upstream-sdl" v1 "rolled-back SDL_TAG did not re-fetch"
pass "re-fetches when the pin moves backward too"

# --- 5. a directory that is not a checkout at all ---------------------
# An interrupted clone leaves exactly this behind.
rm -rf "$A/Vendor/src/SDL/.git"
run_deps "$A"
assert_at "$A/Vendor/src/SDL" "$TMP/upstream-sdl" v1 "did not replace a non-checkout directory"
pass "replaces a directory that is not a valid checkout"

# --- 6. a BARE repo at the checkout path ------------------------------
# A bare clone has both HEAD and refs/tags/<pin>, so a commit-only comparison
# accepts it -- while there are no sources on disk to build at all.
rm -rf "$A/Vendor/src/SDL"
git clone -q --bare "file://$TMP/upstream-sdl" "$A/Vendor/src/SDL"
[ "$(git -C "$A/Vendor/src/SDL" rev-parse HEAD)" \
  = "$(git -C "$TMP/upstream-sdl" rev-parse 'v2^{commit}')" ] \
  || fail "fixture bug: the bare clone was expected to sit at v2"
set_pin "$A" SDL_TAG v2
run_deps "$A"
assert_at "$A/Vendor/src/SDL" "$TMP/upstream-sdl" v2 "did not replace a bare repo"
pass "replaces a bare repo whose HEAD happens to match the pin"

# --- 7. an empty directory inside an ENCLOSING repo -------------------
# The real Vendor/src lives inside Waddle's own work tree, so `mkdir
# Vendor/src/SDL` answers --is-inside-work-tree=true and reports the ENCLOSING
# repo's HEAD and tags. With a same-named tag there, a check that omits the
# work-tree-root test reuses an empty directory and builds nothing.
B="$TMP/b"; make_fixture "$B"
git init -q -b main "$B"
echo enclosing > "$B/README"; git -C "$B" add README; git -C "$B" commit -qm enclosing
git -C "$B" tag v1
set_pin "$B" SDL_TAG v1; set_pin "$B" OPENAL_TAG v1; set_pin "$B" SONIVOX_TAG v1
for v in LIBOGG_TAG LIBVORBIS_TAG LIBFLAC_TAG LIBOPUS_TAG LIBSNDFILE_TAG FLUIDSYNTH_TAG; do set_pin "$B" "$v" v1; done
mkdir -p "$B/Vendor/src/SDL"
run_deps "$B"
assert_at "$B/Vendor/src/SDL" "$TMP/upstream-sdl" v1 "reused an empty dir inside the enclosing repo"
pass "replaces an empty directory nested inside an enclosing repo"

# build-deps.sh must refuse a libsndfile whose generated config says the Xiph
# codecs are absent, because such a library would link fine while being unable
# to decode the one format it was added for.
#
# This models the config.h alone -- cmake is stubbed, so nothing is configured,
# built, installed or linked here. Worth being exact: against the real
# libsndfile 1.2.2 a missing codec fails CMake configuration outright, so this
# shape is not currently reachable. The assertion exists because the failure it
# guards would be silent if it ever were.
Z="$TMP/z"; make_fixture "$Z"
set_pin "$Z" SDL_TAG v1; set_pin "$Z" OPENAL_TAG v1; set_pin "$Z" SONIVOX_TAG v1
for v in LIBOGG_TAG LIBVORBIS_TAG LIBFLAC_TAG LIBOPUS_TAG LIBSNDFILE_TAG FLUIDSYNTH_TAG; do set_pin "$Z" "$v" v1; done
if PATH="$Z/bin:$PATH" SNDFILE_XIPH_VALUE=0 "$Z/Scripts/build-deps.sh" >"$TMP/z.log" 2>&1; then
    fail "accepted a libsndfile built without the Xiph codecs"
fi
grep -q "without the Xiph" "$TMP/z.log" \
    || fail "the refusal did not explain the missing codecs: $(tail -3 "$TMP/z.log")"
pass "refuses a libsndfile configured without the Xiph codecs"

# --- 8b. a FluidSynth configured without SF3 is refused (#607) -----------
# Without CMAKE_FIND_PACKAGE_PREFER_CONFIG, FluidSynth's fallback sndfile
# finder cannot see Vorbis when cross-compiling and builds without SF3, green.
Y="$TMP/y"; make_fixture "$Y"
set_pin "$Y" SDL_TAG v1; set_pin "$Y" OPENAL_TAG v1; set_pin "$Y" SONIVOX_TAG v1
for v in LIBOGG_TAG LIBVORBIS_TAG LIBFLAC_TAG LIBOPUS_TAG LIBSNDFILE_TAG FLUIDSYNTH_TAG; do set_pin "$Y" "$v" v1; done
if PATH="$Y/bin:$PATH" FLUID_SF3_VALUE=0 "$Y/Scripts/build-deps.sh" >"$TMP/y.log" 2>&1; then
    fail "accepted a FluidSynth configured without SF3 support"
fi
grep -q "without SF3 support" "$TMP/y.log" \
    || fail "the refusal did not explain the missing SF3 support: $(tail -3 "$TMP/y.log")"
pass "refuses a FluidSynth configured without SF3 support"

# --- 8c. a configure that declares a download is refused ------------------
# CMake 4 does not fail a configure whose FetchContent it skipped under
# FETCHCONTENT_FULLY_DISCONNECTED; it warns and goes on. The build must stop.
X="$TMP/x"; make_fixture "$X"
set_pin "$X" SDL_TAG v1; set_pin "$X" OPENAL_TAG v1; set_pin "$X" SONIVOX_TAG v1
for v in LIBOGG_TAG LIBVORBIS_TAG LIBFLAC_TAG LIBOPUS_TAG LIBSNDFILE_TAG FLUIDSYNTH_TAG; do set_pin "$X" "$v" v1; done
if PATH="$X/bin:$PATH" STUB_FETCH=warn "$X/Scripts/build-deps.sh" >"$TMP/x.log" 2>&1; then
    fail "accepted a configure that declared a FetchContent download"
fi
grep -q "declares a FetchContent download" "$TMP/x.log" \
    || fail "the refusal did not name the skipped download: $(tail -3 "$TMP/x.log")"
pass "refuses a configure whose FetchContent was skipped"

# --- 8d. a configure that did download is refused ---------------------------
rm -rf "$X/Vendor/build"
if PATH="$X/bin:$PATH" STUB_FETCH=deps "$X/Scripts/build-deps.sh" >"$TMP/x.log" 2>&1; then
    fail "accepted a configure that fetched sources into _deps/"
fi
grep -q "configure fetched sources into" "$TMP/x.log" \
    || fail "the refusal did not name the _deps download: $(tail -3 "$TMP/x.log")"
grep -q "rm -rf \"$X/Vendor/build/fluidsynth-" "$TMP/x.log" \
    || fail "the refusal does not say which build directory to delete: $(tail -3 "$TMP/x.log")"
pass "refuses a configure that populated _deps/"

# --- 9. a patch under Scripts/patches/<dep>/ is applied after the checkout --
# Fixes taken from upstream commits no pinnable release contains yet (issue
# #291: SDL's iOS 27 orientation fix). The checkout stays at the pinned
# commit; the patch is a working-tree change on top of it.
P="$TMP/p"; make_fixture "$P"
set_pin "$P" SDL_TAG v1; set_pin "$P" OPENAL_TAG v1; set_pin "$P" SONIVOX_TAG v1
for v in LIBOGG_TAG LIBVORBIS_TAG LIBFLAC_TAG LIBOPUS_TAG LIBSNDFILE_TAG FLUIDSYNTH_TAG; do set_pin "$P" "$v" v1; done
mkdir -p "$P/Scripts/patches/SDL"
cat > "$P/Scripts/patches/SDL/0001-test.patch" <<'PATCH'
A preamble line, as the real patches carry their provenance above the diff.
--- a/f
+++ b/f
@@ -1 +1,2 @@
 one
+patched
PATCH
run_deps "$P"
assert_at "$P/Vendor/src/SDL" "$TMP/upstream-sdl" v1 "patched checkout"
[ "$(cat "$P/Vendor/src/SDL/f")" = "$(printf 'one\npatched')" ] \
    || fail "the SDL patch was not applied: $(cat "$P/Vendor/src/SDL/f")"
grep -q "applying 0001-test.patch" "$TMP/run.log" || fail "applying a patch printed no note"
pass "applies a dependency's patches after its checkout"

# --- 10. a second run over the patched checkout is a no-op -------------
# The checkout is reused (still at the pin), so the patch must be seen as
# already applied rather than applied twice or refused.
run_deps "$P"
[ "$(cat "$P/Vendor/src/SDL/f")" = "$(printf 'one\npatched')" ] \
    || fail "re-running changed a patched checkout: $(cat "$P/Vendor/src/SDL/f")"
pass "leaves an already-patched checkout alone on the next run"

# --- 11. a pin bump that makes a patch stale is a loud stop -------------
# At v2 the file no longer matches the patch's context, so the patch applies
# neither forward nor in reverse. Silently dropping it would ship the bug the
# patch fixes; the build must refuse and name the patch.
set_pin "$P" SDL_TAG v2
if PATH="$P/bin:$PATH" "$P/Scripts/build-deps.sh" > "$TMP/run.log" 2>&1; then
    fail "a patch that no longer applies was ignored"
fi
grep -q "0001-test.patch" "$TMP/run.log" || fail "the refusal did not name the patch: $(tail -3 "$TMP/run.log")"
# The refusal is what a Renovate pull request for a pin shows when it goes
# red, so it must carry the remedy, not only the diagnosis: the exact
# command for the "release already has the fix" case, at the new pin.
grep -qF "git rm Scripts/patches/SDL/0001-test.patch" "$TMP/run.log" \
    || fail "the refusal does not give the command that removes a superseded patch: $(cat "$TMP/run.log")"
grep -qF "Re-base the patch on v2" "$TMP/run.log" \
    || fail "the refusal does not say to re-base on the new pin: $(cat "$TMP/run.log")"
pass "refuses when a patch applies neither forward nor in reverse"

# --- 12. a clone that fails transiently is retried (issue #531) ---------
# A git shim ahead of the real one fails the first SDL clone, as a resolve
# failure on the runner would, after leaving a half-made directory behind.
# Everything else goes to the real git.
REAL_GIT="$(command -v git)"
R="$TMP/r"; make_fixture "$R"
set_pin "$R" SDL_TAG v1; set_pin "$R" OPENAL_TAG v1; set_pin "$R" SONIVOX_TAG v1
for v in LIBOGG_TAG LIBVORBIS_TAG LIBFLAC_TAG LIBOPUS_TAG LIBSNDFILE_TAG FLUIDSYNTH_TAG; do set_pin "$R" "$v" v1; done
cat > "$R/bin/git" <<GITSHIM
#!/bin/bash
if [ "\$1" = clone ] && [[ "\$*" == *upstream-sdl* ]]; then
    echo x >> "$TMP/sdl-clone-attempts"
    echo "\${GIT_HTTP_LOW_SPEED_LIMIT:-unset} \${GIT_HTTP_LOW_SPEED_TIME:-unset}" > "$TMP/sdl-clone-stall-guard"
    if [ "\$(wc -l < "$TMP/sdl-clone-attempts")" -le "\${FAIL_SDL_CLONES:-0}" ]; then
        mkdir -p "\${!#}/half-made"
        echo "fatal: unable to access 'https://github.com/libsdl-org/SDL.git/': Could not resolve host: github.com" >&2
        exit 128
    fi
fi
exec "$REAL_GIT" "\$@"
GITSHIM
chmod +x "$R/bin/git"
: > "$TMP/sdl-clone-attempts"
FAIL_SDL_CLONES=1 run_deps "$R"
[ "$(wc -l < "$TMP/sdl-clone-attempts")" -eq 2 ] \
    || fail "expected 2 SDL clone attempts, saw $(wc -l < "$TMP/sdl-clone-attempts")"
assert_at "$R/Vendor/src/SDL" "$TMP/upstream-sdl" v1 "retried SDL clone"
[ ! -e "$R/Vendor/src/SDL/half-made" ] || fail "the retry cloned over what the failed attempt left"
grep -q "attempt 1 of 3" "$TMP/run.log" || fail "a retried clone printed no note: $(cat "$TMP/run.log")"
# The stall guard has to reach git itself: a file:// clone cannot stall, so
# this asserts what git was handed rather than a stall.
[ "$(cat "$TMP/sdl-clone-stall-guard")" = "1000 30" ] \
    || fail "git clone ran without the stall guard: $(cat "$TMP/sdl-clone-stall-guard")"
pass "retries a clone that failed transiently, from a clean directory, with a stall guard"

# --- 13. a clone that keeps failing stops after 3 attempts --------------
rm -rf "$R/Vendor/src/SDL"
: > "$TMP/sdl-clone-attempts"
if FAIL_SDL_CLONES=99 PATH="$R/bin:$PATH" "$R/Scripts/build-deps.sh" > "$TMP/run.log" 2>&1; then
    fail "build-deps.sh succeeded although every SDL clone failed"
fi
[ "$(wc -l < "$TMP/sdl-clone-attempts")" -eq 3 ] \
    || fail "expected exactly 3 SDL clone attempts, saw $(wc -l < "$TMP/sdl-clone-attempts")"
grep -q "Could not resolve host" "$TMP/run.log" || fail "git's own error was not shown: $(cat "$TMP/run.log")"
grep -q "SDL: clone of v1 from .* failed 3 times" "$TMP/run.log" \
    || fail "the final refusal does not say the clone failed 3 times: $(tail -3 "$TMP/run.log")"
[ ! -e "$R/Vendor/src/SDL" ] || fail "a failed clone left Vendor/src/SDL behind"
pass "gives up after 3 failed clone attempts with git's error"

# --- 14. a submodule fetch that fails transiently is retried (#607) -----
# FluidSynth's submodules are a second network fetch on a cold runner, so
# they get the clone's retry. The shim fails the first submodule update after
# leaving nothing usable behind.
rm -rf "$R/Vendor/src/fluidsynth"
cat > "$R/bin/git" <<GITSHIM
#!/bin/bash
if [[ " \$* " == *" submodule update "* ]]; then
    echo x >> "$TMP/sub-attempts"
    if [ "\$(wc -l < "$TMP/sub-attempts")" -le "\${FAIL_SUBMODULES:-0}" ]; then
        echo "fatal: unable to access 'https://github.com/kthohr/gcem.git/': Could not resolve host: github.com" >&2
        exit 128
    fi
fi
exec "$REAL_GIT" "\$@"
GITSHIM
chmod +x "$R/bin/git"
: > "$TMP/sub-attempts"
FAIL_SUBMODULES=1 run_deps "$R"
[ "$(wc -l < "$TMP/sub-attempts")" -eq 2 ] \
    || fail "expected 2 submodule fetch attempts, saw $(wc -l < "$TMP/sub-attempts")"
[ "$(cat "$R/Vendor/src/fluidsynth/gcem/s" 2>/dev/null)" = gcem ] \
    || fail "the retried submodule fetch left gcem empty"
grep -q "submodule fetch failed (attempt 1 of 3)" "$TMP/run.log" \
    || fail "a retried submodule fetch printed no note: $(cat "$TMP/run.log")"
pass "retries a FluidSynth submodule fetch that failed transiently"

# --- 15. a submodule fetch that keeps failing stops the build ---------------
rm -rf "$R/Vendor/src/fluidsynth"
: > "$TMP/sub-attempts"
if FAIL_SUBMODULES=99 PATH="$R/bin:$PATH" "$R/Scripts/build-deps.sh" > "$TMP/run.log" 2>&1; then
    fail "build-deps.sh succeeded although every submodule fetch failed"
fi
[ "$(wc -l < "$TMP/sub-attempts")" -eq 3 ] \
    || fail "expected exactly 3 submodule fetch attempts, saw $(wc -l < "$TMP/sub-attempts")"
grep -q "submodule fetch of gcem failed 3 times" "$TMP/run.log" \
    || fail "the final refusal does not name the submodules: $(tail -3 "$TMP/run.log")"
pass "gives up after 3 failed submodule fetches"

echo "all build-deps checkout-guard tests passed"
