#!/bin/bash
# Tests for Scripts/check-issue-format.sh.
#
# Fully HERMETIC: builds a fake repo in a temp dir and runs the guard there.
# Nothing here touches real GitHub issues.
#
# Runs with PATH stripped to /usr/bin:/bin so `gh` is invisible, and with
# GH_TOKEN/GITHUB_TOKEN cleared and GH_CONFIG_DIR pointed at a nonexistent
# directory so a `gh` that does exist there -- e.g. a future macOS image that
# ships one at /usr/bin/gh -- still can't authenticate. This check's own
# workflow sets GH_TOKEN at the step level, and without clearing it here that
# token would leak into the "no gh" fixture below and run the real,
# authenticated `gh` against a directory that isn't a git repo, breaking case
# 1. That is deliberate: it pins the check's skip path, which is the
# behaviour CI depends on when no token is present, and it keeps the whole
# suite offline and deterministic. The one exception is case 2, which needs
# `gh` to appear installed and authenticated so it can reach the
# query-failure path; it prepends a fixture bin/ directory containing a stub
# `gh` instead, bypassing check() (and its cleared credentials) entirely.
#
# Every stubbed case sets GITHUB_REPOSITORY_OWNER, which is where the guard
# reads the owner's login from on a runner, so that no case depends on
# whether the suite itself runs inside GitHub Actions. Case 7 unsets it.
#
# Case 6 needs the real jq: its stub answers `gh issue list` from a JSON
# fixture through the guard's own --jq filter, so the filter is executed
# and not only read.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# Fake repo mirroring the layout the guard walks.
make_fixture() { # dest
    mkdir -p "$1/Scripts"
    cp "$ROOT/Scripts/check-issue-format.sh" "$1/Scripts/"
}
check() { env PATH=/usr/bin:/bin GH_TOKEN= GITHUB_TOKEN= GH_CONFIG_DIR=/nonexistent "$1/Scripts/check-issue-format.sh"; }

# 1. gh missing or unauthenticated -> skip cleanly, exit 0.
make_fixture "$TMP/a"
check "$TMP/a" >"$TMP/out" 2>&1 || fail "refused when gh is unavailable: $(cat "$TMP/out")"
grep -q "^skip - " "$TMP/out" || fail "did not report the gh skip; got: $(cat "$TMP/out")"
pass "skips cleanly and exits 0 when gh is missing or unauthenticated"

# 2. gh installed and authenticated, but the issue query itself fails (bad
#    token scope, network error, rate limit, wrong cwd) -> refuse, rather than
#    the `for n in $(gh issue list ...)` construct swallowing the
#    substitution's exit status under set -e and passing silently.
make_fixture "$TMP/b"
mkdir -p "$TMP/b/bin"
cat > "$TMP/b/bin/gh" <<'STUB'
#!/bin/bash
if [ "$1" = "auth" ] && [ "$2" = "status" ]; then
    exit 0
fi
if [ "$1" = "issue" ] && [ "$2" = "list" ]; then
    echo "gh: rate limited" >&2
    exit 1
fi
echo "unexpected stub gh invocation: $*" >&2
exit 1
STUB
chmod +x "$TMP/b/bin/gh"
if env PATH="$TMP/b/bin:/usr/bin:/bin" GITHUB_REPOSITORY_OWNER=the-owner "$TMP/b/Scripts/check-issue-format.sh" >"$TMP/out" 2>&1
then
    fail "passed when gh issue list itself failed"
fi
grep -q "gh issue list failed" "$TMP/out" || fail "issue-list-failure error unclear"
pass "fails when gh issue list itself fails, rather than passing silently"

