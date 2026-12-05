#!/bin/bash
# Refuses a build whose engine compiles third-party code that the shipped
# licence notices do not cover.
#
# Issue #614: App/Resources/Licenses/NOTICES.md listed every vendored
# *project* (Woof, SDL, OpenAL Soft, libsndfile...) and none of the code
# vendored *inside* them -- miniz, yyjson, PFFFT, Nuked OPL3, yuv2rgb, ALAC
# and more -- although that code is compiled into the same binary under
# licences of its own, several of which require their notice in binary
# redistributions. Every TestFlight and App Store build had shipped without
# them. The project-level list could not see the gap, so this check works
# from what the build actually compiles. See
# docs/learnings/project-licence-lists-miss-vendored-code.md.
#
# Scripts/bundled-notices.tsv is the reviewed manifest. Its `path` rows map
# every compiled path to what covers it: a section of
# App/Resources/Licenses/BUNDLED-COMPONENTS.txt, a licence file in that
# directory, or `none` with the reason no notice is owed. Its `holder` rows
# list the copyright holders known to appear under a path.
#
# Always checked, with or without a build tree:
#   - every manifest row is well formed, names a section the notices file
#     has or a licence file that exists, and gives a reason for `none`;
#   - every section of the notices file is named by some row.
# Checked against each Vendor/build/*-iphoneos tree that exists, over every
# source and header `ninja -t deps` records for the objects in the libraries
# Scripts/build-engine.sh merges into WoofEngine.xcframework, plus their
# other inputs (OpenAL Soft embeds its default HRTF data file):
#   - every compiled file falls under a `path` row;
#   - every directory on a compiled file's path that carries its own licence
#     file (LICENSE*, COPYING*, COPYRIGHT*, NOTICE*...) has a row of its own,
#     because that is how a newly vendored library shows up;
#   - every copyright line in the first 60 lines of a compiled file matches a
#     `holder` row for its path, because that is how third-party code inside
#     an already-listed directory shows up (the DECORATE parser, gyro code,
#     nano_bsp and sRGB transform in Engine/woof/src were found that way).
#
# With no build tree at all it checks the manifest half and prints a `skip -`
# line for the rest. A tree that exists but cannot be read (ninja missing or
# failing) fails closed. A library build-engine.sh names that no tree here
# produced -- CI restores SDL and friends from cache without their build
# trees -- is reported with `skip -` and not checked, unless --require-build
# is given, which turns every such gap into a failure (the weekly cold build
# uses it, since it builds everything).
#
# Usage: Scripts/check-bundled-notices.sh [--require-build]
# BUNDLED_NOTICES_TREE points the check at another checkout (the test suite).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TREE="${BUNDLED_NOTICES_TREE:-$ROOT}"

REQUIRE_BUILD=0
case "${1:-}" in
    "") ;;
    --require-build) REQUIRE_BUILD=1 ;;
    *) echo "usage: $0 [--require-build]" >&2; exit 2 ;;
esac

MANIFEST="$TREE/Scripts/bundled-notices.tsv"
LICENSES="$TREE/App/Resources/Licenses"
NOTICES="$LICENSES/BUNDLED-COMPONENTS.txt"
BUILD_ROOT="$TREE/Vendor/build"
ENGINE_SCRIPT="$TREE/Scripts/build-engine.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

errors=0
err() { echo "error: $*" >&2; errors=$((errors + 1)); }
finish() {
    if [ "$errors" -gt 0 ]; then
        echo "check-bundled-notices: $errors problem(s). Add the notice to" >&2
        echo "  App/Resources/Licenses/BUNDLED-COMPONENTS.txt (copied from the" >&2
        echo "  component's own licence file) and a row to Scripts/bundled-notices.tsv." >&2
        exit 1
    fi
    exit 0
}

for f in "$MANIFEST" "$NOTICES"; do
    if [ ! -f "$f" ]; then
        echo "error: $f is missing." >&2
        exit 1
    fi
done

# --- The manifest and the notices file ------------------------------------

# Splits the manifest into path rules, holder rules and the covers they
# reference; malformed rows are reported by line number. Fields are
# tab-separated; `#` starts a comment line.
awk -F'\t' -v work="$WORK" '
    function bad(msg) { print "line " NR ": " msg > (work "/malformed"); }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "path" {
        if (NF < 3 || $2 == "" || $3 == "") { bad("path rows need a path and a cover"); next }
        if (seen[$2]++) { bad("path " $2 " is listed twice"); next }
        n = split($3, covers, ",")
        for (i = 1; i <= n; i++) {
            c = covers[i]
            if (c ~ /^section:./)      print substr(c, 9) > (work "/sections-used")
            else if (c ~ /^file:./)    print substr(c, 6) > (work "/files-used")
            else if (c == "none") {
                if (NF < 4 || $4 == "") { bad("path " $2 ": none needs a reason in the fourth column"); next }
            } else { bad("path " $2 ": unknown cover \"" c "\""); next }
        }
        print $2 "\t" $3 > (work "/paths")
        next
    }
    $1 == "holder" {
        if (NF != 3 || $2 == "" || $3 == "") { bad("holder rows need exactly a path and a holder"); next }
        print $2 "\t" $3 > (work "/holders")
        next
    }
    { bad("unknown row type \"" $1 "\"") }
