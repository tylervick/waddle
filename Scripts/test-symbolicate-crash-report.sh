#!/bin/bash
# Tests for Scripts/symbolicate-crash-report.sh.
#
# Fully HERMETIC: builds a small C program with -g in a temp directory,
# makes its dSYM with dsymutil, and writes reports around offsets read from
# that binary. Nothing here touches a real archive, a real report or the
# network. It needs the Xcode command-line tools (clang, dsymutil, dwarfdump,
# atos, nm, otool), which the script under test needs too, so it runs in the
# macOS helper job only.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/Scripts/symbolicate-crash-report.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# The fixture: one function on a known line, never inlined, in a binary
# called Fixture. The line number is counted here, not read back.
cat > "$TMP/fixture.c" <<'SRC'
#include <stdio.h>

__attribute__((noinline)) int waddle_fixture_leaf(int x)
{
    return x * 3 + 1;
}

int main(int argc, char **argv)
{
    printf("%d\n", waddle_fixture_leaf(argc));
    return 0;
}
SRC
LEAF_FIRST_LINE=4
LEAF_LAST_LINE=6

# Compiled and linked in two steps: one `clang -g fixture.c -o Fixture`
# deletes its temporary object, and the debug map dsymutil follows then
# points at nothing, so the dSYM is made with no DWARF in it ("no debug
# symbols in executable") and every offset resolves to a bare `symbol + n`.
xcrun clang -g -O0 -arch arm64 -c "$TMP/fixture.c" -o "$TMP/fixture.o"
xcrun clang -arch arm64 "$TMP/fixture.o" -o "$TMP/Fixture"
if ! xcrun dsymutil "$TMP/Fixture" -o "$TMP/Fixture.dSYM" 2> "$TMP/dsymutil.err" || [ -s "$TMP/dsymutil.err" ]; then
    cat "$TMP/dsymutil.err" >&2
    fail "setup: dsymutil did not make a clean dSYM"
fi

UUID="$(xcrun dwarfdump --uuid "$TMP/Fixture.dSYM" | awk '$3 == "(arm64)" { print $2; exit }')"
[ -n "$UUID" ] || fail "setup: the fixture dSYM has no arm64 UUID"

# The function's offset from the start of the binary: its address less the
# __TEXT segment's, both read from the binary and neither from the script.
LEAF_ADDR="$(xcrun nm "$TMP/Fixture" | awk '$3 == "_waddle_fixture_leaf" { print $1; exit }')"
TEXT_ADDR="$(xcrun otool -l "$TMP/Fixture" | awk '/segname __TEXT/ { f = 1 } f && $1 == "vmaddr" { print $2; exit }')"
[ -n "$LEAF_ADDR" ] && [ -n "$TEXT_ADDR" ] || fail "setup: could not read the fixture's addresses"
OFFSET="$(printf '0x%x' $((0x$LEAF_ADDR - TEXT_ADDR + 4)))"

report() { # report <file> <uuid for the Fixture frames>
    cat > "$1" <<REPORT
Waddle crash report
App: 1.8 (392)
Signal: 11
Crashed thread (3 frames):
libsystem_kernel.dylib 0x85b8 9B1E5C2D-7A3F-3E4B-8C6D-0A1B2C3D4E5F
Fixture $OFFSET $2
dyld 0x6514 D1E2F3A4-B5C6-3D7E-8F90-A1B2C3D4E5F6
REPORT
}

# 1. A known offset comes back as its function, file and line, under the
# frame it belongs to, and the rest of the report is unchanged. The shape
# this pins: the whole point of the script, on a binary whose answer is
# known without it.
report "$TMP/good.txt" "$UUID"
out="$("$SCRIPT" "$TMP/good.txt" "$TMP/Fixture.dSYM")" || fail "1: a matching dSYM was refused"
resolved="$(printf '%s\n' "$out" | awk -v frame="Fixture $OFFSET $UUID" 'found { print; exit } $0 == frame { found = 1 }')"
case "$resolved" in
    "    waddle_fixture_leaf (in Fixture) (fixture.c:"*) ;;
    *) fail "1: the frame's next line is not the function: '$resolved'" ;;
esac
line_no="$(printf '%s' "$resolved" | sed 's/.*(fixture\.c:\([0-9]*\)).*/\1/')"
if [ "$line_no" -lt "$LEAF_FIRST_LINE" ] || [ "$line_no" -gt "$LEAF_LAST_LINE" ]; then
    fail "1: resolved to fixture.c:$line_no, outside the function's lines $LEAF_FIRST_LINE-$LEAF_LAST_LINE"
fi
for kept in "Waddle crash report" "App: 1.8 (392)" "Crashed thread (3 frames):"; do
    printf '%s\n' "$out" | grep -qxF "$kept" || fail "1: the report line '$kept' was lost"
done
pass "a known offset resolves to its function and line"

