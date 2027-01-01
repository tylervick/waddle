#!/bin/bash
# Tests for Scripts/link-map-summary.py, which turns the Release archive's
# link map into bytes per library (issue #780).
#
# Fully HERMETIC: the maps are small committed fixtures under
# Scripts/fixtures/link-map-summary/, written by hand in the linker's format,
# and `nm` is a stub on PATH. Nothing here builds, links or reads a real map.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FIX="$ROOT/Scripts/fixtures/link-map-summary"
SUMMARY="$ROOT/Scripts/link-map-summary.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# The three numbers of one row, as "kept zero-fill stripped". The row is
# matched on its whole name, so "libvorbis" cannot read "libvorbisenc".
row() { # output-file, row name
    awk -v name="$2" '
        { label = $0; sub(/ +[0-9]+ +[0-9]+ +[0-9]+$/, "", label) }
        label == name { print $(NF-2), $(NF-1), $NF; found = 1 }
        END { if (!found) print "no such row" }' "$1"
}
expect_row() { # output-file, row name, expected
    [ "$(row "$1" "$2")" = "$3" ] \
      || fail "row '$2': expected '$3', got '$(row "$1" "$2")' in:
$(cat "$1")"
}

"$SUMMARY" "$FIX/small.map" --members "$FIX/members.tsv" > "$TMP/out" \
  || fail "the summary failed on the fixture map"

# 1. THE DEAD-STRIP CASE. A symbol in the map's "Dead Stripped Symbols" table
#    is not in the binary. Counted as kept, a library whose encoder the
#    linker removed would be reported as paying for it, which is the exact
#    question the map is kept to answer. libvorbisenc's only symbol here is
#    dead: it keeps 0 bytes and has 1024 stripped.
expect_row "$TMP/out" "libvorbisenc" "0 0 1024"
grep -qx 'dead-stripped symbols: 5' "$TMP/out" \
  || fail "expected 5 dead-stripped symbols counted: $(cat "$TMP/out")"
pass "a dead-stripped symbol is counted as stripped, not as kept"

# 2. A symbol is counted for the library its object file belongs to, read
#    from the object's path: the app's own objects by their build directory,
#    the package by its relocatable object, an engine object through the
#    members list (the map only says libWoofEngine.a for those).
expect_row "$TMP/out" "Waddle (app)" "296 64 8"
expect_row "$TMP/out" "ZIPFoundation" "48 0 0"
expect_row "$TMP/out" "Woof" "512 2048 16"
expect_row "$TMP/out" "SDL3" "128 0 64"
pass "a symbol is counted for the library its object file belongs to"

# 3. Nothing is dropped. An object from no named library (a system library's
#    stub) lands in "everything else", and so does a symbol whose object the
#    table does not list; an archive nobody named is a row of its own; and
#    the total is every symbol in the map, by column.
expect_row "$TMP/out" "everything else" "10 0 0"
expect_row "$TMP/out" "libclang_rt.ios.a" "4 0 0"
expect_row "$TMP/out" "linker synthesized" "16 0 0"
expect_row "$TMP/out" "total" "1250 2112 1124"
pass "an object of no named library lands in 'everything else', and the total is every symbol"

# 4. Zero-fill is not download size. A kept symbol in __bss is address space
#    at run time and no byte of the file; Woof's static tables are megabytes
#    of it, and added to "kept" they would make the engine look twice its
#    size. (Covered by the rows above: Woof 512 kept, 2048 zero-fill.)
[ "$(row "$TMP/out" "Woof" | cut -d' ' -f2)" = 2048 ] || fail "Woof's __bss symbol is not in the zero-fill column"
pass "a kept symbol in __bss is counted as zero-fill, apart from kept bytes"

# 5. THE MERGED ARCHIVE. lpc.c.o is a member of libsndfile, libFLAC and
#    libvorbis, and the map calls all of them libWoofEngine.a(lpc.c.o). Each
#    object goes to the library whose symbols it has: one by a kept symbol,
#    one by a symbol that is only in the dead table. Neither goes to
#    libsndfile, which lists the name first.
expect_row "$TMP/out" "libFLAC" "80 0 0"
expect_row "$TMP/out" "libvorbis" "36 0 12"
expect_row "$TMP/out" "libsndfile" "0 0 0"
pass "objects sharing a member name go to the library whose symbols they have"

