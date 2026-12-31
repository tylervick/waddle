#!/bin/bash
# Builds an App Store archive + .ipa. Requires a signed-in Xcode account for
# team 352UZEKYPP. Upload happens via Xcode Organizer or:
#   xcrun altool / Transporter — see docs/app-store/submission-checklist.md
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Optional CI behaviour. All of this is inert when the env vars are unset,
# so a local `Scripts/archive.sh` produces exactly the command lines it
# always has. Scripts/test-release-args.sh proves that, because "inert when
# unset" is easy to get wrong here -- see the array note below.
#
# ASC_KEY_PATH/ASC_KEY_ID/ASC_ISSUER_ID : App Store Connect API key, needed
#   on a clean runner where no Xcode account is signed in. All three or none.
# BUILD_NUMBER  : overrides CURRENT_PROJECT_VERSION for this build only.
# EXPORT_OPTIONS_PLIST : defaults to App/ExportOptions.plist.
# ARCHIVE_PRINT_ONLY   : print the command lines and exit; used by the test.
#
# NOTE the "${ARR[@]+"${ARR[@]}"}" form below. macOS /bin/bash is 3.2.57,
# where `set -u` treats "${ARR[@]}" on an EMPTY array as an unbound variable
# and aborts the script. The plain form would break every local release
# while CI, which always sets these vars, stayed green.
ASC_ARGS=()
if [ -n "${ASC_KEY_PATH:-}" ] && [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ]; then
    ASC_ARGS=(-authenticationKeyPath "$ASC_KEY_PATH"
              -authenticationKeyID "$ASC_KEY_ID"
              -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi
VERSION_ARGS=()
if [ -n "${BUILD_NUMBER:-}" ]; then
    VERSION_ARGS=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER")
fi
EXPORT_PLIST="${EXPORT_OPTIONS_PLIST:-App/ExportOptions.plist}"
ARCHIVE="$ROOT/Vendor/archive/Waddle.xcarchive"
# The Release link's map (issue #780): which object file every byte of the
# shipped binary came from, and what the linker dead-stripped. Without it
# nobody could say how big SDL or libsndfile is in the build players get.
# Scripts/link-map-summary.py reads it; testflight.yml keeps it as an
# artifact. Writing a map does not change the binary:
# docs/learnings/release-link-map-and-dead-stripping.md says how that was
# checked.
#
# The path is beside the archive, not Xcode's default inside DerivedData, and
# it is per target on purpose. These settings are on the command line so that
# only the archive writes a map, and a command-line setting reaches every
# target, including the ZIPFoundation package's, which links a relocatable
# ZIPFoundation.o of its own: one fixed file name for both fails the build
# with "Multiple commands produce". xcodebuild expands $(TARGET_NAME), so
# the app's map is Waddle-LinkMap.txt.
#
# LINK_MAP_MEMBERS goes with it: the map names every engine object
# `libWoofEngine.a(name.o)`, because Scripts/build-engine.sh merges Woof, SDL
# and the rest into that one archive, and this file says which library each
# object came from. The map cannot be split by library without it.
LINK_MAP="$ROOT/Vendor/archive/Waddle-LinkMap.txt"
LINK_MAP_MEMBERS="$ROOT/Vendor/archive/WoofEngine-members.tsv"
LINK_MAP_ARGS=("LD_GENERATE_MAP_FILE=YES"
               "LD_MAP_FILE_PATH=$ROOT/Vendor/archive/\$(TARGET_NAME)-LinkMap.txt")

if [ "${ARCHIVE_PRINT_ONLY:-}" = "1" ]; then
    echo "ARCHIVE: xcodebuild -project App/Waddle.xcodeproj -scheme Waddle" \
         "-destination generic/platform=iOS -configuration Release" \
         "-archivePath $ARCHIVE" \
         "${ASC_ARGS[@]+"${ASC_ARGS[@]}"}" "${VERSION_ARGS[@]+"${VERSION_ARGS[@]}"}" \
         "${LINK_MAP_ARGS[@]}" \
         "<WADDLE_CRASH_REPORT_URL, from check-crash-report-endpoint.sh --print>" "archive"
    echo "EXPORT: xcodebuild -exportArchive -archivePath $ARCHIVE" \
         "-exportOptionsPlist $EXPORT_PLIST" \
         "-exportPath $ROOT/Vendor/archive/export" \
         "${ASC_ARGS[@]+"${ASC_ARGS[@]}"}" "-allowProvisioningUpdates"
    exit 0
fi

# Defense in depth against the one irreversible failure mode. With API-key
# auth available, automatic signing + the export step's -allowProvisioningUpdates
# is the full "create certificates" configuration (man xcodebuild): xcodebuild
# would MINT a new Apple Distribution certificate whose key dies with the
# runner. Apple caps those at 2-3 per account and cleanup is manual revocation
# in the portal. Refuse rather than trust a caller to have set the plist.
if [ -n "${ASC_KEY_PATH:-}" ] && [ -z "${EXPORT_OPTIONS_PLIST:-}" ]; then
    echo "error: ASC key auth requires an explicit manual-signing export plist." >&2
    echo "       set EXPORT_OPTIONS_PLIST (e.g. App/ExportOptions-ci.plist)." >&2
    exit 1
fi

"$ROOT/Scripts/check-engine-fresh.sh"
# Every file compiled into the engine this archive links, and every woof.pk3
# entry, must be covered by a shipped licence notice (issues #614, #633).
# Here and not in testflight.yml, so the local fallback release is held to it
# too, and before the archive, so a gap costs seconds and not a signed build.
# --require-build: an archive is made from build trees (the release job
# builds cold; `mise run bootstrap` leaves them locally), so a missing tree is
# a failure here, never the `skip -` a cache-restored CI leg prints.
# BUNDLED_NOTICES_TREE is the guard's test hook; a release checks this tree.
env -u BUNDLED_NOTICES_TREE "$ROOT/Scripts/check-bundled-notices.sh" --require-build

# Three commands, not one `&&` list: a command that fails inside an `&&` list,
# other than the last, is exempt from `set -e`. As one list a failing xcodegen
# did not stop the script, the trailing cd was skipped too, and the run died
# on xcodebuild's "'App/Waddle.xcodeproj' does not exist" from inside App/,
# a screen below the error that mattered (issue #663).
cd "$ROOT/App"
xcodegen generate
cd "$ROOT"
# -allowProvisioningUpdates is deliberately NOT here. On the archive step
# with automatic signing it lets xcodebuild MINT a new distribution
# certificate when the identity is not found; Apple caps those at 2-3 per
# account and the only cleanup is manual revocation in the portal. CI signs
# manually with a pre-installed profile, so there is nothing to update.
# Where this build's crash sheet sends a report (issue #750). The project
# sets no address for any configuration, so this command line is the only
# thing that makes a build able to post to the receiver: a profiling build,
# a simulator build and Xcode's own Release builds stay dormant. The address
# is read from the receiver's own configuration, and the check further down
# reads it back out of the archive.
ENDPOINT="$("$ROOT/Scripts/check-crash-report-endpoint.sh" --print)"
# A map left by an earlier archive must not be taken for this one's. The map
# is an output of the link, so removing it also makes an incremental archive
# link again and write it.
rm -f "$LINK_MAP" "$LINK_MAP_MEMBERS"
xcodebuild -project App/Waddle.xcodeproj -scheme Waddle \
  -destination 'generic/platform=iOS' -configuration Release \
  -archivePath "$ARCHIVE" \
  "${ASC_ARGS[@]+"${ASC_ARGS[@]}"}" "${VERSION_ARGS[@]+"${VERSION_ARGS[@]}"}" \
  "${LINK_MAP_ARGS[@]}" \
  "WADDLE_CRASH_REPORT_URL=$ENDPOINT" \
  archive
# The binary about to be exported is the one Apple reads the privacy manifest
# against: refuse it if a required-reason API it references is undeclared, or
# a declared one is unused (issue #564).
"$ROOT/Scripts/check-required-reason-apis.sh" "$ARCHIVE/Products/Applications/Waddle.app"
# The feedback capture is Debug-only, and the App Store label, which
# declares crash data and nothing else, depends on that: refuse an archive that contains any of it (issue #689).
"$ROOT/Scripts/check-feedback-capture-debug-only.sh" "$ARCHIVE/Products/Applications/Waddle.app"
# Crash reports go to the receiver's address and nowhere else, and a build
# without it would ship with the feature silently off: refuse an archive
# whose Info.plist says anything but that address (issue #750).
"$ROOT/Scripts/check-crash-report-endpoint.sh" --archive "$ARCHIVE/Products/Applications/Waddle.app"
# The link map and the list that splits it by library (issue #780), before
# the export: testflight.yml uploads both, and a release whose sizes cannot be
# read should say so here, by name, and not as an artifact step finding no
# file. The list is read from the same build trees the engine was merged from.
if [ ! -s "$LINK_MAP" ]; then
    echo "error: the archive wrote no link map at $LINK_MAP." >&2
    echo "       LD_GENERATE_MAP_FILE and LD_MAP_FILE_PATH are passed to the archive above (issue #780)." >&2
    exit 1
fi
"$ROOT/Scripts/link-map-summary.py" --write-members \
    "Woof=$ROOT/Vendor/build/woof-iphoneos" "$ROOT/Vendor/out/iphoneos/lib" \
    > "$LINK_MAP_MEMBERS"
rm -rf "$ROOT/Vendor/archive/export"
# The export MUST use the system rsync (/usr/bin/rsync, openrsync). A Homebrew
# rsync 3.4.x earlier on PATH makes Xcode's IPA-copy step die with
#   rsync error: syntax or usage error (code 1) at main.c(1806)  ->  "Copy failed"
# so prepend /usr/bin. -allowProvisioningUpdates lets a first-time bundle id
# mint its distribution profile on the LOCAL path, which uses automatic
# signing; CI passes a manual-signing plist where it is a no-op.
# (The DVTDeveloperAccountManager warning about a stale "kagi@tylervick.com"
# account is non-fatal -- the correct account is tylerjvick@gmail.com; see
# docs/app-store/submission-checklist.md §0.)
PATH="/usr/bin:$PATH" xcodebuild -exportArchive -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$EXPORT_PLIST" \
  -exportPath "$ROOT/Vendor/archive/export" \
  "${ASC_ARGS[@]+"${ASC_ARGS[@]}"}" \
  -allowProvisioningUpdates
echo "IPA at Vendor/archive/export/"
