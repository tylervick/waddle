#!/bin/bash
# Tests for Scripts/check-crash-report-endpoint.sh.
#
# HERMETIC but for one live case: every other case is a throwaway tree passed
# with --tree, holding the files the guard reads, and the app bundles are a
# directory with an Info.plist written by the system's plutil (macOS only,
# as the guard's app modes are). No case builds anything or opens a
# connection. The last case runs the guard on this repository, so a change
# to App/project.yml, Scripts/archive.sh, another script or the receiver's
# route that breaks the arrangement fails here, on the pull request that
# makes it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GUARD="$ROOT/Scripts/check-crash-report-endpoint.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

ADDRESS="https://reports.example.test/v1/crash-report"

# make_tree NAME SPEC_LINES
# SPEC_LINES is the text of the spec's settings, verbatim. The tree gets the
# receiver's two files and an archive.sh that does what the real one does.
make_tree() {
    local t="$TMP/$1"
    mkdir -p "$t/App" "$t/Scripts" "$t/.github/workflows" "$t/Server/crash-report-receiver/src"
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
        printf '%s\n' "$2"
        echo '    info:'
        echo '      properties:'
        echo '        WaddleCrashReportURL: $(WADDLE_CRASH_REPORT_URL)'
    } > "$t/App/project.yml"
    cat > "$t/Scripts/archive.sh" <<'SH'
#!/bin/bash
# WADDLE_CRASH_REPORT_URL=https://in-a-comment.example.test is not a command
ENDPOINT="$("$ROOT/Scripts/check-crash-report-endpoint.sh" --print)"
xcodebuild -scheme Waddle -configuration Release \
  "WADDLE_CRASH_REPORT_URL=$ENDPOINT" \
  archive
SH
    # A build that passes the setting empty, as profile-session.sh does.
    cat > "$t/Scripts/profile.sh" <<'SH'
#!/bin/bash
xcodebuild -scheme Waddle -configuration Release \
     WADDLE_CRASH_REPORT_URL= \
     ARCHS=arm64 build
SH
    echo 'jobs: {}' > "$t/.github/workflows/ci.yml"
    echo "$t"
}
EMPTY='        WADDLE_CRASH_REPORT_URL: ""'
RELEASE_BLOCK='      configs:
        Release:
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

# 1. The shape this repository has: the spec sets the setting once, empty;
#    archive.sh passes the printed address; another script passes it empty.
good="$(make_tree good "$EMPTY")"
expect 0 "gives the archive $ADDRESS" "the intended tree passes" -- --tree "$good"

# 1b. --print is the address and nothing else, because archive.sh puts
#     stdout on xcodebuild's command line.
"$GUARD" --tree "$good" --print > "$TMP/printed" 2> "$TMP/printed.err" || fail "--print failed: $(cat "$TMP/printed.err")"
[ "$(cat "$TMP/printed")" = "$ADDRESS" ] || fail "--print wrote: $(cat "$TMP/printed")"
[ ! -s "$TMP/printed.err" ] || fail "--print wrote to stderr: $(cat "$TMP/printed.err")"
pass "--print writes the address alone"

# 2. THE FIRST SILENT FAILURE: the address in the spec, for every
#    configuration. A Debug build is then live, and a test run can file a
#    report for real.
t="$(make_tree everywhere "        WADDLE_CRASH_REPORT_URL: \"$ADDRESS\"")"
expect 1 "can post to the live receiver" "the address as the target's own value is refused" -- --tree "$t"

# 3. THE SECOND, which pull request 773 first shipped to review: empty for
#    the target and set under Release. Profiling builds and Xcode's Profile
#    action are Release, one of them on a simulator.
t="$(make_tree release-config "$EMPTY
$RELEASE_BLOCK")"
expect 1 "2 times" "the address under Release in the spec is refused" -- --tree "$t"
t="$(make_tree debug-config "$EMPTY
      configs:
        Debug:
          WADDLE_CRASH_REPORT_URL: \"$ADDRESS\"")"
