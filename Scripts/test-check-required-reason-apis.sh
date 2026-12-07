#!/bin/bash
# Tests for Scripts/check-required-reason-apis.sh.
#
# Fully HERMETIC: stubs `xcrun` (nm, swift-demangle, otool) on a controlled
# PATH, and builds fake app bundles whose "Mach-O" files are four magic bytes
# with per-file nm and selector fixtures beside the bundle. Nothing here
# reads a real binary or needs Xcode; plutil is the system one.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# The stub answers for a file F from $FIXTURES/<basename F>.nm and .sel.
# `swift-demangle --simplified` is the identity, so a fixture writes Swift
# symbols already demangled. NM_FAIL / OTOOL_FAIL make the tool fail.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/xcrun" <<'STUB'
#!/bin/bash
case "$1" in
    nm)
        if [ "$2" = "-u" ] && [ "$3" = "-j" ] && [ $# -eq 4 ]; then
            [ -z "${NM_FAIL:-}" ] || { echo "stub nm: failing" >&2; exit 1; }
            f="$FIXTURES/$(basename "$4").nm"
            if [ -f "$f" ]; then cat "$f"; fi
            exit 0
        fi ;;
    swift-demangle)
        if [ "$2" = "--simplified" ] && [ $# -eq 2 ]; then cat; exit 0; fi ;;
    otool)
        if [ "$2" = "-v" ] && [ "$3" = "-s" ] && [ "$4" = "__TEXT" ] \
            && [ "$5" = "__objc_methname" ] && [ $# -eq 6 ]; then
            [ -z "${OTOOL_FAIL:-}" ] || { echo "stub otool: failing" >&2; exit 1; }
            echo "$6:"
            f="$FIXTURES/$(basename "$6").sel"
            if [ -f "$f" ]; then
                echo "Contents of (__TEXT,__objc_methname) section"
                # The real layout: a hex address, two spaces, the selector.
                awk '{ printf "%016x  %s\n", 4294967296 + NR * 16, $0 }' "$f"
            fi
            exit 0
        fi ;;
esac
echo "stub xcrun: unhandled args: $*" >&2
exit 64
STUB
chmod +x "$TMP/bin/xcrun"

# make_app <dir> <category>... : a bundle with a Mach-O executable "Waddle"
# and a manifest declaring those categories (none: an empty array).
make_app() {
    local dir="$1"; shift
    mkdir -p "$dir/fixtures" "$dir/Waddle.app"
    printf '\xcf\xfa\xed\xfe' > "$dir/Waddle.app/Waddle"
    {
        echo '<?xml version="1.0" encoding="UTF-8"?>'
        echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
        echo '<plist version="1.0"><dict><key>NSPrivacyAccessedAPITypes</key><array>'
        local c
        for c in "$@"; do
            echo "<dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategory$c</string>"
            echo "<key>NSPrivacyAccessedAPITypeReasons</key><array><string>X</string></array></dict>"
        done
        echo '</array></dict></plist>'
    } > "$dir/Waddle.app/PrivacyInfo.xcprivacy"
}

check() { # dir [VAR=value ...]
    local dir="$1"; shift
    env PATH="$TMP/bin:/usr/bin:/bin" FIXTURES="$dir/fixtures" "$@" \
        "$ROOT/Scripts/check-required-reason-apis.sh" "$dir/Waddle.app"
}

# The symbols today's Waddle.app really references, one per category it
# uses (measured on a Release iphoneos build, 2026-12-05).
real_nm() {
    printf '%s\n' _stat _mach_absolute_time _OBJC_CLASS_\$_NSUserDefaults \
        _NSURLVolumeAvailableCapacityForImportantUsageKey _objc_msgSend
}

# 1. Every used category declared, nothing else declared -> exit 0, and a
#    line for each of the five categories. The fifth line is the point: an
#    unused category once ended the script under pipefail with no message,
#    so the categories after it were never judged.
make_app "$TMP/c1" FileTimestamp SystemBootTime DiskSpace UserDefaults
real_nm > "$TMP/c1/fixtures/Waddle.nm"
out="$(check "$TMP/c1" 2>&1)" || fail "refused a matching manifest; got: $out"
for c in FileTimestamp SystemBootTime DiskSpace ActiveKeyboards UserDefaults; do
    echo "$out" | grep -q "^ok - $c: " || fail "no verdict for $c; got: $out"
done
pass "a manifest matching the binary passes, with a verdict per category"

# 2. Issue #564 itself: mach_absolute_time in the binary, SystemBootTime
#    not declared -> exit 1, naming the category and the symbol.
make_app "$TMP/c2" FileTimestamp DiskSpace UserDefaults
real_nm > "$TMP/c2/fixtures/Waddle.nm"
if out="$(check "$TMP/c2" 2>&1)"; then fail "passed an undeclared SystemBootTime; got: $out"; fi
echo "$out" | grep -q "^FAIL - SystemBootTime: used by _mach_absolute_time" \
    || fail "did not name the undeclared category and its user; got: $out"
pass "an API used but not declared fails, naming the symbol"

# 3. The other direction: declared, and nothing uses it -> exit 1.
make_app "$TMP/c3" FileTimestamp SystemBootTime DiskSpace UserDefaults ActiveKeyboards
real_nm > "$TMP/c3/fixtures/Waddle.nm"
if out="$(check "$TMP/c3" 2>&1)"; then fail "passed a declared, unused ActiveKeyboards; got: $out"; fi
echo "$out" | grep -q "^FAIL - ActiveKeyboards: .*declared, but nothing" \
    || fail "did not explain the unused declaration; got: $out"
pass "a category declared and unused fails"

# 4. A use that is only a selector. -[NSProcessInfo systemUptime] is sent,
#    never linked, so an nm-only check passes the overlay's use without a
#    declaration. The selector must be found in otool's real layout.
make_app "$TMP/c4"
printf '%s\n' _objc_msgSend > "$TMP/c4/fixtures/Waddle.nm"
printf '%s\n' init systemUptime > "$TMP/c4/fixtures/Waddle.sel"
if out="$(check "$TMP/c4" 2>&1)"; then fail "missed a selector-only use; got: $out"; fi
echo "$out" | grep -q "^FAIL - SystemBootTime: used by systemUptime (sel)" \
    || fail "did not report the selector; got: $out"
pass "a selector-only use is found"

# 4b. A selector that merely contains the name is not the API.
make_app "$TMP/c4b"
printf '%s\n' _objc_msgSend > "$TMP/c4b/fixtures/Waddle.nm"
printf '%s\n' systemUptimeOffset > "$TMP/c4b/fixtures/Waddle.sel"
out="$(check "$TMP/c4b" 2>&1)" || fail "matched a selector by substring; got: $out"
pass "selectors match exactly, not by substring"

# 5. A use that is only a Swift overlay accessor, found once demangled.
make_app "$TMP/c5"
printf '%s\n' 'URLResourceValues.volumeAvailableCapacityForImportantUsage.getter' \
    > "$TMP/c5/fixtures/Waddle.nm"
if out="$(check "$TMP/c5" 2>&1)"; then fail "missed a Swift accessor; got: $out"; fi
echo "$out" | grep -q "^FAIL - DiskSpace: used by URLResourceValues.volumeAvailableCapacity (swift)" \
    || fail "did not report the Swift accessor; got: $out"
pass "a Swift-only use is found through the demangler"

# 5b. A C symbol matches exactly: _statfs is not _stat, and _stat_helper
#     is nothing.
make_app "$TMP/c5b" DiskSpace
printf '%s\n' _statfs _stat_helper > "$TMP/c5b/fixtures/Waddle.nm"
out="$(check "$TMP/c5b" 2>&1)" || fail "matched a C symbol by prefix; got: $out"
pass "C symbols match exactly, not by prefix"

# 6. The use is in a second Mach-O. A Debug build keeps the app's code in
#    Waddle.debug.dylib, and the executable is a stub; reading only the
#    executable would see nothing there. Non-Mach-O files are ignored.
make_app "$TMP/c6"
printf '%s\n' _dyld_stub_binder > "$TMP/c6/fixtures/Waddle.nm"
printf '\xcf\xfa\xed\xfe' > "$TMP/c6/Waddle.app/Waddle.debug.dylib"
printf '%s\n' _mach_absolute_time > "$TMP/c6/fixtures/Waddle.debug.dylib.nm"
echo "_stat is mentioned in this text file" > "$TMP/c6/Waddle.app/NOTICES.md"
if out="$(check "$TMP/c6" 2>&1)"; then fail "missed a use in a second Mach-O; got: $out"; fi
echo "$out" | grep -q "^FAIL - SystemBootTime" || fail "wrong failure; got: $out"
echo "$out" | grep -q "FileTimestamp: not used" || fail "read a text file as a binary; got: $out"
pass "every Mach-O in the bundle is read, and nothing else"

# 7. getattrlist is on Apple's file timestamp AND disk space lists, so one
#    reference requires both.
make_app "$TMP/c7" FileTimestamp
printf '%s\n' _getattrlist > "$TMP/c7/fixtures/Waddle.nm"
if out="$(check "$TMP/c7" 2>&1)"; then fail "getattrlist passed with only FileTimestamp; got: $out"; fi
echo "$out" | grep -q "^FAIL - DiskSpace: used by _getattrlist" || fail "wrong failure; got: $out"
pass "an API on two lists requires both categories"

# 8. Fail closed, never skip: nm or otool failing is an error (exit 2),
#    not an empty answer.
make_app "$TMP/c8" FileTimestamp SystemBootTime DiskSpace UserDefaults
real_nm > "$TMP/c8/fixtures/Waddle.nm"
set +e
check "$TMP/c8" NM_FAIL=1 > "$TMP/out8" 2>&1; s1=$?
check "$TMP/c8" OTOOL_FAIL=1 > "$TMP/out8b" 2>&1; s2=$?
set -e
[ "$s1" -eq 2 ] || fail "nm failing gave exit $s1, not 2: $(cat "$TMP/out8")"
[ "$s2" -eq 2 ] || fail "otool failing gave exit $s2, not 2: $(cat "$TMP/out8b")"
pass "a failing nm or otool is an error"

# 8b. nm succeeding with nothing at all is also an error: no linked iOS
#     app has zero imports, so it means nothing was read.
make_app "$TMP/c8b"
: > "$TMP/c8b/fixtures/Waddle.nm"
set +e; check "$TMP/c8b" > "$TMP/out8c" 2>&1; s=$?; set -e
[ "$s" -eq 2 ] || fail "empty nm output gave exit $s, not 2: $(cat "$TMP/out8c")"
pass "no undefined symbols at all is an error, not a clean binary"

# 9. No manifest in the bundle, or no Mach-O in it -> error.
make_app "$TMP/c9"
real_nm > "$TMP/c9/fixtures/Waddle.nm"
rm "$TMP/c9/Waddle.app/PrivacyInfo.xcprivacy"
set +e; check "$TMP/c9" > "$TMP/out9" 2>&1; s=$?; set -e
[ "$s" -eq 2 ] || fail "a bundle with no manifest gave exit $s: $(cat "$TMP/out9")"
make_app "$TMP/c9b"
rm "$TMP/c9b/Waddle.app/Waddle"
set +e; check "$TMP/c9b" > "$TMP/out9b" 2>&1; s=$?; set -e
[ "$s" -eq 2 ] || fail "a bundle with no Mach-O gave exit $s: $(cat "$TMP/out9b")"
pass "a bundle with no manifest or no binary is an error"

# 10. A declared category the check has no list for fails: a typo, or a
#     new Apple category the table must learn.
make_app "$TMP/c10" FileTimestamp SystemBootTime DiskSpace UserDefaults SystemBootTme
real_nm > "$TMP/c10/fixtures/Waddle.nm"
if out="$(check "$TMP/c10" 2>&1)"; then fail "passed an unknown category; got: $out"; fi
echo "$out" | grep -q "^FAIL - SystemBootTme: declared, but this check has no API list" \
    || fail "wrong failure; got: $out"
pass "an unknown declared category fails"

echo "All check-required-reason-apis tests passed."