# 3. The query must not filter by label server-side, and must ask for the
#    labels it now filters on locally (#171). `--label` resolves through
#    GitHub's search index, which omitted #79 from a label's set for days; an
#    issue it drops is never format-checked and this script goes green having
#    verified fewer issues than exist.
#
#    The stub bypasses --jq, so the local selector is not EXECUTED here; what
#    is pinned is the query shape that made the omission possible, and which
#    label the selector names. It must be needs:owner and must not be either
#    retired label: an issue still carrying agent:eligible or agent:blocked
#    has to pass untouched while the labels are being migrated.
make_fixture "$TMP/c"
mkdir -p "$TMP/c/bin"
cat > "$TMP/c/bin/gh" <<'STUB'
#!/bin/bash
if [ "$1" = "auth" ] && [ "$2" = "status" ]; then exit 0; fi
if [ "$1" = "issue" ] && [ "$2" = "list" ]; then
    echo "$*" > "$GH_ARGS_LOG"
    exit 0
fi
echo "unexpected stub gh invocation: $*" >&2
exit 1
STUB
chmod +x "$TMP/c/bin/gh"
env PATH="$TMP/c/bin:/usr/bin:/bin" GH_ARGS_LOG="$TMP/c-args" GITHUB_REPOSITORY_OWNER=the-owner \
    "$TMP/c/Scripts/check-issue-format.sh" >/dev/null 2>&1 || true
[ -f "$TMP/c-args" ] || fail "the check never called gh issue list"
if grep -q -- "--label" "$TMP/c-args"; then
    fail "the query filtered by label server-side; that path omits issues (see #171)"
fi
grep -q -- "labels" "$TMP/c-args" \
    || fail "the query does not request labels, so it cannot filter locally: $(cat "$TMP/c-args")"
grep -q -- 'name == "needs:owner"' "$TMP/c-args" \
    || fail "the selector does not key on needs:owner: $(cat "$TMP/c-args")"
if grep -q -- 'agent:' "$TMP/c-args"; then
    fail "the selector still names a retired agent: label: $(cat "$TMP/c-args")"
fi
grep -q -- "author" "$TMP/c-args" \
    || fail "the query does not request the author, so it cannot tell the owner's issues: $(cat "$TMP/c-args")"
grep -q -- '.author.login == "the-owner"' "$TMP/c-args" \
    || fail "the selector does not key the house format on the owner's login: $(cat "$TMP/c-args")"
for exempt in 'needs:triage' 'standing'; do
    grep -q -- "name == \"$exempt\"" "$TMP/c-args" \
        || fail "the selector does not exempt $exempt from the house format: $(cat "$TMP/c-args")"
done
pass "queries unfiltered, requests labels and author, and selects on needs:owner, the owner's login and the two exemptions"

# 4. The parsing half still bites: a needs:owner issue with no content under
#    its required heading is reported by number and heading. Without this the
#    change above could quietly reduce the check to a no-op and every case
#    would still pass. #222 has the three house sections and still fails: they
#    do not stand in for saying what needs the owner. #333 has the heading
#    with only whitespace under it, which is the same as not having it.
make_fixture "$TMP/d"
mkdir -p "$TMP/d/bin"
# `tr -d '\n'`: GNU base64 wraps at 76 characters, and a wrapped body would
# reach the guard as extra records with a chunk of base64 for an issue number.
# The real query emits one line per issue.
BODY_OK=$(printf '## Definition of done\nx\n## Needs the owner\nA device. Unblocks when measured.\n## Provenance\nx\n' | base64 | tr -d '\n')
BODY_BAD=$(printf '## Definition of done\nx\n## Verification\nx\n## Provenance\nx\n' | base64 | tr -d '\n')
BODY_EMPTY=$(printf '## Needs the owner\n\n  \n## Provenance\nx\n' | base64 | tr -d '\n')
cat > "$TMP/d/bin/gh" <<STUB
#!/bin/bash
if [ "\$1" = "auth" ] && [ "\$2" = "status" ]; then exit 0; fi
if [ "\$1" = "issue" ] && [ "\$2" = "list" ]; then
    printf '%s\towner-step\t-\t%s\n' 111 "$BODY_OK"
    printf '%s\towner-step\t-\t%s\n' 222 "$BODY_BAD"
    printf '%s\towner-step\t-\t%s\n' 333 "$BODY_EMPTY"
    exit 0
