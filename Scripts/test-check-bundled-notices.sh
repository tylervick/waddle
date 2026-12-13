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

# 21. Issue #626's shape: Woof's README credits an asset under a glob that
#     matches no file (`base/all-all/sm*.png`, for files in graphics/). The
#     file it means is then read from the GPL default, so its own row can be
#     deleted with nothing failing. The stanza itself fails, by glob and
#     licence -- with no build tree and no woof.pk3 either, since it needs
#     only the checkout. A `legalese` row saying where the files are fixes
#     it, and from then on deleting the file's row fails, naming the file.
make_tree "$TMP/c21"
mkdir -p "$TMP/c21/Engine/woof/base/all-all/graphics"
printf '\211PNG\r\n\032\n\0\0\0\rIHDR' > "$TMP/c21/Engine/woof/base/all-all/graphics/smx0.png"
make_pk3 "$TMP/c21" all-all/plain.txt all-all/art1.png all-all/graphics/smx0.png
printf '\nFiles: `base/all-all/sm*.png, src/x.c`  \nCopyright:  \n © 2026 Some Artist.  \nLicense: [CC-BY-3.0](https://creativecommons.org/licenses/by/3.0/)\n' >> "$TMP/c21/Engine/woof/README.md"
echo "path${TAB}Engine/woof/src/x.c${TAB}file:APP-LICENSE-GPL3,section:Art" >> "$TMP/c21/Scripts/bundled-notices.tsv"
echo "path${TAB}Engine/woof/base/all-all/graphics/sm*${TAB}section:Art" >> "$TMP/c21/Scripts/bundled-notices.tsv"
if out="$(check "$TMP/c21" 2>&1)"; then fail "passed with a Legalese glob that matches no file"; fi
echo "$out" | grep -q 'Legalese credits `base/all-all/sm\*\.png` (License: CC-BY-3.0), which matches no file under Engine/woof/' || fail "did not name the stanza: $out"
if echo "$out" | grep -q 'src/x.c` (License'; then fail "a glob that does match was reported: $out"; fi
cp -R "$TMP/c21" "$TMP/c21a"
rm -rf "$TMP/c21a/Vendor/build" "$TMP/c21a/App/Resources/woof.pk3"
if out="$(check "$TMP/c21a" 2>&1)"; then fail "an unmatched Legalese glob passed where nothing is built"; fi
echo "$out" | grep -q 'credits `base/all-all/sm\*\.png`' || fail "unbuilt tree did not name the stanza: $out"
echo "legalese${TAB}base/all-all/sm*.png${TAB}base/all-all/graphics/sm*.png${TAB}the icons are in graphics/" >> "$TMP/c21/Scripts/bundled-notices.tsv"
out="$(check "$TMP/c21" 2>&1)" || fail "a legalese row should fix an unmatched glob: $out"
drop_rows "$TMP/c21" "path${TAB}Engine/woof/base/all-all/graphics/sm*"
if out="$(check "$TMP/c21" 2>&1)"; then fail "the row of a file the README credits through a legalese row could be deleted"; fi
echo "$out" | grep -q 'Engine/woof/base/all-all/graphics/smx0.png carries cc-by (from its Woof README), but its row Engine/woof/ provides only gpl' || fail "did not name the file: $out"
pass "a Legalese glob that matches no file fails by name; a legalese row makes its files' licence binding"

