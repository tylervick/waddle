#!/bin/bash
# Refuses a tree, or a built Waddle.app, in which anything but the shipped
# archive could post a crash report to the real receiver, or in which the
# archive could not.
#
# The pull request that turned crash reports on (the receiver is issue #753,
# the app's side #750) bought it, and its review bought the second half. The
# address is one build setting, WADDLE_CRASH_REPORT_URL, and every way of
# getting it wrong is silent:
#   - set in App/project.yml for every configuration, a Debug build is live,
#     and a test or a developer's simulator that taps Send files a report
#     with the real receiver, which keeps what it is sent;
#   - set there for Release only, which is what that pull request first did,
#     Scripts/profile-session.sh's Release build and Xcode's Profile action
#     are live too, one of them on a simulator that may hold the payload a
#     UI test planted, and a Release build has no loopback override;
#   - missing, misspelt or not https in the archive, the shipped build is
#     dormant and no crash is ever reported, and nobody is told. An address
#     on another host would send players' reports to it.
#
# So the project sets the setting empty, once, and the address exists in one
# place: Scripts/archive.sh passes it to the one `xcodebuild archive`.
#
# Usage: Scripts/check-crash-report-endpoint.sh [--tree DIR]
#            [--print | --archive Waddle.app | --dormant Waddle.app]
#
# The expected address is not written here or anywhere in the app. It is
# read from the receiver: https://<the one route in
# Server/crash-report-receiver/wrangler.jsonc> plus the path /v1/crash-report
# its contract names (PATH in src/receiver.ts), so the app and the receiver
# cannot drift apart unnoticed.
#
# Always, on the tree:
#   - App/project.yml sets WADDLE_CRASH_REPORT_URL exactly once, to "";
#   - Scripts/archive.sh takes the address from this script's --print and
#     passes it to xcodebuild;
#   - nothing else that builds the app passes the setting a value: no other
#     file under Scripts/ (shell, Python or anything else; the test suites
#     apart), no workflow, not mise.toml and not .revyl/'s configuration,
#     which holds an xcodebuild line of its own. Passing it empty is
#     allowed. A build made from one of those is not the unit-test job's,
#     so --dormant would never see it.
# --print: the tree check, then the address alone on stdout.
# --archive APP: the built Info.plist's WaddleCrashReportURL is that address
#   (Scripts/archive.sh, on the archive about to be exported).
# --dormant APP: the built Info.plist's WaddleCrashReportURL is empty (the
#   unit-test job's Debug app; Scripts/profile-session.sh's Release build).
#
# Not covered: an archive made by hand in Xcode's Organizer is dormant, and
# nothing here sees it. Releases are made by Scripts/archive.sh.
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
        --print)
            [ -z "$MODE" ] || err "one of --print, --archive and --dormant, once"
            MODE=print; shift ;;
        --archive|--dormant)
            [ -z "$MODE" ] || err "one of --print, --archive and --dormant, once"
            [ $# -ge 2 ] || err "$1 needs the path of a Waddle.app"
            MODE="${1#--}"; APP="$2"; shift 2 ;;
        *) err "unknown argument: $1" ;;
    esac
done

CONFIG="$TREE/Server/crash-report-receiver/wrangler.jsonc"
ENTRY="$TREE/Server/crash-report-receiver/src/receiver.ts"
SPEC="$TREE/App/project.yml"
ARCHIVER="$TREE/Scripts/archive.sh"
for f in "$CONFIG" "$ENTRY" "$SPEC" "$ARCHIVER"; do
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

# App/project.yml: set once, empty. Any second setting is a configuration
# that carries something.
if ! lines="$(grep -nE '^[[:space:]]*WADDLE_CRASH_REPORT_URL:' "$SPEC")"; then
    err "$SPEC does not set WADDLE_CRASH_REPORT_URL"
fi
count="$(printf '%s\n' "$lines" | wc -l | tr -d ' ')"
[ "$count" = 1 ] || refuse "App/project.yml sets WADDLE_CRASH_REPORT_URL $count times; it must be exactly once, and empty. No configuration carries the receiver's address: Scripts/archive.sh gives it to the archive alone.
$lines"
value="$(printf '%s\n' "$lines" | sed -E 's/^[0-9]+:[[:space:]]*WADDLE_CRASH_REPORT_URL:[[:space:]]*//; s/[[:space:]]+$//')"
[ "$value" = '""' ] \
    || refuse "App/project.yml's WADDLE_CRASH_REPORT_URL must be \"\"; it is $value. Set there, builds other than the shipped archive (tests, profiling, a simulator) can post to the live receiver."

