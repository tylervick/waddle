#!/bin/bash
# Tests for Scripts/check-bundled-notices.sh.
#
# Fully HERMETIC except the last case: each case builds a throwaway checkout
# (sources, a Vendor/build tree, a manifest and a notices file) and puts a
# stub `ninja` on a controlled PATH that answers from files in that tree.
# Nothing here reads this machine's real build trees. The last case runs the
# real manifest against the real notices file, with no build tree, so a pull
# request that breaks the pair fails here even where the engine is not built.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# The stub answers `ninja -C <dir> -t targets all`, `ninja -C <dir> -t
# inputs <lib>` and, run from inside a tree, `ninja -t deps <obj>...`, from
# targets.txt, inputs-<lib basename>.txt and deps-<obj basename>.txt.
# STUB_NINJA_FAIL=targets makes the first of those fail.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/ninja" <<'STUB'
#!/bin/bash
dir=.
if [ "$1" = "-C" ]; then dir="$2"; shift 2; fi
if [ "$1" = "-t" ] && [ "$2" = "targets" ] && [ "$3" = "all" ]; then
    if [ "${STUB_NINJA_FAIL:-}" = "targets" ]; then echo "ninja: error: loading 'build.ninja'" >&2; exit 1; fi
    cat "$dir/targets.txt"; exit 0