' "$MANIFEST"
touch "$WORK/malformed" "$WORK/paths" "$WORK/holders" "$WORK/sections-used" "$WORK/files-used"
while IFS= read -r line; do
    err "Scripts/bundled-notices.tsv $line"
done < "$WORK/malformed"

sed -n 's/^== \(.*\) ==$/\1/p' "$NOTICES" | sort > "$WORK/sections-have"
sort -u "$WORK/sections-used" > "$WORK/sections-used.sorted"
while IFS= read -r s; do
    err "the manifest names section \"$s\", which BUNDLED-COMPONENTS.txt does not have"
done < <(comm -23 "$WORK/sections-used.sorted" "$WORK/sections-have")
while IFS= read -r s; do
    err "BUNDLED-COMPONENTS.txt section \"$s\" is not named by any row of Scripts/bundled-notices.tsv"
done < <(comm -13 "$WORK/sections-used.sorted" "$WORK/sections-have")
if [ "$(sort "$WORK/sections-have" | uniq -d)" != "" ]; then
    err "BUNDLED-COMPONENTS.txt has duplicate sections: $(sort "$WORK/sections-have" | uniq -d | tr '\n' ' ')"
fi
while IFS= read -r f; do
    if [ ! -f "$LICENSES/$f.txt" ] && [ ! -f "$LICENSES/$f.md" ]; then
        err "the manifest names licence file $f, which App/Resources/Licenses does not have"
    fi
done < <(sort -u "$WORK/files-used")

# --- What the build compiles ----------------------------------------------

trees=()
for t in "$BUILD_ROOT"/*-iphoneos; do
    if [ -f "$t/build.ninja" ]; then trees+=("$t"); fi
done
if [ "${#trees[@]}" -eq 0 ]; then
    if [ "$REQUIRE_BUILD" -eq 1 ]; then
        err "--require-build, but there is no iphoneos build tree under Vendor/build"
    else
        echo "skip - no iphoneos build tree under Vendor/build; checked the manifest and notices file only"
    fi
    finish
fi
if ! command -v ninja > /dev/null; then
    err "ninja is not on PATH, so the build trees under Vendor/build cannot be read"
    finish
fi

# The libraries build-engine.sh merges by name (woof's are merged by a find
# over its tree, so every one that was built counts).
grep -oE '\$OUT/\$platform/lib/lib[A-Za-z0-9_+.-]+\.a' "$ENGINE_SCRIPT" \
    | sed 's#.*/##' | sort -u > "$WORK/named-libs" || true
if [ ! -s "$WORK/named-libs" ]; then
    err "found no \$OUT/\$platform/lib/lib*.a in Scripts/build-engine.sh; cannot tell which libraries ship"
    finish
fi

: > "$WORK/raw"
: > "$WORK/found-libs"
woof_seen=0
lib_count=0
for t in "${trees[@]}"; do
    name="${t##*/}"
    if ! ninja -C "$t" -t targets all > "$WORK/targets" 2> "$WORK/ninja.err"; then
        err "ninja could not list the targets of $name: $(head -1 "$WORK/ninja.err")"
        continue
    fi
    : > "$WORK/libs"
    while IFS= read -r lib; do
        case "$name" in
            woof-*)
                if [ -f "$t/$lib" ]; then echo "$lib" >> "$WORK/libs"; fi ;;
            *)
                if grep -qxF "${lib##*/}" "$WORK/named-libs"; then
                    echo "$lib" >> "$WORK/libs"
                    echo "${lib##*/}" >> "$WORK/found-libs"
                fi ;;
        esac
    done < <(grep -E '^[^:]+\.a: ' "$WORK/targets" | grep -v ': phony$' | cut -d: -f1)
    case "$name" in woof-*) woof_seen=1 ;; esac
    while IFS= read -r lib; do
        lib_count=$((lib_count + 1))
        if ! ninja -C "$t" -t inputs "$lib" > "$WORK/inputs" 2> "$WORK/ninja.err"; then
            err "ninja could not list the inputs of $name/$lib: $(head -1 "$WORK/ninja.err")"
            continue
        fi
        grep -v '\.o$' "$WORK/inputs" | sed "s/^'//; s/'\$//" >> "$WORK/raw" || true
        grep '\.o$' "$WORK/inputs" > "$WORK/objs" || true
        if [ -s "$WORK/objs" ]; then
            if ! (cd "$t" && tr '\n' '\0' < "$WORK/objs" | xargs -0 ninja -t deps) > "$WORK/deps" 2> "$WORK/ninja.err"; then
                err "ninja could not list the dependencies of $name/$lib: $(head -1 "$WORK/ninja.err")"
                continue
            fi
            sed -n 's/^    //p' "$WORK/deps" >> "$WORK/raw"
        fi
    done < "$WORK/libs"
