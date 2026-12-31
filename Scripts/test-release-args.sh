#!/bin/bash
# Tests that Scripts/archive.sh and Scripts/upload.sh assemble correct
# command lines, and -- critically -- that they still work with NO new env
# vars set.
#
# Why this test exists: macOS /bin/bash is 3.2.57, where `set -u` treats
# "${ARR[@]}" on an EMPTY array as an unbound variable and aborts. The
# natural implementation (build an array, append conditionally, expand)
# therefore breaks the LOCAL release path -- the exact case the design
# claims is unchanged -- while CI, which always sets the env, never notices.
# The guarded expansion "${ARR[@]+"${ARR[@]}"}" is what makes it safe.
#
# archive.sh is invoked with ARCHIVE_PRINT_ONLY=1 so it prints its command
# lines and exits before doing any work. It cannot be stubbed via PATH: the
# export step deliberately runs `PATH="/usr/bin:$PATH" xcodebuild`, which
# would find the real binary ahead of any stub.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# Force bash 3.2 explicitly -- a newer bash on PATH would hide the bug.
BASH32=/bin/bash
"$BASH32" --version | head -1 | grep -q 'version 3\.2' \
  || echo "warn: $BASH32 is not 3.2; the empty-array case may not be exercised"

run_archive() { env -u ASC_KEY_PATH -u ASC_KEY_ID -u ASC_ISSUER_ID \
                    -u BUILD_NUMBER -u EXPORT_OPTIONS_PLIST \
                    ARCHIVE_PRINT_ONLY=1 "$@" "$BASH32" "$ROOT/Scripts/archive.sh"; }

# 1. THE REGRESSION GUARD. No new env set -> must not abort on the empty array.
OUT="$(run_archive 2>&1)" || fail "archive.sh aborted with no env set: $OUT"
pass "archive.sh survives with no new env set (bash 3.2 empty array)"

# 2. With nothing set, no auth flags and no version override leak in.
case "$OUT" in
  *-authenticationKey*) fail "auth flags present with no ASC env set" ;;
  *CURRENT_PROJECT_VERSION*) fail "version override present with no BUILD_NUMBER" ;;
esac
grep -q "App/ExportOptions.plist" <<<"$OUT" || fail "default export plist not used"
pass "no env -> no auth flags, no version override, default export plist"

# 2b. THE LINK MAP (issue #780). The archive is the only Release link CI
#     makes, so it is the one place a map of the shipped binary can come from:
#     the archive line must turn the map on and name where it goes, and the
#     export line, which links nothing, must not carry either setting.
#     The path must be per target, spelled with a literal $(TARGET_NAME) for
#     xcodebuild to expand. A command-line setting reaches the ZIPFoundation
#     package target too, which links its own ZIPFoundation.o, and one fixed
#     file name for both targets fails the build with "Multiple commands
#     produce" (measured while writing this; see the learning).
ARCHIVE_LINE="$(grep '^ARCHIVE: ' <<<"$OUT")"
EXPORT_LINE="$(grep '^EXPORT: ' <<<"$OUT")"
grep -qF ' LD_GENERATE_MAP_FILE=YES ' <<<"$ARCHIVE_LINE" \
  || fail "the archive line does not turn the link map on: $ARCHIVE_LINE"
grep -qF " LD_MAP_FILE_PATH=$ROOT/Vendor/archive/\$(TARGET_NAME)-LinkMap.txt " <<<"$ARCHIVE_LINE" \
  || fail "the archive line does not write the link map to Vendor/archive, per target: $ARCHIVE_LINE"
case "$EXPORT_LINE" in
  *LD_GENERATE_MAP_FILE*|*LD_MAP_FILE_PATH*) fail "link-map settings on the export line: $EXPORT_LINE" ;;
esac
pass "the archive line carries the link-map settings, per target; the export line has none"

# 3. All three ASC vars set -> auth flags on BOTH xcodebuild lines.
OUT3="$(ARCHIVE_PRINT_ONLY=1 ASC_KEY_PATH=/tmp/k.p8 ASC_KEY_ID=KEYID \
        ASC_ISSUER_ID=ISSUER "$BASH32" "$ROOT/Scripts/archive.sh" 2>&1)" \
  || fail "archive.sh failed with ASC env set"
