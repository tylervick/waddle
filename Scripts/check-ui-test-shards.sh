#!/bin/bash
# Refuses a shard list under which a full UI Tests leg would not run every
# WaddleUITests class exactly once.
#
# Issue #599 split each full leg of .github/workflows/ui-tests.yml into shard
# jobs, each running the classes .github/ui-test-shards.txt gives it with
# -only-testing. Before that a full leg ran `-only-testing:WaddleUITests`, so
# a new test class ran the day it landed. Under shards it runs only if
# somebody adds it to the list, and a class nobody listed would be skipped by
# every shard while every shard stayed green -- the way a suite no workflow
# named once ran nowhere (docs/learnings/a-suite-no-workflow-names-runs-nowhere.md)
# and a test in a skipped class did (docs/learnings/a-test-in-a-skipped-class-runs-nowhere.md).
#
# What it refuses, all reported in one run:
#   1. A test class declared in App/UITests that no line of the list names.
#      A test class is one whose superclass is XCTestCase, or another test
#      class declared there. Tests added in an `extension` of a class run
#      with that class and need no line of their own.
#   2. A class named on two lines: it would run twice in a leg, or in a shard
#      and also be meant never to run.
#   3. A line naming something that is not a test class in App/UITests: a
#      renamed or deleted class, which -only-testing silently matches nothing.
#   4. Shard numbers with a gap, or no shard at all: the workflow makes jobs 1
#      to the highest number, so a missing number is a shard with no classes,
#      which xcodebuild would run as the whole suite.
#   5. A `none` class that ui-tests.yml does not -skip-testing. `none` is a
#      claim that CI never runs the class; the skip is what makes it true.
#   6. A line Scripts/ui-test-shards.sh cannot parse.
#   7. A shard that is not one contiguous run of the classes in the order
#      xcodebuild runs them (byte order of the name), with shard numbers
#      rising along it. Many classes launch without WADDLE_RESET_STORE and
#      start from the store the class before them left; a layout balanced by
#      time alone gave OversizedDiskIconTests a different predecessor from
#      main's, and 29 tests in that shard failed (run 47433922913). In
#      contiguous slices every class follows the class it follows on main,
#      except a shard's first, which starts on a fresh simulator as a whole
#      leg's first class does.
#
# Two ways to find the test classes:
#
#   Scripts/check-ui-test-shards.sh
#       reads the Swift sources in App/UITests. It needs no build, so it runs
#       in the workflow's plan job and in ci.yml's helper job on every pull
#       request. It is an early warning, NOT the authority: it reads one line
#       per declaration, so a class declared another way -- an attribute with
#       arguments such as @available(...) or @objc(Name), its superclass on
#       the next line, a typealias for XCTestCase -- is invisible to it (PR
#       #600's review proved all of these).
#
#   Scripts/check-ui-test-shards.sh --built <enumeration.json>
#       reads the tests the BUILT bundle contains, as
#       `xcodebuild test-without-building -enumerate-tests
#       -test-enumeration-format json` lists them, so a class counts however
#       it is declared, under the name -only-testing matches. Every full
#       shard of ui-tests.yml runs it against the build it tested, which is
#       what makes the rules above hold for what actually runs. A test that
#       is not inside a class (its identifier has no class part) is refused:
#       no shard's -only-testing can name it. An enumeration that reports
#       errors, or lists no WaddleUITests test, fails closed.
#
# There is no skip path: every input is a tracked file in this repository or
# the enumeration the caller names.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Overridable so the suite can point the guard at fixtures. CI passes nothing.
SHARDS_FILE="${UI_TEST_SHARDS_FILE:-$ROOT/.github/ui-test-shards.txt}"
SOURCES_DIR="${UI_TEST_SHARDS_SOURCES:-$ROOT/App/UITests}"
WORKFLOW_FILE="${UI_TEST_SHARDS_WORKFLOW:-$ROOT/.github/workflows/ui-tests.yml}"

BUILT=""
case "${1:-}" in
    '') ;;
    --built)
        [ $# -eq 2 ] || { echo "usage: $0 [--built <enumeration.json>]" >&2; exit 2; }
        BUILT="$2"
        [ -r "$BUILT" ] || { echo "error: cannot read $BUILT" >&2; exit 1; }
        ;;
    *) echo "usage: $0 [--built <enumeration.json>]" >&2; exit 2 ;;
esac

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for f in "$SHARDS_FILE" "$WORKFLOW_FILE"; do
    [ -r "$f" ] || { echo "error: cannot read $f" >&2; exit 1; }
done
if [ -z "$BUILT" ]; then
    [ -d "$SOURCES_DIR" ] || { echo "error: no directory $SOURCES_DIR" >&2; exit 1; }
fi

# Rule 6, and the list itself, from the same parser the workflow uses.
if ! UI_TEST_SHARDS_FILE="$SHARDS_FILE" "$ROOT/Scripts/ui-test-shards.sh" count > /dev/null; then
    echo "check-ui-test-shards: the list does not parse" >&2
    exit 1
fi
awk '!/^[[:space:]]*(#|$)/ { print $1, $2 }' "$SHARDS_FILE" > "$TMP/entries"

if [ -n "$BUILT" ]; then
    WHERE="the built bundle ($BUILT)"
    # One class per line, or "NOCLASS <identifier>" for a test outside one.
    if ! python3 -I - "$BUILT" > "$TMP/built" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    doc = json.load(f)
if doc.get("errors"):
    sys.exit("error: the enumeration reports errors: %s" % json.dumps(doc["errors"]))