# 21b. A legalese row is a claim about the README and the tree, and fails
#      when either stops agreeing: its own glob matches nothing, the README
#      glob it corrects matches a file again, the README no longer has that
#      glob, or the row gives no reason.
make_tree "$TMP/c21b"
printf '\nFiles: `base/all-all/sm*.png`  \nLicense: [CC-BY-3.0](https://creativecommons.org/licenses/by/3.0/)\n' >> "$TMP/c21b/Engine/woof/README.md"
echo "legalese${TAB}base/all-all/sm*.png${TAB}base/all-all/graphics/sm*.png${TAB}the icons are in graphics/" >> "$TMP/c21b/Scripts/bundled-notices.tsv"
if out="$(check "$TMP/c21b" 2>&1)"; then fail "passed with a legalese row pointing at nothing"; fi
echo "$out" | grep -q 'legalese row for `base/all-all/sm\*\.png` points at `base/all-all/graphics/sm\*\.png`, which matches no file' || fail "wrong message for a legalese row pointing at nothing: $out"
make_tree "$TMP/c21c"
{
    echo "legalese${TAB}base/all-all/art*${TAB}base/all-all/plain*${TAB}no longer true"
    echo "legalese${TAB}base/all-all/gone*${TAB}base/all-all/plain*${TAB}the README dropped it"
    echo "legalese${TAB}base/all-all/noreason*${TAB}base/all-all/plain*"
} >> "$TMP/c21c/Scripts/bundled-notices.tsv"
if out="$(check "$TMP/c21c" 2>&1)"; then fail "passed with stale legalese rows"; fi
echo "$out" | grep -q 'legalese row for `base/all-all/art\*`, but that glob of Woof.s README now matches files' || fail "wrong message for a README glob that matches again: $out"
echo "$out" | grep -q 'legalese row for `base/all-all/gone\*`, which Woof.s README Legalese does not name' || fail "wrong message for a vanished glob: $out"
echo "$out" | grep -q 'legalese rows need the README glob' || fail "a legalese row without a reason was accepted: $out"
pass "a legalese row that the README or the tree no longer bears out fails"

# 21c. The last stanza that matches a file is the one that applies, in the
#      README's order -- not in the byte order of each stanza's first glob,
#      which is what sorting the stanzas made it (review of PR #664). Here
#      the later, CC BY stanza starts with `adata/`, which sorts before the
#      GPL-3.0+ stanza it overrides: pic.png is CC BY and a GPL row alone
#      must fail. The reverse order must read it as GPL and pass.
make_tree "$TMP/c21d"
mkdir -p "$TMP/c21d/Engine/woof/base/all-all/zdir" "$TMP/c21d/Engine/woof/adata"
printf '\211PNG\r\n\032\n\0\0\0\rIHDR' > "$TMP/c21d/Engine/woof/base/all-all/zdir/pic.png"
printf 'ico' > "$TMP/c21d/Engine/woof/adata/icon.png"
make_pk3 "$TMP/c21d" all-all/plain.txt all-all/art1.png all-all/zdir/pic.png
cp -R "$TMP/c21d" "$TMP/c21e"
printf '\nFiles: `base/all-all/zdir/*`  \nLicense: [GPL-3.0+](https://www.gnu.org/licenses/gpl-3.0)\n\nFiles: `adata/icon.png, base/all-all/zdir/pic.png`  \nLicense: [CC-BY-3.0](https://creativecommons.org/licenses/by/3.0/)\n' >> "$TMP/c21d/Engine/woof/README.md"
if out="$(check "$TMP/c21d" 2>&1)"; then fail "a later stanza was overridden by an earlier one that sorts after it"; fi
echo "$out" | grep -q 'Engine/woof/base/all-all/zdir/pic.png carries cc-by (from its Woof README), but its row Engine/woof/ provides only gpl' || fail "README order was not kept: $out"
printf '\nFiles: `adata/icon.png, base/all-all/zdir/pic.png`  \nLicense: [CC-BY-3.0](https://creativecommons.org/licenses/by/3.0/)\n\nFiles: `base/all-all/zdir/*`  \nLicense: [GPL-3.0+](https://www.gnu.org/licenses/gpl-3.0)\n' >> "$TMP/c21e/Engine/woof/README.md"
out="$(check "$TMP/c21e" 2>&1)" || fail "an earlier stanza overrode a later one that sorts before it: $out"
pass "Legalese stanzas apply in the README's order, whatever their globs sort as"

