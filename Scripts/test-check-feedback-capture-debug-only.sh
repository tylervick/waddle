#!/bin/bash
# Tests for Scripts/check-feedback-capture-debug-only.sh.
#
# Fully HERMETIC: every case is a throwaway tree passed with --tree, and the
# app bundles are a plist beside files that start with a Mach-O magic number,
# read through a stub `xcrun` (nm, otool) on a controlled PATH. Nothing here
# reads this repository's sources or a real binary; ci.yml runs the guard on
# the real tree in the same step.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# nm answers from $FIXTURES/<basename>.nm, otool -L from <basename>.libs.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/xcrun" <<'STUB'
#!/bin/bash
if [ "$1" = nm ] && [ "$2" = -u ] && [ "$3" = -j ] && [ $# -eq 4 ]; then
    [ -z "${NM_FAIL:-}" ] || { echo "stub nm: failing" >&2; exit 1; }
    cat "$FIXTURES/$(basename "$4").nm"
    exit 0
fi
if [ "$1" = otool ] && [ "$2" = -L ] && [ $# -eq 3 ]; then
    [ -z "${OTOOL_FAIL:-}" ] || { echo "stub otool: failing" >&2; exit 1; }
    echo "$3:"
    f="$FIXTURES/$(basename "$3").libs"
    if [ -f "$f" ]; then cat "$f"; fi
    exit 0
fi
echo "stub xcrun: unhandled args: $*" >&2
exit 64
STUB
chmod +x "$TMP/bin/xcrun"

# make_tree <dir> : a clean tree. The feature refers to everything it is
# allowed to, inside `#if DEBUG`, and so does a screen of the app. Comments
# outside it name the forbidden words, because prose is not code.
make_tree() {
    local app="$1/App"
    mkdir -p "$app/Sources/FeedbackCapture" "$app/Sources/UI" "$app/Tests" "$app/UITests"
    cat > "$app/Sources/FeedbackCapture/FeedbackReport.swift" <<'SWIFT'
// FeedbackReport: a comment before the block is not code.
#if DEBUG
import PencilKit
import UIKit

struct FeedbackReport {
    struct Size { var width: Double }
    let trigger = UIApplication.userDidTakeScreenshotNotification
}

@MainActor final class ScreenshotWatcher {}
private struct Row { let title = "Add to Feedback" }
#endif
SWIFT
    cat > "$app/Sources/UI/SettingsView.swift" <<'SWIFT'
import SwiftUI

// Feedback Capture: FeedbackReport and PencilKit, in prose.
/* ScreenshotWatcher /* nested */ userDidTakeScreenshotNotification */
struct Size { var height: Double }
struct Row {}
struct FeedbackReportsLink {}
struct SettingsView {
    let link = "https://example.com//Feedback"
    #if DEBUG
    let title = "Feedback Capture"
    #if os(iOS)
    let watcher = ScreenshotWatcher()
    #endif
    #endif
    #if DEBUG && os(iOS)
    var report: FeedbackReport?
    #endif
}
SWIFT
    echo 'let t = FeedbackReport.self; let s = "Add to Feedback"' > "$app/Tests/ReportTests.swift"
    echo 'let s = "Feedback Reports"' > "$app/UITests/ReportUITests.swift"
    cat > "$app/project.yml" <<'YML'
targets:
  Waddle:
    info:
      properties:
        # No NSPhotoLibraryUsageDescription: the feedback capture needs none.
        NSBluetoothAlwaysUsageDescription: Controllers.
YML
}

# make_app <dir> : a clean Release bundle, <dir>/Waddle.app.
make_app() {
    mkdir -p "$1/fixtures" "$1/Waddle.app"
    cat > "$1/Waddle.app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>Waddle</string></dict></plist>
PLIST
    printf '\xcf\xfa\xed\xfe\0Send feedback\0FeedbackReportsLink\0' > "$1/Waddle.app/Waddle"
    echo _objc_msgSend > "$1/fixtures/Waddle.nm"
}

run() { # tree [app-dir] ; output in $OUT, status in $STATUS
    local tree="$1" apps="${2:-}"
    STATUS=0
    OUT="$(env PATH="$TMP/bin:/usr/bin:/bin" FIXTURES="$apps/fixtures" \
        "$ROOT/Scripts/check-feedback-capture-debug-only.sh" --tree "$tree" \
        ${apps:+"$apps/Waddle.app"} 2>&1)" || STATUS=$?
}
expect() { # status, fixed string in the output, what is being tested
    [ "$STATUS" -eq "$1" ] || fail "$3: exit $STATUS, not $1; got: $OUT"
    case "$OUT" in *"$2"*) ;; *) fail "$3: no \"$2\" in: $OUT" ;; esac
}
new() { T="$TMP/$1"; make_tree "$T"; make_app "$T"; }
SRC=App/Sources
REPORT=$SRC/FeedbackCapture/FeedbackReport.swift
SETTINGS=$SRC/UI/SettingsView.swift

