#!/bin/bash
# Refuses a build whose engine compiles, or whose woof.pk3 ships, third-party
# material that the shipped licence notices do not cover.
#
# Issue #614: App/Resources/Licenses/NOTICES.md listed every vendored
# *project* (Woof, SDL, OpenAL Soft, libsndfile...) and none of the code
# vendored *inside* them -- miniz, yyjson, PFFFT, Nuked OPL3, yuv2rgb, ALAC
# and more -- although that code is compiled into the same binary under
# licences of its own, several of which require their notice in binary
# redistributions. Every TestFlight and App Store build had shipped without
# them. The review of PR #619 then found the first version of this check
# passing two more gaps: Woof's MIT and Creative Commons assets (woof.pk3's
# DMXOPL bank and CC-BY sprites, the icon, the CC BY-SA console font), which
# one `Engine/woof/` row filed as GPL, and a BSD-3-Clause block at line 723
# of OpenAL Soft's alu.cpp, below the 60 lines it then scanned. See
# docs/learnings/project-licence-lists-miss-vendored-code.md. The second
# review of #619 (issue #626) found that Woof's README credits some assets
# under globs that match no file (`base/all-all/sm*.png` for files in
# graphics/), so its GPL default was what the check read for them and their
# manifest rows could be deleted with the check still passing.
#
# Scripts/bundled-notices.tsv is the reviewed manifest:
#   cover     what a section of App/Resources/Licenses/BUNDLED-COMPONENTS.txt
#             or a licence file there provides, as licence families;
#   path      which covers apply under a path (longest match wins);
#   holder    the copyright holders known to appear under a path;
#   legalese  where the files are that a glob in Woof's README "Legalese"
#             means but does not match, or `none` if they are gone.
#
# What ships, and so what is checked:
#   - woof.pk3's entries. App/Resources/woof.pk3 is listed with `unzip -Z1`
#     and each entry mapped to Engine/woof/base/<entry>, the file Woof's
#     base/CMakeLists.txt packs into it; an entry with no such file fails.
#     The pk3 is restored with the engine cache, so this part runs everywhere.
#   - every source and header `ninja -t deps` records for the objects in the
#     libraries Scripts/build-engine.sh merges into WoofEngine.xcframework,
#     plus their other inputs (OpenAL Soft embeds its HRTF data), read from
#     each Vendor/build/*-iphoneos tree that exists.
#
# For each shipped file:
#   1. a `path` row covers it;
#   2. every directory on its path that carries its own licence file
#      (LICENSE*, COPYING*, NOTICE*, BSD-3Clause...) has a row of its own;
#   3. every copyright line in it, anywhere in the file, matches a `holder`
#      row for its path;
#   4. every licence family it carries is provided by its row's covers. The
#      families come from licence text and SPDX tags in the file, and, under
#      Engine/woof/, from the per-file list in Woof's own README "Legalese",
#      which is the only record for binary assets. This is what stops one
#      row blanketing a directory whose files are under different licences.
# And always, with or without anything built: every manifest row is well
# formed, every cover it uses is declared, every section it names exists,
# every section is named, every licence file it names exists; and every glob
# in Woof's README Legalese matches a file under Engine/woof/, or has a
# `legalese` row whose globs do. A glob that matches nothing would otherwise
# leave the files it means to the README's GPL default, silently.
#
# Without build trees the compiled half prints `skip -`; a tree that exists
# but cannot be read fails closed. A library build-engine.sh names that no
# tree here produced (CI restores SDL and friends from cache without their
# trees) is a named `skip -` too. --require-build turns every such gap, and a
# missing woof.pk3, into a failure: ci.yml passes it when a pull request
# changes the manifest, the notices or this script, on a leg it builds cold,
# and the weekly cold build always does. So does Scripts/archive.sh, before
# every archive: the binary that is uploaded is checked from the trees it was
# built from (issue #633).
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
PK3="$TREE/App/Resources/woof.pk3"
WOOF_README="$TREE/Engine/woof/README.md"
FAMILIES=" gpl lgpl mit bsd 0bsd isc boost wtfpl zlib apache libpng notice pd cc0 cc-by cc-by-sa stackoverflow "

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

errors=0
err() { echo "error: $*" >&2; errors=$((errors + 1)); }
finish() {
    if [ "$errors" -gt 0 ]; then
        echo "check-bundled-notices: $errors problem(s). Add the notice to" >&2
        echo "  App/Resources/Licenses/BUNDLED-COMPONENTS.txt (copied from the" >&2
        echo "  component's own licence file) and rows to Scripts/bundled-notices.tsv." >&2
        exit 1
    fi
    exit 0
}
skip() {
    if [ "$REQUIRE_BUILD" -eq 1 ]; then err "--require-build: $*"; else echo "skip - $*"; fi
}

