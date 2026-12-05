#!/bin/bash
# Refuses a built Waddle.app whose privacy manifest does not match the
# required-reason APIs its machine code references: a category the binary
# uses and PrivacyInfo.xcprivacy does not declare, or one it declares and
# nothing in the binary uses.
#
# Issue #564 bought it. The overlay's ProcessInfo.systemUptime and the
# engine's mach_absolute_time (SDL's timer) are both System boot time APIs,
# and shipped for two months with no SystemBootTime entry; nothing looked at
# the binary, and a source grep of App/Sources alone cannot see the engine or
# the vendored libraries, which are statically linked into the app.
#
# Usage: Scripts/check-required-reason-apis.sh path/to/Waddle.app
#
# What it reads, for every Mach-O file in the bundle (the executable, a
# Debug build's Waddle.debug.dylib, any embedded framework):
#   - its undefined symbols (`nm -u`): C functions, Objective-C classes and
#     exported constants come from the system, so every reference to one is
#     undefined in the linked image, whichever library made it;
#   - the same, Swift-demangled, for Swift overlay accessors such as
#     URLResourceValues.volumeAvailableCapacityForImportantUsage;
#   - its Objective-C selector names (__TEXT,__objc_methname), because a
#     method such as -[NSProcessInfo systemUptime] is sent, never linked.
# and the manifest is the copy inside the bundle, the one Apple reads.
#
# The API list is Apple's, "Describing use of required reason API"
# (developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api),
# read 2026-12-05. getattrlist and its relatives are on both the file
# timestamp and the disk space lists, so a reference to one requires both.
# Reasons are not judged: whether 35F9.1 fits is a human question.
#
# A failure means the manifest is wrong for this binary: declare the
# category with its reason (and a comment naming the user), or remove the
# declaration. It never skips: an unreadable bundle, a missing manifest or a
# failing nm/otool is an error, because a guard that read nothing would pass.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

err() { echo "error: $*" >&2; exit 2; }

[ $# -eq 1 ] || err "usage: $0 path/to/Waddle.app"
APP="$1"
[ -d "$APP" ] || err "no app bundle at $APP"
MANIFEST="$APP/PrivacyInfo.xcprivacy"
[ -f "$MANIFEST" ] || err "the bundle has no PrivacyInfo.xcprivacy at its root: $MANIFEST"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# category <TAB> kind <TAB> name
#   sym  an undefined symbol, exactly (leading underscore included)
#   sel  an Objective-C selector, exactly
#   swift  a substring of an undefined Swift symbol, demangled with
#          --simplified (which drops the module name)
cat > "$TMP/apis" <<'EOF'
FileTimestamp	sym	_stat
FileTimestamp	sym	_fstat
FileTimestamp	sym	_fstatat
FileTimestamp	sym	_lstat
FileTimestamp	sym	_stat64
FileTimestamp	sym	_fstat64
FileTimestamp	sym	_lstat64
FileTimestamp	sym	_getattrlist
FileTimestamp	sym	_fgetattrlist
FileTimestamp	sym	_getattrlistat
FileTimestamp	sym	_getattrlistbulk
FileTimestamp	sym	_NSFileCreationDate
FileTimestamp	sym	_NSFileModificationDate
FileTimestamp	sym	_NSURLCreationDateKey
FileTimestamp	sym	_NSURLContentModificationDateKey
FileTimestamp	sel	fileCreationDate
FileTimestamp	sel	fileModificationDate
FileTimestamp	swift	URLResourceValues.creationDate
FileTimestamp	swift	URLResourceValues.contentModificationDate
SystemBootTime	sym	_mach_absolute_time
SystemBootTime	sel	systemUptime
DiskSpace	sym	_statfs
DiskSpace	sym	_fstatfs
DiskSpace	sym	_statfs64
DiskSpace	sym	_fstatfs64
DiskSpace	sym	_statvfs
DiskSpace	sym	_fstatvfs
DiskSpace	sym	_getattrlist
DiskSpace	sym	_fgetattrlist
DiskSpace	sym	_getattrlistat
DiskSpace	sym	_NSFileSystemFreeSize
DiskSpace	sym	_NSFileSystemSize
DiskSpace	sym	_NSURLVolumeAvailableCapacityKey
DiskSpace	sym	_NSURLVolumeAvailableCapacityForImportantUsageKey
DiskSpace	sym	_NSURLVolumeAvailableCapacityForOpportunisticUsageKey
DiskSpace	sym	_NSURLVolumeTotalCapacityKey
DiskSpace	swift	URLResourceValues.volumeAvailableCapacity
DiskSpace	swift	URLResourceValues.volumeTotalCapacity
ActiveKeyboards	sel	activeInputModes
UserDefaults	sym	_OBJC_CLASS_$_NSUserDefaults
UserDefaults	swift	AppStorage.
EOF

# Every regular file in the bundle that starts with a Mach-O or fat magic.
# By magic, not by name: the executable has no extension.
find "$APP" -type f > "$TMP/files"
: > "$TMP/machos"
while IFS= read -r f; do
    magic="$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')"
    case "$magic" in
        cffaedfe|cefaedfe|feedfacf|feedface|cafebabe|bebafeca)
            echo "$f" >> "$TMP/machos" ;;
    esac