expect 1 "2 times" "the address under Debug in the spec is refused" -- --tree "$t"

# 3b. --print refuses with them: a broken tree hands archive.sh no address.
got=0; "$GUARD" --tree "$t" --print > "$TMP/printed" 2>/dev/null || got=$?
[ "$got" = 1 ] && [ ! -s "$TMP/printed" ] || fail "--print on a refused tree: exit $got, wrote: $(cat "$TMP/printed")"
pass "--print writes nothing for a tree it refuses"

# 4. Another script, or a workflow, gives a build an address: the same
#    exposure by another road. Each of these spellings is one somebody
#    would write.
n=0
for line in 'xcodebuild build WADDLE_CRASH_REPORT_URL=https://reports.example.test/v1/crash-report' \
            'xcodebuild build "WADDLE_CRASH_REPORT_URL=$ADDRESS"' \
            "xcodebuild build 'WADDLE_CRASH_REPORT_URL=https://elsewhere.example.test/x'" \
            'xcodebuild build "WADDLE_CRASH_REPORT_URL=$ENDPOINT"' \
            'xcodebuild build WADDLE_CRASH_REPORT_URL="https://reports.example.test/v1/crash-report"' \
            "xcodebuild build WADDLE_CRASH_REPORT_URL='https://reports.example.test/v1/crash-report'" \
            'xcodebuild build WADDLE_CRASH_REPORT_URL="$ADDRESS" ARCHS=arm64' \
            'xcodebuild build "WADDLE_CRASH_REPORT_URL="$ADDRESS' \
            'export WADDLE_CRASH_REPORT_URL=$(Scripts/check-crash-report-endpoint.sh --print)'; do
    n=$((n + 1))
    t="$(make_tree "script-$n" "$EMPTY")"
    printf '#!/bin/bash\n%s\n' "$line" > "$t/Scripts/other-build.sh"
    expect 1 "Scripts/other-build.sh:2:" "refused in another script: $line" -- --tree "$t"
done
t="$(make_tree workflow "$EMPTY")"
printf 'jobs:\n  build:\n    steps:\n      - run: xcodebuild build WADDLE_CRASH_REPORT_URL=%s\n' "$ADDRESS" > "$t/.github/workflows/ci.yml"
expect 1 ".github/workflows/ci.yml:4:" "refused in a workflow" -- --tree "$t"
# 4a. The other places that hold a build command (the review of pull request
#     773: the scan read only Scripts/*.sh and the workflows). A Python
#     script, mise.toml and .revyl's configuration, whose xcodebuild line
#     builds the app a cloud device runs.
t="$(make_tree python "$EMPTY")"
printf 'import subprocess\nsubprocess.run(["xcodebuild", "build", "WADDLE_CRASH_REPORT_URL=%s"])\n' "$ADDRESS" > "$t/Scripts/build-thing.py"
expect 1 "Scripts/build-thing.py:2:" "refused in a Python script" -- --tree "$t"
t="$(make_tree mise "$EMPTY")"
printf '[tasks.test]\nrun = """\nxcodebuild -scheme Waddle WADDLE_CRASH_REPORT_URL=%s test\n"""\n' "$ADDRESS" > "$t/mise.toml"
expect 1 "mise.toml:3:" "refused in mise.toml" -- --tree "$t"
t="$(make_tree revyl "$EMPTY")"
mkdir -p "$t/.revyl"
printf 'build:\n  commands:\n    - xcodebuild -scheme Waddle -configuration Debug WADDLE_CRASH_REPORT_URL=%s\n' "$ADDRESS" > "$t/.revyl/config.yaml"
expect 1 ".revyl/config.yaml:3:" "refused in .revyl/config.yaml" -- --tree "$t"
# archive.sh itself may pass only the printed one.
t="$(make_tree archive-literal "$EMPTY")"
echo "xcodebuild build WADDLE_CRASH_REPORT_URL=$ADDRESS" >> "$t/Scripts/archive.sh"
expect 1 "Scripts/archive.sh:" "a second, literal address in archive.sh is refused" -- --tree "$t"