[ "$(grep -c -- '-authenticationKeyPath /tmp/k.p8' <<<"$OUT3")" -eq 2 ] \
  || fail "expected auth flags on BOTH archive and export lines"
grep -q -- '-authenticationKeyID KEYID' <<<"$OUT3" || fail "missing key id"
grep -q -- '-authenticationKeyIssuerID ISSUER' <<<"$OUT3" || fail "missing issuer id"
pass "ASC env -> auth flags on both xcodebuild invocations"

# 4. Partial ASC env must NOT produce half-configured auth flags.
OUT4="$(ARCHIVE_PRINT_ONLY=1 ASC_KEY_ID=KEYID "$BASH32" "$ROOT/Scripts/archive.sh" 2>&1)" \
  || fail "archive.sh failed with partial ASC env"
case "$OUT4" in *-authenticationKey*) fail "auth flags added from partial env" ;; esac
pass "partial ASC env -> no auth flags"

# 5. BUILD_NUMBER -> version override on the ARCHIVE line only.
OUT5="$(ARCHIVE_PRINT_ONLY=1 BUILD_NUMBER=201 "$BASH32" "$ROOT/Scripts/archive.sh" 2>&1)" \
  || fail "archive.sh failed with BUILD_NUMBER set"
grep -q 'CURRENT_PROJECT_VERSION=201' <<<"$OUT5" || fail "version override missing"
[ "$(grep -c 'CURRENT_PROJECT_VERSION=201' <<<"$OUT5")" -eq 1 ] \
  || fail "version override should appear once (archive only), not on export"
pass "BUILD_NUMBER -> version override on the archive line only"

# 6. -allowProvisioningUpdates must be on export ONLY, never on archive.
#    On the archive step with automatic signing it can mint a distribution
#    certificate; Apple caps those at 2-3 and cleanup is manual revocation.
[ "$(grep -c -- '-allowProvisioningUpdates' <<<"$OUT3")" -eq 1 ] \
  || fail "-allowProvisioningUpdates must appear exactly once (export only)"
grep -q -- '-exportArchive.*-allowProvisioningUpdates\|-allowProvisioningUpdates.*-exportArchive' <<<"$OUT3" \
  || fail "-allowProvisioningUpdates is not on the export line"
pass "-allowProvisioningUpdates confined to the export step"

# 7. EXPORT_OPTIONS_PLIST override is honoured.
OUT7="$(ARCHIVE_PRINT_ONLY=1 EXPORT_OPTIONS_PLIST=App/ExportOptions-ci.plist \
        "$BASH32" "$ROOT/Scripts/archive.sh" 2>&1)" || fail "archive.sh failed with plist override"
grep -q 'App/ExportOptions-ci.plist' <<<"$OUT7" || fail "export plist override ignored"
pass "EXPORT_OPTIONS_PLIST override honoured"

# --- archive.sh's guards before the archive ------------------------------
# archive.sh cannot be run for real here (see the header), but everything it
# does BEFORE its first xcodebuild can: a copy of it in a throwaway tree finds
# that tree's Scripts/ through its own ROOT, so the guards beside it are
# stubs that log their arguments, xcodegen is a stub that logs and succeeds
# (or fails, for 7e, while $TMP/xcodegen.fail exists), and xcodebuild is a
# stub that logs, records where it was run from, and fails, which ends the
# run where the real work would begin (or succeeds, for 7f, while
# $TMP/xcodebuild.ok exists).
FAKE="$TMP/tree"
mkdir -p "$FAKE/Scripts" "$FAKE/App" "$TMP/guardbin"
cp "$ROOT/Scripts/archive.sh" "$FAKE/Scripts/archive.sh"
cat > "$FAKE/Scripts/check-engine-fresh.sh" <<STUB
#!/bin/sh
echo "fresh" >> "$TMP/guard.log"
STUB
cat > "$FAKE/Scripts/check-bundled-notices.sh" <<STUB
#!/bin/sh
echo "notices \$* tree=\${BUNDLED_NOTICES_TREE-unset}" >> "$TMP/guard.log"
exit "\$(cat "$TMP/notices.status")"
STUB
cat > "$TMP/guardbin/xcodegen" <<STUB
#!/bin/sh
echo "xcodegen \$*" >> "$TMP/guard.log"
if [ -f "$TMP/xcodegen.fail" ]; then
  echo "stub xcodegen: the spec is broken" >&2
  exit 65
