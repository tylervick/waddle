#!/bin/bash
# Copies the feedback reports a Debug build of Waddle has saved on a connected
# iPhone into a dated folder on this Mac, and prints one line per report:
# folder, time, screen, and the first line of the note (issue 692). Whoever
# pulls them turns each into an issue or a fix.
#
#   Scripts/pull-feedback-reports.sh <device>
#
# <device> is anything `devicectl --device` takes: the phone's name, UDID or
# CoreDevice identifier. The reports land in
# $WADDLE_FEEDBACK_PULL_DIR/<local date and time>/, by default
# ~/Waddle Feedback Reports/. Each report is one folder as
# App/Sources/FeedbackCapture/FeedbackReportStore.swift writes it.
#
# It only reads from the phone: it installs, launches and deletes nothing.
# Reports are removed on the phone, in the app's Feedback Reports list.
#
# A report can hold WAD file names and screenshots of the owner's games, so it
# is written only to that local folder. A destination inside a git work tree
# (this repository or any other) is refused, and nothing is printed but the
# summary.
#
# Exit status:
#   0  reports pulled; or nothing to pull: the app is not installed, or its
#      Feedback folder is missing or empty (the message says which)
#   1  the device is absent, unpaired or locked; or devicectl failed, in which
#      case no summary is printed and nothing is left in the destination
#   2  usage
#
# What devicectl does that its help does not say, and what is still
# unmeasured on a real phone: docs/learnings/devicectl-reading-an-app-container.md.
# Scripts/test-pull-feedback-reports.sh runs it against a stub devicectl.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

BUNDLE_ID="com.tylervick.waddle"
DIAGNOSTICS="Library/Application Support/Diagnostics"
FEEDBACK="$DIAGNOSTICS/Feedback"
# The highest `schema` of report.json this script knows (FeedbackReport.currentSchema).
KNOWN_SCHEMA=1
# Seconds devicectl may take for one call before it gives up.
TIMEOUT="${WADDLE_FEEDBACK_PULL_TIMEOUT:-120}"

err() { echo "error: $*" >&2; exit 1; }

if [ "$#" -ne 1 ] || [ -z "$1" ]; then
    echo "usage: $0 <device name, UDID or identifier>" >&2
    exit 2
fi
DEVICE="$1"