# 4b. What is not an offence: the setting passed empty, in the ways
#     a shell writes that, and a suite's own fixtures.
t="$(make_tree empties "$EMPTY")"
printf '#!/bin/bash\nxcodebuild build WADDLE_CRASH_REPORT_URL=\nxcodebuild build WADDLE_CRASH_REPORT_URL= ARCHS=arm64\nxcodebuild build "WADDLE_CRASH_REPORT_URL="\nxcodebuild build WADDLE_CRASH_REPORT_URL="" ARCHS=arm64\nxcodebuild build WADDLE_CRASH_REPORT_URL=\\\n  ARCHS=arm64\n' > "$t/Scripts/other-build.sh"
echo "echo WADDLE_CRASH_REPORT_URL=$ADDRESS" > "$t/Scripts/test-something.sh"
# Nor the same in the other places, a comment in any of them, or a binary
# that happens to hold the bytes.
mkdir -p "$t/.revyl"
printf 'build:\n  # WADDLE_CRASH_REPORT_URL=%s would make this build live\n  commands:\n    - xcodebuild build WADDLE_CRASH_REPORT_URL=\n' "$ADDRESS" > "$t/.revyl/config.yaml"
printf '[tasks.test]\n# WADDLE_CRASH_REPORT_URL=%s\nrun = "xcodebuild test WADDLE_CRASH_REPORT_URL= ARCHS=arm64"\n' "$ADDRESS" > "$t/mise.toml"
printf '# WADDLE_CRASH_REPORT_URL=%s\nprint("no build here")\n' "$ADDRESS" > "$t/Scripts/build-thing.py"
printf 'WADDLE_CRASH_REPORT_URL=%s\000\001\n' "$ADDRESS" > "$t/Scripts/a-binary"
expect 0 "carries no address" "the setting passed empty, a comment, a binary and a test suite's text are allowed" -- --tree "$t"

# 5. THE THIRD SILENT FAILURE: archive.sh no longer gives the archive the
#    address, so the shipped build is dormant.
t="$(make_tree archive-forgot "$EMPTY")"
grep -v 'WADDLE_CRASH_REPORT_URL=\$ENDPOINT' "$t/Scripts/archive.sh" > "$TMP/a" && cp "$TMP/a" "$t/Scripts/archive.sh"
expect 1 "no longer passes" "an archive.sh that does not pass the address is refused" -- --tree "$t"
t="$(make_tree archive-commented "$EMPTY")"
sed -i.bak 's/^  "WADDLE_CRASH_REPORT_URL=\$ENDPOINT" \\$/  # "WADDLE_CRASH_REPORT_URL=$ENDPOINT" \\/' "$t/Scripts/archive.sh"
expect 1 "no longer passes" "an archive.sh with the argument commented out is refused" -- --tree "$t"
t="$(make_tree archive-own-address "$EMPTY")"
sed -i.bak 's#^ENDPOINT=.*#ENDPOINT="https://reports.example.test/v1/crash-report"#' "$t/Scripts/archive.sh"
expect 1 "no longer takes the address from this script's --print" "an archive.sh with its own copy of the address is refused" -- --tree "$t"