fi
STUB
cat > "$TMP/guardbin/xcodebuild" <<STUB
#!/bin/sh
echo "xcodebuild \$*" >> "$TMP/guard.log"
pwd -P > "$TMP/xcodebuild.cwd"
if [ -f "$TMP/xcodebuild.map" ]; then
  mkdir -p "$FAKE/Vendor/archive"
  echo "# Path: stub" > "$FAKE/Vendor/archive/Waddle-LinkMap.txt"
fi
if [ -f "$TMP/xcodebuild.ok" ]; then exit 0; fi
exit 64
STUB
cat > "$FAKE/Scripts/link-map-summary.py" <<STUB
#!/bin/sh
echo "members \$*" >> "$TMP/guard.log"
echo "stub members"
exit 1
STUB
cat > "$FAKE/Scripts/check-required-reason-apis.sh" <<STUB
#!/bin/sh
echo "apis \$*" >> "$TMP/guard.log"
STUB
cat > "$FAKE/Scripts/check-feedback-capture-debug-only.sh" <<STUB
#!/bin/sh
echo "feedback \$*" >> "$TMP/guard.log"
exit 1
STUB
cat > "$FAKE/Scripts/check-crash-report-endpoint.sh" <<STUB
#!/bin/sh
echo "endpoint \$*" >> "$TMP/guard.log"
if [ "\$1" = --print ]; then echo "https://stub.example.test/v1/crash-report"; fi
STUB
chmod +x "$FAKE/Scripts/"*.sh "$FAKE/Scripts/"*.py "$TMP/guardbin/"*
run_fake_archive() { env -u ASC_KEY_PATH -u ASC_KEY_ID -u ASC_ISSUER_ID \
                         -u BUILD_NUMBER -u EXPORT_OPTIONS_PLIST -u ARCHIVE_PRINT_ONLY \
                         PATH="$TMP/guardbin:/usr/bin:/bin" "$@" \
                         "$BASH32" "$FAKE/Scripts/archive.sh"; }

# 7a. THE ISSUE #633 GUARD. The release job built every engine library from
#     source and uploaded the result without ever checking the notices
#     against those trees. A failing notices check must stop archive.sh
#     before xcodegen and xcodebuild, and it must be asked with
#     --require-build: without the flag a missing tree is a `skip -` and
#     exit 0, which is the unchecked upload again.
: > "$TMP/guard.log"; echo 1 > "$TMP/notices.status"
if run_fake_archive > "$TMP/g7a" 2>&1; then
  fail "archive.sh carried on past a failing bundled-notices check"
fi
[ "$(cat "$TMP/guard.log")" = "fresh
notices --require-build tree=unset" ] \
  || fail "a failing notices check should be the last thing archive.sh runs; ran: $(cat "$TMP/guard.log")"
pass "a failing bundled-notices check stops archive.sh before xcodegen and xcodebuild"

# 7b. A passing check lets it through to the build, in that order: the
#     guards, then xcodegen, then the archive. (The stub xcodebuild ends the
#     run.) Without this, 7a would also pass on an archive.sh that died for
#     some other reason.
: > "$TMP/guard.log"; echo 0 > "$TMP/notices.status"
if run_fake_archive > "$TMP/g7b" 2>&1; then
  fail "the stub xcodebuild should have ended the run"
fi
[ "$(sed -n 1,3p "$TMP/guard.log")" = "fresh
notices --require-build tree=unset
xcodegen generate" ] \
  || fail "expected the guards, then xcodegen; ran: $(cat "$TMP/guard.log")"
# The archive is the one build given the crash report address, and it is the
# one the endpoint script prints, passed whole to xcodebuild's archive.
[ "$(sed -n 4p "$TMP/guard.log")" = "endpoint --print" ] \
  || fail "expected the address to be asked for after xcodegen; ran: $(cat "$TMP/guard.log")"
[ "$(sed -n 5p "$TMP/guard.log" | cut -d' ' -f1)" = xcodebuild ] \
  || fail "expected the archive after the guards; ran: $(cat "$TMP/guard.log")"
case "$(sed -n 5p "$TMP/guard.log")" in
  *" WADDLE_CRASH_REPORT_URL=https://stub.example.test/v1/crash-report archive") ;;
  *) fail "the archive was not given the printed address: $(sed -n 5p "$TMP/guard.log")" ;;
