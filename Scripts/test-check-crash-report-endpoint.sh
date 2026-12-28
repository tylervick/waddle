#!/bin/bash
# Tests for Scripts/check-crash-report-endpoint.sh.
#
# HERMETIC but for one live case: every other case is a throwaway tree passed
# with --tree, holding the three files the guard reads, and the app bundles
# are a directory with an Info.plist written by the system's plutil (macOS
# only, as the guard's app modes are). No case builds anything or opens a
# connection. The last case runs the guard on this repository, so a change
# to App/project.yml or to the receiver's route that breaks the pairing
# fails here, on the pull request that makes it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GUARD="$ROOT/Scripts/check-crash-report-endpoint.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

ADDRESS="https://reports.example.test/v1/crash-report"

# make_tree NAME BASE_VALUE RELEASE_BLOCK
# RELEASE_BLOCK is the text under `configs:`, verbatim.
make_tree() {
    local t="$TMP/$1"
    mkdir -p "$t/App" "$t/Server/crash-report-receiver/src"
    cat > "$t/Server/crash-report-receiver/wrangler.jsonc" <<'JSON'
{
	"name": "receiver",
	// The one address.
	"routes": [{ "pattern": "reports.example.test", "custom_domain": true }],
	"workers_dev": false
}
JSON
    echo 'export const PATH = "/v1/crash-report";' > "$t/Server/crash-report-receiver/src/receiver.ts"
    {
        echo 'targets:'
        echo '  Waddle:'
        echo '    settings:'
        echo '      base:'
        echo '        PRODUCT_BUNDLE_IDENTIFIER: com.example.waddle'
        echo '        # WADDLE_CRASH_REPORT_URL: a comment is not a setting'
        if [ -n "$2" ]; then echo "        WADDLE_CRASH_REPORT_URL: $2"; fi
        echo '      configs:'
        printf '%s\n' "$3"
        echo '    info:'
        echo '      properties:'
        echo '        WaddleCrashReportURL: $(WADDLE_CRASH_REPORT_URL)'
    } > "$t/App/project.yml"
    echo "$t"
}
GOOD_RELEASE='        Release:
          CODE_SIGN_IDENTITY: "Apple Distribution"
          # Where reports go.
          WADDLE_CRASH_REPORT_URL: "'"$ADDRESS"'"'

# make_app NAME [VALUE]: no VALUE, no key.
make_app() {
    local a="$TMP/$1.app"
    mkdir -p "$a"
    /usr/bin/plutil -create binary1 "$a/Info.plist"
    /usr/bin/plutil -insert CFBundleName -string Waddle "$a/Info.plist"
    if [ $# -ge 2 ]; then
        /usr/bin/plutil -insert WaddleCrashReportURL -string "$2" "$a/Info.plist"
    fi
    echo "$a"
}

# expect STATUS NEEDLE DESCRIPTION -- guard args...
expect() {
    local want="$1" needle="$2" what="$3"; shift 4
    local got=0
    "$GUARD" "$@" > "$TMP/out" 2>&1 || got=$?
    [ "$got" = "$want" ] || fail "$what: exit $got, expected $want: $(cat "$TMP/out")"
    grep -Fq -- "$needle" "$TMP/out" || fail "$what: output lacks \"$needle\": $(cat "$TMP/out")"
    pass "$what"
}

# 1. The shape this repository has: empty for the target, the receiver's
#    address under Release.
good="$(make_tree good '""' "$GOOD_RELEASE")"
expect 0 "$ADDRESS under Release" "the intended spec passes" -- --tree "$good"

# 2. THE FIRST SILENT FAILURE: the address set for every configuration. A
#    Debug build is then live, and a test run can file a report for real.
t="$(make_tree everywhere "\"$ADDRESS\"" "$GOOD_RELEASE")"
expect 1 "Debug and test builds post to the live receiver" "the address as the target's own value is refused" -- --tree "$t"

# 2b. The same reached the other way: set once, at the target, and not
#     under Release at all.
t="$(make_tree once "\"$ADDRESS\"" '        Release:
          CODE_SIGN_IDENTITY: "Apple Distribution"')"
expect 1 "1 times" "the address set once, for every configuration, is refused" -- --tree "$t"

# 3. THE SECOND: Release left empty, so the shipped build is dormant.
t="$(make_tree dormant '""' '        Release:
          WADDLE_CRASH_REPORT_URL: ""')"
expect 1 "Release WADDLE_CRASH_REPORT_URL must be" "an empty Release value is refused" -- --tree "$t"