# 6. Nothing to read is an error, never a pass: no setting, no route, two
#    routes, a route that is not a hostname, a receiver without the path,
#    no archive.sh.
t="$(make_tree unset "        OTHER: 1")"
expect 2 "does not set WADDLE_CRASH_REPORT_URL" "a spec without the setting is an error" -- --tree "$t"
t="$(make_tree no-route "$EMPTY")"
grep -v '"routes"' "$t/Server/crash-report-receiver/wrangler.jsonc" > "$TMP/w" && cp "$TMP/w" "$t/Server/crash-report-receiver/wrangler.jsonc"
expect 2 'no "routes" line' "a receiver with no route is an error" -- --tree "$t"
t="$(make_tree two-routes "$EMPTY")"
sed -i.bak 's/"routes": .*/"routes": [{ "pattern": "a.example.test" }, { "pattern": "reports.example.test" }],/' "$t/Server/crash-report-receiver/wrangler.jsonc"
expect 2 "exactly one route pattern" "a receiver with two routes is an error" -- --tree "$t"
t="$(make_tree wild-route "$EMPTY")"
sed -i.bak 's#"pattern": "reports.example.test"#"pattern": "reports.example.test/*"#' "$t/Server/crash-report-receiver/wrangler.jsonc"
expect 2 "not a plain hostname" "a route with a path pattern is an error" -- --tree "$t"
t="$(make_tree moved-path "$EMPTY")"
echo 'export const PATH = "/v2/crash-report";' > "$t/Server/crash-report-receiver/src/receiver.ts"
expect 2 "no longer names the path" "a receiver whose path moved is an error" -- --tree "$t"
t="$(make_tree no-archiver "$EMPTY")"
rm -f "$t/Scripts/archive.sh"
expect 2 "cannot read" "a tree without archive.sh is an error" -- --tree "$t"
expect 2 "cannot read" "a tree with none of the files is an error" -- --tree "$TMP/nowhere"

# 7. The archive: its built Info.plist carries the address, exactly.
expect 0 "ok (archive app" "an archive with the address passes" -- --tree "$good" --archive "$(make_app arc-good "$ADDRESS")"
expect 1 "would report no crash" "a dormant archive is refused" -- --tree "$good" --archive "$(make_app arc-empty "")"
for other in "https://elsewhere.example.test/v1/crash-report" "http://reports.example.test/v1/crash-report" \
             "https://reports.example.test/v2/crash-report" "https://reports.example.test/v1/crash-report/"; do
    expect 1 "would report no crash, or report to the wrong place" "an archive aimed at $other is refused" \
        -- --tree "$good" --archive "$(make_app "arc-$(printf '%s' "$other" | cksum | cut -d' ' -f1)" "$other")"
done
# An unexpanded build setting is what a broken Info.plist wiring leaves.
expect 1 "would report no crash" "an archive with the setting unexpanded is refused" \
    -- --tree "$good" --archive "$(make_app arc-raw '$(WADDLE_CRASH_REPORT_URL)')"
expect 2 "has no WaddleCrashReportURL" "an archive without the key is an error" -- --tree "$good" --archive "$(make_app arc-nokey)"
expect 2 "cannot read" "a missing app is an error" -- --tree "$good" --archive "$TMP/absent.app"

# 8. Every other built app, Debug or Release: none.
expect 0 "ok (dormant app" "an app with no address passes" -- --tree "$good" --dormant "$(make_app dor-good "")"
expect 1 "Only the shipped archive may carry an address" "an app with the address is refused" -- --tree "$good" --dormant "$(make_app dor-live "$ADDRESS")"
expect 1 "Only the shipped archive may carry an address" "an app with any address is refused" \
    -- --tree "$good" --dormant "$(make_app dor-other "http://127.0.0.1:8123/x")"
expect 2 "has no WaddleCrashReportURL" "an app without the key is an error, not dormant" -- --tree "$good" --dormant "$(make_app dor-nokey)"

# 9. Arguments.
expect 2 "unknown argument" "an unknown argument is an error" -- --tree "$good" --release x
expect 2 "once" "two modes at once is an error" -- --tree "$good" --archive a --dormant b
expect 2 "once" "--print with an app mode is an error" -- --tree "$good" --print --dormant b

# 10. LIVE: this repository. The address is not written in this file or in
#     the app; the guard derives it from the receiver, and archive.sh, the
#     spec and every other script must agree.
expect 0 "check-crash-report-endpoint: ok" "this repository's spec, scripts and receiver agree" --

echo "All check-crash-report-endpoint tests passed."