fi
if [ "$1" = "-t" ] && [ "$2" = "inputs" ] && [ $# -eq 3 ]; then
    cat "$dir/inputs-${3##*/}.txt"; exit 0
fi
if [ "$1" = "-t" ] && [ "$2" = "deps" ]; then
    shift 2
    for o in "$@"; do
        echo "$o: #deps 2, deps mtime 1 (VALID)"
        sed 's/^/    /' "$dir/deps-${o##*/}.txt"
        echo
    done
    exit 0
fi
echo "stub ninja: unhandled args: $*" >&2
exit 64
STUB
chmod +x "$TMP/bin/ninja"

TAB="$(printf '\t')"

# A checkout whose engine compiles woof's x.c and the foo library's foo.c,
# which includes a header from a nested third-party directory, nested/, that
# carries its own licence file. Everything is covered.
make_tree() { # dir
    local t="$1"
    mkdir -p "$t/Scripts" "$t/App/Resources/Licenses" "$t/Engine/woof/src" \
        "$t/Vendor/src/foo/nested" "$t/Vendor/build/woof-iphoneos/src" \
        "$t/Vendor/build/foo-iphoneos"
    cat > "$t/Scripts/build-engine.sh" <<'EOF'
libtool -static -o out.a \
    "$OUT/$platform/lib/libfoo.a"
EOF
    cat > "$t/Engine/woof/src/x.c" <<'EOF'
//  Copyright (C) 1999 by
//  id Software, Lee Killough
//  Copyright(C) 2020 Fabian Greffrath
int x;
EOF
    printf 'GPL\n' > "$t/Engine/woof/COPYING"
    printf 'MIT\n' > "$t/Vendor/src/foo/LICENSE"
    printf '/* Copyright (c) 2020 Foo Authors */\n#include "nested/bar.h"\n' > "$t/Vendor/src/foo/foo.c"
    printf 'BSD\n' > "$t/Vendor/src/foo/nested/LICENSE"
    printf '/* Copyright 2001 Bar Person */\n' > "$t/Vendor/src/foo/nested/bar.h"
    # A binary input, as woof.pk3's lumps and OpenAL Soft's HRTF data are.
    printf '\377\376\375Copyright\0\377 1999 (c)\n' > "$t/Vendor/src/foo/data.bin"

    local w="$t/Vendor/build/woof-iphoneos"
    : > "$w/build.ninja"
    : > "$w/src/libwoof.a"
    printf 'src/libwoof.a: C_STATIC_LIBRARY_LINKER__woof_Release\nlibwoof.a: phony\nsrc/libsetup.a: C_STATIC_LIBRARY_LINKER__setup_Release\n' > "$w/targets.txt"
    printf 'src/CMakeFiles/woof.dir/x.c.o\n' > "$w/inputs-libwoof.a.txt"
    printf '/SDK/usr/include/stdio.h\n%s/Engine/woof/src/x.c\n%s/Vendor/build/woof-iphoneos/config.h\n' "$t" "$t" > "$w/deps-x.c.o.txt"

    local f="$t/Vendor/build/foo-iphoneos"
    : > "$f/build.ninja"
    printf 'libfoo.a: C_STATIC_LIBRARY_LINKER__foo_Release\nlibfootool.a: C_STATIC_LIBRARY_LINKER__tool_Release\n' > "$f/targets.txt"
    printf "CMakeFiles/foo.dir/foo.c.o\n'%s/Vendor/src/foo/data.bin'\n%s/Vendor/src/foo/.git/index\n" "$t" "$t" > "$f/inputs-libfoo.a.txt"
    printf '%s/Vendor/src/foo/foo.c\n%s/Vendor/src/foo/nested/bar.h\n' "$t" "$t" > "$f/deps-foo.c.o.txt"

    cat > "$t/App/Resources/Licenses/BUNDLED-COMPONENTS.txt" <<'EOF'
Intro.

== Bar ==
Bar's notice.
----
Copyright 2001 Bar Person
EOF
    printf 'MIT\n' > "$t/App/Resources/Licenses/FOO-MIT.txt"
    printf 'GPL\n' > "$t/App/Resources/Licenses/APP-LICENSE-GPL3.txt"
    {
        echo "# comment"
        echo
        echo "path${TAB}Engine/woof/${TAB}file:APP-LICENSE-GPL3"
        echo "path${TAB}Vendor/src/foo/${TAB}file:FOO-MIT"
        echo "path${TAB}Vendor/src/foo/nested/${TAB}file:FOO-MIT,section:Bar"
        echo "holder${TAB}Engine/woof/${TAB}Lee Killough"
        echo "holder${TAB}Engine/woof/${TAB}Fabian Greffrath"
        echo "holder${TAB}Vendor/src/foo/${TAB}Foo Authors"
        echo "holder${TAB}Vendor/src/foo/nested/${TAB}Bar Person"
    } > "$t/Scripts/bundled-notices.tsv"
}

check() { # tree [args...]
    local t="$1"; shift
    env PATH="$TMP/bin:/usr/bin:/bin" BUNDLED_NOTICES_TREE="$t" \
        "$ROOT/Scripts/check-bundled-notices.sh" "$@"
}

# 1. Everything compiled is covered -> exit 0. The SDK header, the generated
#    config.h in the build tree, the git index and libsetup.a (in the woof
#    tree's targets but never built) are not counted; the binary input is
#    read without aborting the scan; libfootool.a, which build-engine.sh does
#    not merge, is not read at all (the stub has no inputs file for it).
make_tree "$TMP/c1"
out="$(check "$TMP/c1" 2>&1)" || fail "refused a fully covered tree: $out"
echo "$out" | grep -q '^ok - 4 files compiled into 2 libraries' || fail "wrong summary: $out"
pass "a fully covered tree passes, counting only the shipped libraries' own sources"

# 2. No build tree: the manifest half still runs and a skip is printed; with
#    --require-build the same tree fails.
make_tree "$TMP/c2"
rm -rf "$TMP/c2/Vendor/build"
out="$(check "$TMP/c2" 2>&1)" || fail "no build tree should skip, not fail: $out"
echo "$out" | grep -q '^skip - no iphoneos build tree' || fail "no skip line: $out"
if out="$(check "$TMP/c2" --require-build 2>&1)"; then fail "--require-build passed with no build tree"; fi
echo "$out" | grep -q 'require-build, but there is no iphoneos build tree' || fail "wrong message: $out"
pass "no build tree skips the build half, and --require-build refuses it"

# 3. The issue's own proof: a section the manifest names is deleted from the
#    notices file -> fails, naming it. Also with no build tree, so the
#    helper job (which never builds the engine) catches it.
make_tree "$TMP/c3"
rm -rf "$TMP/c3/Vendor/build"
printf 'Intro.\n' > "$TMP/c3/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
if out="$(check "$TMP/c3" 2>&1)"; then fail "passed with a named section missing"; fi
echo "$out" | grep -q 'names section "Bar", which BUNDLED-COMPONENTS.txt does not have' || fail "did not name the section: $out"
pass "a deleted notice section fails, by name"

# 4. A section no row names: a notice nobody can trace to code.
make_tree "$TMP/c4"
printf '\n== Orphan ==\ntext\n' >> "$TMP/c4/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
if out="$(check "$TMP/c4" 2>&1)"; then fail "passed with an orphan section"; fi
echo "$out" | grep -q 'section "Orphan" is not named by any row' || fail "did not name the orphan: $out"
pass "a section no manifest row names fails"

# 5. A licence file the manifest names but the bundle lacks.
make_tree "$TMP/c5"
rm "$TMP/c5/App/Resources/Licenses/FOO-MIT.txt"
if out="$(check "$TMP/c5" 2>&1)"; then fail "passed with a missing licence file"; fi
echo "$out" | grep -q 'names licence file FOO-MIT, which App/Resources/Licenses does not have' || fail "wrong message: $out"
pass "a named licence file that is not in the bundle fails"

# 6. Malformed rows: `none` without a reason, an unknown cover, a duplicate.
make_tree "$TMP/c6"
{
    echo "path${TAB}Vendor/src/zzz/${TAB}none"
    echo "path${TAB}Vendor/src/yyy/${TAB}licence:FOO"
    echo "path${TAB}Vendor/src/foo/${TAB}file:FOO-MIT"
} >> "$TMP/c6/Scripts/bundled-notices.tsv"
if out="$(check "$TMP/c6" 2>&1)"; then fail "passed with malformed rows"; fi
echo "$out" | grep -q 'none needs a reason' || fail "none without a reason not caught: $out"
echo "$out" | grep -q 'unknown cover "licence:FOO"' || fail "unknown cover not caught: $out"
echo "$out" | grep -q 'path Vendor/src/foo/ is listed twice' || fail "duplicate not caught: $out"
pass "malformed manifest rows fail, each by line"

# 7. A compiled file no row covers -- the shape of a newly vendored library
#    in a directory nothing mentions.
make_tree "$TMP/c7"
mkdir -p "$TMP/c7/Vendor/src/new"
printf 'int y;\n' > "$TMP/c7/Vendor/src/new/y.c"
printf '%s/Vendor/src/new/y.c\n' "$TMP/c7" >> "$TMP/c7/Vendor/build/foo-iphoneos/deps-foo.c.o.txt"
if out="$(check "$TMP/c7" 2>&1)"; then fail "passed with an uncovered compiled file"; fi
echo "$out" | grep -q 'Vendor/src/new/y.c is compiled into the engine but no row' || fail "did not name the file: $out"
pass "a compiled file outside every row fails, by name"

# 8. A directory with its own licence file and no row of its own: the parent
#    row would otherwise swallow it silently.
make_tree "$TMP/c8"
grep -v "nested/${TAB}file" "$TMP/c8/Scripts/bundled-notices.tsv" > "$TMP/c8/m" && mv "$TMP/c8/m" "$TMP/c8/Scripts/bundled-notices.tsv"
printf 'Intro.\n' > "$TMP/c8/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
if out="$(check "$TMP/c8" 2>&1)"; then fail "passed with a licensed directory lacking a row"; fi
echo "$out" | grep -q 'Vendor/src/foo/nested/ carries its own licence file (LICENSE) but has no row' || fail "did not name the directory: $out"
pass "a nested directory with its own licence file needs its own row"

# 9. A copyright holder no row knows -- third-party code inside a directory
#    that is already listed, the shape the issue's audit missed in Woof's src.
make_tree "$TMP/c9"
printf '// Copyright (c) 2023 Someone Else\n// MIT licence\n' > "$TMP/c9/Engine/woof/src/x.c"
if out="$(check "$TMP/c9" 2>&1)"; then fail "passed with an unknown copyright holder"; fi
echo "$out" | grep -q 'Engine/woof/src/x.c: copyright line matches no holder row: Copyright (c) 2023 Someone Else' || fail "did not name the line: $out"
pass "an unknown copyright holder fails, naming the file and line"

# 10. A "Copyright (C) 1999 by" line is judged together with the next line,
#     where the names are: an unknown name there fails.
make_tree "$TMP/c10"
printf '//  Copyright (C) 1999 by\n//  Mystery Corp\n' > "$TMP/c10/Engine/woof/src/x.c"
if out="$(check "$TMP/c10" 2>&1)"; then fail "passed with an unknown holder on a continuation line"; fi
echo "$out" | grep -q 'Copyright (C) 1999 by //  Mystery Corp' || fail "did not join the continuation: $out"
pass "a holder on the line after \"by\" is checked"

# 11. A build tree that exists but cannot be read fails closed.
make_tree "$TMP/c11"
if out="$(env STUB_NINJA_FAIL=targets PATH="$TMP/bin:/usr/bin:/bin" BUNDLED_NOTICES_TREE="$TMP/c11" \
        "$ROOT/Scripts/check-bundled-notices.sh" 2>&1)"; then
    fail "passed when ninja could not read the build trees"
fi
echo "$out" | grep -q 'ninja could not list the targets of' || fail "wrong message: $out"
if out="$(env PATH=/usr/bin:/bin BUNDLED_NOTICES_TREE="$TMP/c11" "$ROOT/Scripts/check-bundled-notices.sh" 2>&1)"; then
    fail "passed with build trees present and no ninja"
fi
echo "$out" | grep -q 'ninja is not on PATH' || fail "wrong message without ninja: $out"
pass "an unreadable build tree fails closed"

# 12. A library build-engine.sh merges that no tree here produced (CI
#     restores SDL and friends from cache without their trees): skipped by
#     name by default, a failure under --require-build.
make_tree "$TMP/c12"
rm -rf "$TMP/c12/Vendor/build/foo-iphoneos"
grep -v "foo/" "$TMP/c12/Scripts/bundled-notices.tsv" > "$TMP/c12/m" && mv "$TMP/c12/m" "$TMP/c12/Scripts/bundled-notices.tsv"
printf 'Intro.\n' > "$TMP/c12/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
out="$(check "$TMP/c12" 2>&1)" || fail "a missing deps tree should skip, not fail: $out"
echo "$out" | grep -q '^skip - no build tree here produced libfoo.a' || fail "no skip for libfoo.a: $out"
if out="$(check "$TMP/c12" --require-build 2>&1)"; then fail "--require-build passed with libfoo.a unbuilt"; fi
echo "$out" | grep -q 'merges libfoo.a, but no build tree' || fail "wrong message: $out"
pass "an unbuilt shipped library is a named skip, or a failure under --require-build"

# 13. LIVE: the real manifest against the real notices file and licence
#     files, without a build tree. Copies only those, so a build tree on this
#     machine does not leak in and the case behaves the same in CI.
mkdir -p "$TMP/live/Scripts" "$TMP/live/App/Resources"
cp "$ROOT/Scripts/bundled-notices.tsv" "$ROOT/Scripts/build-engine.sh" "$TMP/live/Scripts/"
cp -R "$ROOT/App/Resources/Licenses" "$TMP/live/App/Resources/"
out="$(check "$TMP/live" 2>&1)" || fail "the real manifest and notices file disagree: $out"
echo "$out" | grep -q '^skip - no iphoneos build tree' || fail "live case did not skip the build half: $out"
pass "the real manifest names exactly the real notices file's sections and existing licence files"

echo "All check-bundled-notices tests passed."
