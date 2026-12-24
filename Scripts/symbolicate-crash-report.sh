#!/bin/bash
# Turns the frames of a Waddle crash report into function names (issue #750).
#
#   Scripts/symbolicate-crash-report.sh <report.txt> <Waddle.app.dSYM>
#
# <report.txt> is the text the "Waddle closed unexpectedly" sheet showed and
# sent (App/Sources/Diagnostics/CrashReportText.swift): a header, then one
# line per frame of the crashed thread, `binary 0xoffset uuid`. The engine,
# SDL and every dependency are linked into the one Waddle binary, so nearly
# every frame of interest reads `Waddle` plus an offset, and only that exact
# build's dSYM can say what the offset is. Each release's dSYM is the
# workflow artifact `Waddle-<build>-dSYM` of its TestFlight run
# (.github/workflows/testflight.yml), kept 90 days.
#
# What this REFUSES: a dSYM that is not the build the report came from. atos
# resolves any offset against any dSYM and prints a confident, wrong function
# name, so a frame of the dSYM's binary whose UUID is not the dSYM's stops
# the run before anything is resolved (exit 1). Frames of other binaries
# (system libraries) are printed as they are: their dSYMs are Apple's.
#
# Exit 0: every frame of the dSYM's binary was resolved (or the report has
# none, which is said on stderr). Exit 1: a UUID mismatch, or atos or
# dwarfdump failed. Exit 2: bad arguments or unreadable inputs.
set -euo pipefail

usage() {
    echo "usage: $(basename "$0") <report.txt> <Waddle.app.dSYM>" >&2
    exit 2
}

[ "$#" -eq 2 ] || usage
REPORT="$1"
DSYM="$2"
[ -f "$REPORT" ] || { echo "error: no report at $REPORT" >&2; exit 2; }
[ -d "$DSYM/Contents/Resources/DWARF" ] || {
    echo "error: $DSYM is not a dSYM bundle (no Contents/Resources/DWARF)" >&2
    exit 2
}

# The iOS app is arm64. The suite resolves a macOS fixture, also arm64.
ARCH="${SYMBOLICATE_ARCH:-arm64}"

# Exactly one binary: the frames are matched to it by name.
DWARF=""
COUNT=0
for candidate in "$DSYM/Contents/Resources/DWARF"/*; do
    if [ -f "$candidate" ]; then
        DWARF="$candidate"
        COUNT=$((COUNT + 1))
    fi
done
[ "$COUNT" -eq 1 ] || {
    echo "error: expected one binary in $DSYM/Contents/Resources/DWARF, found $COUNT" >&2
    exit 2
}
BINARY="$(basename "$DWARF")"

# `UUID: 5A8C3E1B-... (arm64) /path/to/DWARF/Waddle`, one line per slice.
if ! UUIDS="$(xcrun dwarfdump --uuid "$DSYM")"; then
    echo "error: dwarfdump could not read $DSYM" >&2
    exit 1
fi
DSYM_UUID="$(printf '%s\n' "$UUIDS" | awk -v arch="($ARCH)" '$1 == "UUID:" && $3 == arch { print toupper($2); exit }')"
[ -n "$DSYM_UUID" ] || {
    echo "error: $DSYM has no $ARCH slice; dwarfdump said:" >&2
    printf '%s\n' "$UUIDS" >&2
    exit 1
}

# A frame line is three fields: a name, 0x and hex digits (or ? where the
# payload gave no usable offset), and a UUID (or ?). Carriage returns go: a
# report pasted out of a web page or a mail has them.
FRAME='^[^ ]+ 0x([0-9a-fA-F]+|\?) ([0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}|\?)$'
CLEAN="$(mktemp)"
trap 'rm -f "$CLEAN"' EXIT
tr -d '\r' < "$REPORT" > "$CLEAN"

# First pass: refuse before resolving anything. A report half resolved
# against the wrong build is worse than none.
MINE=0
while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ $FRAME ]]; then
        name="${line%% *}"
        uuid="$(printf '%s' "${line##* }" | tr '[:lower:]' '[:upper:]')"
        if [ "$name" = "$BINARY" ]; then
            MINE=$((MINE + 1))
            if [ "$uuid" != "$DSYM_UUID" ]; then
                echo "error: this dSYM is not the build the report came from." >&2
                echo "  the report's $BINARY frames are of build UUID $uuid" >&2
                echo "  $DSYM is UUID $DSYM_UUID ($ARCH)" >&2
                echo "  find the Waddle-<build>-dSYM artifact of the build named on the report's App line." >&2
                exit 1
            fi
        fi
    fi
done < "$CLEAN"

if [ "$MINE" -eq 0 ]; then
    echo "note: the report has no $BINARY frame; nothing to resolve." >&2
fi

# Second pass: the report again, each of the binary's frames followed by
# what it is. -i adds the functions inlined at that address, innermost
# first: the engine is built at -O3 and a frame is often several.
while IFS= read -r line || [ -n "$line" ]; do
    printf '%s\n' "$line"
    if [[ "$line" =~ $FRAME ]]; then
        name="${line%% *}"
        rest="${line#* }"
        offset="${rest%% *}"
        if [ "$name" = "$BINARY" ] && [ "$offset" != "0x?" ]; then
            if ! resolved="$(xcrun atos -o "$DWARF" -arch "$ARCH" -offset -i "$offset")"; then
                echo "error: atos failed on $offset" >&2
                exit 1
            fi
            printf '%s\n' "$resolved" | sed 's/^/    /'
        fi
    fi
done < "$CLEAN"