fi
exit 1
STUB
chmod +x "$TMP/d/bin/gh"
if env PATH="$TMP/d/bin:/usr/bin:/bin" GITHUB_REPOSITORY_OWNER=the-owner "$TMP/d/Scripts/check-issue-format.sh" >"$TMP/dout" 2>&1; then
    fail "passed despite issues #222 and #333 not saying what needs the owner"
fi
grep -q "#222" "$TMP/dout" || fail "the failure did not name #222: $(cat "$TMP/dout")"
grep -q "#333" "$TMP/dout" || fail "the failure did not name #333, whose section is whitespace: $(cat "$TMP/dout")"
grep -q "Needs the owner" "$TMP/dout" || fail "the failure did not name the missing heading"
grep -q "#111" "$TMP/dout" && fail "reported #111, which says what needs the owner"
[ "$(grep -c '^error: ' "$TMP/dout")" -eq 2 ] \
    || fail "expected exactly two errors (#222, #333), got: $(cat "$TMP/dout")"
pass "reports a needs:owner issue that does not say what needs the owner"

# 5. The house format: an issue marked `house` by the selector needs content
#    under both `## Definition of done` and `## Verification`. #444 has both.
#    #555 has no Verification. #666 has the Definition of done heading with
#    only whitespace under it. #777's only "## Verification" line is inside a
#    fenced block, which is text and not a heading. #888 is needs:owner and
#    house at once and lacks all three, so it is reported three times. #999
#    is needs:owner alone, with its section and neither house section, and
#    passes: the house rule is not applied to an issue the selector did not
#    mark for it.
make_fixture "$TMP/e"
mkdir -p "$TMP/e/bin"
b64() { base64 | tr -d '\n'; }
H_OK=$(printf '## Definition of done\nA thing is true.\n\nChecked by: a command\n## Verification\n```\nmise run test\n```\n## Provenance\nx\n' | b64)
H_NOVER=$(printf '## Definition of done\nA thing is true.\n## Provenance\nx\n' | b64)
H_BLANK=$(printf '## Definition of done\r\n \r\n\r\n## Verification\r\nmise run test\r\n' | b64)
H_FENCED=$(printf '## Definition of done\nA thing is true.\n```\n## Verification\nmise run test\n```\n' | b64)
H_NONE=$(printf 'Just a paragraph.\n' | b64)
H_STEP=$(printf '## Needs the owner\nA device. Unblocks when measured.\n' | b64)
cat > "$TMP/e/bin/gh" <<STUB
#!/bin/bash
if [ "\$1" = "auth" ] && [ "\$2" = "status" ]; then exit 0; fi
if [ "\$1" = "issue" ] && [ "\$2" = "list" ]; then
    printf '%s\t-\thouse\t%s\n' 444 "$H_OK"
    printf '%s\t-\thouse\t%s\n' 555 "$H_NOVER"
    printf '%s\t-\thouse\t%s\n' 666 "$H_BLANK"
    printf '%s\t-\thouse\t%s\n' 777 "$H_FENCED"
    printf '%s\towner-step\thouse\t%s\n' 888 "$H_NONE"
    printf '%s\towner-step\t-\t%s\n' 999 "$H_STEP"
    exit 0
fi
exit 1
STUB
chmod +x "$TMP/e/bin/gh"
if env PATH="$TMP/e/bin:/usr/bin:/bin" GITHUB_REPOSITORY_OWNER=the-owner "$TMP/e/Scripts/check-issue-format.sh" >"$TMP/eout" 2>&1; then
    fail "passed despite issues with no Definition of done or Verification"
