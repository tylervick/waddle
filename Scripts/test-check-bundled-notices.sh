#!/bin/bash
# Tests for Scripts/check-bundled-notices.sh.
#
# Fully HERMETIC except the last case: each case builds a throwaway checkout
# (sources, a Vendor/build tree, a woof.pk3, Woof's README Legalese, a
# manifest and a notices file) and puts a stub `ninja` on a controlled PATH
# that answers from files in that tree. Nothing here reads this machine's
# real build trees. The last case runs the real manifest against the real
# notices file and the real woof.pk3 assets, with no build tree, so a pull
# request that breaks them fails here even where the engine is not built.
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

# Rebuilds a tree's woof.pk3 from the files named, relative to
# Engine/woof/base, the way Woof's base/CMakeLists.txt packs it.
make_pk3() { # tree entry...
    local t="$1"; shift
    rm -f "$t/App/Resources/woof.pk3"
    (cd "$t/Engine/woof/base" && /usr/bin/zip -q "$t/App/Resources/woof.pk3" "$@")
}

# A checkout whose engine compiles woof's x.c and the foo library's foo.c,
# which includes a header from a nested third-party directory, nested/, that
# carries its own licence file; and whose woof.pk3 carries a GPL lump and a
# CC BY sprite that Woof's README credits. Everything is covered.
make_tree() { # dir
    local t="$1"
    mkdir -p "$t/Scripts" "$t/App/Resources/Licenses" "$t/Engine/woof/src" \
        "$t/Engine/woof/base/all-all" "$t/Vendor/src/foo/nested" \
        "$t/Vendor/build/woof-iphoneos/src" "$t/Vendor/build/foo-iphoneos"
    cat > "$t/Scripts/build-engine.sh" <<'EOF'
libtool -static -o out.a \
    "$OUT/$platform/lib/libfoo.a"
EOF
    cat > "$t/Engine/woof/src/x.c" <<'EOF'
//  Copyright (C) 1999 by
//  id Software, Lee Killough
//  Copyright(C) 2020 Fabian Greffrath
//  This program is free software; you can redistribute it under the terms
//  of the GNU General Public License.
static const unsigned t[] = { 0x4669BE79, 0xCC0C7795 };
EOF
    printf 'GPL\n' > "$t/Engine/woof/COPYING"
    cat > "$t/Engine/woof/README.md" <<'EOF'
# Woof!

# Legalese

Files: `*`
Copyright:
 © 1993-1996 Id Software, Inc.
License: [GPL-2.0+](https://www.gnu.org/licenses/old-licenses/gpl-2.0.html)

Files: `base/all-all/art*`
Copyright:
 © 2026 Some Artist.
License: [CC-BY-3.0](https://creativecommons.org/licenses/by/3.0/)
EOF
    printf 'DEFINE ACTOR\n' > "$t/Engine/woof/base/all-all/plain.txt"
    printf '\211PNG\r\n\032\n\0\0\0\rIHDR' > "$t/Engine/woof/base/all-all/art1.png"
    make_pk3 "$t" all-all/plain.txt all-all/art1.png

    printf 'MIT\n' > "$t/Vendor/src/foo/LICENSE"
    cat > "$t/Vendor/src/foo/foo.c" <<'EOF'
/* Copyright (c) 2020 Foo Authors
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files, under the GNU Lesser
 * General Public License for more details -- a wrapped phrase, not the GPL.
 */
#include "nested/bar.h"
EOF
    printf 'BSD\n' > "$t/Vendor/src/foo/nested/LICENSE"
    printf '/* Copyright 2001 Bar Person\n * Redistribution and use in source and binary forms, with or without */\n' > "$t/Vendor/src/foo/nested/bar.h"
    # A binary input, as OpenAL Soft's HRTF data is.
    printf '\377\376\375Copyright\0\377 1999 (c)\n' > "$t/Vendor/src/foo/data.bin"

    local w="$t/Vendor/build/woof-iphoneos"
    printf 'build src/CMakeFiles/woof.dir/x.c.o: C_COMPILER__woof_Release /src/x.c\n  DEFINES = -DRANGECHECK -DWOOF_IOS\n  FLAGS = -O2\n\n' > "$w/build.ninja"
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

== Art ==
Art by Some Artist, CC BY 3.0.
EOF
    printf 'MIT\n' > "$t/App/Resources/Licenses/FOO-MIT.txt"
    printf 'GPL\n' > "$t/App/Resources/Licenses/APP-LICENSE-GPL3.txt"
    {
        echo "# comment"
        echo
        echo "cover${TAB}file:APP-LICENSE-GPL3${TAB}gpl"
        echo "cover${TAB}file:FOO-MIT${TAB}mit"
        echo "cover${TAB}section:Bar${TAB}bsd"
        echo "cover${TAB}section:Art${TAB}cc-by"
        echo "path${TAB}Engine/woof/${TAB}file:APP-LICENSE-GPL3"
        echo "path${TAB}Engine/woof/base/all-all/art*${TAB}section:Art${TAB}Some Artist's sprites"
        echo "path${TAB}Vendor/src/foo/${TAB}file:FOO-MIT,none:lgpl${TAB}the wrapped phrase in foo.c"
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

# Drops the manifest lines matching a fixed string.
drop_rows() { # tree text
    grep -vF "$2" "$1/Scripts/bundled-notices.tsv" > "$1/m" || true
    mv "$1/m" "$1/Scripts/bundled-notices.tsv"
}

# 1. Everything shipped is covered -> exit 0. The SDK header, the generated
#    config.h in the build tree, the git index and libsetup.a (in the woof
#    tree's targets but never built) are not counted; the binary inputs are
#    read without aborting the scan; libfootool.a, which build-engine.sh does
#    not merge, is not read at all (the stub has no inputs file for it). The
#    hex constant 0xCC0C... is not read as CC0, and the wrapped "GNU Lesser /
#    General Public License" in foo.c is not read as the GPL.
make_tree "$TMP/c1"
out="$(check "$TMP/c1" 2>&1)" || fail "refused a fully covered tree: $out"
echo "$out" | grep -q '^ok - 6 shipped files (2 from woof.pk3, the rest compiled into 2 libraries)' || fail "wrong summary: $out"
pass "a fully covered tree passes, counting the pk3's entries and only the shipped libraries' sources"

# 2. No build tree: the manifest half and woof.pk3's assets still run and a
#    skip is printed for the compiled half; with --require-build the same
#    tree fails.
make_tree "$TMP/c2"
rm -rf "$TMP/c2/Vendor/build"
out="$(check "$TMP/c2" 2>&1)" || fail "no build tree should skip, not fail: $out"
echo "$out" | grep -q '^skip - no iphoneos build tree' || fail "no skip line: $out"
echo "$out" | grep -q '^ok - 2 shipped files (2 from woof.pk3' || fail "the pk3 half did not run: $out"
if out="$(check "$TMP/c2" --require-build 2>&1)"; then fail "--require-build passed with no build tree"; fi
echo "$out" | grep -q 'require-build: no iphoneos build tree' || fail "wrong message: $out"
pass "no build tree skips the compiled half only, and --require-build refuses it"

# 3. The issue's own proof: a section the manifest names is deleted from the
#    notices file -> fails, naming it. Also with no build tree, so the
#    helper job (which never builds the engine) catches it.
make_tree "$TMP/c3"
rm -rf "$TMP/c3/Vendor/build"
printf 'Intro.\n\n== Art ==\nx\n' > "$TMP/c3/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
if out="$(check "$TMP/c3" 2>&1)"; then fail "passed with a named section missing"; fi
echo "$out" | grep -q 'names section "Bar", which BUNDLED-COMPONENTS.txt does not have' || fail "did not name the section: $out"
pass "a deleted notice section fails, by name"

# 4. A section no row names: a notice nobody can trace to what ships.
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

# 6. Malformed rows: `none:` without a reason, an unknown cover, a
#    duplicate, an unknown family, a cover nobody declared.
make_tree "$TMP/c6"
{
    echo "path${TAB}Vendor/src/zzz/${TAB}none:pd"
    echo "path${TAB}Vendor/src/yyy/${TAB}licence:FOO"
    echo "path${TAB}Vendor/src/foo/${TAB}file:FOO-MIT"
    echo "path${TAB}Vendor/src/www/${TAB}none:beerware${TAB}a reason"
    echo "path${TAB}Vendor/src/vvv/${TAB}section:Bar,file:UNDECLARED"
} >> "$TMP/c6/Scripts/bundled-notices.tsv"
if out="$(check "$TMP/c6" 2>&1)"; then fail "passed with malformed rows"; fi
echo "$out" | grep -q 'none:pd needs a reason' || fail "none without a reason not caught: $out"
echo "$out" | grep -q 'unknown cover "licence:FOO"' || fail "unknown cover not caught: $out"
echo "$out" | grep -q 'path Vendor/src/foo/ is listed twice' || fail "duplicate not caught: $out"
echo "$out" | grep -q 'unknown licence family in "none:beerware"' || fail "unknown family not caught: $out"
echo "$out" | grep -q 'uses cover file:UNDECLARED, but no cover row' || fail "undeclared cover not caught: $out"
pass "malformed manifest rows fail, each by line"

# 7. A compiled file no row covers -- the shape of a newly vendored library
#    in a directory nothing mentions.
make_tree "$TMP/c7"
mkdir -p "$TMP/c7/Vendor/src/new"
printf 'int y;\n' > "$TMP/c7/Vendor/src/new/y.c"
printf '%s/Vendor/src/new/y.c\n' "$TMP/c7" >> "$TMP/c7/Vendor/build/foo-iphoneos/deps-foo.c.o.txt"
if out="$(check "$TMP/c7" 2>&1)"; then fail "passed with an uncovered compiled file"; fi
echo "$out" | grep -q 'Vendor/src/new/y.c ships in the app but no row' || fail "did not name the file: $out"
pass "a compiled file outside every row fails, by name"

# 8. A directory with its own licence file and no row of its own: the parent
#    row would otherwise swallow it silently. Also for a licence file named
#    like OpenAL Soft's BSD-3Clause, which the first glob missed.
make_tree "$TMP/c8"
drop_rows "$TMP/c8" "nested/${TAB}file"
printf 'Intro.\n\n== Art ==\nx\n' > "$TMP/c8/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
if out="$(check "$TMP/c8" 2>&1)"; then fail "passed with a licensed directory lacking a row"; fi
echo "$out" | grep -q 'Vendor/src/foo/nested/ carries its own licence file (LICENSE) but has no row' || fail "did not name the directory: $out"
make_tree "$TMP/c8b"
mv "$TMP/c8b/Vendor/src/foo/nested/LICENSE" "$TMP/c8b/Vendor/src/foo/nested/BSD-3Clause"
drop_rows "$TMP/c8b" "nested/${TAB}file"
printf 'Intro.\n\n== Art ==\nx\n' > "$TMP/c8b/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
if out="$(check "$TMP/c8b" 2>&1)"; then fail "passed with a BSD-3Clause directory lacking a row"; fi
echo "$out" | grep -q 'nested/ carries its own licence file (BSD-3Clause)' || fail "BSD-3Clause not recognised: $out"
pass "a nested directory with its own licence file needs its own row"

# 9. A copyright holder no row knows -- third-party code inside a directory
#    that is already listed -- found anywhere in the file, not only near the
#    top: OpenAL Soft's alu.cpp had its notice at line 723.
make_tree "$TMP/c9"
{ cat "$TMP/c9/Engine/woof/src/x.c"; for i in $(seq 1 100); do echo "int pad$i;"; done
  echo "// Copyright (c) 2023 Someone Else"; } > "$TMP/c9/x" && mv "$TMP/c9/x" "$TMP/c9/Engine/woof/src/x.c"
if out="$(check "$TMP/c9" 2>&1)"; then fail "passed with an unknown copyright holder at line 107"; fi
echo "$out" | grep -q 'Engine/woof/src/x.c: copyright line matches no holder row: Copyright (c) 2023 Someone Else' || fail "did not name the line: $out"
pass "an unknown copyright holder fails anywhere in the file, naming the file and line"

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
drop_rows "$TMP/c12" "foo/"
printf 'Intro.\n\n== Art ==\nx\n' > "$TMP/c12/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
out="$(check "$TMP/c12" 2>&1)" || fail "a missing deps tree should skip, not fail: $out"
echo "$out" | grep -q '^skip - no build tree here produced libfoo.a' || fail "no skip for libfoo.a: $out"
if out="$(check "$TMP/c12" --require-build 2>&1)"; then fail "--require-build passed with libfoo.a unbuilt"; fi
echo "$out" | grep -q 'require-build: no build tree here produced libfoo.a' || fail "wrong message: $out"
pass "an unbuilt shipped library is a named skip, or a failure under --require-build"

# 13. Review finding 1's shape: a woof.pk3 asset that Woof's README credits
#     under CC BY, filed by a blanket GPL row. Fails with no build tree at
#     all, which is CI's usual case.
make_tree "$TMP/c13"
rm -rf "$TMP/c13/Vendor/build"
drop_rows "$TMP/c13" "art*"
printf 'Intro.\n\n== Bar ==\nx\n' > "$TMP/c13/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
drop_rows "$TMP/c13" "section:Art"
if out="$(check "$TMP/c13" 2>&1)"; then fail "passed with a CC BY asset under the GPL row"; fi
echo "$out" | grep -q 'Engine/woof/base/all-all/art1.png carries cc-by (from its Woof README), but its row Engine/woof/ provides only gpl' || fail "wrong message: $out"
pass "a pk3 asset Woof's README credits under another licence cannot hide under the GPL row"

# 14. Review finding 2's shape, and the no-blanket rule: a file whose own
#     text is under another licence than its directory's row (alu.cpp's
#     BSD-3-Clause block inside LGPL OpenAL Soft) fails until it has a row
#     of its own.
make_tree "$TMP/c14"
printf '/* Copyright (c) 2020 Foo Authors\n * Redistribution and use in source and binary forms, with or without */\n' > "$TMP/c14/Vendor/src/foo/foo.c"
if out="$(check "$TMP/c14" 2>&1)"; then fail "passed with a BSD file under an MIT-only row"; fi
echo "$out" | grep -q 'Vendor/src/foo/foo.c carries bsd (from its licence text), but its row Vendor/src/foo/ provides only mit,lgpl' || fail "wrong message: $out"
echo "path${TAB}Vendor/src/foo/foo.c${TAB}file:FOO-MIT,section:Bar" >> "$TMP/c14/Scripts/bundled-notices.tsv"
out="$(check "$TMP/c14" 2>&1)" || fail "a row of its own should fix it: $out"
# 14b. alu.cpp's exact shape: the licence is only named, not quoted, under
#      holders the manifest already knows.
make_tree "$TMP/c14b"
printf '/* Copyright (c) 2020 Foo Authors\n * Adapted from elsewhere, provided under the BSD 3-Clause license.\n */\n' > "$TMP/c14b/Vendor/src/foo/foo.c"
if out="$(check "$TMP/c14b" 2>&1)"; then fail "passed with a licence named but not quoted"; fi
echo "$out" | grep -q 'foo.c carries bsd (from its licence text)' || fail "a named licence was not read: $out"
pass "one row cannot blanket files under different licences; the odd file needs its own"

# 15. A woof.pk3 entry with no source under Engine/woof/base cannot be
#     classified, and fails.
make_tree "$TMP/c15"
mkdir -p "$TMP/c15/x/all-all"
printf 'x' > "$TMP/c15/x/all-all/ghost.lmp"
(cd "$TMP/c15/x" && /usr/bin/zip -q "$TMP/c15/App/Resources/woof.pk3" all-all/ghost.lmp)
if out="$(check "$TMP/c15" 2>&1)"; then fail "passed with a pk3 entry that has no source"; fi
echo "$out" | grep -q 'woof.pk3 entry all-all/ghost.lmp has no source file' || fail "wrong message: $out"
pass "a pk3 entry with no source file fails"

# 16. A licence Woof's README names that the check cannot map fails, rather
#     than reading as nothing.
make_tree "$TMP/c16"
printf '\nFiles: `base/all-all/plain*`  \nLicense: [WTFPL](http://www.wtfpl.net/)\n' >> "$TMP/c16/Engine/woof/README.md"
if out="$(check "$TMP/c16" 2>&1)"; then fail "passed with an unmapped Legalese licence"; fi
echo "$out" | grep -q 'Legalese names licence "WTFPL", which this check does not map' || fail "wrong message: $out"
pass "an unmapped licence in Woof's README fails"

# 18. Code a Waddle patch compiles out stays out of the verdict: upstream's
#     branch under `#else` of `#ifdef WOOF_IOS` (and inside `#ifndef
#     WOOF_IOS`) is not read in Engine/woof/src -- the M_strcasestr shape.
#     Drop the guard and the snippet counts again.
make_tree "$TMP/c18"
cat >> "$TMP/c18/Engine/woof/src/x.c" <<'EOF'
#ifdef WOOF_IOS
int replacement(void) { return 0; }
#else
// Source - https://stackoverflow.com/questions/1/x
// Retrieved 2026-01-03, License - CC BY-SA 3.0
int upstream(void) { return 1; }
#endif
#ifndef WOOF_IOS
// Copyright (c) 2001 Somebody Unknown
#endif
EOF
out="$(check "$TMP/c18" 2>&1)" || fail "compiled-out upstream code was read: $out"
sed -i '' 's/^#ifdef WOOF_IOS$/#ifdef SOMETHING_ELSE/' "$TMP/c18/Engine/woof/src/x.c"
if out="$(check "$TMP/c18" 2>&1)"; then fail "an unguarded CC BY-SA snippet passed"; fi
echo "$out" | grep -q 'x.c carries cc-by-sa' || fail "the snippet was not read once unguarded: $out"
echo "$out" | grep -q 'x.c carries stackoverflow' || fail "the Stack Overflow link was not read once unguarded: $out"
pass "WOOF_IOS-guarded upstream code is not read; unguarded, it fails"

# 19. Discounting WOOF_IOS branches is only sound if the woof target is
#     compiled with WOOF_IOS: a build tree without it fails.
make_tree "$TMP/c19"
sed -i '' 's/ -DWOOF_IOS//' "$TMP/c19/Vendor/build/woof-iphoneos/build.ninja"
if out="$(check "$TMP/c19" 2>&1)"; then fail "passed with a woof build lacking -DWOOF_IOS"; fi
echo "$out" | grep -q 'the woof target is not compiled with -DWOOF_IOS (src/CMakeFiles/woof.dir/x.c.o' || fail "wrong message: $out"
pass "a woof build without -DWOOF_IOS fails"

# 20. A Stack Overflow link must be accounted for by its row: code taken
#     (a section) or only a reference (none:stackoverflow with a reason).
make_tree "$TMP/c20"
printf '/* Copyright (c) 2020 Foo Authors */\n/* See https://stackoverflow.com/a/12345 for why. */\n' > "$TMP/c20/Vendor/src/foo/foo.c"
if out="$(check "$TMP/c20" 2>&1)"; then fail "passed with an unacknowledged Stack Overflow link"; fi
echo "$out" | grep -q 'foo.c carries stackoverflow' || fail "wrong message: $out"
echo "path${TAB}Vendor/src/foo/foo.c${TAB}file:FOO-MIT,none:stackoverflow${TAB}a link for background only" >> "$TMP/c20/Scripts/bundled-notices.tsv"
out="$(check "$TMP/c20" 2>&1)" || fail "none:stackoverflow with a reason should pass: $out"
pass "a Stack Overflow link fails until its row says what was taken"

# 17. LIVE: the real manifest against the real notices file, the real
#     licence files and the real woof.pk3 assets, without a build tree.
#     Copies only those, so a build tree on this machine does not leak in and
#     the case behaves the same in CI. Skipped, by name, where no woof.pk3
#     has been built (the helper job never builds the engine).
mkdir -p "$TMP/live/Scripts" "$TMP/live/App/Resources" "$TMP/live/Engine/woof"
cp "$ROOT/Scripts/bundled-notices.tsv" "$ROOT/Scripts/build-engine.sh" "$TMP/live/Scripts/"
cp -R "$ROOT/App/Resources/Licenses" "$TMP/live/App/Resources/"
cp -R "$ROOT/Engine/woof/base" "$ROOT/Engine/woof/README.md" "$TMP/live/Engine/woof/"
if [ -f "$ROOT/App/Resources/woof.pk3" ]; then
    cp "$ROOT/App/Resources/woof.pk3" "$TMP/live/App/Resources/"
    out="$(check "$TMP/live" 2>&1)" || fail "the real manifest does not cover the real woof.pk3: $out"
    echo "$out" | grep -q '^ok - .* from woof.pk3' || fail "live case did not check the pk3: $out"
    pass "the real manifest covers the real notices file, licence files and woof.pk3 assets"
else
    out="$(check "$TMP/live" 2>&1)" || fail "the real manifest and notices file disagree: $out"
    pass "the real manifest names exactly the real notices file's sections (no woof.pk3 here to check)"
fi

echo "All check-bundled-notices tests passed."