for f in "$MANIFEST" "$NOTICES"; do
    if [ ! -f "$f" ]; then
        echo "error: $f is missing." >&2
        exit 1
    fi
done

# --- The manifest and the notices file ------------------------------------

# Splits the manifest into its four row types and the covers they use;
# malformed rows are reported by line number. Fields are tab-separated; `#`
# starts a comment line.
awk -F'\t' -v work="$WORK" -v families="$FAMILIES" '
    function bad(msg) { print "line " NR ": " msg > (work "/malformed"); }
    function family_ok(f) { return f != "" && index(families, " " f " ") > 0 }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "cover" {
        if (NF != 3 || $2 !~ /^(section|file):./ || $3 == "") { bad("cover rows need a section: or file: cover and its families"); next }
        if (declared[$2]++) { bad("cover " $2 " is declared twice"); next }
        n = split($3, fs, ",")
        for (i = 1; i <= n; i++) if (!family_ok(fs[i])) { bad("cover " $2 ": unknown licence family \"" fs[i] "\""); next }
        print $2 "\t" $3 > (work "/covers")
        next
    }
    $1 == "path" {
        if (NF < 3 || $2 == "" || $3 == "") { bad("path rows need a path and a cover"); next }
        if (seen[$2]++) { bad("path " $2 " is listed twice"); next }
        n = split($3, covers, ",")
        for (i = 1; i <= n; i++) {
            c = covers[i]
            if (c ~ /^section:./)      { print substr(c, 9) > (work "/sections-used"); print c > (work "/covers-used") }
            else if (c ~ /^file:./)    { print substr(c, 6) > (work "/files-used"); print c > (work "/covers-used") }
            else if (c ~ /^none:/) {
                if (!family_ok(substr(c, 6))) { bad("path " $2 ": unknown licence family in \"" c "\""); next }
                if (NF < 4 || $4 == "") { bad("path " $2 ": " c " needs a reason in the fourth column"); next }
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
    $1 == "legalese" {
        if (NF != 4 || $2 == "" || $3 == "" || $4 == "") { bad("legalese rows need the README glob, the glob(s) its files are really under, and a reason"); next }
        if (aliased[$2]++) { bad("legalese " $2 " is listed twice"); next }
        print $2 "\t" $3 > (work "/aliases")
        next
    }
    { bad("unknown row type \"" $1 "\"") }
' "$MANIFEST"
touch "$WORK/malformed" "$WORK/paths" "$WORK/holders" "$WORK/covers" "$WORK/aliases" \
    "$WORK/covers-used" "$WORK/sections-used" "$WORK/files-used"
while IFS= read -r line; do
    err "Scripts/bundled-notices.tsv $line"
done < "$WORK/malformed"

while IFS= read -r c; do
    err "the manifest uses cover $c, but no cover row says which licence families it provides"
done < <(comm -23 <(sort -u "$WORK/covers-used") <(cut -f1 "$WORK/covers" | sort -u))

sed -n 's/^== \(.*\) ==$/\1/p' "$NOTICES" | sort > "$WORK/sections-have"
sort -u "$WORK/sections-used" > "$WORK/sections-used.sorted"
while IFS= read -r s; do
    err "the manifest names section \"$s\", which BUNDLED-COMPONENTS.txt does not have"
done < <(comm -23 "$WORK/sections-used.sorted" "$WORK/sections-have")
while IFS= read -r s; do
    err "BUNDLED-COMPONENTS.txt section \"$s\" is not named by any row of Scripts/bundled-notices.tsv"
done < <(comm -13 "$WORK/sections-used.sorted" "$WORK/sections-have")
if [ "$(uniq -d "$WORK/sections-have")" != "" ]; then
    err "BUNDLED-COMPONENTS.txt has duplicate sections: $(uniq -d "$WORK/sections-have" | tr '\n' ' ')"
fi
while IFS= read -r f; do
    if [ ! -f "$LICENSES/$f.txt" ] && [ ! -f "$LICENSES/$f.md" ]; then
        err "the manifest names licence file $f, which App/Resources/Licenses does not have"
    fi
done < <(sort -u "$WORK/files-used")

# --- Woof's own per-file licence list ---------------------------------------

# In README.md's "# Legalese" section, each "Files:" stanza names globs
# relative to Engine/woof and a "License:" line. Step 4a reads a file's
# licence from the last stanza that matches it, so a glob that matches no
# file is a credit that reaches nothing: the files it means fall to an
# earlier stanza, usually the GPL default, and only their manifest rows then
# say otherwise (issue #626: `base/all-all/sm*.png` and `base/all-all/dsdg*`,
# whose files are in graphics/ and sounds/). Every glob must therefore match
# a file in the checkout -- not only a shipped one: data/woof.ico is credited
# and never ships -- or have a `legalese` row saying where its files are;
# those globs are read in its place. A row may say `none` instead, for a
# credit whose files upstream deleted and left in the README: the glob is
# then dropped. That the files are gone, not moved or renamed, is the
# reviewer's to confirm: the check cannot tell, and `none` beside a deleted
# path row passes (issue #665; the learning file says why no rule here can
# close that). A row whose README glob is gone, or matches again, or whose
# own globs match nothing, is stale and fails too. The stanzas stay in the
# README's order, because the last one that matches a file is the one that
# applies. This needs only the checkout, so it runs with or without
# anything built.
LEGALESE=0
if [ -f "$WOOF_README" ] && grep -q '^# Legalese' "$WOOF_README"; then
    LEGALESE=1
    awk '
        /^# Legalese/ { on = 1; next }
        on && /^# / { on = 0 }
        !on { next }
        /^Files:/ {
            s = $0; sub(/^Files:[[:space:]]*/, "", s); gsub(/`|[[:space:]]+$/, "", s)
            files = s; next
        }
        /^License:/ {
            s = $0; sub(/^License:[[:space:]]*/, "", s); sub(/[[:space:]]+$/, "", s)
            lic = ""
            while (match(s, /\[[^]]*\]/)) { lic = lic (lic == "" ? "" : ";") substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH) }
            if (lic == "") lic = s
            print files "\t" lic
        }
    ' "$WOOF_README" > "$WORK/legalese-readme"
    if ! (cd "$TREE/Engine/woof" && find . -type f) > "$WORK/woof-find" 2> "$WORK/find.err"; then
        err "could not list the files under Engine/woof: $(head -1 "$WORK/find.err")"
        finish
    fi
    sed 's#^\./##' "$WORK/woof-find" > "$WORK/woof-files"
    awk -F'\t' '
        function glob2re(g,   r) {
            r = g; gsub(/\./, "\\.", r); gsub(/\?/, ".", r); gsub(/\*/, ".*", r)
            return "^" r "$"
        }
        function hits(g,   re, k) {
            re = glob2re(g)
            for (k = 1; k <= nfiles; k++) if (file[k] ~ re) return 1
            return 0
        }
        FILENAME == ARGV[1] { alias[$1] = $2; next }
        FILENAME == ARGV[2] { file[++nfiles] = $0; next }
        {
            ng = split($1, gl, /,[[:space:]]*/); out = ""
            for (i = 1; i <= ng; i++) {
                g = gl[i]; inreadme[g] = 1
                if (g in alias) {
                    if (hits(g)) print "STALE\t" g
                    else if (alias[g] == "none") g = ""
                    else {
                        na = split(alias[g], al, /,[[:space:]]*/)
                        for (j = 1; j <= na; j++) if (!hits(al[j])) print "DEAD\t" g "\t" al[j]
                        g = alias[g]
                    }
                } else if (!hits(g)) print "UNMATCHED\t" g "\t" $2
                if (g != "") out = out (out == "" ? "" : ", ") g
            }
            if (out != "") print "OK\t" out "\t" $2
        }
        END { for (g in alias) if (!(g in inreadme)) print "GONE\t" g }
    ' "$WORK/aliases" "$WORK/woof-files" "$WORK/legalese-readme" > "$WORK/legalese-verdict"
    while IFS='	' read -r kind glob rest; do
        case "$kind" in
            UNMATCHED) err "Engine/woof/README.md's Legalese credits \`$glob\` (License: $rest), which matches no file under Engine/woof/, so the files it means are read as whatever an earlier stanza says; add a \`legalese\` row to Scripts/bundled-notices.tsv saying where they are, or \`none\` if upstream deleted them" ;;
            STALE) err "Scripts/bundled-notices.tsv has a legalese row for \`$glob\`, but that glob of Woof's README now matches files under Engine/woof/; drop the row" ;;
            DEAD) err "Scripts/bundled-notices.tsv's legalese row for \`$glob\` points at \`$rest\`, which matches no file under Engine/woof/ (if the files are gone, the row says \`none\`)" ;;
            GONE) err "Scripts/bundled-notices.tsv has a legalese row for \`$glob\`, which Woof's README Legalese does not name" ;;
        esac
    done < <(grep -v '^OK	' "$WORK/legalese-verdict" | sort)
    # Not sorted: step 4a takes the last stanza that matches a file, so the
    # README's order is the meaning.
    sed -n 's/^OK	//p' "$WORK/legalese-verdict" > "$WORK/legalese"
elif [ -s "$WORK/aliases" ]; then
    err "Scripts/bundled-notices.tsv has legalese rows, but Engine/woof/README.md has no \"# Legalese\" section for them to refer to"
fi

# --- What ships: woof.pk3 -------------------------------------------------

: > "$WORK/shipped"
pk3_count=0
if [ -f "$PK3" ]; then
    if ! command -v unzip > /dev/null; then
        err "unzip is not on PATH, so App/Resources/woof.pk3 cannot be listed"
        finish
    fi
    if ! unzip -Z1 "$PK3" > "$WORK/pk3" 2> "$WORK/unzip.err"; then
        err "could not list App/Resources/woof.pk3: $(head -1 "$WORK/unzip.err")"
        finish
    fi
    while IFS= read -r entry; do
        case "$entry" in */) continue ;; esac
        pk3_count=$((pk3_count + 1))
        if [ -f "$TREE/Engine/woof/base/$entry" ]; then
            echo "Engine/woof/base/$entry" >> "$WORK/shipped"
        else
            err "woof.pk3 entry $entry has no source file Engine/woof/base/$entry, so it cannot be classified"
        fi
    done < "$WORK/pk3"
else
    skip "no App/Resources/woof.pk3; its assets were not checked"
fi

# --- What ships: the compiled engine ----------------------------------------

trees=()
for t in "$BUILD_ROOT"/*-iphoneos; do
    if [ -f "$t/build.ninja" ]; then trees+=("$t"); fi
done
lib_count=0
if [ "${#trees[@]}" -eq 0 ]; then
    skip "no iphoneos build tree under Vendor/build; compiled sources were not checked"
elif ! command -v ninja > /dev/null; then
    err "ninja is not on PATH, so the build trees under Vendor/build cannot be read"
    finish
else
    # The libraries build-engine.sh merges by name (woof's are merged by a
    # find over its tree, so every one that was built counts).
    grep -oE '\$OUT/\$platform/lib/lib[A-Za-z0-9_+.-]+\.a' "$ENGINE_SCRIPT" \
        | sed 's#.*/##' | sort -u > "$WORK/named-libs" || true
    if [ ! -s "$WORK/named-libs" ]; then
        err "found no \$OUT/\$platform/lib/lib*.a in Scripts/build-engine.sh; cannot tell which libraries ship"
        finish
    fi

    : > "$WORK/raw"
    : > "$WORK/found-libs"
    woof_seen=0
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
        case "$name" in
            woof-*)
                woof_seen=1
                # Step 3 reads Engine/woof/src with WOOF_IOS defined, which
                # is only sound if every object of the woof target is
                # compiled with it. Refuse otherwise.
                awk '
                    /^build src\/CMakeFiles\/woof\.dir\/[^:]*\.o:/ { cur = $2; n++; next }
                    cur != "" && /^  DEFINES = / { if ($0 !~ /-DWOOF_IOS( |$)/) print cur; cur = ""; next }
                    /^$/ { cur = "" }
                    END { if (n == 0) print "NO-OBJECTS" }
                ' "$t/build.ninja" > "$WORK/no-ios"
                if [ -s "$WORK/no-ios" ]; then
                    err "$name: the woof target is not compiled with -DWOOF_IOS ($(head -1 "$WORK/no-ios")), so WOOF_IOS-guarded code cannot be discounted"
                fi ;;
        esac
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
        skip "no woof-iphoneos build tree; the engine's own sources were not checked"
    fi
    while IFS= read -r lib; do
        skip "no build tree here produced $lib (restored from cache?); its sources were not checked"
    done < <(comm -23 "$WORK/named-libs" <(sort -u "$WORK/found-libs"))

    # Paths inside the checkout, relative to it; drop the SDK, generated
    # files in the build trees, and git metadata a version stamp depends on.
    awk -v tree="$TREE/" '
        index($0, tree) != 1 { next }
        { p = substr($0, length(tree) + 1) }
        p ~ /^Vendor\/build\// || p ~ /(^|\/)\.git\// { next }
        { print p }
    ' "$WORK/raw" >> "$WORK/shipped"
fi

sort -u "$WORK/shipped" > "$WORK/files"
file_count="$(wc -l < "$WORK/files" | tr -d ' ')"
if [ "$file_count" -eq 0 ]; then
    echo "skip - nothing shipped was found to check; checked the manifest and notices file only"
    finish
fi

# 1. Every shipped file falls under a path row; record which one.
awk -F'\t' '
    # A row is a file, a directory ending in "/", or a file-name prefix
    # ending in "*".
    function matches(f, p,   last) {
        last = substr(p, length(p))
        if (last == "*") return index(f, substr(p, 1, length(p) - 1)) == 1
        return f == p || (last == "/" && index(f, p) == 1)
    }
    NR == FNR { rule[$1] = $2; next }
    {
        f = $0; best = ""
        for (p in rule)
            if (matches(f, p) && length(p) > length(best)) best = p
        if (best == "") print f > "/dev/stderr"
        else print f "\t" best "\t" rule[best]
    }
' "$WORK/paths" "$WORK/files" > "$WORK/classified" 2> "$WORK/unclassified"
while IFS= read -r f; do
    err "$f ships in the app but no row of Scripts/bundled-notices.tsv covers it"
done < "$WORK/unclassified"

# 2. A directory with its own licence file is a component of its own.
awk '
    {
        d = $0
        while (sub(/\/[^\/]*$/, "", d)) {
            if (d == "Vendor/src" || d == "Vendor/out" || d == "Vendor" || d == "Engine") break
            if (!seen[d]++) print d
        }
    }
' "$WORK/files" > "$WORK/dirs"
cut -f1 "$WORK/paths" > "$WORK/path-prefixes"
shopt -s nocasematch
while IFS= read -r d; do
    for f in "$TREE/$d"/*; do
        n="${f##*/}"
        case "$n" in
            *.c|*.h|*.cpp|*.hpp|*.cc|*.m|*.mm|*.txt.in|*.cmake) continue ;;
        esac
        case "$n" in
            licen[cs]e*|copying*|copyright*|unlicense*|notice*|bsd-*|bsd[0-9]*|mit-licen*|apache-*|lgpl*|gpl-*|gpl[0-9]*|cc-by*|ofl*)
                if ! grep -qxF "$d/" "$WORK/path-prefixes"; then
                    err "$d/ carries its own licence file ($n) but has no row in Scripts/bundled-notices.tsv"
                fi
                break ;;
        esac
    done
done < "$WORK/dirs"
shopt -u nocasematch

# 3 and 4 read every shipped file whole. LC_ALL=C because many are binary
# (woof.pk3's lumps, the HRTF data set), and awk in a UTF-8 locale aborts on
# them. A copyright line ending in "by" is joined to the next, which is where
# Woof puts the names ("Copyright (C) 1999 by" / "id Software, Chi Hoang...").
#
# Files of the woof target (Engine/woof/src) are read as the compiler sees
# them with WOOF_IOS defined, which step "What ships" confirmed: the #else of
# an `#ifdef WOOF_IOS`, and an `#ifndef WOOF_IOS` branch, are not compiled
# and are not read. That is how upstream code a Waddle patch replaces -- the
# CC BY-SA 3.0 M_strcasestr in m_misc.c -- stays out of the verdict while
# it stays in the file for re-vendoring; drop the guard and it counts again.
# Any other #if is read in full.
if ! (cd "$TREE" && tr '\n' '\0' < "$WORK/files" | LC_ALL=C xargs -0 awk -v copyright="$WORK/copyright-lines" -v marks="$WORK/marks" -v unread="$WORK/unread" '
    function mark(fam) { print FILENAME "\t" fam > marks }
    function unleader(l) { gsub(/^[[:space:]\/*#;!-]+/, "", l); return l }
    # unleader() knows the comment leaders of C, shell, Lisp and Fortran. A
    # licence text also sits behind others (m4 `dnl`, a batch file REM), and
    # a leader left in the middle of the joined text hid the grant from every
    # rule below (issue #665). So the leader is also learned from the grant
    # itself: whatever stands before the grant on its own line is dropped
    # from the start of each line joined to it -- only as a whole word, with
    # white space or the end of the line after it. Without that a one-letter
    # leader (an `o` bullet) ate the first letter of "obtaining" and of
    # "this software", and a grant main read was read as a weaker licence or
    # as nothing (review of PR #667).
    function leadof(l, at) { l = substr(l, 1, at - 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", l); return l }
    function joined(l, lead,   n) {
        sub(/^[[:space:]]+/, "", l); n = length(lead)
        if (n > 0 && index(l, lead) == 1 && (length(l) == n || substr(l, n + 1, 1) ~ /[[:space:]]/)) l = substr(l, n + 1)
        return unleader(l)
    }
    # Whether a joined text opens the way ISC and 0BSD do: "Permission to
    # use, copy, modify, and/or distribute this software for any purpose".
    # Judged on its letters alone, with up to 12 stray ones allowed before
    # each word, so that what a line break leaves between two words does not
    # take the grant out of the rule: a leader that neither unleader() nor
    # the grant line gave away (later lines starting `|`, `| |` or `|word`),
    # the `\n"` and `"` of a C string literal, an HTML <br>. Twelve is short
    # of the "and documentation" and "and its documentation" that set the
    # other grants apart, which stay with the other rules. The words are
    # looked for after the "Permission to use," that set the rule off, not
    # after the first "permission to use" in any case: "You have permission
    # to use it: Permission to use, copy..." hid its grant behind the first
    # (second review of PR #667).
    function opens(s,   t, w, n, i, at) {
        at = index(s, "Permission to use,"); if (!at) return 0
        t = tolower(substr(s, at + 18)); gsub(/[^a-z]+/, "", t)
        n = split("copy modify distribute this software for any purpose", w, " ")
        for (i = 1; i <= n; i++) {
            at = index(t, w[i]); if (!at || at > 13) return 0
            t = substr(t, at + length(w[i]))
        }
        return 1
    }
    # A "Permission to use, copy, modify, and/or distribute this software for
    # any purpose" grant, joined with the lines after it. Only two texts are
    # named: ISC, by its whole condition, and 0BSD, by the grant ending in a
    # full stop with no condition at all. Anything else that opens this way
    # (the AT&T text in the dtoa code by David Gay, "...without fee is hereby granted,
    # provided that this entire notice is included in all copies") is
    # reported as unread and fails: guessing would file a licence that
    # requires its notice under one that requires nothing. Grants that open
    # differently ("...this software and its documentation for", the fdlibm
    # "...this software is freely granted") are left to the other rules.
    # The opening is judged by opens(), loosely; the two licences below are
    # matched exactly. So a grant with something still wedged between its
    # words matches neither and fails as unread, which is the point: it used
    # to pass, read as nothing. Not covered: a text whose "Permission to
    # use," is itself broken across lines, or with more than 12 letters
    # wedged at a break, is not seen at all.
    function flushuse() {
        gsub(/[[:space:]]+/, " ", use)
        if (opens(use)) {
            if (use ~ /for any purpose with or without fee is hereby granted, provided that the above copyright notice and this permission notice appear in all copies/) print usefile "\tisc" > marks
            else if (use ~ /for any purpose with or without fee is hereby granted\./) print usefile "\t0bsd" > marks
            else print usefile "\t" substr(use, index(use, "Permission to use"), 170) > unread
        }
        usen = 0; use = ""
    }
    # "Permission is hereby granted, free of charge," continues "to any
    # person obtaining" in MIT and "to any person or organization obtaining"
    # in Boost, and the break can fall between "person or" and
    # "organization".
    function flushfree() {
        gsub(/[[:space:]]+/, " ", free)
        print freefile "\t" (free ~ /to any person or organization obtaining/ ? "boost" : "mit") > marks
        freen = 0; free = ""
    }
    function iosguard(l) {
        if (l ~ /^[ \t]*#[ \t]*ifdef[ \t]+WOOF_IOS([ \t\/]|$)/ || l ~ /^[ \t]*#[ \t]*if[ \t]+defined[ \t]*\([ \t]*WOOF_IOS[ \t]*\)[ \t]*(\/[\/*].*)?$/) return "ios"
        if (l ~ /^[ \t]*#[ \t]*ifndef[ \t]+WOOF_IOS([ \t\/]|$)/ || l ~ /^[ \t]*#[ \t]*if[ \t]+![ \t]*defined[ \t]*\([ \t]*WOOF_IOS[ \t]*\)[ \t]*(\/[\/*].*)?$/) return "notios"
        return "other"
    }
    function compiled_out(   i) {
        for (i = 1; i <= depth; i++)
            if ((kind[i] == "ios" && inelse[i]) || (kind[i] == "notios" && !inelse[i])) return 1
        return 0
    }
    FNR == 1 && usen > 0 { flushuse() }
    FNR == 1 && freen > 0 { flushfree() }
    FNR == 1 { depth = 0; guarded = (index(FILENAME, "Engine/woof/src/") == 1) }
    guarded && /^[ \t]*#[ \t]*(if|ifdef|ifndef)([ \t(!]|$)/ { depth++; kind[depth] = iosguard($0); inelse[depth] = 0; next }
    guarded && /^[ \t]*#[ \t]*elif/ {
        if (depth && kind[depth] == "ios") inelse[depth] = 1
        else if (depth && kind[depth] == "notios") kind[depth] = "other"
        next
    }
    guarded && /^[ \t]*#[ \t]*else/ { if (depth && kind[depth] != "other") inelse[depth] = !inelse[depth]; next }
    guarded && /^[ \t]*#[ \t]*endif/ { if (depth) depth--; next }
    guarded && compiled_out() { next }
    FNR == 1 && held != "" { print prev "\t" held > copyright; held = "" }
    held != "" { print FILENAME "\t" held " " $0 > copyright; held = ""; next }
    /[Cc]opyright|COPYRIGHT/ && /(19|20)[0-9][0-9]|\([Cc]\)|©/ {
        if ($0 ~ /[[:space:]]by[[:space:]]*$/) { held = $0; prev = FILENAME }
        else print FILENAME "\t" $0 > copyright
    }
    /SPDX-License-Identifier:/ {
        s = $0; sub(/.*SPDX-License-Identifier:[[:space:]]*/, "", s)
        if (s ~ /LGPL/) mark("lgpl"); else if (s ~ /GPL/) mark("gpl")
        if (s ~ /0BSD/) { mark("0bsd"); gsub(/0BSD/, "", s) }
        if (s ~ /MIT/) mark("mit"); if (s ~ /BSD/) mark("bsd"); if (s ~ /Zlib/) mark("zlib")
        if (s ~ /ISC/) mark("isc"); if (s ~ /BSL-1/) mark("boost"); if (s ~ /WTFPL/) mark("wtfpl")
        if (s ~ /Apache/) mark("apache"); if (s ~ /libpng/) mark("libpng"); if (s ~ /CC0/) mark("cc0")
        if (s ~ /CC-BY-SA/) mark("cc-by-sa"); else if (s ~ /CC-BY/) mark("cc-by")
    }
    /(Lesser|Library) General Public License/ { mark("lgpl") }
    # "GNU General Public License" only: a wrapped LGPL header ("...the GNU
    # Lesser" / "General Public License for more details") is not the GPL.
    /GNU General Public License/ { mark("gpl") }
    # The licence text, or its name: alu.cpp says only "provided
    # under the BSD 3-Clause license" above its holders.
    # The Boost licence opens like the MIT one and is its own family; the
    # two are told apart by what follows, read with the next two lines.
    freen > 0 { free = free " " joined($0, freelead); if (--freen == 0) flushfree() }
    match($0, /Permission is hereby granted, free of charge/) {
        if (freen > 0) flushfree()
        free = $0; freefile = FILENAME; freen = 2; freelead = leadof($0, RSTART)
    }
    /MIT [Ll]icen[cs]e/ { mark("mit") }
    /Boost Software License/ { mark("boost") }
    # ISC and 0BSD share their grant and differ in what follows it. The text
    # wraps differently from file to file -- before "software for", or with
    # the condition five lines down -- so it is picked up at "Permission to
    # use," and read with the eight lines after it, comment leaders dropped.
    usen > 0 { use = use " " joined($0, uselead); if (--usen == 0) flushuse() }
    match($0, /Permission to use,/) {
        if (usen > 0) flushuse()
        use = $0; usefile = FILENAME; usen = 8; uselead = leadof($0, RSTART)
    }
    /ISC [Ll]icen[cs]e/ { mark("isc") }
    /0BSD|Zero[- ]Clause BSD|BSD Zero Clause/ { mark("0bsd") }
    /WTFPL|[Dd][Oo] [Ww][Hh][Aa][Tt] [Tt][Hh][Ee] [Ff][Uu][Cc][Kk] [Yy][Oo][Uu] [Ww][Aa][Nn][Tt]/ { mark("wtfpl") }
    /Redistribution and use (of the Software )?in source and binary forms|BSD[- ][23][- ]?[Cc]lause/ { mark("bsd") }
    /This notice may not be removed or altered from any source distribution|[Zz][Ll]ib [Ll]icen[cs]e/ { mark("zlib") }
    /Apache License/ { mark("apache") }
    /PNG Reference Library License/ { mark("libpng") }
    /provided that this notice|for unrestricted use/ { mark("notice") }
    /[Pp]ublic [Dd]omain|[Uu]nlicense/ { mark("pd") }
    /creativecommons\.org\/publicdomain\/zero|CC0[- ](1|[Ll]icen)/ { mark("cc0") }
    /creativecommons\.org\/licenses\/by-sa|CC BY-SA|CC-BY-SA/ { mark("cc-by-sa") }
    /creativecommons\.org\/licenses\/by\/|CC BY [0-9]|CC-BY-[0-9]/ { mark("cc-by") }
    # A link to a Stack Overflow or Stack Exchange question or answer: posts
    # there are CC BY-SA, whatever the file around them says. Its row must
    # say what was taken -- a section if code was, none:stackoverflow with
    # the reason if it is only a reference, or if the author of the code
    # also released it under a licence that needs no notice (say CC0, with
    # a none:cc0 beside it).
    /(stackoverflow|stackexchange|superuser|serverfault|askubuntu)\.com\/(a|q|questions|answers)\// { mark("stackoverflow") }
    END { if (held != "") print prev "\t" held > copyright; if (usen > 0) flushuse(); if (freen > 0) flushfree() }
') 2> "$WORK/scan.err"; then
    err "could not scan the shipped files: $(head -1 "$WORK/scan.err")"
    finish
fi
touch "$WORK/copyright-lines" "$WORK/marks" "$WORK/unread"

# A grant the reader could not name is a failure, never a guess.
while IFS='	' read -r f text; do
    err "$f: a permission grant that is neither ISC nor 0BSD, which this check cannot name: \"$text\"; read the licence and teach Scripts/check-bundled-notices.sh its family (or, if it is ISC or 0BSD broken up by a comment leader, that leader)"
done < <(sort -u "$WORK/unread")

# 3. Every copyright line names a holder known for its path.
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
' "$WORK/holders" "$WORK/copyright-lines" | sort -u > "$WORK/unknown-holders"
while IFS='	' read -r f line; do
    err "$f: copyright line matches no holder row: $line"
done < "$WORK/unknown-holders"

# 4a. Woof's own per-file licence list, as read above (a `legalese` row's
#     globs standing in for the README glob they correct). As in a Debian
#     copyright file, the last stanza that matches a file wins. Every licence
#     name must be mapped below, so a new one fails here rather than being
#     read as nothing.
if grep -q '^Engine/woof/' "$WORK/files"; then
    if [ "$LEGALESE" -eq 0 ]; then
        err "Engine/woof/README.md has no \"# Legalese\" section; cannot tell which Woof files are not GPL"
    else
        if [ ! -s "$WORK/legalese" ]; then
            err "Engine/woof/README.md's Legalese section has no Files:/License: stanzas"
        fi
        awk -F'\t' '
            function fam(name) {
                if (name ~ /^L?GPL-/) return name ~ /^LGPL/ ? "lgpl" : "gpl"
                if (name == "MIT") return "mit"
                if (name ~ /^BSD-[23]-Clause$/ || name == "FFTPACK License") return "bsd"
                if (name == "zlib") return "zlib"
                if (name == "public-domain") return "pd"
                if (name == "CC0-1.0") return "cc0"
                if (name ~ /^CC-BY-[0-9.]+$/) return "cc-by"
                if (name == "CC BY-SA" || name ~ /^CC-BY-SA-/) return "cc-by-sa"
                return ""
            }
            function glob2re(g,   r) {
                r = g; gsub(/\./, "\\.", r); gsub(/\?/, ".", r); gsub(/\*/, ".*", r)
                return "^" r "$"
            }
            NR == FNR {
                n++; nl = split($2, names, ";"); fams[n] = ""
                for (i = 1; i <= nl; i++) {
                    f = fam(names[i])
                    if (f == "") { print "UNKNOWN\t" names[i]; f = "?" }
                    fams[n] = fams[n] (fams[n] == "" ? "" : ",") f
                }
                ng = split($1, gl, /,[[:space:]]*/); pats[n] = ""
                for (i = 1; i <= ng; i++) pats[n] = pats[n] (i > 1 ? "\t" : "") glob2re(gl[i])
                next
            }
            /^Engine\/woof\// {
                rel = substr($0, length("Engine/woof/") + 1); hit = 0
                for (k = n; k >= 1 && !hit; k--) {
                    np = split(pats[k], pp, "\t")
                    for (i = 1; i <= np; i++) if (rel ~ pp[i]) { hit = k; break }
                }
                if (hit) {
                    nf = split(fams[hit], ff, ",")
                    for (i = 1; i <= nf; i++) print $0 "\t" ff[i]
                }
            }
        ' "$WORK/legalese" "$WORK/files" > "$WORK/legalese-marks"
        while IFS='	' read -r tag name; do
            err "Engine/woof/README.md's Legalese names licence \"$name\", which this check does not map to a family"
        done < <(grep '^UNKNOWN	' "$WORK/legalese-marks" || true)
        grep -v '^UNKNOWN	' "$WORK/legalese-marks" | awk -F'\t' '{ print $1 "\t" $2 "\tWoof README" }' > "$WORK/legalese-tagged" || true
    fi
fi
touch "$WORK/legalese-tagged"

# 4b. Every family a file carries is provided by its row's covers.
awk -F'\t' '{ print $1 "\t" $2 "\tlicence text" }' "$WORK/marks" \
    | cat - "$WORK/legalese-tagged" | sort -u > "$WORK/carried"
awk -F'\t' '
    FILENAME == ARGV[1] { provides[$1] = $2; next }
    FILENAME == ARGV[2] { row[$1] = $2; covers[$1] = $3; next }
    {
        f = $1; want = $2; src = $3
        if (!(f in row)) next
        n = split(covers[f], cs, ","); have = ""
        for (i = 1; i <= n; i++) {
            c = cs[i]
            have = have "," (c ~ /^none:/ ? substr(c, 6) : provides[c])
        }
        if (index(have ",", "," want ",") == 0)
            print f "\t" want "\t" src "\t" row[f] "\t" substr(have, 2)
    }
' "$WORK/covers" "$WORK/classified" "$WORK/carried" > "$WORK/uncovered"
while IFS='	' read -r f want src prefix have; do
    err "$f carries $want (from its $src), but its row $prefix provides only $have"
done < "$WORK/uncovered"

if [ "$errors" -eq 0 ]; then
    echo "ok - $file_count shipped files ($pk3_count from woof.pk3, the rest compiled into $lib_count libraries), each covered by Scripts/bundled-notices.tsv; $(wc -l < "$WORK/sections-have" | tr -d ' ') notice sections"
fi
finish
