#!/bin/bash
# Reads .github/ui-test-shards.txt, the list of which shard of a full UI Tests
# leg runs each WaddleUITests class (issue #599), for
# .github/workflows/ui-tests.yml.
#
#   Scripts/ui-test-shards.sh count     the number of shards (the highest
#                                       shard number in the file)
#   Scripts/ui-test-shards.sh args <n>  one -only-testing:WaddleUITests/<class>
#                                       argument per line for shard <n>
#
# It does not judge the list; Scripts/check-ui-test-shards.sh does, and the
# workflow runs that check before it reads anything here. It does refuse what
# would make a shard run the wrong tests silently: an unreadable file, a line
# it cannot parse, a shard number that is not a whole number, and a shard
# with no classes. An empty shard is the dangerous one -- xcodebuild given no
# -only-testing runs the whole suite, and a shard would pass having run
# everything twice over.
#
# Runs on the macOS runners and on ubuntu (the workflow's plan job), so it
# keeps to POSIX awk.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SHARDS_FILE="${UI_TEST_SHARDS_FILE:-$ROOT/.github/ui-test-shards.txt}"

usage() {
    echo "usage: $0 count | args <shard>" >&2
    exit 2
}

[ $# -ge 1 ] || usage
[ -r "$SHARDS_FILE" ] || { echo "error: cannot read $SHARDS_FILE" >&2; exit 1; }

# Prints "<shard> <class>" for every entry, or fails naming the bad line.
entries() {
    awk '
        /^[[:space:]]*(#|$)/ { next }
        NF != 2 || ($1 != "none" && $1 !~ /^[1-9][0-9]*$/) || $2 !~ /^[A-Za-z_][A-Za-z0-9_]*$/ {
            printf "error: %s:%d: expected \"<shard number or none> <class>\", got: %s\n", FILENAME, FNR, $0 > "/dev/stderr"
            bad = 1
            next
        }
        { print $1, $2 }
        END { exit bad }
    ' "$SHARDS_FILE"
}

case "$1" in
    count)
        [ $# -eq 1 ] || usage
        list="$(entries)"
        n="$(printf '%s\n' "$list" | awk '$1 != "none" && $1 + 0 > max { max = $1 + 0 } END { print max + 0 }')"
        if [ "$n" -eq 0 ]; then
            echo "error: $SHARDS_FILE assigns no class to any shard" >&2
            exit 1
        fi
        echo "$n"
        ;;
    args)
        [ $# -eq 2 ] || usage
        case "$2" in
            ''|*[!0-9]*|0*) echo "error: shard must be a whole number from 1, got \"$2\"" >&2; exit 2 ;;
        esac
        list="$(entries)"
        args="$(printf '%s\n' "$list" | awk -v s="$2" '$1 == s { print "-only-testing:WaddleUITests/" $2 }')"
        if [ -z "$args" ]; then
            echo "error: shard $2 has no classes in $SHARDS_FILE" >&2
            exit 1
        fi
        printf '%s\n' "$args"
        ;;
    *)
        usage
        ;;
esac