done < "$TMP/files"
[ -s "$TMP/machos" ] || err "no Mach-O file in $APP"

: > "$TMP/syms"
: > "$TMP/swift"
: > "$TMP/sels"
while IFS= read -r f; do
    xcrun nm -u -j "$f" > "$TMP/one.nm" || err "nm failed on $f"
    cat "$TMP/one.nm" >> "$TMP/syms"
    xcrun swift-demangle --simplified < "$TMP/one.nm" > "$TMP/one.dm" \
        || err "swift-demangle failed on $f"
    cat "$TMP/one.dm" >> "$TMP/swift"
    # `otool -v` prints a cstring section as "<hex address>  <string>",
    # after a line naming the file and one naming the section. A file with
    # no such section prints only the first, which is a measured zero, not a
    # failure.
    xcrun otool -v -s __TEXT __objc_methname "$f" > "$TMP/one.sel" \
        || err "otool failed on $f"
    sed -n 's/^[0-9a-f]\{8,\}[[:space:]]\{1,\}//p' "$TMP/one.sel" >> "$TMP/sels"
done < "$TMP/machos"
# A linked iOS app with no undefined symbols at all means nm read nothing.
[ -s "$TMP/syms" ] || err "nm found no undefined symbols in $APP; refusing to read that as no API use"

: > "$TMP/used"
while IFS="$(printf '\t')" read -r cat kind name; do
    hit=""
    case "$kind" in
        sym)   if grep -Fqx -- "$name" "$TMP/syms"; then hit=1; fi ;;
        sel)   if grep -Fqx -- "$name" "$TMP/sels"; then hit=1; fi ;;
        swift) if grep -Fq -- "$name" "$TMP/swift"; then hit=1; fi ;;
        *)     err "bad API table row: $cat $kind $name" ;;
    esac
    if [ -n "$hit" ]; then
        printf '%s\t%s (%s)\n' "$cat" "$name" "$kind" >> "$TMP/used"
    fi
done < "$TMP/apis"

# The declared categories, one per array entry; plutil fails past the end.
: > "$TMP/declared"
plutil -lint -s "$MANIFEST" || err "$MANIFEST is not a valid property list"
i=0
while t="$(plutil -extract "NSPrivacyAccessedAPITypes.$i.NSPrivacyAccessedAPIType" raw -o - "$MANIFEST" 2>/dev/null)"; do
    case "$t" in
        NSPrivacyAccessedAPICategory*) echo "${t#NSPrivacyAccessedAPICategory}" >> "$TMP/declared" ;;
        *) err "manifest entry $i has an unknown API type: $t" ;;
    esac
    i=$((i + 1))
done

status=0
for cat in FileTimestamp SystemBootTime DiskSpace ActiveKeyboards UserDefaults; do
    used=""; declared=""
    if grep -q "^$cat	" "$TMP/used"; then used=1; fi
    if grep -Fqx "$cat" "$TMP/declared"; then declared=1; fi
    evidence=""
    # Only when used: grep finding nothing would fail this pipeline, and
    # under pipefail that silently ends the whole script.
    if [ -n "$used" ]; then
        evidence="$(grep "^$cat	" "$TMP/used" | cut -f2 | paste -sd, - | sed 's/,/, /g')"
    fi
    if [ -n "$used" ] && [ -n "$declared" ]; then
        echo "ok - $cat: declared, used by $evidence"
    elif [ -n "$used" ]; then
        echo "FAIL - $cat: used by $evidence, but NSPrivacyAccessedAPICategory$cat is not declared" >&2
        status=1
    elif [ -n "$declared" ]; then
        echo "FAIL - $cat: NSPrivacyAccessedAPICategory$cat is declared, but nothing in the binary uses it" >&2
        status=1
    else
        echo "ok - $cat: not used, not declared"
    fi
done
# A declared category this script does not know is a new Apple category
# or a typo; either way the table above needs a human.
while IFS= read -r cat; do
    case "$cat" in
        FileTimestamp|SystemBootTime|DiskSpace|ActiveKeyboards|UserDefaults) ;;
        *) echo "FAIL - $cat: declared, but this check has no API list for it" >&2; status=1 ;;
    esac
done < "$TMP/declared"
exit "$status"