# 6. An engine object that cannot be placed is counted on a row that says
#    so: a member name in several libraries with no symbol to decide it, and
#    a member in no listed library (the engine build gained a library the
#    list was not made from). Never guessed, never dropped.
expect_row "$TMP/out" "libWoofEngine.a (member name in several libraries)" "96 0 0"
expect_row "$TMP/out" "libWoofEngine.a (object in no listed library)" "24 0 0"
pass "an engine object that cannot be placed has a row of its own"

# 7. Without --members the merged archive is one row, named as not split,
#    and no library is credited with any of it.
"$SUMMARY" "$FIX/small.map" > "$TMP/out7" || fail "the summary failed without --members"
expect_row "$TMP/out7" "libWoofEngine.a (not split: no --members)" "876 2048 1116"
expect_row "$TMP/out7" "SDL3" "0 0 0"
expect_row "$TMP/out7" "total" "1250 2112 1124"
pass "without --members the merged archive is one row, and the total is unchanged"

# 8. A map from a link that does not dead-strip has no such table. That is
#    reported in words, so that "0 stripped" is not read as "stripped, and
#    nothing was dead".
"$SUMMARY" "$FIX/no-dead-table.map" --members "$FIX/members.tsv" > "$TMP/out8" \
  || fail "the summary failed on a map with no dead-stripped table"
grep -q "^dead-stripped symbols: none (the map has no 'Dead Stripped Symbols' table)$" "$TMP/out8" \
  || fail "a map with no dead-stripped table should say so: $(cat "$TMP/out8")"
expect_row "$TMP/out8" "total" "1250 2112 0"
pass "a map with no 'Dead Stripped Symbols' table is reported as such"

# 9. A file that is not a link map is refused, non-zero, with nothing that
#    could be read as a measurement: a build log that happens to contain a
#    symbol table header, a map cut off before its symbols, and no file.
refused() { # description, args...
    local what="$1" status=0; shift
    "$SUMMARY" "$@" > "$TMP/refused.out" 2> "$TMP/refused.err" || status=$?
    [ "$status" = 2 ] || fail "$what: expected exit 2, got $status"
    [ ! -s "$TMP/refused.out" ] || fail "$what: printed a summary anyway: $(cat "$TMP/refused.out")"
    grep -q '^error: ' "$TMP/refused.err" || fail "$what: no error line: $(cat "$TMP/refused.err")"
}
refused "a file that is not a link map" "$FIX/not-a-map.txt"
grep -q "not a link map" "$TMP/refused.err" || fail "the refusal does not say why: $(cat "$TMP/refused.err")"
sed -n '1,/^# Sections:/p' "$FIX/small.map" > "$TMP/truncated.map"
refused "a map with no symbol table" "$TMP/truncated.map"
refused "a file that does not exist" "$TMP/no-such.map"
refused "a members file that is not one" "$FIX/small.map" --members "$FIX/not-a-map.txt"
pass "a file that is not a link map is refused with a non-zero exit"

# 10. --objects lists one row's objects, and refuses a row with none, so a
#     misspelt library is not an empty answer.
"$SUMMARY" "$FIX/small.map" --members "$FIX/members.tsv" --objects SDL3 > "$TMP/out10" \
  || fail "--objects SDL3 failed"
expect_row "$TMP/out10" "SDL_gpu.c.o" "128 0 64"
refused "--objects with a row nothing is counted under" "$FIX/small.map" --members "$FIX/members.tsv" --objects SDL2
pass "--objects lists a row's objects and refuses a row that has none"