esac
# And the link-map settings (issue #780) are on the command that is run, not
# only on the line ARCHIVE_PRINT_ONLY prints (case 2b): the two are written
# separately in archive.sh and could drift.
FAKEROOT="$(cd "$FAKE" && pwd)"
case "$(sed -n 5p "$TMP/guard.log")" in
  *" LD_GENERATE_MAP_FILE=YES LD_MAP_FILE_PATH=$FAKEROOT/Vendor/archive/\$(TARGET_NAME)-LinkMap.txt "*) ;;
  *) fail "the archive was not given the link-map settings: $(sed -n 5p "$TMP/guard.log")" ;;
esac
[ "$(cat "$TMP/xcodebuild.cwd")" = "$(cd "$FAKE" && pwd -P)" ] \
  || fail "the archive must run from the repo root, where App/Waddle.xcodeproj resolves; ran from: $(cat "$TMP/xcodebuild.cwd")"
pass "a passing bundled-notices check lets archive.sh go on to the build, from the repo root"

# 7c. BUNDLED_NOTICES_TREE is the guard's test hook and points it at another
#     checkout. Left exported in a release shell it would vouch for the wrong
#     tree, so archive.sh must not pass it on.
: > "$TMP/guard.log"
run_fake_archive BUNDLED_NOTICES_TREE="$TMP/elsewhere" > "$TMP/g7c" 2>&1 || true
grep -qx 'notices --require-build tree=unset' "$TMP/guard.log" \
  || fail "archive.sh passed BUNDLED_NOTICES_TREE on to the notices check: $(cat "$TMP/guard.log")"
pass "archive.sh checks its own tree even with BUNDLED_NOTICES_TREE exported"

# 7d. ARCHIVE_PRINT_ONLY prints and runs nothing: no guard, no build. With
#     the notices stub set to fail, a guard that ran would also fail the run.
: > "$TMP/guard.log"; echo 1 > "$TMP/notices.status"
OUT7D="$(run_fake_archive ARCHIVE_PRINT_ONLY=1 2>&1)" \
  || fail "ARCHIVE_PRINT_ONLY=1 failed: $OUT7D"
grep -q '^ARCHIVE: ' <<<"$OUT7D" || fail "ARCHIVE_PRINT_ONLY=1 printed no ARCHIVE line"
[ ! -s "$TMP/guard.log" ] || fail "ARCHIVE_PRINT_ONLY=1 ran: $(cat "$TMP/guard.log")"
pass "ARCHIVE_PRINT_ONLY prints without running any guard"

# 7e. THE ISSUE #663 GUARD. `cd App && xcodegen generate && cd ROOT` is an
#     `&&` list, and a failure inside one does not trip `set -e`: a failing
#     xcodegen let archive.sh carry on, still inside App/, to an xcodebuild
#     that reported "'App/Waddle.xcodeproj' does not exist". The run failed
#     either way; what was wrong is that the last error a release read was
#     not the real one. A failing xcodegen must end the run there, with its
#     own message the last thing printed and xcodebuild never reached. (7b
#     pins the other half: a successful xcodegen leaves the archive running
#     from the repo root.)
: > "$TMP/guard.log"; echo 0 > "$TMP/notices.status"; : > "$TMP/xcodegen.fail"
if run_fake_archive > "$TMP/g7e" 2>&1; then
  fail "archive.sh succeeded with a failing xcodegen"
else
  STATUS7E=$?
fi
rm -f "$TMP/xcodegen.fail"
if grep -q '^xcodebuild' "$TMP/guard.log"; then
  fail "archive.sh carried on to xcodebuild past a failing xcodegen; ran: $(cat "$TMP/guard.log")"