# 1. The clean tree, and a clean bundle. Everything below changes one thing
#    in this fixture, so this is what makes each of those failures mean
#    something. It also holds the near misses: prose, nested and private
#    types with everyday names, longer names that contain a feature name,
#    and tests, which never ship.
new clean
run "$T"; expect 0 "types: FeedbackReport, ScreenshotWatcher)" "clean tree"
run "$T" "$T"; expect 0 "none of it is in" "clean tree and bundle"
pass "a clean tree and a clean bundle pass"

# 2. A feature file with its `#if DEBUG` removed.
new unwrapped
sed -i.bak -e '/^#if DEBUG$/d' -e '/^#endif$/d' "$T/$REPORT"
run "$T"; expect 1 "$REPORT:2: code outside #if DEBUG" "no #if at all"
# 2b. Wrapped, with one declaration left after the #endif.
new trailing
echo 'extension Int {}' >> "$T/$REPORT"
run "$T"; expect 1 "$REPORT:14: code outside" "code after the #endif"
# 2c. A new file in the folder is a file of the feature, at any depth.
new newfile
mkdir "$T/$SRC/FeedbackCapture/Banner"
echo 'let x = 1' > "$T/$SRC/FeedbackCapture/Banner/New.swift"
run "$T"; expect 1 "Banner/New.swift:1: code outside" "a new unwrapped file"
pass "a feature file not wholly inside #if DEBUG fails"

# 3. Conditions that look like DEBUG and compile in Release.
for c in 'DEBUG || OTHER_FLAG' '!DEBUG' 'DEBUG && A || B' 'DEBUGGING' 'os(iOS)'; do
    new "cond"
    { echo "#if $c"; sed -e 1,2d "$T/$REPORT"; } > "$T/new"
    mv "$T/new" "$T/$REPORT"
    run "$T"; expect 1 "$REPORT:2: code outside" "#if $c"
done
# 3b. The #else of a DEBUG block is the Release half.
new else
sed -i.bak 's/^import UIKit$/#else/' "$T/$REPORT"
run "$T"; expect 1 "$REPORT:6: code outside" "#else of #if DEBUG"
pass "only DEBUG, or DEBUG && something, counts as Debug-only"