# 4. Another host, plain http, and another path: each is a different
#    address from the receiver's, and nothing else would notice.
for other in "https://elsewhere.example.test/v1/crash-report" \
             "http://reports.example.test/v1/crash-report" \
             "https://reports.example.test/v2/crash-report" \
             "https://reports.example.test/v1/crash-report/"; do
    t="$(make_tree "other-$(printf '%s' "$other" | cksum | cut -d' ' -f1)" '""' '        Release:
          WADDLE_CRASH_REPORT_URL: "'"$other"'"')"
    expect 1 "Release WADDLE_CRASH_REPORT_URL must be" "refused under Release: $other" -- --tree "$t"
done

# 5. The address under Debug: two settings, the right values, the wrong
#    configuration. Only the parent key tells.
t="$(make_tree under-debug '""' '        Debug:
          WADDLE_CRASH_REPORT_URL: "'"$ADDRESS"'"
        Release:
          CODE_SIGN_IDENTITY: "Apple Distribution"')"
expect 1 'under "Debug:", not under "Release:"' "the address under Debug is refused" -- --tree "$t"

# 5b. And under both: three settings.
t="$(make_tree both '""' '        Debug:
          WADDLE_CRASH_REPORT_URL: "'"$ADDRESS"'"
'"$GOOD_RELEASE")"
expect 1 "3 times" "the address under Debug and Release is refused" -- --tree "$t"

# 6. Nothing to read is an error, never a pass: no setting, no route, two
#    routes, a route that is not a hostname, a receiver without the path.
t="$(make_tree unset '' '        Release:
          CODE_SIGN_IDENTITY: "Apple Distribution"')"
expect 2 "does not set WADDLE_CRASH_REPORT_URL" "a spec without the setting is an error" -- --tree "$t"
t="$(make_tree no-route '""' "$GOOD_RELEASE")"
grep -v '"routes"' "$t/Server/crash-report-receiver/wrangler.jsonc" > "$TMP/w" && cp "$TMP/w" "$t/Server/crash-report-receiver/wrangler.jsonc"
expect 2 'no "routes" line' "a receiver with no route is an error" -- --tree "$t"
t="$(make_tree two-routes '""' "$GOOD_RELEASE")"
sed -i.bak 's/"routes": .*/"routes": [{ "pattern": "a.example.test" }, { "pattern": "reports.example.test" }],/' "$t/Server/crash-report-receiver/wrangler.jsonc"
expect 2 "exactly one route pattern" "a receiver with two routes is an error" -- --tree "$t"
t="$(make_tree wild-route '""' "$GOOD_RELEASE")"
sed -i.bak 's#"pattern": "reports.example.test"#"pattern": "reports.example.test/*"#' "$t/Server/crash-report-receiver/wrangler.jsonc"
expect 2 "not a plain hostname" "a route with a path pattern is an error" -- --tree "$t"
t="$(make_tree moved-path '""' "$GOOD_RELEASE")"
echo 'export const PATH = "/v2/crash-report";' > "$t/Server/crash-report-receiver/src/receiver.ts"
expect 2 "no longer names the path" "a receiver whose path moved is an error" -- --tree "$t"
expect 2 "cannot read" "a tree with none of the files is an error" -- --tree "$TMP/nowhere"

# 7. A Release app: the built Info.plist carries the address, exactly.
expect 0 "ok (release app" "a Release app with the address passes" -- --tree "$good" --release "$(make_app rel-good "$ADDRESS")"
expect 1 "would report no crash" "a dormant Release app is refused" -- --tree "$good" --release "$(make_app rel-empty "")"
expect 1 "would report no crash, or report to the wrong place" "a Release app aimed elsewhere is refused" \
    -- --tree "$good" --release "$(make_app rel-other "https://elsewhere.example.test/v1/crash-report")"
# An unexpanded build setting is what a broken Info.plist wiring leaves.
expect 1 "would report no crash" "a Release app with the setting unexpanded is refused" \
    -- --tree "$good" --release "$(make_app rel-raw '$(WADDLE_CRASH_REPORT_URL)')"
expect 2 "has no WaddleCrashReportURL" "a Release app without the key is an error" -- --tree "$good" --release "$(make_app rel-nokey)"
expect 2 "cannot read" "a missing app is an error" -- --tree "$good" --release "$TMP/absent.app"

# 8. A Debug app: none.
expect 0 "ok (debug app" "a Debug app with no address passes" -- --tree "$good" --debug "$(make_app dbg-good "")"
expect 1 "A Debug build must carry none" "a Debug app with the address is refused" -- --tree "$good" --debug "$(make_app dbg-live "$ADDRESS")"

# 9. Arguments.
expect 2 "unknown argument" "an unknown argument is an error" -- --tree "$good" --app x
expect 2 "once" "both app modes at once is an error" -- --tree "$good" --release a --debug b

# 10. LIVE: this repository. The address is not written in this file; the
#     guard derives it from the receiver, and the app's spec must agree.
expect 0 "check-crash-report-endpoint: ok" "this repository's spec and receiver agree" --

echo "All check-crash-report-endpoint tests passed."