# 21d. A credit whose file upstream deleted (not moved) has nowhere to point.
#      Before `none`, no manifest passed: without a row the glob was
#      unmatched, and any row was either dead or bound the licence to an
#      unrelated file (review of PR #664). `none` drops the glob and leaves
#      the stanza's other globs in force; it is stale, like any other row,
#      once the glob matches a file again.
make_tree "$TMP/c21f"
printf '\nFiles: `data/gone.ico, base/all-all/plain.txt`  \nLicense: [CC0-1.0](https://creativecommons.org/publicdomain/zero/1.0/)\n' >> "$TMP/c21f/Engine/woof/README.md"
echo "path${TAB}Engine/woof/base/all-all/plain.txt${TAB}file:APP-LICENSE-GPL3,none:cc0${TAB}CC0 owes no notice" >> "$TMP/c21f/Scripts/bundled-notices.tsv"
if out="$(check "$TMP/c21f" 2>&1)"; then fail "passed with a credit for a deleted file and no row"; fi
echo "$out" | grep -q 'credits `data/gone.ico` (License: CC0-1.0), which matches no file.*or `none` if upstream deleted them' || fail "the message does not offer none: $out"
echo "legalese${TAB}data/gone.ico${TAB}none${TAB}upstream deleted the icon and left the credit" >> "$TMP/c21f/Scripts/bundled-notices.tsv"
out="$(check "$TMP/c21f" 2>&1)" || fail "a none row should settle a deleted file's credit: $out"
drop_rows "$TMP/c21f" "path${TAB}Engine/woof/base/all-all/plain.txt"
if out="$(check "$TMP/c21f" 2>&1)"; then fail "a none row dropped its stanza's other globs too"; fi
echo "$out" | grep -q 'plain.txt carries cc0 (from its Woof README)' || fail "the stanza's remaining glob was lost: $out"
mkdir -p "$TMP/c21f/Engine/woof/data"
printf 'ico' > "$TMP/c21f/Engine/woof/data/gone.ico"
if out="$(check "$TMP/c21f" 2>&1)"; then fail "a none row for a glob that matches a file passed"; fi
echo "$out" | grep -q 'legalese row for `data/gone.ico`, but that glob of Woof.s README now matches files' || fail "a none row was not stale once its glob matched: $out"
pass "a credit for a file upstream deleted is settled by a none row, which goes stale like any other"

# 22. Issue #626: licence wordings the family reader did not know. A file
#     with ISC wording inside a directory that is already listed, under a
#     holder already known there, was caught by nothing. Its family must be
#     provided by its row; the wrapping of the condition varies, so the
#     grant and the lines after it are read together.
make_tree "$TMP/c22"
cat > "$TMP/c22/Vendor/src/foo/foo.c" <<'EOF'
/* Copyright (c) 2020 Foo Authors
 *
 * Permission to use, copy, modify, and/or distribute this software for any
 * purpose with or without fee is hereby granted, provided that the above
 * copyright notice and this permission notice appear in all copies.
 */
EOF
if out="$(check "$TMP/c22" 2>&1)"; then fail "passed with an ISC file under an MIT row"; fi
echo "$out" | grep -q 'Vendor/src/foo/foo.c carries isc (from its licence text), but its row Vendor/src/foo/ provides only mit,lgpl' || fail "ISC wording was not read: $out"
if echo "$out" | grep -q 'carries 0bsd'; then fail "ISC wording was read as 0BSD: $out"; fi
printf '\n== Foo ISC ==\nx\n' >> "$TMP/c22/App/Resources/Licenses/BUNDLED-COMPONENTS.txt"
echo "cover${TAB}section:Foo ISC${TAB}isc" >> "$TMP/c22/Scripts/bundled-notices.tsv"
echo "path${TAB}Vendor/src/foo/foo.c${TAB}section:Foo ISC" >> "$TMP/c22/Scripts/bundled-notices.tsv"
out="$(check "$TMP/c22" 2>&1)" || fail "a row providing isc should fix it: $out"
pass "ISC wording is a licence family its row must provide"

