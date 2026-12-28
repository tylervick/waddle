#!/bin/bash
# Refuses a tree, or a built Waddle.app, whose crash report address is not
# the one it should be: the receiver's own address in a Release build, and
# nothing at all in any other.
#
# The pull request that turned crash reports on (the receiver is issue #753,
# the app's side #750) bought it. The address is one build setting,
# WADDLE_CRASH_REPORT_URL in App/project.yml, and both ways of getting it
# wrong are silent:
#   - set for every configuration, a Debug build is live, and a test or a
#     developer's simulator that taps Send files a report with the real
#     receiver, which keeps what it is sent for 30 days;
#   - empty, misspelt or not https in Release, the feature is dormant in the
#     shipped build and no crash is ever reported, and nobody is told. An
#     address on another host would send players' reports to it.
#
# Usage: Scripts/check-crash-report-endpoint.sh [--tree DIR]
#            [--release Waddle.app | --debug Waddle.app]
#
# The expected address is not written here. It is read from the receiver:
# https://<the one route in Server/crash-report-receiver/wrangler.jsonc>
# plus the path /v1/crash-report its contract names (PATH in src/receiver.ts), so the
# app and the receiver cannot drift apart unnoticed.
#
# Always: App/project.yml sets the setting exactly twice, once empty (the
# target's base) and once to that address, in the lines under `Release:`.
# --release APP: the built Info.plist's WaddleCrashReportURL is that address
#   (Scripts/archive.sh, on the archive about to be exported).
# --debug APP: the built Info.plist's WaddleCrashReportURL is empty.
#
# It never skips. A file it cannot read, a route it cannot find or a plist
# without the key is an error (exit 2); a wrong value is a refusal (exit 1).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

err() { echo "error: $*" >&2; exit 2; }
refuse() { echo "check-crash-report-endpoint: $*" >&2; exit 1; }

TREE="$ROOT"; MODE=""; APP=""
while [ $# -gt 0 ]; do
    case "$1" in
        --tree) [ $# -ge 2 ] || err "--tree needs a directory"; TREE="$2"; shift 2 ;;
        --release|--debug)
            [ -z "$MODE" ] || err "one of --release and --debug, once"
            [ $# -ge 2 ] || err "$1 needs the path of a Waddle.app"
            MODE="${1#--}"; APP="$2"; shift 2 ;;
        *) err "unknown argument: $1" ;;
    esac
done

CONFIG="$TREE/Server/crash-report-receiver/wrangler.jsonc"
ENTRY="$TREE/Server/crash-report-receiver/src/receiver.ts"
SPEC="$TREE/App/project.yml"
for f in "$CONFIG" "$ENTRY" "$SPEC"; do
    [ -r "$f" ] || err "cannot read $f"
done

# The receiver's one route. More than one, or none, is not something to
# guess from.
if ! routes="$(grep -E '^[[:space:]]*"routes"[[:space:]]*:' "$CONFIG")"; then
    err "no \"routes\" line in $CONFIG"
fi
[ "$(printf '%s\n' "$routes" | wc -l | tr -d ' ')" = 1 ] || err "more than one \"routes\" line in $CONFIG"
[ "$(printf '%s\n' "$routes" | grep -o '"pattern"' | wc -l | tr -d ' ')" = 1 ] \
    || err "expected exactly one route pattern in $CONFIG, got: $routes"
host="$(printf '%s\n' "$routes" | sed -E 's/.*"pattern"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/')"
if ! printf '%s\n' "$host" | grep -Eq '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$'; then
    err "the route pattern in $CONFIG is not a plain hostname: $host"
fi
PATH_PART="/v1/crash-report"
grep -Fq "\"$PATH_PART\"" "$ENTRY" || err "$ENTRY no longer names the path $PATH_PART"
EXPECTED="https://$host$PATH_PART"

# App/project.yml: the base value empty, the Release value the address.
if ! lines="$(grep -nE '^[[:space:]]*WADDLE_CRASH_REPORT_URL:' "$SPEC")"; then
    err "$SPEC does not set WADDLE_CRASH_REPORT_URL"
fi
count="$(printf '%s\n' "$lines" | wc -l | tr -d ' ')"
[ "$count" = 2 ] || refuse "App/project.yml sets WADDLE_CRASH_REPORT_URL $count times; it must be exactly two: empty for the target, and $EXPECTED under Release.
$lines"
base="$(printf '%s\n' "$lines" | sed -n 1p)"
release="$(printf '%s\n' "$lines" | sed -n 2p)"
value_of() { printf '%s\n' "$1" | sed -E 's/^[0-9]+:[[:space:]]*WADDLE_CRASH_REPORT_URL:[[:space:]]*//; s/[[:space:]]+$//'; }
[ "$(value_of "$base")" = '""' ] \
    || refuse "App/project.yml's first WADDLE_CRASH_REPORT_URL (the target's own, which every configuration inherits) must be \"\"; it is $(value_of "$base"). Set, it makes Debug and test builds post to the live receiver."
[ "$(value_of "$release")" = "\"$EXPECTED\"" ] \
    || refuse "App/project.yml's Release WADDLE_CRASH_REPORT_URL must be \"$EXPECTED\" (the receiver's route and path); it is $(value_of "$release")."
# The second one must sit under `Release:`: the nearest less-indented key
# above it.
release_line="${release%%:*}"
indent="$(printf '%s\n' "$release" | sed -E 's/^[0-9]+:([[:space:]]*).*/\1/' | awk '{ print length($0) }')"
parent="$(awk -v n="$release_line" -v ind="$indent" '
    NR < n && $0 !~ /^[[:space:]]*(#|$)/ {
        match($0, /^[[:space:]]*/); if (RLENGTH < ind) last = $0 }
    END { sub(/^[[:space:]]*/, "", last); print last }' "$SPEC")"
[ "$parent" = "Release:" ] \
    || refuse "App/project.yml sets the receiver's address under \"$parent\", not under \"Release:\". Only a Release build may carry it."

if [ -n "$MODE" ]; then
    plist="$APP/Info.plist"
    [ -r "$plist" ] || err "cannot read $plist"
    if ! built="$(/usr/bin/plutil -extract WaddleCrashReportURL raw -o - "$plist" 2>/dev/null)"; then
        err "$plist has no WaddleCrashReportURL string"
    fi
    if [ "$MODE" = release ]; then
        [ "$built" = "$EXPECTED" ] \
            || refuse "this Release app's WaddleCrashReportURL is \"$built\", not \"$EXPECTED\". Shipped like this it would report no crash, or report to the wrong place."
    else
        [ -z "$built" ] \
            || refuse "this Debug app's WaddleCrashReportURL is \"$built\". A Debug build must carry none, so that no test or simulator run reaches the live receiver."
    fi
    echo "check-crash-report-endpoint: ok ($MODE app: \"$built\"; expected Release address $EXPECTED)"
else
    echo "check-crash-report-endpoint: ok (App/project.yml: empty, and $EXPECTED under Release)"
fi