PULL_ROOT="${WADDLE_FEEDBACK_PULL_DIR:-$HOME/Waddle Feedback Reports}"
case "$PULL_ROOT" in /*) ;; *) PULL_ROOT="$PWD/$PULL_ROOT" ;; esac
# Checked on the nearest folder that already exists, before anything is
# created, so a refused destination leaves no empty folder in a repository.
existing="$PULL_ROOT"
while [ ! -d "$existing" ]; do existing="$(dirname "$existing")"; done
existing="$(cd "$existing" && pwd -P)"
REPO="$(cd "$ROOT" && pwd -P)"
case "$existing/" in
    "$REPO/"*) err "refusing to write reports inside the repository ($PULL_ROOT): they can hold WAD names and screenshots of the owner's games" ;;
esac
if command -v git >/dev/null 2>&1 \
    && git -C "$existing" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    err "refusing to write reports inside a git work tree ($PULL_ROOT): they can hold WAD names and screenshots of the owner's games"
fi
mkdir -p "$PULL_ROOT"
PULL_ROOT="$(cd "$PULL_ROOT" && pwd -P)"

WORK="$(mktemp -d)"
STAGING=""
cleanup() {
    rm -rf "$WORK"
    if [ -n "$STAGING" ]; then rm -rf "$STAGING"; fi
}
trap cleanup EXIT

# Runs one devicectl command with its JSON result in $WORK/<name>.json and its
# human output in $WORK/<name>.log. The status is devicectl's.
devicectl() { # name args...
    local name="$1"; shift
    xcrun devicectl "$@" --device "$DEVICE" --timeout "$TIMEOUT" \
        --json-output "$WORK/$name.json" >"$WORK/$name.log" 2>&1
}

# One value from a JSON file, or nothing when the key is not there or the
# file does not parse.
json_value() { # file keypath
    plutil -extract "$2" raw -o - "$1" 2>/dev/null
}

# devicectl's own words for a failure: the JSON error's description when there
# is one, else what it printed.
devicectl_said() { # name
    local said=""
    if [ -s "$WORK/$1.json" ]; then
        said="$(json_value "$WORK/$1.json" error.userInfo.NSLocalizedDescription.string || true)"
    fi
    if [ -z "$said" ] && [ -s "$WORK/$1.log" ]; then
        said="$(head -n 3 "$WORK/$1.log")"
    fi
    printf '%s' "${said:-devicectl printed nothing}"
}

# --- 1. The device: present, paired and unlocked --------------------------
if ! devicectl lock device info lockState; then
    said="$(devicectl_said lock)"
    # Only the error's own fields decide which: its code, and the localized
    # descriptions of it and of the error underneath it. Not the whole file:
    # devicectl echoes its arguments (`lockState`), its command type and the
    # device's name into the JSON, so a search of everything reads any
    # failure as "locked", and a phone named "Lockpick" as locked too.
    code="" reason=""
    if [ -s "$WORK/lock.json" ]; then
        code="$(json_value "$WORK/lock.json" error.code || true)"
        for key in error.userInfo.NSLocalizedDescription.string \
            error.userInfo.NSLocalizedFailureReason.string \
            error.userInfo.NSUnderlyingError.error.userInfo.NSLocalizedDescription.string; do
            reason="$reason $(json_value "$WORK/lock.json" "$key" || true)"
        done
    fi
    if [ -z "${reason// /}" ]; then reason="$said"; fi
    # A description can name the device ("(Name: ...)"): take that out too.
    reason="${reason//"$DEVICE"/}"
    if [ "$code" = "1000" ] || echo "$reason" | grep -qi "not found"; then
        err "device '$DEVICE' is absent: devicectl finds no connected device by that name or identifier ($said)"
    elif echo "$reason" | grep -qi "pair"; then
        err "device '$DEVICE' is not paired with this Mac: pair it in Xcode's Devices window, then run this again ($said)"
    elif echo "$reason" | grep -qi "locked"; then
        err "device '$DEVICE' is locked: unlock it, then run this again ($said)"
    fi
    err "device '$DEVICE' is unavailable: devicectl could not read its lock state ($said)"
fi
if [ "$(json_value "$WORK/lock.json" result.passcodeRequired || true)" = "true" ]; then
    err "device '$DEVICE' is locked: unlock it, then run this again"
fi

# --- 2. The app ------------------------------------------------------------
devicectl apps device info apps --bundle-id "$BUNDLE_ID" \
    || err "devicectl could not list the apps on '$DEVICE': $(devicectl_said apps)"
if ! app_count="$(json_value "$WORK/apps.json" result.apps)"; then
    # The JSON itself, since $WORK is gone once the script exits.
    err "devicectl's app list for '$DEVICE' has no result.apps; it wrote: $(head -c 2000 "$WORK/apps.json")"
fi
if [ "$app_count" = "0" ]; then
    echo "No reports to pull: $BUNDLE_ID is not installed on '$DEVICE'."
    exit 0
fi

# --- 3. The Feedback folder --------------------------------------------------
devicectl files device info files --domain-type appDataContainer \
    --domain-identifier "$BUNDLE_ID" --subdirectory "$DIAGNOSTICS" --no-recurse \
    || err "devicectl could not list '$DIAGNOSTICS' on '$DEVICE': $(devicectl_said files)"
# Only the result is searched: the arguments echoed under `info` name the
# Diagnostics folder and nothing in it. Any string that is, or ends in, a
# path component `Feedback` counts, because the shape of an entry is not
# documented; plutil writes `/` as `\/`.
if ! listing="$(plutil -extract result json -o - "$WORK/files.json" 2>/dev/null)"; then
    err "devicectl's listing of '$DIAGNOSTICS' has no result"
fi
if ! echo "$listing" | grep -Eq '["/]Feedback(\\?/)?"'; then
    echo "No reports to pull: the app on '$DEVICE' has no Feedback folder (no report has been saved)."
    exit 0
fi

# --- 4. The copy -----------------------------------------------------------
# Into a hidden folder beside the final one, renamed only when the copy has
# succeeded, so a failed pull leaves nothing that looks like a complete one.
STAMP="$(date +%Y-%m-%d-%H%M%S)"
DEST="$PULL_ROOT/$STAMP"
n=1
while [ -e "$DEST" ]; do n=$((n + 1)); DEST="$PULL_ROOT/$STAMP-$n"; done
STAGING="$PULL_ROOT/.pulling-$(basename "$DEST")"
rm -rf "$STAGING"
mkdir -p "$STAGING"
if ! devicectl copy device copy from --domain-type appDataContainer \
    --domain-identifier "$BUNDLE_ID" --source "$FEEDBACK" \
    --destination "$STAGING/Feedback"; then
    err "the copy from '$DEVICE' failed part-way; nothing was kept and no reports are listed: $(devicectl_said copy)"
fi

# The copy is expected at the destination named; if devicectl put the folder
# inside it instead, look there.
COPIED="$STAGING/Feedback"
if [ -d "$COPIED/Feedback" ]; then COPIED="$COPIED/Feedback"; fi
[ -d "$COPIED" ] || err "devicectl reported success but '$FEEDBACK' did not arrive"

# A report is a visible folder, as FeedbackReportStore lists them. A hidden
# `.staging-` folder is a save still in progress, or abandoned.
reports=()
for folder in "$COPIED"/*; do
    if [ -d "$folder" ]; then reports+=("$(basename "$folder")"); fi
done
if [ "${#reports[@]}" -eq 0 ]; then
    echo "No reports to pull: the Feedback folder on '$DEVICE' is empty."
    exit 0
fi

mv "$COPIED" "$DEST"
STAGING_DONE="$STAGING"
STAGING=""
rm -rf "$STAGING_DONE"

# --- 5. The summary ----------------------------------------------------------
# The time, the screen and the note's first line of one report, or why it
# cannot be read.
summarise() { # folder
    local json="$1/report.json" schema created kind screen note
    if [ ! -f "$json" ]; then echo "unreadable: no report.json"; return; fi
    if ! schema="$(json_value "$json" schema)"; then
        echo "unreadable: report.json does not parse"; return
    fi
    case "$schema" in
        ''|*[!0-9]*) echo "unreadable: report.json has no schema number"; return ;;
    esac
    if [ "$schema" -gt "$KNOWN_SCHEMA" ]; then
        echo "unreadable: schema $schema is newer than this script reads ($KNOWN_SCHEMA)"; return
    fi
    if ! created="$(json_value "$json" createdAt)" || ! kind="$(json_value "$json" screen.kind)" \
        || ! note="$(json_value "$json" note)"; then
        echo "unreadable: report.json lacks createdAt, screen or note"; return
    fi
    screen="$kind"
    if [ "$kind" = "session" ]; then
        screen="session $(json_value "$json" screen.session || echo '?')"
    fi
    note="$(printf '%s\n' "$note" | sed -n '1p')"
    printf '%s  %s  %s\n' "$created" "$screen" "${note:-(no note)}"
}

echo "Pulled ${#reports[@]} report(s) from '$DEVICE' to $DEST"
# Newest first, as the app lists them: the folder name starts with its UTC time.
while IFS= read -r id; do
    printf '%s  %s\n' "$id" "$(summarise "$DEST/$id")"
done < <(printf '%s\n' "${reports[@]}" | sort -r)