# 22b. The other three, each by its text and by its SPDX tag, and the line
#      breaks the review of PR #664 found unread or misread. Each is read as
#      exactly one family: the header gets a row of its own that provides
#      only gpl, so a second mark -- 0BSD's tag read as BSD too, Boost's text
#      read as MIT too -- is an error of its own and fails the count. (Under
#      the directory's mit,bsd row those extra marks were invisible, and two
#      mutants survived.)
expect_family() { # name family file-body
    make_tree "$TMP/$1"
    printf '%s\n' "$3" > "$TMP/$1/Vendor/src/foo/nested/bar.h"
    echo "path${TAB}Vendor/src/foo/nested/bar.h${TAB}file:APP-LICENSE-GPL3" >> "$TMP/$1/Scripts/bundled-notices.tsv"
    if out="$(check "$TMP/$1" 2>&1)"; then fail "passed with $2 wording under a row that does not provide it ($1)"; fi
    echo "$out" | grep -q "nested/bar.h carries $2 (from its licence text), but its row Vendor/src/foo/nested/bar.h provides only gpl" || fail "$2 wording was not read ($1): $out"
    if [ "$(echo "$out" | grep -c '^error: ')" -ne 1 ]; then fail "$2 wording was read as something else too ($1): $out"; fi
}
expect_family c22b1 0bsd '/* Copyright 2001 Bar Person
 * Permission to use, copy, modify, and/or distribute this software for any
 * purpose with or without fee is hereby granted.
 *
 * THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES. */'
expect_family c22b2 0bsd '// SPDX-License-Identifier: 0BSD'
expect_family c22b3 boost '// Copyright 2001 Bar Person
// Boost Software License - Version 1.0 - August 17th, 2003
//
// Permission is hereby granted, free of charge, to any person or organization
// obtaining a copy of the software and accompanying documentation covered by'
expect_family c22b4 boost '// SPDX-License-Identifier: BSL-1.0'
expect_family c22b5 wtfpl '/* Copyright 2001 Bar Person
 * DO WHAT THE FUCK YOU WANT TO PUBLIC LICENSE, Version 2 */'
expect_family c22b6 wtfpl '// SPDX-License-Identifier: WTFPL'
expect_family c22b7 isc '// SPDX-License-Identifier: ISC'
# Boost with no licence name, broken between "person or" and "organization":
# was read as MIT.
expect_family c22b8 boost '// Copyright 2001 Bar Person
// Permission is hereby granted, free of charge, to any person or
// organization obtaining a copy of the software and accompanying
// documentation covered by this license (the "Software") to use'
# MIT itself, broken at the same place, is still MIT.
expect_family c22b9 mit '# Copyright 2001 Bar Person
# Permission is hereby granted, free of charge, to any person
# obtaining a copy of this software and associated documentation files'
# ISC broken before "software for": was not read at all.
expect_family c22b10 isc '/* Copyright 2001 Bar Person
 * Permission to use, copy, modify, and/or distribute this
 * software for any purpose with or without fee is hereby granted,
 * provided that the above copyright notice and this permission
 * notice appear in all copies. */'
# ISC wrapped so narrowly that its condition ends six lines down: was read
# as 0BSD.
expect_family c22b11 isc ';; Copyright 2001 Bar Person
;; Permission to use, copy, modify, and
;; distribute this software for any
;; purpose with or without fee is hereby
;; granted, provided that the above
;; copyright notice and this permission
;; notice appear in all
;; copies.'
pass "0BSD, Boost and WTFPL wording, all four SPDX tags, and odd line breaks are each read as exactly one family"

# 22c. A grant that opens like ISC and is neither ISC nor 0BSD is not
#      guessed at. The AT&T text in David Gay's dtoa requires its notice in
#      all copies; read as 0BSD, as it was, a row saying none:0bsd let it
#      ship with no notice (review of PR #664). It fails, quoting the text,
#      whatever the row provides -- this check runs before a release, and an
#      unread licence must stop it.
make_tree "$TMP/c22c"
cat > "$TMP/c22c/Vendor/src/foo/foo.c" <<'EOF'
/* Copyright (c) 2020 Foo Authors
 * Permission to use, copy, modify, and distribute this software for any
 * purpose without fee is hereby granted, provided that this entire notice
 * is included in all copies of any software which is or includes a copy
 * or modification of this software.
 */