# 4. References from the rest of the app, outside the conditional. The
#    notification is the issue's case; a type is found by reading the folder.
ref() { # name, line of Swift, expected report
    new "ref-$1"
    echo "$2" >> "$T/$SETTINGS"
    run "$T"; expect 1 "$SETTINGS:20: $3" "$2"
}
ref notification 'let n = UIApplication.userDidTakeScreenshotNotification' 'userDidTakeScreenshotNotification outside'
ref rawname 'let n = "UIApplicationUserDidTakeScreenshotNotification"' 'the string "UIApplicationUser'
ref pencil 'import PencilKit' 'PencilKit outside'
ref type 'let w = ScreenshotWatcher()' 'ScreenshotWatcher outside'
ref capture 'let t = "Feedback Capture"' 'the string "Feedback Capture"'
ref reports 'let t = "Feedback Reports"' 'the string "Feedback Reports"'
ref add 'let t = "Add to Feedback"' 'the string "Add to Feedback"'
# 4b. An interpolation is code, though it sits in a string; and a quote or a
#     comment marker inside a string hides nothing that follows it.
ref interpolation 'let t = "n: \(FeedbackReport.count(of: (1)))"' 'FeedbackReport outside'
ref raw 'let t = #"a " // \(x)"#; let w = ScreenshotWatcher()' 'ScreenshotWatcher outside'
ref escaped 'let t = "\" /*"; let w = ScreenshotWatcher()' 'ScreenshotWatcher outside'
# 4c. A quote in a regex literal opens no string. A division is not a
#     regex, so it hides no string that follows it on the line.
ref regex 'let r = /"/; let w = ScreenshotWatcher()' 'ScreenshotWatcher outside'
ref extregex 'let r = #/a"b/#; let w = ScreenshotWatcher()' 'ScreenshotWatcher outside'
ref keyword 'func g() -> Regex<Substring> { return /"/ }; let w = ScreenshotWatcher()' 'ScreenshotWatcher outside'
ref division 'let q = a / b; let t = "Feedback Reports"; let z = c / 2' 'the string "Feedback Reports"'
ref nospace 'let q = a/b; let t = "Feedback Reports"; let z = c/2' 'the string "Feedback Reports"'
ref call 'let q = f(a)/b; let t = "Feedback Reports"; let z = c/2' 'the string "Feedback Reports"'
new leading
printf 'let q = a\n    / b; let t = "Feedback Reports"; let z = c / 2\n' >> "$T/$SETTINGS"
run "$T"; expect 1 "$SETTINGS:21: the string \"Feedback Reports\"" "division starting a line"
new multiline-regex
printf 'let r = #/\n    a"b\n    /#; let w = ScreenshotWatcher(); let t = "Add to Feedback"\n' >> "$T/$SETTINGS"
run "$T"; expect 1 "$SETTINGS:22: ScreenshotWatcher outside" "a regex over three lines"
expect 1 "$SETTINGS:22: the string \"Add to Feedback\"" "a string after a regex over three lines"
# 4d. A Swift folder nobody has thought of yet (an app extension) ships too.
new extension
mkdir "$T/App/Share"
echo 'import PencilKit' > "$T/App/Share/Share.swift"
run "$T"; expect 1 "App/Share/Share.swift:1: PencilKit" "another source folder"
pass "a reference to the feature outside #if DEBUG fails"

# 5. Usage strings, one per permission, and PencilKit linked by hand.
for key in NSPhotoLibraryUsageDescription NSPhotoLibraryAddUsageDescription \
    NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription; do
    new "usage-$key"
    echo "        $key: For feedback." >> "$T/App/project.yml"
    run "$T"; expect 1 "App/project.yml:7: $key" "$key"
done
new link
echo "      - sdk: PencilKit.framework" >> "$T/App/project.yml"
run "$T"; expect 1 "App/project.yml:7: PencilKit" "linked PencilKit"
pass "a usage string or a linked PencilKit in project.yml fails"

# 6. Release binaries containing the feature. The tree is clean each time,
#    so only reading the binary can fail these.
for s in "Feedback Capture" "Feedback Reports" "Add to Feedback"; do
    new "bin"
    printf '\0%s\0' "$s" >> "$T/Waddle.app/Waddle"
    run "$T" "$T"; expect 1 "Waddle.app/Waddle: contains \"$s\"" "binary with $s"
