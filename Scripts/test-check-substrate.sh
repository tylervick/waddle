#!/bin/bash
# Tests for Scripts/check-substrate.sh.
#
# Fully HERMETIC: builds a fake repo in a temp dir and runs the guard there.
# Nothing here touches the real CLAUDE.md or docs/learnings/.
#
# check-substrate.sh no longer touches gh, the network, or any token -- it
# checks only CLAUDE.md and docs/learnings/, both part of the diff under
# review -- so these cases need no PATH stripping or credential scrubbing.
# The issue-format check, and the credential-scrubbing test
# fixture it needs, now live in Scripts/test-check-issue-format.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# Fake repo mirroring the layout the guard walks.
make_fixture() { # dest
    mkdir -p "$1/Scripts" "$1/docs/learnings"
    cp "$ROOT/Scripts/check-substrate.sh" "$1/Scripts/"
    printf '# rules\n' > "$1/CLAUDE.md"
    printf '# A learning\n' > "$1/docs/learnings/alpha.md"
    printf '# Learnings Index\n\n- [A learning](alpha.md) — hook\n' \
        > "$1/docs/learnings/INDEX.md"
}
check() { "$1/Scripts/check-substrate.sh"; }

# 1. Well-formed substrate -> pass, silently.
make_fixture "$TMP/a"
check "$TMP/a" >"$TMP/out" 2>&1 || fail "refused a well-formed substrate: $(cat "$TMP/out")"
[ ! -s "$TMP/out" ] || fail "should be silent on success, printed: $(cat "$TMP/out")"
pass "passes a well-formed substrate silently"

# 2. Missing CLAUDE.md -> refuse.
make_fixture "$TMP/b"; rm "$TMP/b/CLAUDE.md"
if check "$TMP/b" >"$TMP/out" 2>&1; then fail "passed with no CLAUDE.md"; fi
grep -q "CLAUDE.md is missing" "$TMP/out" || fail "missing-CLAUDE.md error unclear"
pass "fails when CLAUDE.md is missing"

# 3. CLAUDE.md over the cap -> refuse, and name the cap.
make_fixture "$TMP/c"; seq 1 51 > "$TMP/c/CLAUDE.md"
if check "$TMP/c" >"$TMP/out" 2>&1; then fail "passed a 51-line CLAUDE.md"; fi
grep -q "50-line cap" "$TMP/out" || fail "over-cap error does not name the cap"
pass "fails when CLAUDE.md exceeds the 50-line cap"

# 4. Learning file with no index entry -> refuse.
make_fixture "$TMP/d"; printf '# Orphan\n' > "$TMP/d/docs/learnings/orphan.md"
if check "$TMP/d" >"$TMP/out" 2>&1; then fail "passed an unindexed learning"; fi
grep -q "orphan.md has 0 index entries" "$TMP/out" || fail "orphan error unclear"
pass "fails when a learning file is missing from the index"

# 5. Learning file indexed twice -> refuse. A duplicate entry means one of them
#    is stale, and a reader following the wrong one gets the wrong hook.
make_fixture "$TMP/e"
printf -- '- [Again](alpha.md) — dupe\n' >> "$TMP/e/docs/learnings/INDEX.md"
if check "$TMP/e" >"$TMP/out" 2>&1; then fail "passed a doubly-indexed learning"; fi
grep -q "alpha.md has 2 index entries" "$TMP/out" || fail "duplicate error unclear"
pass "fails when a learning file is indexed more than once"

# 6. Index pointing at a file that does not exist -> refuse.
make_fixture "$TMP/f"
printf -- '- [Ghost](ghost.md) — nothing here\n' >> "$TMP/f/docs/learnings/INDEX.md"
if check "$TMP/f" >"$TMP/out" 2>&1; then fail "passed an index entry with no file"; fi
grep -q "points at missing file: ghost.md" "$TMP/out" || fail "dangling-entry error unclear"
pass "fails when the index points at a missing file"