EOF
echo "path${TAB}Vendor/src/foo/foo.c${TAB}file:FOO-MIT,none:0bsd,none:isc,none:notice${TAB}claims it owes nothing" >> "$TMP/c22c/Scripts/bundled-notices.tsv"
if out="$(check "$TMP/c22c" 2>&1)"; then fail "a grant that is neither ISC nor 0BSD passed under none:0bsd"; fi
echo "$out" | grep -q 'Vendor/src/foo/foo.c: a permission grant that is neither ISC nor 0BSD, which this check cannot name: "Permission to use, copy, modify, and distribute this software for any purpose without fee is hereby granted, provided that this entire notice' || fail "the unread grant was not reported: $out"
# A grant that opens differently is not this rule's: the wording foo's
# sibling licences use ("...this software and its documentation for any
# purpose") is left alone.
make_tree "$TMP/c22d"
printf '/* Copyright (c) 2020 Foo Authors\n * Permission to use, copy, modify, and distribute this software and its\n * documentation for any purpose and without fee is hereby granted. */\n' > "$TMP/c22d/Vendor/src/foo/foo.c"
out="$(check "$TMP/c22d" 2>&1)" || fail "a grant of another shape was reported as unread: $out"
pass "a grant that opens like ISC but is neither ISC nor 0BSD fails as unread, whatever its row says"

# 22e. Issue #665: a comment leader the reader does not know (m4's `dnl`)
#      stayed in the joined text -- "...this software for any dnl purpose" --
#      so an ISC grant behind it matched no rule and passed, read as
#      nothing. The leader is learned from the grant's own line. The same
#      leader between "person or" and "organization" made Boost read as MIT.
expect_family c22e1 isc 'dnl Copyright 2001 Bar Person
dnl Permission to use, copy, modify, and/or distribute this software for any
dnl purpose with or without fee is hereby granted, provided that the above
dnl copyright notice and this permission notice appear in all copies.'
expect_family c22e2 boost 'dnl Copyright 2001 Bar Person
dnl Permission is hereby granted, free of charge, to any person or
dnl organization obtaining a copy of the software and accompanying
dnl documentation covered by this license (the "Software") to use'
# A leader the grant's own line does not show (a block comment whose later
# lines start with `|`) cannot be learned. The grant is still seen, and
# fails as unread, whatever its row claims: before, it passed.
make_tree "$TMP/c22e3"
cat > "$TMP/c22e3/Vendor/src/foo/foo.c" <<'EOF'
/* Copyright (c) 2020 Foo Authors
   Permission to use, copy, modify, and/or distribute this software for any
 | purpose with or without fee is hereby granted, provided that the above
 | copyright notice and this permission notice appear in all copies.
 */
EOF
if out="$(check "$TMP/c22e3" 2>&1)"; then fail "an ISC grant behind an unknown comment leader passed unread"; fi
echo "$out" | grep -q 'Vendor/src/foo/foo.c: a permission grant that is neither ISC nor 0BSD, which this check cannot name: "Permission to use, copy, modify, and/or distribute this software for any | purpose' || fail "the grant behind an unknown leader was not reported: $out"
pass "a grant behind a comment leader the reader does not know is read, or fails as unread"

# 22g. The learned leader is dropped only as a whole word. As a bare prefix
#      (the first version, review of PR #667) a one-letter leader ate licence
#      words on lines it does not lead: behind an `o` bullet "obtaining"
#      became "btaining" and Boost read as MIT; behind `t`, "this software"
#      became "his software" and an ISC grant was neither read nor reported.
#      Both were read correctly before the leader was learned at all.
expect_family c22g1 boost '  Copyright 2001 Bar Person
  o Permission is hereby granted, free of charge, to any person or organization
    obtaining a copy of the software and accompanying documentation covered by
    this license (the "Software") to use, reproduce, display, distribute'