done
# 6b. What is left when the strings are not there: in an optimised build
#     "Add to Feedback" is inside the instructions.
new bin-import
echo _UIApplicationUserDidTakeScreenshotNotification >> "$T/fixtures/Waddle.nm"
run "$T" "$T"; expect 1 "imports UIApplicationUserDidTakeScreenshotNotification" "imported notification"
new bin-link
echo "	/System/Library/Frameworks/PencilKit.framework/PencilKit (current version 1.0.0)" > "$T/fixtures/Waddle.libs"
run "$T" "$T"; expect 1 "Waddle.app/Waddle: links PencilKit" "linked PencilKit"
new bin-type
printf '\0ScreenshotWatcher\0' >> "$T/Waddle.app/Waddle"
run "$T" "$T"; expect 1 "contains the type ScreenshotWatcher" "type metadata"
# 6c. Not only the executable: an embedded library, and a strings table.
new bin-dylib
mkdir "$T/Waddle.app/Frameworks"
printf '\xcf\xfa\xed\xfe\0FeedbackReport\0' > "$T/Waddle.app/Frameworks/Kit"
: > "$T/fixtures/Kit.nm"
echo '"k" = "Feedback Reports";' > "$T/Waddle.app/Localizable.strings"
run "$T" "$T"; expect 1 "Frameworks/Kit: contains the type FeedbackReport" "embedded library"
expect 1 'Localizable.strings: contains "Feedback Reports"' "strings table"
pass "a bundle containing a string, type or import of the feature fails"

# 7. A missing input is an error (exit 2), never a pass.
new gone-folder; rm -r "$T/$SRC/FeedbackCapture"
run "$T"; expect 2 "no App/Sources/FeedbackCapture" "no feature folder"
new gone-files; rm "$T/$REPORT"
run "$T"; expect 2 "no Swift file in" "empty feature folder"
new gone-types; printf '#if DEBUG\nlet x = 1\n#endif\n' > "$T/$REPORT"
run "$T"; expect 2 "found no type declared" "no types to look for"
new gone-yml; rm "$T/App/project.yml"
run "$T"; expect 2 "project.yml" "no project.yml"
run "$TMP/nowhere"; expect 2 "error:" "no tree"
new gone-app; rm -r "$T/Waddle.app"
run "$T" "$T"; expect 2 "no app bundle" "no bundle"
new gone-plist; rm "$T/Waddle.app/Info.plist"
run "$T" "$T"; expect 2 "names no executable" "no Info.plist"
new gone-exe; rm "$T/Waddle.app/Waddle"
run "$T" "$T"; expect 2 "has no executable Waddle" "no executable"
new gone-macho; echo text > "$T/Waddle.app/Waddle"
run "$T" "$T"; expect 2 "is not a Mach-O file" "executable is not a binary"
# An empty argument is a caller whose lookup of the app failed.
STATUS=0; OUT="$("$ROOT/Scripts/check-feedback-capture-debug-only.sh" "" 2>&1)" || STATUS=$?
expect 2 "no app bundle" "empty bundle argument"
pass "a missing input is an error"

# 8. So is an input that cannot be read for what it is.
new bad-if; echo '#if DEBUG' >> "$T/$SETTINGS"
run "$T"; expect 2 "an #if is never closed" "unclosed #if"
new bad-endif; echo '#endif' >> "$T/$SETTINGS"
run "$T"; expect 2 "#endif without an #if" "stray #endif"
new bad-comment; echo '/* open' >> "$T/$SETTINGS"
run "$T"; expect 2 "comment is never closed" "unclosed comment"
new bad-string; echo 'let s = """' >> "$T/$SETTINGS"
run "$T"; expect 2 "string literal is never closed" "unclosed string"
new bad-regex; echo 'let r = #/a"b' >> "$T/$SETTINGS"
run "$T"; expect 2 "regex literal #/... is never closed" "unclosed regex"
new bad-nm; : > "$T/fixtures/Waddle.nm"
run "$T" "$T"; expect 2 "nm found no imports" "nm read nothing"
export NM_FAIL=1; run "$T" "$T"; unset NM_FAIL; expect 2 "nm failed" "failing nm"
new bad-otool
export OTOOL_FAIL=1; run "$T" "$T"; unset OTOOL_FAIL; expect 2 "otool failed" "failing otool"
pass "an unreadable input is an error"

echo "All check-feedback-capture-debug-only tests passed."