# --- --write-members ------------------------------------------------------
# The list is made by `nm -g -U` over the archives libWoofEngine.a was
# merged from. The stub answers for three archives by name and is strict
# about everything else.
mkdir -p "$TMP/bin" "$TMP/woof/src" "$TMP/woof/third-party" "$TMP/lib" "$TMP/empty"
: > "$TMP/woof/src/libwoof.a"; : > "$TMP/woof/third-party/libmd5.a"
: > "$TMP/lib/libFLAC.a"; : > "$TMP/lib/libbroken.a"; : > "$TMP/woof/notes.txt"
cat > "$TMP/bin/nm" <<'STUB'
#!/bin/sh
[ "$1" = -g ] && [ "$2" = -U ] && [ $# -eq 3 ] || { echo "stub nm: unhandled args: $*" >&2; exit 64; }
case "$3" in
  */libwoof.a) printf '\nd_main.c.o:\n0000000000000000 T _D_DoomMain\n\ni_main.c.o:\n' ;;
  */libmd5.a)  printf '\nmd5.c.o:\n0000000000000000 T _MD5_Init\n' ;;
  */libFLAC.a) printf '\nmd5.c.o:\n0000000000000000 T _FLAC__MD5Init\n0000000000000040 T _FLAC__MD5Final\n\nlpc.c.o:\n0000000000000000 T _FLAC__lpc_window_data\n' ;;
  */libbroken.a) echo "nm: $3: not an archive" >&2; exit 1 ;;
  *) echo "stub nm: unhandled archive: $3" >&2; exit 64 ;;
esac
STUB
chmod +x "$TMP/bin/nm"
write_members() { env PATH="$TMP/bin:$PATH" "$SUMMARY" --write-members "$@"; }

# 11. Every archive under a named directory is one library (Woof builds a
#     dozen small ones), an unnamed archive is itself, and a member name two
#     libraries share carries its symbols, which is what case 5 decides by.
#     A member with no external symbol (i_main.c.o) is still listed.
write_members "Woof=$TMP/woof" "$TMP/lib/libFLAC.a" > "$TMP/members.out" \
  || fail "--write-members failed"
[ "$(grep -v '^#' "$TMP/members.out")" = "$(printf 'Woof\td_main.c.o\nWoof\ti_main.c.o\nWoof\tmd5.c.o\t_MD5_Init\nlibFLAC.a\tmd5.c.o\t_FLAC__MD5Init _FLAC__MD5Final\nlibFLAC.a\tlpc.c.o')" ] \
  || fail "unexpected members list:
$(cat "$TMP/members.out")"
pass "--write-members lists every member by library, with symbols where a name is shared"

# 12. What it writes is what --members reads: the list from case 11 places a
#     map's two md5.c.o objects in their two libraries.
{
  printf '# Path: /b/Waddle\n# Object files:\n'
  printf '[  0] /b/libWoofEngine.a(md5.c.o)\n[  1] /b/libWoofEngine.a(md5.c.o)\n'
  printf '# Symbols:\n0x100004000\t0x00000007\t[  0] _FLAC__MD5Init\n0x100004007\t0x00000003\t[  1] _MD5_Init\n'
} > "$TMP/md5.map"
"$SUMMARY" "$TMP/md5.map" --members "$TMP/members.out" > "$TMP/out12" \
  || fail "the summary could not read the list --write-members wrote"
expect_row "$TMP/out12" "libFLAC" "7 0 0"
expect_row "$TMP/out12" "Woof" "3 0 0"
pass "the list --write-members writes is the one --members reads"

# 13. A failing nm, a path that is not there and a directory with no archive
#     are refused: a short list would quietly move a library's bytes to the
#     "in no listed library" row.
members_refused() { # description, args...
    local what="$1" status=0; shift
    write_members "$@" > "$TMP/refused.out" 2> "$TMP/refused.err" || status=$?
    [ "$status" = 2 ] || fail "$what: expected exit 2, got $status ($(cat "$TMP/refused.err"))"
    grep -q '^error: ' "$TMP/refused.err" || fail "$what: no error line: $(cat "$TMP/refused.err")"
}
members_refused "an archive nm cannot read" "$TMP/lib/libbroken.a"
members_refused "a path that does not exist" "$TMP/lib/libgone.a"
members_refused "a directory with no archive" "$TMP/empty"
pass "--write-members refuses an unreadable archive, a missing path and an empty directory"

echo "All link-map-summary tests passed."