# Scripts/archive.sh: the address comes from --print and goes to xcodebuild.
# The two lines are matched as written; change them and this together.
grep -Fq 'ENDPOINT="$("$ROOT/Scripts/check-crash-report-endpoint.sh" --print)"' "$ARCHIVER" \
    || refuse "Scripts/archive.sh no longer takes the address from this script's --print. Without it the archive ships with crash reports off."
grep -Eq '^[^#]*"WADDLE_CRASH_REPORT_URL=\$ENDPOINT"' "$ARCHIVER" \
    || refuse "Scripts/archive.sh no longer passes \"WADDLE_CRASH_REPORT_URL=\$ENDPOINT\" to xcodebuild. Without it the archive ships with crash reports off."

# Nothing else gives the setting a value. Comment lines are not commands;
# shell, Python, YAML and TOML all write them with `#`. Every place that
# holds a build command is read: the review of pull request 773 found the
# first form of this loop read only Scripts/*.sh and the workflows.
offenders=""
for f in "$TREE"/Scripts/* "$TREE"/.github/workflows/*.yml "$TREE"/.github/workflows/*.yaml \
         "$TREE"/mise.toml "$TREE"/.mise.toml "$TREE"/.revyl/*.yaml "$TREE"/.revyl/*.yml; do
    [ -f "$f" ] || continue
    case "${f#"$TREE"/}" in Scripts/check-crash-report-endpoint.sh|Scripts/test-*.sh) continue ;; esac
    # -I: a binary under Scripts/ is not a build command.
    if hits="$(grep -InE 'WADDLE_CRASH_REPORT_URL=' "$f" | grep -vE '^[0-9]+:[[:space:]]*#')"; then
        while IFS= read -r hit; do
            # Empty: the whole word quoted and ending at the `=`, or an
            # unquoted `=` followed by nothing, white space, a line
            # continuation or an empty pair of quotes. A quote after the
            # `=` that opens a value is not empty.
            if printf '%s\n' "$hit" | grep -Eq "(\"WADDLE_CRASH_REPORT_URL=\"|'WADDLE_CRASH_REPORT_URL=')([[:space:]]|\$)"; then continue; fi
            if printf '%s\n' "$hit" | grep -Eq "(^|[^\"'])WADDLE_CRASH_REPORT_URL=(\$|[[:space:]\\\\]|\"\"([[:space:]]|\$)|''([[:space:]]|\$))"; then continue; fi
            if [ "$f" = "$ARCHIVER" ] && printf '%s\n' "$hit" | grep -Fq '"WADDLE_CRASH_REPORT_URL=$ENDPOINT"'; then continue; fi
            offenders="$offenders
${f#"$TREE"/}:$hit"
        done <<EOF
$hits
EOF
    fi
done
[ -z "$offenders" ] || refuse "only Scripts/archive.sh may give WADDLE_CRASH_REPORT_URL a value, and only the one from --print. A build made with it set could post to the live receiver. Found:$offenders"

case "$MODE" in
    print)
        printf '%s\n' "$EXPECTED" ;;
    archive|dormant)
        plist="$APP/Info.plist"
        [ -r "$plist" ] || err "cannot read $plist"
        if ! built="$(/usr/bin/plutil -extract WaddleCrashReportURL raw -o - "$plist" 2>/dev/null)"; then
            err "$plist has no WaddleCrashReportURL string"
        fi
        if [ "$MODE" = archive ]; then
            [ "$built" = "$EXPECTED" ] \
                || refuse "this archive's WaddleCrashReportURL is \"$built\", not \"$EXPECTED\". Shipped like this it would report no crash, or report to the wrong place."
        else
            [ -z "$built" ] \
                || refuse "this app's WaddleCrashReportURL is \"$built\". Only the shipped archive may carry an address: this build could post to the live receiver."
        fi
        echo "check-crash-report-endpoint: ok ($MODE app: \"$built\"; the archive's address is $EXPECTED)" ;;
    *)
        echo "check-crash-report-endpoint: ok (App/project.yml carries no address; Scripts/archive.sh gives the archive $EXPECTED)" ;;
esac
