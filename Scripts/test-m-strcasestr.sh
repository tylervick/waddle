#!/bin/bash
# Tests Waddle's WOOF_IOS replacement of Woof's M_strcasestr (Engine/woof/src/
# m_misc.c), and the callers that depend on it.
#
# Upstream's M_strcasestr is a Stack Overflow answer under CC BY-SA 3.0, which
# has no declared compatibility with the app's GPL-3.0 (PR #619). Under
# WOOF_IOS it is the C library's strcasestr_l in the C locale instead. This
# pins what the callers -- M_StringReplace and M_StringReplaceWord, behind
# obituaries, menu text and key messages -- rely on: case-insensitive ASCII
# matching, the first occurrence, NULL on no match, an empty needle matching
# at the start, and no folding of non-ASCII bytes whatever the process locale
# is. It also confirms the object really calls strcasestr_l with WOOF_IOS and
# does not without it, so the guard is what selects the code.
#
# Compiles the real m_misc.c for this Mac with `xcrun clang`, against stub
# SDL3 and config.h headers (m_misc.c needs only a few SDL declarations, and
# the helper job has no SDL checkout). The engine functions it calls but
# these cases never reach are left to resolve at run time
# (-undefined dynamic_lookup). Darwin's strcasestr_l is the same on macOS and
# iOS. Nothing here builds or touches the engine.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# `xcrun clang`, not the path `xcrun --find` prints: only the former passes
# the macOS SDK as the sysroot.
if ! xcrun --find clang > /dev/null 2> "$TMP/xcrun.err"; then
    fail "no clang from xcrun: $(head -1 "$TMP/xcrun.err")"
fi
cc() { xcrun clang "$@"; }

mkdir -p "$TMP/inc/SDL3"
cat > "$TMP/inc/SDL3/SDL.h" <<'EOF'
/* Stub: just what m_misc.c names. */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef enum { SDL_PATHTYPE_NONE, SDL_PATHTYPE_FILE, SDL_PATHTYPE_DIRECTORY, SDL_PATHTYPE_OTHER } SDL_PathType;
typedef struct { SDL_PathType type; uint64_t size; int64_t create_time, modify_time, access_time; } SDL_PathInfo;
bool SDL_GetPathInfo(const char *path, SDL_PathInfo *info);
const char *SDL_GetError(void);
bool SDL_SaveFile(const char *file, const void *data, size_t datasize);
#define SDL_NS_TO_SECONDS(ns) ((ns) / 1000000000LL)
EOF
printf '#define HAVE_DECL_STRCASECMP 1\n#define HAVE_DECL_STRNCASECMP 1\n' > "$TMP/inc/config.h"

compile() { # out.o [extra flags...]
    local out="$1"; shift
    if ! cc -std=c11 -Werror=implicit-function-declaration "$@" \
            -I"$TMP/inc" -I"$ROOT/Engine/woof/src" \
            -c "$ROOT/Engine/woof/src/m_misc.c" -o "$out" 2> "$TMP/cc.err"; then
        cat "$TMP/cc.err" >&2
        fail "m_misc.c did not compile ($*)"
    fi
}

# 1. With WOOF_IOS the object calls strcasestr_l; without it, it does not.
#    The guard, not something else, decides which M_strcasestr is built.
compile "$TMP/ios.o" -DWOOF_IOS
compile "$TMP/upstream.o"
nm -u "$TMP/ios.o" | grep -qx '_strcasestr_l' || fail "the WOOF_IOS build of m_misc.c does not call strcasestr_l"
if nm -u "$TMP/upstream.o" | grep -qx '_strcasestr_l'; then fail "the build without WOOF_IOS calls strcasestr_l too"; fi
pass "WOOF_IOS selects the strcasestr_l M_strcasestr; upstream's is built only without it"

cat > "$TMP/cases.c" <<'EOF'
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "m_misc.h"

static int failures;
#define CHECK(cond, what) do { if (!(cond)) { fprintf(stderr, "case failed: %s\n", what); failures++; } } while (0)

static void search_cases(void)
{
    const char *h = "Press the DOS key";
    const char *x = "aXbxc";

    CHECK(M_strcasestr(h, "dos") == h + 10, "ASCII letters match case-insensitively");
    CHECK(M_strcasestr(h, "PRESS") == h, "a match at the start");
    CHECK(M_strcasestr(x, "x") == x + 1, "the first occurrence, not a later one");
    CHECK(M_strcasestr(h, "prompt") == NULL, "NULL when there is no match");
    CHECK(M_strcasestr("", "dos") == NULL, "NULL for an empty haystack");
    CHECK(M_strcasestr(h, "") == h, "an empty needle matches at the start");
    CHECK(M_strcasestr("ab", "abc") == NULL, "a needle longer than the haystack");
    /* Bytes above 0x7F are compared as they are: no folding of Latin-1
       capitals onto their lower case, in any locale. */
    CHECK(M_strcasestr("\xC4rger", "\xE4rger") == NULL, "non-ASCII bytes are not folded");
    CHECK(M_strcasestr("x\xC4y", "\xC4") != NULL, "non-ASCII bytes match themselves");
}

int main(void)
{
    search_cases();

    /* The C library's plain strcasestr follows LC_CTYPE; M_strcasestr is
       pinned to the C locale, so a single-byte locale that folds Latin-1
       changes nothing. Skipped, by name, where no such locale exists. */
    if (setlocale(LC_CTYPE, "en_US.ISO8859-1") || setlocale(LC_CTYPE, "de_DE.ISO8859-1")) {
        search_cases();
        printf("locale-checked\n");
    } else {
        printf("no-latin1-locale\n");
    }
    setlocale(LC_CTYPE, "C");

    /* The callers. */
    char *r = M_StringReplace("Type DOS prompt", "dos", "iOS");
    CHECK(strcmp(r, "Type iOS prompt") == 0, "M_StringReplace replaces a case-insensitive match");
    free(r);
    r = M_StringReplace("Dos dOS DOS", "dos", "x");
    CHECK(strcmp(r, "x x x") == 0, "M_StringReplace replaces every occurrence");
    free(r);
    r = M_StringReplace("no match here", "dos", "x");
    CHECK(strcmp(r, "no match here") == 0, "M_StringReplace leaves a string with no match alone");
    free(r);
    r = M_StringReplaceWord("Blue key, BLUEISH door, blue.", "blue", "[b]");
    CHECK(strcmp(r, "[b] key, BLUEISH door, [b].") == 0, "M_StringReplaceWord replaces whole words only");
    free(r);

    if (failures) return 1;
    printf("cases-ok\n");
    return 0;
}
EOF
if ! cc -std=c11 -I"$TMP/inc" -I"$ROOT/Engine/woof/src" "$TMP/cases.c" "$TMP/ios.o" \
        -o "$TMP/cases" -Wl,-undefined,dynamic_lookup 2> "$TMP/ld.err"; then
    cat "$TMP/ld.err" >&2
    fail "the case runner did not link"
fi

# 2. The cases the callers rely on, in the C locale and, where the system
#    has one, a Latin-1 locale.
if ! out="$("$TMP/cases" 2>&1)"; then fail "M_strcasestr cases failed: $out"; fi
echo "$out" | grep -q '^cases-ok$' || fail "the case runner did not finish: $out"
pass "M_strcasestr and M_StringReplace(Word) behave as their callers rely on"
if echo "$out" | grep -q '^locale-checked$'; then
    pass "the results do not change in a Latin-1 LC_CTYPE"
else
    echo "skip - no ISO-8859-1 locale on this machine; locale independence not exercised"
fi

echo "All m-strcasestr tests passed."