expect_family c22g2 isc 'Copyright 2001 Bar Person
t Permission to use, copy, modify, and/or distribute
this software for any purpose with or without fee is hereby granted,
provided that the above copyright notice and this permission notice
appear in all copies.'
pass "a learned leader is dropped only as a whole word, never as the start of a licence word"

# 22h. What a line break can leave between two words of the grant, beyond
#      the one space-separated stray word case 22e covers: a two-token
#      leader, a leader glued to the word, the `\n"` and `"` of a C string
#      literal (a program that prints its licence), an HTML line break. Each
#      is ISC that cannot be read as ISC, passed as nothing, and must fail as
#      unread whatever its row claims (review of PR #667).
expect_unread() { # name file-body
    make_tree "$TMP/$1"
    printf '%s\n' "$2" > "$TMP/$1/Vendor/src/foo/foo.c"
    echo "path${TAB}Vendor/src/foo/foo.c${TAB}file:FOO-MIT,none:0bsd,none:isc,none:notice${TAB}claims it owes nothing" >> "$TMP/$1/Scripts/bundled-notices.tsv"
    if out="$(check "$TMP/$1" 2>&1)"; then fail "an ISC grant broken up at its line breaks passed unread ($1)"; fi
    echo "$out" | grep -q 'Vendor/src/foo/foo.c: a permission grant that is neither ISC nor 0BSD, which this check cannot name: "Permission to use, copy, modify, and/or distribute this software for any' || fail "the broken-up grant was not reported ($1): $out"
}
expect_unread c22h1 '/* Copyright (c) 2020 Foo Authors
   Permission to use, copy, modify, and/or distribute this software for any
 | | purpose with or without fee is hereby granted, provided that the above
 | | copyright notice and this permission notice appear in all copies. */'
expect_unread c22h2 '/* Copyright (c) 2020 Foo Authors
   Permission to use, copy, modify, and/or distribute this software for any
 |purpose with or without fee is hereby granted, provided that the above
 |copyright notice and this permission notice appear in all copies. */'
expect_unread c22h3 '/* Copyright (c) 2020 Foo Authors */
static const char licence[] =
    "Permission to use, copy, modify, and/or distribute this software for any\n"
    "purpose with or without fee is hereby granted, provided that the above\n"
    "copyright notice and this permission notice appear in all copies.\n";'
expect_unread c22h4 '/* Copyright (c) 2020 Foo Authors
<p>Permission to use, copy, modify, and/or distribute this software for any<br>
purpose with or without fee is hereby granted, provided that the above<br>
copyright notice and this permission notice appear in all copies.</p> */'
# However long the leader, as long as it has no letters: the opening is
# judged on letters alone, not on how many characters lie between words.
expect_unread c22h5 '/* Copyright (c) 2020 Foo Authors
   Permission to use, copy, modify, and/or distribute this software for any
 ~~~~~~~~~~~~~~~~~~~~ purpose with or without fee is hereby granted, provided
 ~~~~~~~~~~~~~~~~~~~~ that the above copyright notice and this permission
 ~~~~~~~~~~~~~~~~~~~~ notice appear in all copies. */'
pass "an ISC grant with anything left between its words at a line break fails as unread"

# 22i. The opening is looked for after the "Permission to use," that set
#      the rule off. Looked for after the first "permission to use" in any
#      case, a grant line with those words twice was neither read nor
#      reported, though it was read before the opening was loosened (second
#      review of PR #667).
expect_family c22i isc 'Copyright 2001 Bar Person
You have permission to use it: Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.'
pass "an earlier \"permission to use\" on the grant's line does not hide the grant"

# 22j. The bound on stray letters, at its edge. Twelve wedged at a break
#      (a leader the grant line does not show) are still seen, and the grant
#      fails as unread: a smaller bound would pass it as nothing. Thirteen
#      between "software" and "for" are a different grant ("this software
#      and its manuals for any purpose", the shape of case 22d's) and stay
#      with the other rules: a larger bound would report it as an unread
#      ISC grant, and at sixteen "and documentation" before the ISC
#      condition would be read as ISC.
expect_unread c22j1 '/* Copyright (c) 2020 Foo Authors
   Permission to use, copy, modify, and/or distribute this software for any
 LicenceNotes| purpose with or without fee is hereby granted, provided that
 LicenceNotes| the above copyright notice and this permission notice appear
 LicenceNotes| in all copies. */'