fi
[ "$(tail -n 1 "$TMP/guard.log")" = "xcodegen generate" ] \
  || fail "expected the run to reach xcodegen and end there; ran: $(cat "$TMP/guard.log")"
[ "$STATUS7E" = 65 ] \
  || fail "archive.sh should exit with xcodegen's status 65, got $STATUS7E"
[ "$(tail -n 1 "$TMP/g7e")" = "stub xcodegen: the spec is broken" ] \
  || fail "xcodegen's error should be the last thing printed; output: $(cat "$TMP/g7e")"
pass "a failing xcodegen stops archive.sh with its own error, before xcodebuild"

# 7f. THE ISSUE #689 GUARD. No CI job builds Release, so the archive is the
#     only Release binary anything looks at: the feedback capture check must
#     be given that bundle, and its failure must stop the run before the
#     export that makes an uploadable .ipa.
: > "$TMP/guard.log"; echo 0 > "$TMP/notices.status"; : > "$TMP/xcodebuild.ok"
if run_fake_archive > "$TMP/g7f" 2>&1; then
  fail "archive.sh carried on past a failing feedback capture check"
fi
rm -f "$TMP/xcodebuild.ok"
APP7F="$(cd "$FAKE" && pwd)/Vendor/archive/Waddle.xcarchive/Products/Applications/Waddle.app"
[ "$(tail -n 2 "$TMP/guard.log")" = "apis $APP7F
feedback $APP7F" ] \
  || fail "the feedback capture check should read the archived app and end the run; ran: $(cat "$TMP/guard.log")"
pass "a failing feedback capture check stops archive.sh before the export"

# 7g. THE CRASH REPORT ADDRESS. The same reasoning: the archive is the only
#     Release Info.plist anything reads, so the endpoint check must be given
#     that bundle with --archive, after the other two, and its failure must
#     stop the run before the export.
cat > "$FAKE/Scripts/check-feedback-capture-debug-only.sh" <<STUB
#!/bin/sh
echo "feedback \$*" >> "$TMP/guard.log"
STUB
cat > "$FAKE/Scripts/check-crash-report-endpoint.sh" <<STUB
#!/bin/sh
echo "endpoint \$*" >> "$TMP/guard.log"
if [ "\$1" = --print ]; then echo "https://stub.example.test/v1/crash-report"; exit 0; fi
exit 1
STUB
: > "$TMP/guard.log"; echo 0 > "$TMP/notices.status"; : > "$TMP/xcodebuild.ok"
if run_fake_archive > "$TMP/g7g" 2>&1; then
  fail "archive.sh carried on past a failing crash report endpoint check"
fi
rm -f "$TMP/xcodebuild.ok"
[ "$(tail -n 3 "$TMP/guard.log")" = "apis $APP7F
feedback $APP7F
endpoint --archive $APP7F" ] \
  || fail "the endpoint check should read the archived app with --archive and end the run; ran: $(cat "$TMP/guard.log")"
pass "a failing crash report endpoint check stops archive.sh before the export"

# 7h. THE LINK MAP (issue #780). testflight.yml uploads the map the archive
#     wrote, and the archive is the only Release link there is: an archive
#     that wrote none must end the run before the export, saying so. A map
#     left behind by an EARLIER archive must not satisfy this, so one is
#     planted first; archive.sh has to remove it before it builds. (The stub
#     xcodebuild writes a map only while $TMP/xcodebuild.map exists.)
cat > "$FAKE/Scripts/check-crash-report-endpoint.sh" <<STUB
#!/bin/sh
echo "endpoint \$*" >> "$TMP/guard.log"
if [ "\$1" = --print ]; then echo "https://stub.example.test/v1/crash-report"; fi
STUB
mkdir -p "$FAKE/Vendor/archive"
echo "# Path: a map from an earlier archive" > "$FAKE/Vendor/archive/Waddle-LinkMap.txt"
echo "stale" > "$FAKE/Vendor/archive/WoofEngine-members.tsv"
: > "$TMP/guard.log"; echo 0 > "$TMP/notices.status"; : > "$TMP/xcodebuild.ok"
if run_fake_archive > "$TMP/g7h" 2>&1; then
  fail "archive.sh carried on with no link map from this archive"
fi
[ "$(tail -n 1 "$TMP/guard.log")" = "endpoint --archive $APP7F" ] \
  || fail "a missing link map should end the run after the archive's guards, before anything else; ran: $(cat "$TMP/guard.log")"
grep -q "wrote no link map at $FAKEROOT/Vendor/archive/Waddle-LinkMap.txt" "$TMP/g7h" \
  || fail "a missing link map should be reported by path; output: $(cat "$TMP/g7h")"
[ ! -e "$FAKE/Vendor/archive/WoofEngine-members.tsv" ] \
  || fail "an earlier archive's members list was left in place"
pass "an archive that writes no link map stops archive.sh before the export, even with a stale map present"

# 7i. With a map, the list that splits it by library is written next, from
#     the two build trees the engine archive was merged from (the map names
#     every engine object libWoofEngine.a(name.o), whichever library it is
#     from), and a failure to write it ends the run before the export. The
#     stub fails, so this also stops short of the export's real xcodebuild.
: > "$TMP/guard.log"; : > "$TMP/xcodebuild.map"
if run_fake_archive > "$TMP/g7i" 2>&1; then
  fail "archive.sh carried on past a failing members list"
fi
rm -f "$TMP/xcodebuild.ok" "$TMP/xcodebuild.map"
[ "$(tail -n 2 "$TMP/guard.log")" = "endpoint --archive $APP7F
members --write-members Woof=$FAKEROOT/Vendor/build/woof-iphoneos $FAKEROOT/Vendor/out/iphoneos/lib" ] \
  || fail "expected the members list after the archive's guards, then nothing; ran: $(cat "$TMP/guard.log")"
[ "$(cat "$FAKE/Vendor/archive/WoofEngine-members.tsv")" = "stub members" ] \
  || fail "the members list was not written beside the link map"
pass "with a link map, the members list is written beside it and its failure stops archive.sh"

# --- upload.sh ---------------------------------------------------------
# Stub xcrun so nothing is uploaded. upload.sh does NOT reset PATH, so a
# stub works here (unlike archive.sh's export step).
mkdir -p "$TMP/bin"
cat > "$TMP/bin/xcrun" <<'STUB'
#!/bin/sh
echo "XCRUN_ARGS: $*"
STUB
chmod +x "$TMP/bin/xcrun"
: > "$TMP/fake.ipa"

run_upload() { env PATH="$TMP/bin:$PATH" ASC_KEY_ID=KEYID ASC_ISSUER_ID=ISSUER \
                   "$@" "$BASH32" "$ROOT/Scripts/upload.sh" "$TMP/fake.ipa"; }

# 8. No ASC_KEY_PATH -> no --p8-file-path (today's behaviour preserved).
U8="$(unset ASC_KEY_PATH; run_upload 2>&1)" || fail "upload.sh failed without ASC_KEY_PATH"
case "$U8" in *--p8-file-path*) fail "--p8-file-path present without ASC_KEY_PATH" ;; esac
pass "upload.sh unchanged when ASC_KEY_PATH unset"

# 9. ASC_KEY_PATH -> --p8-file-path passed through.
U9="$(run_upload ASC_KEY_PATH=/tmp/k.p8 2>&1)" || fail "upload.sh failed with ASC_KEY_PATH"
grep -q -- '--p8-file-path /tmp/k.p8' <<<"$U9" || fail "--p8-file-path not passed"
pass "upload.sh passes --p8-file-path when ASC_KEY_PATH is set"

# 10. THE XCODE 26 BUG. altool can print an ITMS error and still exit 0.
#     upload.sh must fail the run anyway.
cat > "$TMP/bin/xcrun" <<'STUB'
#!/bin/sh
echo "ERROR ITMS-4238: Redundant Binary Upload."
exit 0
STUB
chmod +x "$TMP/bin/xcrun"
if run_upload >"$TMP/u10" 2>&1; then
  fail "upload.sh reported success despite an ITMS error (Xcode 26 altool bug)"
fi
pass "upload.sh fails on an ITMS error even when altool exits 0"

echo "All release-arg tests passed."
