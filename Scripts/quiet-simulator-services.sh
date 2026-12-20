#!/bin/bash
# EXPERIMENT (draft pull request 727). Boots a simulator and stops ten of its
# background services before the unit tests run in it, to measure whether the
# stalls of docs/learnings/a-silent-unit-leg-is-the-runner-not-a-test.md then
# go away.
#
# The ten are the ones at the top of the heartbeat through the hole in job
# 155992610915 (maps, widgets, Spotlight, asset downloads, the activity
# scheduler, Health, the App Store's engagement service), at 35 to 90% of a
# core each for 45 minutes while the test host got nothing. Each is disabled,
# so launchd does not start it again, and then booted out. Measured on an
# iPad Pro 13-inch (M4) simulator on iOS 27.0 (2026-12-20): all ten went and
# stayed gone, and SpringBoard and backboardd stayed up.
#
# It never fails for a service it could not stop: that is printed and the
# tests run as they would have. It fails only when the simulator cannot be
# found or booted.
#
# Usage: Scripts/quiet-simulator-services.sh <device-name> <os-version>
set -euo pipefail

if [ $# -ne 2 ]; then
    echo "usage: $0 <device-name> <os-version>" >&2
    exit 2
fi
DEVICE_NAME="$1"
OS_VERSION="$2"

SERVICES="com.apple.geod
com.apple.chronod
com.apple.jetpackassetd
com.apple.searchd
com.apple.dasd
com.apple.healthd
com.apple.ap.promotedcontentd
com.apple.accessibility.axassetsd
com.apple.mobileassetd
com.apple.amsengagementd"

say() { echo "[$(date -u '+%H:%M:%S')] $*"; }

# The same right-to-left parse as Scripts/prepare-ui-test-simulator.sh
# (docs/learnings/simctl-device-names-contain-parens.md).
if ! listing="$(xcrun simctl list devices available 2>&1)"; then
    echo "::error::simctl could not list devices: $listing"
    exit 1
fi
UDID="$(printf '%s\n' "$listing" | awk -v os="$OS_VERSION" -v dev="$DEVICE_NAME" '
    /^-- / { insection = ($0 == "-- iOS " os " --"); next }
    insection && /^    / {
        line = $0
        sub(/^    /, "", line)
        sub(/[[:space:]]+$/, "", line)
        sub(/ \([^()]*\)$/, "", line)
        n = match(line, / \([^()]*\)$/)
        if (n == 0) next
        name = substr(line, 1, n - 1)
        udid = substr(line, n + 2, RLENGTH - 3)
        if (name == dev && found == "") found = udid
    }
    END { print found }
')"
if [ -z "$UDID" ]; then
    echo "::error::no available simulator named '$DEVICE_NAME' on iOS $OS_VERSION"
    exit 1
fi
say "device: $DEVICE_NAME (iOS $OS_VERSION) $UDID"

if ! boot="$(xcrun simctl bootstatus "$UDID" -b 2>&1)"; then
    printf '%s\n' "$boot"
    echo "::error::simulator $UDID did not boot"
    exit 1
fi
say "boot finished"

# The simulator's services belong to the user that booted it.
domain="user/$(id -u)"
stopped=0
left=0
while IFS= read -r label; do
    if out="$(xcrun simctl spawn "$UDID" launchctl disable "$domain/$label" 2>&1)"; then
        # Not loaded is as good as stopped: disabled, it will not start.
        if out="$(xcrun simctl spawn "$UDID" launchctl bootout "$domain/$label" 2>&1)"; then
            say "stopped $label"
            stopped=$((stopped + 1))
        else
            say "disabled $label; it was not running ($(printf '%s' "$out" | head -n 1))"
            stopped=$((stopped + 1))
        fi
    else
        say "could not disable $label: $(printf '%s' "$out" | head -n 1)"
        left=$((left + 1))
    fi
done <<< "$SERVICES"

if listed="$(xcrun simctl spawn "$UDID" launchctl list 2>/dev/null)"; then
    while IFS= read -r label; do
        if printf '%s\n' "$listed" | grep -qE "^[0-9]+[[:space:]].*[[:space:]]$label\$"; then
            say "still running: $label"
            left=$((left + 1))
        fi
    done <<< "$SERVICES"
else
    say "could not list the simulator's services afterwards"
fi

if [ "$left" -eq 0 ]; then
    echo "WADDLE_SIMULATOR_QUIETED $stopped service(s) disabled and stopped"
else
    echo "WADDLE_SIMULATOR_NOT_QUIETED $left service(s) could not be stopped or are still running"
fi