make_tree "$TMP/c22j2"
printf '/* Copyright (c) 2020 Foo Authors\n * Permission to use, copy, modify, and distribute this software and its\n * manuals for any purpose and without fee is hereby granted. */\n' > "$TMP/c22j2/Vendor/src/foo/foo.c"
out="$(check "$TMP/c22j2" 2>&1)" || fail "a grant 13 letters away from the ISC opening was reported as unread: $out"
pass "twelve stray letters at a break are still seen as the grant; thirteen are another grant"

# 22f. 0BSD is the grant ending in a full stop, and nothing less: the same
#      "with or without fee" grant going on to a condition that is not ISC's
#      is neither. Case 22c's text says "without fee" and so never reached
#      the 0BSD rule; a rule without its full stop read this one as 0BSD,
#      and the none:0bsd row passed it (issue #665).
make_tree "$TMP/c22f"
cat > "$TMP/c22f/Vendor/src/foo/foo.c" <<'EOF'
/* Copyright (c) 2020 Foo Authors
 * Permission to use, copy, modify, and/or distribute this software for any
 * purpose with or without fee is hereby granted, provided that this entire
 * notice is included in all copies of any software which is or includes a
 * copy or modification of this software.
 */
EOF
echo "path${TAB}Vendor/src/foo/foo.c${TAB}file:FOO-MIT,none:0bsd,none:isc,none:notice${TAB}claims it owes nothing" >> "$TMP/c22f/Scripts/bundled-notices.tsv"
if out="$(check "$TMP/c22f" 2>&1)"; then fail "a with-or-without-fee grant with a condition passed as 0BSD"; fi
echo "$out" | grep -q 'Vendor/src/foo/foo.c: a permission grant that is neither ISC nor 0BSD, which this check cannot name: "Permission to use, copy, modify, and/or distribute this software for any purpose with or without fee is hereby granted, provided that this entire notice' || fail "the conditional grant was not reported as unread: $out"
pass "a with-or-without-fee grant that goes on to a condition is not 0BSD"

# 17. LIVE: the real manifest against the real notices file, the real
#     licence files and the real woof.pk3 assets, without a build tree.
#     Copies only those, so a build tree on this machine does not leak in and
#     the case behaves the same in CI. All of Engine/woof is copied, because
#     every glob in its README's Legalese must match a file there (case 21):
#     that part runs here even where no woof.pk3 has been built (the helper
#     job never builds the engine), and the pk3 half is then skipped by name.
mkdir -p "$TMP/live/Scripts" "$TMP/live/App/Resources" "$TMP/live/Engine"
cp "$ROOT/Scripts/bundled-notices.tsv" "$ROOT/Scripts/build-engine.sh" "$TMP/live/Scripts/"
cp -R "$ROOT/App/Resources/Licenses" "$TMP/live/App/Resources/"
cp -R "$ROOT/Engine/woof" "$TMP/live/Engine/"
if [ -f "$ROOT/App/Resources/woof.pk3" ]; then
    cp "$ROOT/App/Resources/woof.pk3" "$TMP/live/App/Resources/"
    out="$(check "$TMP/live" 2>&1)" || fail "the real manifest does not cover the real woof.pk3: $out"
    echo "$out" | grep -q '^ok - .* from woof.pk3' || fail "live case did not check the pk3: $out"
    pass "the real manifest covers the real notices file, licence files and woof.pk3 assets"
else
    out="$(check "$TMP/live" 2>&1)" || fail "the real manifest and notices file disagree: $out"
    pass "the real manifest names exactly the real notices file's sections and accounts for every Legalese glob (no woof.pk3 here to check)"
fi

echo "All check-bundled-notices tests passed."