fi
grep -q "#444" "$TMP/eout" && fail "reported #444, which has both sections: $(cat "$TMP/eout")"
grep -q "#999" "$TMP/eout" && fail "applied the house format to #999, which the selector did not mark for it: $(cat "$TMP/eout")"
grep -q "#555 has no content under '## Verification'" "$TMP/eout" || fail "did not report #555's missing Verification: $(cat "$TMP/eout")"
grep -q "#555 has no content under '## Definition of done'" "$TMP/eout" && fail "reported #555's Definition of done, which is there"
grep -q "#666 has no content under '## Definition of done'" "$TMP/eout" || fail "did not report #666's blank Definition of done (CRLF body): $(cat "$TMP/eout")"
grep -q "#666 has no content under '## Verification'" "$TMP/eout" && fail "reported #666's Verification, which is there (CRLF body)"
grep -q "#777 has no content under '## Verification'" "$TMP/eout" || fail "took a heading inside a fenced block for #777's Verification: $(cat "$TMP/eout")"
[ "$(grep -c '#888' "$TMP/eout")" -eq 3 ] || fail "expected three errors for #888 (both house sections and the owner step): $(cat "$TMP/eout")"
[ "$(grep -c '^error: ' "$TMP/eout")" -eq 6 ] \
    || fail "expected exactly six errors, got: $(cat "$TMP/eout")"
pass "reports an owner's issue with no Definition of done or no Verification"

# 6. The selector itself, executed. The stub answers `gh issue list` from a
#    JSON fixture through the --jq filter the guard passes, using the real
#    jq, so which issues are chosen is decided by the guard's own filter:
#      1  the owner's, no labels, full format            -> checked, passes
#      2  the owner's, no labels, no sections            -> checked, two errors
#      3  the owner's, needs:triage, no sections         -> not checked
#      4  the owner's, standing, no sections             -> not checked
#      5  someone else's, no labels, no sections         -> not checked
#      6  someone else's, needs:owner, no sections       -> owner step only
#      7  the owner's, needs:owner + standing, no body   -> owner step only
JQ="$(command -v jq)" || fail "this suite needs jq (case 6's gh stub answers through it)"
make_fixture "$TMP/f"
mkdir -p "$TMP/f/bin"
ln -s "$JQ" "$TMP/f/bin/jq"
cat > "$TMP/f/issues.json" <<'JSON'
[
 {"number":1,"author":{"login":"the-owner"},"labels":[{"name":"bug"}],
  "body":"## Definition of done\nTrue.\n## Verification\nmise run test\n"},
 {"number":2,"author":{"login":"the-owner"},"labels":[],"body":"nothing"},
 {"number":3,"author":{"login":"the-owner"},"labels":[{"name":"needs:triage"}],"body":"nothing"},
 {"number":4,"author":{"login":"the-owner"},"labels":[{"name":"standing"}],"body":"nothing"},
 {"number":5,"author":{"login":"a-stranger"},"labels":[],"body":"nothing"},
 {"number":6,"author":{"login":"a-stranger"},"labels":[{"name":"needs:owner"}],"body":"nothing"},
 {"number":7,"author":{"login":"the-owner"},"labels":[{"name":"needs:owner"},{"name":"standing"}],"body":null}
]
JSON
cat > "$TMP/f/bin/gh" <<STUB
#!/bin/bash
if [ "\$1" = "auth" ] && [ "\$2" = "status" ]; then exit 0; fi
if [ "\$1" = "issue" ] && [ "\$2" = "list" ]; then
    filter=""
    while [ "\$#" -gt 0 ]; do
        if [ "\$1" = "--jq" ]; then filter="\$2"; fi
        shift
    done
    [ -n "\$filter" ] || { echo "stub gh: no --jq filter given" >&2; exit 1; }
    exec jq -r "\$filter" "$TMP/f/issues.json"
fi
echo "unexpected stub gh invocation: \$*" >&2
exit 1
STUB
chmod +x "$TMP/f/bin/gh"
if env PATH="$TMP/f/bin:/usr/bin:/bin" GITHUB_REPOSITORY_OWNER=the-owner "$TMP/f/Scripts/check-issue-format.sh" >"$TMP/fout" 2>&1; then
    fail "passed despite #2, #6 and #7: $(cat "$TMP/fout")"