seen = set()
for value in doc.get("values") or []:
    for key in ("enabledTests", "disabledTests"):
        for test in value.get(key) or []:
            parts = test["identifier"].split("/")
            if parts[0] != "WaddleUITests":
                continue
            line = parts[1] if len(parts) >= 3 else "NOCLASS " + test["identifier"]
            if line not in seen:
                seen.add(line)
                print(line)
PY
    then
        echo "check-ui-test-shards: cannot read the enumeration $BUILT" >&2
        exit 1
    fi
    grep -v '^NOCLASS ' "$TMP/built" | sort > "$TMP/classes" || true
    grep '^NOCLASS ' "$TMP/built" | sed 's/^NOCLASS //' > "$TMP/noclass" || true
    if [ ! -s "$TMP/classes" ] && [ ! -s "$TMP/noclass" ]; then
        echo "error: $BUILT lists no WaddleUITests test; enumerating the wrong products, or nothing, proves nothing" >&2
        exit 1
    fi
else
WHERE="$SOURCES_DIR"
: > "$TMP/noclass"
# Every `class Name: Base` declaration in the test sources, as "Name Base".
    # `class func` and `class var` never match: a name followed by a colon is
    # required. find, not a glob, so a test file in a subfolder counts too.
    find "$SOURCES_DIR" -name '*.swift' -type f > "$TMP/files"
    if [ ! -s "$TMP/files" ]; then
        echo "error: no Swift files under $SOURCES_DIR" >&2
        exit 1
    fi
    : > "$TMP/decls"
    while IFS= read -r f; do
        sed -n -E 's/^[[:space:]]*(@[A-Za-z]+[[:space:]]+)*((final|open|public|internal|private|fileprivate)[[:space:]]+)*class[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*:[[:space:]]*(XCTest\.)?([A-Za-z_][A-Za-z0-9_]*).*/\4 \6/p' "$f" >> "$TMP/decls"
    done < "$TMP/files"
    
    # Test classes: XCTestCase subclasses, then their subclasses, to a fixed point.
    awk '
        { base[$1] = $2 }
        END {
            do {
                grew = 0
                for (c in base) if (!(c in test) && (base[c] == "XCTestCase" || base[c] in test)) { test[c] = 1; grew = 1 }
            } while (grew)
            for (c in test) print c
        }
    ' "$TMP/decls" | sort > "$TMP/classes"
    if [ ! -s "$TMP/classes" ]; then
        echo "error: found no XCTestCase subclass under $SOURCES_DIR; the declaration pattern no longer matches the sources" >&2
        exit 1
    fi
    
fi

violations=0
err() {
    echo "error: $1" >&2
    violations=$((violations + 1))
}

# A test outside any class: no -only-testing:WaddleUITests/<class> selects it.
while IFS= read -r t; do
    err "$t is a test in no class in $WHERE: a shard runs classes, so it would run in none; put it in an XCTestCase subclass"
done < "$TMP/noclass"

# Rules 1 and 2.
while IFS= read -r c; do
    lines="$(awk -v c="$c" '$2 == c { printf "%s%s", sep, $1; sep = ", " }' "$TMP/entries")"
    case "$lines" in
        '') err "$c is a UI test class in no shard: add a line for it to $SHARDS_FILE" ;;
        *,*) err "$c is listed more than once ($lines) in $SHARDS_FILE: it must be in exactly one" ;;
    esac
done < "$TMP/classes"

# Rule 3 (and rule 2 for a name that is not a class at all).
while read -r shard c; do
    if ! grep -qx "$c" "$TMP/classes"; then
        err "$SHARDS_FILE names $c (shard $shard), which is not a UI test class in $WHERE"
    fi
done < "$TMP/entries"

# Rule 4.
n="$(UI_TEST_SHARDS_FILE="$SHARDS_FILE" "$ROOT/Scripts/ui-test-shards.sh" count)"
i=1
while [ "$i" -le "$n" ]; do
    if ! awk -v s="$i" '$1 == s { found = 1 } END { exit !found }' "$TMP/entries"; then
        err "shard $i has no classes, but shard $n exists: the workflow would run shard $i as the whole suite"
    fi
    i=$((i + 1))
done

# Rule 5.
while read -r shard c; do
    if [ "$shard" = none ] && ! grep -Eq -- "-skip-testing:WaddleUITests/$c([^A-Za-z0-9_]|\$)" "$WORKFLOW_FILE"; then
        err "$c is marked none, but $WORKFLOW_FILE has no -skip-testing:WaddleUITests/$c line, so a filtered run would include it"
    fi
done < "$TMP/entries"

# Rule 7. `sort` under LC_ALL=C is byte order, which is the order XCTest
# runs the classes of a bundle in.
prev_shard=""
prev_class=""
while IFS= read -r c; do
    shard="$(awk -v c="$c" '$2 == c && $1 != "none" { print $1; exit }' "$TMP/entries")"
    [ -n "$shard" ] || continue
    if [ -n "$prev_shard" ] && [ "$shard" -lt "$prev_shard" ]; then
        err "$c is in shard $shard but runs after $prev_class in shard $prev_shard: each shard must be one contiguous run of the class order, in shard order"
    fi
    prev_shard="$shard"
    prev_class="$c"
done < <(LC_ALL=C sort "$TMP/classes")

if [ "$violations" -ne 0 ]; then
    echo "check-ui-test-shards: $violations problem(s)" >&2
    exit 1
fi
echo "check-ui-test-shards: $(wc -l < "$TMP/classes" | tr -d ' ') UI test classes, each in exactly one of $n shards or marked none"