done

if [ "$woof_seen" -eq 0 ]; then
    if [ "$REQUIRE_BUILD" -eq 1 ]; then err "--require-build, but there is no woof-iphoneos build tree"
    else echo "skip - no woof-iphoneos build tree; the engine's own sources were not checked"; fi
fi
while IFS= read -r lib; do
    if [ "$REQUIRE_BUILD" -eq 1 ]; then
        err "build-engine.sh merges $lib, but no build tree under Vendor/build produces it"
    else
        echo "skip - no build tree here produced $lib (restored from cache?); its sources were not checked"
    fi
done < <(comm -23 "$WORK/named-libs" <(sort -u "$WORK/found-libs"))

# Paths inside the checkout, relative to it; drop the SDK, generated files in
# the build trees, and git metadata a version stamp depends on.
awk -v tree="$TREE/" '
    index($0, tree) != 1 { next }
    { p = substr($0, length(tree) + 1) }
    p ~ /^Vendor\/build\// || p ~ /(^|\/)\.git\// { next }
    { print p }
' "$WORK/raw" | sort -u > "$WORK/compiled"
compiled_count="$(wc -l < "$WORK/compiled" | tr -d ' ')"

# 1. Every compiled file falls under a path row.
awk -F'\t' '
    NR == FNR { rule[$1] = 1; next }
    {
        f = $0; hit = 0
        for (p in rule)
            if (f == p || (substr(p, length(p)) == "/" && index(f, p) == 1)) { hit = 1; break }
        if (!hit) print f
    }
' "$WORK/paths" "$WORK/compiled" > "$WORK/unclassified"
while IFS= read -r f; do
    err "$f is compiled into the engine but no row of Scripts/bundled-notices.tsv covers it"
done < "$WORK/unclassified"

# 2. A directory with its own licence file is a component of its own.
awk -F/ '
    {
        d = $0
        while (sub(/\/[^\/]*$/, "", d)) {
            if (d == "Vendor/src" || d == "Vendor/out" || d == "Vendor" || d == "Engine") break
            if (!seen[d]++) print d
        }
    }
' "$WORK/compiled" > "$WORK/dirs"
shopt -s nocasematch
while IFS= read -r d; do
    for f in "$TREE/$d"/*; do
        case "${f##*/}" in
            licen[cs]e*|copying*|copyright*|unlicense*|notice*)
                if ! cut -f1 "$WORK/paths" | grep -qxF "$d/"; then
                    err "$d/ carries its own licence file (${f##*/}) but has no row in Scripts/bundled-notices.tsv"
                fi
                break ;;
        esac
    done
done < "$WORK/dirs"
shopt -u nocasematch

# 3. Every copyright line near the top of a compiled file names a holder
#    known for its path.
#    LC_ALL=C because some compiled inputs are binary (woof.pk3's lumps, the
#    HRTF data set), and awk in a UTF-8 locale aborts on them. A line ending
#    in "by" is joined to the next, which is where Woof puts the names
#    ("Copyright (C) 1999 by" / "id Software, Chi Hoang, Lee Killough...").
if ! (cd "$TREE" && tr '\n' '\0' < "$WORK/compiled" | LC_ALL=C xargs -0 awk '
    FNR == 1 && held != "" { print prev "\t" held; held = "" }
    held != "" { print FILENAME "\t" held " " $0; held = ""; next }
    FNR > 60 { nextfile }
    /[Cc]opyright|COPYRIGHT/ && /(19|20)[0-9][0-9]|\([Cc]\)|©/ {
        if ($0 ~ /[[:space:]]by[[:space:]]*$/) { held = $0; prev = FILENAME; next }
        print FILENAME "\t" $0
    }
    END { if (held != "") print prev "\t" held }
') > "$WORK/copyright-lines" 2> "$WORK/scan.err"; then
    err "could not scan the compiled files for copyright lines: $(head -1 "$WORK/scan.err")"
    finish
fi
LC_ALL=C awk -F'\t' '
    NR == FNR { n++; hp[n] = $1; hs[n] = $2; next }
    {
        f = $1; line = $0; sub(/^[^\t]*\t/, "", line)
        for (i = 1; i <= n; i++)
            if (index(f, hp[i]) == 1 && index(line, hs[i]))
                next
        gsub(/^[[:space:]\/*#;-]+|[[:space:]*\/]+$/, "", line)
        print f "\t" line
    }
' "$WORK/holders" "$WORK/copyright-lines" > "$WORK/unknown-holders"
while IFS='	' read -r f line; do
    err "$f: copyright line matches no holder row: $line"
done < "$WORK/unknown-holders"

if [ "$errors" -eq 0 ]; then
    echo "ok - $compiled_count files compiled into $lib_count libraries, each covered by Scripts/bundled-notices.tsv; $(wc -l < "$WORK/sections-have" | tr -d ' ') notice sections"
fi
finish