# 7. Missing INDEX.md -> refuse.
make_fixture "$TMP/g"; rm "$TMP/g/docs/learnings/INDEX.md"
if check "$TMP/g" >"$TMP/out" 2>&1; then fail "passed with no INDEX.md"; fi
grep -q "INDEX.md is missing" "$TMP/out" || fail "missing-index error unclear"
pass "fails when INDEX.md is missing"

# 8. All problems are reported in one run, not just the first. A guard that
#    stops at the first error turns one fix-up into several round trips.
make_fixture "$TMP/h"; rm "$TMP/h/CLAUDE.md"
printf '# Orphan\n' > "$TMP/h/docs/learnings/orphan.md"
if check "$TMP/h" >"$TMP/out" 2>&1; then fail "passed a doubly-broken substrate"; fi
grep -q "CLAUDE.md is missing" "$TMP/out" || fail "did not report the CLAUDE.md problem"
grep -q "orphan.md has 0 index entries" "$TMP/out" || fail "did not report the index problem"
pass "reports every problem in a single run"

# Index with its one entry padded to an exact length. The entry's fixed part,
# `- [A learning](alpha.md) — `, is 27 characters and 29 bytes (the dash is
# three bytes), so a hook of N x's makes a line of 27 + N characters.
index_with_hook_of() { # dest, hook length
    local hook
    hook="$(printf 'x%.0s' $(seq 1 "$2"))"
    printf '# Learnings Index\n\n- [A learning](alpha.md) — %s\n' "$hook" \
        > "$1/docs/learnings/INDEX.md"
}

# 9. An index line of 121 characters -> refuse, naming the line and the cap.
#    Without a cap the index became a second copy of the learnings: lines up
#    to 1,199 characters by issue #786.
make_fixture "$TMP/i"; index_with_hook_of "$TMP/i" 94
if check "$TMP/i" >"$TMP/out" 2>&1; then fail "passed a 121-character index line"; fi
grep -q "INDEX.md line 3 is 121 characters, over the 120-character cap" "$TMP/out" \
    || fail "over-long-line error does not name the line and the cap: $(cat "$TMP/out")"
pass "fails when an index line is over 120 characters, naming the line"

# 10. Exactly 120 characters -> pass. The line is 122 bytes, and the guard is
#     run in the C locale as CI runs it, so this also pins that the cap counts
#     characters: a byte count would refuse every line near the cap for its dash.
make_fixture "$TMP/j"; index_with_hook_of "$TMP/j" 93
LC_ALL=C check "$TMP/j" >"$TMP/out" 2>&1 \
    || fail "refused an index line of exactly 120 characters: $(cat "$TMP/out")"
LC_ALL=en_US.UTF-8 check "$TMP/j" >"$TMP/out" 2>&1 \
    || fail "refused a 120-character index line in a UTF-8 locale: $(cat "$TMP/out")"
pass "passes an index line of exactly 120 characters, counted as characters"

# 11. The 121-character line is refused in the C locale too, so the two
#     locales agree on both sides of the cap.
if LC_ALL=C check "$TMP/i" >"$TMP/out" 2>&1; then fail "passed a 121-character line in the C locale"; fi
grep -q "INDEX.md line 3 is 121 characters" "$TMP/out" \
    || fail "C-locale count is not 121: $(cat "$TMP/out")"
pass "counts the same in the C locale"

# 12. Every over-long line is named, not just the first, and a line that is
#     not an entry (the index's own prose) is held to the cap as well.
make_fixture "$TMP/k"; index_with_hook_of "$TMP/k" 200
printf '%s\n' "$(printf 'y%.0s' $(seq 1 130))" >> "$TMP/k/docs/learnings/INDEX.md"
if check "$TMP/k" >"$TMP/out" 2>&1; then fail "passed two over-long index lines"; fi
grep -q "INDEX.md line 3 is 227 characters" "$TMP/out" || fail "did not name the long entry"
grep -q "INDEX.md line 4 is 130 characters" "$TMP/out" || fail "did not name the long prose line"
pass "names every over-long index line"

echo "All check-substrate tests passed."