fi
for n in 1 3 4 5; do
    grep -q "issue #$n " "$TMP/fout" && fail "reported #$n, which is complete, exempt or not the owner's: $(cat "$TMP/fout")"
done
[ "$(grep -c 'issue #2 has no content' "$TMP/fout")" -eq 2 ] || fail "expected two house errors for #2: $(cat "$TMP/fout")"
grep -q "issue #6 is needs:owner" "$TMP/fout" || fail "did not hold #6 to the owner step: $(cat "$TMP/fout")"
grep -q "issue #6 has no content" "$TMP/fout" && fail "held #6, which is not the owner's, to the house format"
grep -q "issue #7 is needs:owner" "$TMP/fout" || fail "did not hold #7 to the owner step (null body): $(cat "$TMP/fout")"
grep -q "issue #7 has no content" "$TMP/fout" && fail "held #7, which is standing, to the house format"
[ "$(grep -c '^error: ' "$TMP/fout")" -eq 4 ] || fail "expected exactly four errors, got: $(cat "$TMP/fout")"
grep -q "^checked 4 open issues" "$TMP/fout" || fail "did not say it checked four issues (1, 2, 6, 7): $(cat "$TMP/fout")"
pass "the selector picks the owner's unexempt issues and every needs:owner issue, executed with jq"

# 7. Off a runner the owner's login is asked of gh. If that fails, or
#    answers with something that is not a login, the guard refuses: with no
#    owner the selector would match nobody and the house format would pass
#    having checked nothing. A login is put into the jq filter, so one
#    carrying a quote must never get there.
make_fixture "$TMP/g"
mkdir -p "$TMP/g/bin"
cat > "$TMP/g/bin/gh" <<'STUB'
#!/bin/bash
if [ "$1" = "auth" ] && [ "$2" = "status" ]; then exit 0; fi
if [ "$1" = "repo" ] && [ "$2" = "view" ]; then
    case "$OWNER_ANSWER" in
        fail) echo "gh: could not resolve repository" >&2; exit 1 ;;
        *) printf '%s\n' "$OWNER_ANSWER"; exit 0 ;;
    esac
fi
if [ "$1" = "issue" ] && [ "$2" = "list" ]; then echo "$*" > "$GH_ARGS_LOG"; exit 0; fi
exit 1
STUB
chmod +x "$TMP/g/bin/gh"
for answer in fail '' 'x" or true or "'; do
    rm -f "$TMP/g-args"
    if env -u GITHUB_REPOSITORY_OWNER PATH="$TMP/g/bin:/usr/bin:/bin" OWNER_ANSWER="$answer" GH_ARGS_LOG="$TMP/g-args" \
        "$TMP/g/Scripts/check-issue-format.sh" >"$TMP/gout" 2>&1; then
        fail "passed with no usable owner login (answer: '$answer')"
    fi
    grep -q "could not read the repository owner's login" "$TMP/gout" || fail "owner-login error unclear for '$answer': $(cat "$TMP/gout")"
    [ ! -f "$TMP/g-args" ] || fail "queried issues with an unusable owner login ('$answer')"
done
env -u GITHUB_REPOSITORY_OWNER PATH="$TMP/g/bin:/usr/bin:/bin" OWNER_ANSWER=the-owner GH_ARGS_LOG="$TMP/g-args" \
    "$TMP/g/Scripts/check-issue-format.sh" >"$TMP/gout" 2>&1 || fail "refused a good owner login from gh: $(cat "$TMP/gout")"
grep -q -- '.author.login == "the-owner"' "$TMP/g-args" || fail "the login gh gave did not reach the selector: $(cat "$TMP/g-args")"
pass "asks gh for the owner off a runner, and refuses when there is no usable login"

echo "All check-issue-format tests passed."