# 2. Frames of other binaries are printed as they are, with nothing under
# them: this dSYM says nothing about a system library.
after_kernel="$(printf '%s\n' "$out" | awk 'found { print; exit } /^libsystem_kernel/ { found = 1 }')"
[ "$after_kernel" = "Fixture $OFFSET $UUID" ] || fail "2: something was printed under a system frame: '$after_kernel'"
printf '%s\n' "$out" | grep -qxF "dyld 0x6514 D1E2F3A4-B5C6-3D7E-8F90-A1B2C3D4E5F6" || fail "2: a system frame was changed"
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" -eq 8 ] || fail "2: expected the 7 report lines and 1 resolved line"
pass "system frames are left alone"

# 3. A dSYM of another build is refused, before anything is resolved: atos
# would resolve the offset against it and name a wrong function.
WRONG="00000000-1111-2222-3333-444444444444"
report "$TMP/wrong.txt" "$WRONG"
status=0
out="$("$SCRIPT" "$TMP/wrong.txt" "$TMP/Fixture.dSYM" 2> "$TMP/err")" || status=$?
[ "$status" -eq 1 ] || fail "3: a dSYM with another UUID exited $status, not 1"
grep -q "not the build the report came from" "$TMP/err" || fail "3: the refusal does not say why"
grep -q "$WRONG" "$TMP/err" || fail "3: the refusal does not name the report's UUID"
grep -q "$UUID" "$TMP/err" || fail "3: the refusal does not name the dSYM's UUID"
[ -z "$out" ] || fail "3: something was printed for a refused dSYM: '$out'"
pass "a dSYM of another build is refused"

# 3b. One wrong frame among right ones refuses the whole report.
report "$TMP/mixed.txt" "$UUID"
echo "Fixture $OFFSET $WRONG" >> "$TMP/mixed.txt"
status=0
out="$("$SCRIPT" "$TMP/mixed.txt" "$TMP/Fixture.dSYM" 2>/dev/null)" || status=$?
[ "$status" -eq 1 ] && [ -z "$out" ] || fail "3b: a report with one frame of another build was resolved (exit $status)"
pass "one frame of another build refuses the report"

# 4. The UUID's case does not matter, and carriage returns are dropped: a
# report copied out of a web page or a mail still resolves.
report "$TMP/lower.txt" "$(printf '%s' "$UUID" | tr '[:upper:]' '[:lower:]')"
sed 's/$/\r/' "$TMP/lower.txt" > "$TMP/crlf.txt"
out="$("$SCRIPT" "$TMP/crlf.txt" "$TMP/Fixture.dSYM")" || fail "4: a lowercase UUID or CRLF report was refused"
printf '%s\n' "$out" | grep -q "waddle_fixture_leaf (in Fixture)" || fail "4: a CRLF report was not resolved"
pass "a pasted report resolves"

# 5. A frame with no usable offset (0x?) is printed and not handed to atos;
# a report with no frame of this binary says so and still exits 0.
printf 'Waddle crash report\nCrashed thread (2 frames):\nFixture 0x? %s\nFixture 0x? ?\n' "$UUID" > "$TMP/unknown.txt"
status=0
out="$("$SCRIPT" "$TMP/unknown.txt" "$TMP/Fixture.dSYM" 2> "$TMP/err")" || status=$?
[ "$status" -eq 1 ] || fail "5: a frame with no UUID to check was not refused (exit $status)"
printf 'Waddle crash report\nCrashed thread (1 frame):\nFixture 0x? %s\n' "$UUID" > "$TMP/unknown.txt"
out="$("$SCRIPT" "$TMP/unknown.txt" "$TMP/Fixture.dSYM")" || fail "5: a frame with no offset failed the run"
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" -eq 3 ] || fail "5: something was resolved for a frame with no offset"
printf 'Waddle crash report\nCrashed thread (1 frame):\ndyld 0x6514 D1E2F3A4-B5C6-3D7E-8F90-A1B2C3D4E5F6\n' > "$TMP/none.txt"
out="$("$SCRIPT" "$TMP/none.txt" "$TMP/Fixture.dSYM" 2> "$TMP/err")" || fail "5: a report with no frame of the binary failed"
grep -q "no Fixture frame" "$TMP/err" || fail "5: a report with nothing to resolve did not say so"
pass "frames without an offset, and reports without a frame"

# 6. Bad arguments are exit 2, each with a message: a missing argument, a
# missing report, and a path that is not a dSYM.
for args in "" "$TMP/good.txt" "$TMP/nope.txt $TMP/Fixture.dSYM" "$TMP/good.txt $TMP"; do
    status=0
    # shellcheck disable=SC2086
    "$SCRIPT" $args > /dev/null 2> "$TMP/err" || status=$?
    [ "$status" -eq 2 ] || fail "6: '$args' exited $status, not 2"
    [ -s "$TMP/err" ] || fail "6: '$args' failed without a message"
done
pass "bad arguments are refused with a message"

echo "All symbolicate-crash-report tests passed."
