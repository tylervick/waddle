#!/bin/bash
# Tests for Scripts/release-due.sh.
#
# Fully HERMETIC: every case builds a throwaway git repository in $TMP, copies
# the script under test into it, and runs it there. Nothing here reads the real
# checkout's history, and nothing reaches App Store Connect or GitHub.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# The fixture repos must not inherit the developer's git config. Two settings
# in particular break this suite for one developer and not another:
# commit.gpgsign routes through the 1Password agent, and tag.gpgSign makes the
# plain `git tag build-1` below fail with `fatal: no tag message?` -- an error
# naming neither signing nor config. See
# docs/learnings/git-fixtures-inherit-signing-config.md.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

# Cases 10 and 11 assert on what the script does with NO repository. git
# searches upward for one, so without a ceiling those cases would silently
# measure whatever repository happens to contain $TMPDIR -- passing here and
# meaning nothing.
export GIT_CEILING_DIRECTORIES="$TMP"

# Builds a repo containing the script under test at the path it expects, and
# leaves the shell inside it. The script resolves its own ROOT from $0 and
# cd's there, exactly as every other guard in Scripts/ does, so copying it in
# is what makes the fixture -- not the real checkout -- the repo it measures.
make_repo() { # name
    d="$TMP/$1"; mkdir -p "$d/Scripts"; cd "$d"
    git init -q .
    cp "$ROOT/Scripts/release-due.sh" Scripts/release-due.sh
    chmod +x Scripts/release-due.sh
    git add -A; git commit -qm base
}

# A commit with no tag, so the fixtures can express "main moved".
commit() { # message
    echo "$1" >> log.txt; git add -A; git commit -qm "$1"
}

# Runs the script under test in the current fixture and prints its verdict.
# The status is captured rather than allowed to abort under `set -e`, because
# several cases below assert on a NON-zero status; `run` is only ever called
# from an `if` or with its status immediately tested.
run() {
    RUN_OUT=""; RUN_STATUS=0
    RUN_OUT="$(./Scripts/release-due.sh 2>"$TMP/stderr")" || RUN_STATUS=$?
    RUN_ERR="$(cat "$TMP/stderr")"
}

# 1. The once-ever bootstrap. A repo that has never shipped has no build-*
#    tag to measure from, and the honest answer is "ship" -- not "error",
#    which would make the very first release need a human.
make_repo bootstrap
run
[ "$RUN_STATUS" -eq 0 ] || fail "1: bootstrap exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "yes" ] || fail "1: bootstrap said '$RUN_OUT', want yes"
pass "no build-* tag anywhere is a bootstrap yes"

# 2. The quiet case this whole script exists for. A tag on HEAD means the
#    last release already carries every commit, and a build made now would be
#    byte-identical to the last one with an empty changelog behind it.
make_repo quiet
git tag build-201
run
[ "$RUN_STATUS" -eq 0 ] || fail "2: quiet night exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "no" ] || fail "2: quiet night said '$RUN_OUT', want no"
pass "tag on HEAD is no"

# 3. One merge since the last release is enough to ship.
make_repo one-commit
git tag build-201
commit "a fix"
run
[ "$RUN_STATUS" -eq 0 ] || fail "3: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "yes" ] || fail "3: said '$RUN_OUT', want yes"
pass "one commit since the tag is yes"

# 4. The ordinary active day: several merges since the last release.
make_repo many-commits
git tag build-201
commit one; commit two; commit three
run
[ "$RUN_STATUS" -eq 0 ] || fail "4: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "yes" ] || fail "4: said '$RUN_OUT', want yes"
pass "several commits since the tag is yes"

# 5. The lexical-sort trap, and the reason this uses `git describe` rather
#    than `git tag -l | sort | tail -1`. Sorted as text, build-9 comes after
#    build-10, so a naive implementation would measure from the OLDER tag,
#    find commits behind it, and ship a duplicate build on every merge once
#    the build number crossed into two digits. Ordered by ancestry,
#    build-10 is the nearest tag and the answer is no.
make_repo lexical-trap
git tag build-9
commit "after nine"
git tag build-10
run
[ "$RUN_STATUS" -eq 0 ] || fail "5: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "no" ] || fail "5: said '$RUN_OUT', want no -- build-9 sorts after build-10 as text"
pass "picks the nearest tag by ancestry, not the lexically largest"

# 6. The same shape as 5, but with real work after the newest tag.
make_repo lexical-trap-moved
git tag build-9
commit "after nine"
git tag build-10
commit "after ten"
run
[ "$RUN_STATUS" -eq 0 ] || fail "6: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "yes" ] || fail "6: said '$RUN_OUT', want yes"
pass "commits after the newest of several tags is yes"

# 7. Only build-* tags count. A repo tagged v1.0 but never shipped is still a
#    bootstrap: matching every tag would measure from v1.0 and report `no` on
#    a repo that has never uploaded anything at all.
make_repo other-tags-only
git tag v1.0
run
[ "$RUN_STATUS" -eq 0 ] || fail "7: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "yes" ] || fail "7: said '$RUN_OUT', want yes"
pass "a non-build-* tag does not count as a shipped build"

# 8. And a non-build-* tag laid down after the last release does not mask the
#    commits behind it.
make_repo other-tags-newer
git tag build-201
commit "a fix"
git tag v1.1
run
[ "$RUN_STATUS" -eq 0 ] || fail "8: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "yes" ] || fail "8: said '$RUN_OUT', want yes"
pass "a newer non-build-* tag does not hide commits since the last build"

# 9. The shallow-clone fail-open, and the case that costs the most if it is
#    wrong. testflight.yml checks out with fetch-depth: 0 precisely because a
#    depth-1 clone has neither the build-* tags nor the history behind them --
#    a trap this repo already documents for Scripts/whats-to-test.sh. If that
#    setting is ever dropped, the tags are present but unreachable from HEAD,
#    and treating that as a bootstrap would ship a build on EVERY merge
#    forever while reporting success. It must fail closed instead.
make_repo unreachable-tag
git tag build-201
git checkout -q --orphan detached
git rm -r -q -f .
mkdir -p Scripts
cp "$ROOT/Scripts/release-due.sh" Scripts/release-due.sh
chmod +x Scripts/release-due.sh
git add -A; git commit -qm orphan
run
[ "$RUN_STATUS" -ne 0 ] || fail "9: unreachable tag exited 0 saying '$RUN_OUT'; want a non-zero fail-closed"
case "$RUN_ERR" in *error:*) ;; *) fail "9: stderr lacks an error: line: $RUN_ERR" ;; esac
pass "build-* tags that exist but are unreachable fail closed"

# 10. Not a git repository at all. Distinguished from case 1 on purpose: both
#     are "no tag found", but only one of them is a repo whose history was
#     genuinely measured. Answering `yes` here would be a guess.
mkdir -p "$TMP/norepo/Scripts"; cd "$TMP/norepo"
cp "$ROOT/Scripts/release-due.sh" Scripts/release-due.sh
chmod +x Scripts/release-due.sh
run
[ "$RUN_STATUS" -ne 0 ] || fail "10: non-repo exited 0 saying '$RUN_OUT'; want a non-zero fail-closed"
case "$RUN_ERR" in *error:*) ;; *) fail "10: stderr lacks an error: line: $RUN_ERR" ;; esac
pass "outside a git repository fails closed"

# 11. A repo with no commits yet. `git describe` and `git rev-list` both fail
#     against an unborn HEAD, and the failure must read as unanswerable rather
#     than as a bootstrap.
mkdir -p "$TMP/empty/Scripts"; cd "$TMP/empty"; git init -q .
cp "$ROOT/Scripts/release-due.sh" Scripts/release-due.sh
chmod +x Scripts/release-due.sh
run
[ "$RUN_STATUS" -ne 0 ] || fail "11: empty repo exited 0 saying '$RUN_OUT'; want a non-zero fail-closed"
case "$RUN_ERR" in *error:*) ;; *) fail "11: stderr lacks an error: line: $RUN_ERR" ;; esac
pass "a repo with no commits fails closed"

# 12. The verdict is the whole of stdout, with no decoration. testflight.yml
#     compares it with `=`, so a stray banner or a trailing period would make
#     the gate read every merge as `no` and silently stop releasing -- a
#     failure that looks exactly like a quiet week.
make_repo stdout-shape
git tag build-201
commit "a fix"
run
[ "$RUN_OUT" = "yes" ] || fail "12: stdout was '$RUN_OUT', want exactly yes"
pass "stdout is the bare verdict and nothing else"

# A commit touching one named path, so the fixtures can say WHAT moved.
commit_path() { # path, message
    mkdir -p "$(dirname "$1")"; echo "$2" >> "$1"; git add -A; git commit -qm "$2"
}

# 13. Builds ship on merge now, so a merge that changes nothing a tester could
#     notice must not spend a macOS runner or send a notification. Docs, the
#     test suites, the UI tests, the CI guards, this gate script, the
#     workflows themselves and the root prose are each named out in NON_BINARY_PATHS; one commit to
#     each, and the answer is still no.
make_repo non-binary-only
git tag build-201
commit_path docs/learnings/x.md "docs: a learning"
commit_path App/Tests/XTests.swift "test: a unit test"
commit_path App/UITests/XUITests.swift "test(ui): a ui test"
commit_path Scripts/test-x.sh "test: a suite"
commit_path Scripts/check-x.sh "ci: a guard"
# The gate script itself. The text appended is a comment, because this file
# is the script under test and is about to be run.
commit_path Scripts/release-due.sh "# ci: the gate itself"
commit_path Scripts/fixtures/x.txt "test: a fixture"
commit_path .github/workflows/x.yml "ci: a workflow"
commit_path .revyl/config.yaml "ci: the Revyl config"
commit_path Design/source/x.svg "design: a glyph source"
# The icon pipeline, whose output ships only once committed under App/, and
# the mise config for tools no build step runs (PR #473).
commit_path Scripts/build-mark.py "# build: the compositor"
commit_path Scripts/build-mark.py.lock "build: its Pillow lock"
commit_path Scripts/render-icons.sh "# build: the icon renderer"
commit_path Scripts/extract-freedoom-glyphs.py "# build: the glyph extractor"
# The App Store creative assets, which only the store listing shows.
commit_path Scripts/build-creative-assets.py "# docs(app-store): the generator"
commit_path Scripts/build-creative-assets.py.lock "docs(app-store): its lock"
# The UI-test workflow's helpers, which only ui-tests.yml runs (#618, #629).
for f in prepare-ui-test-simulator.sh ui-test-infra-retry.sh ui-test-launch-report.sh \
    ui-test-selection.sh ui-test-shards.sh; do
    commit_path "Scripts/$f" "# ci: a UI-test helper"
done
# The demo differential, which replays demos through a macOS build of the
# engine and is read by no build of the app.
commit_path Scripts/demo-differential.sh "# test(engine): the demo differential"
commit_path Scripts/demo-differential.py "# test(engine): its runner"
commit_path Scripts/demo-host/host_main.c "// test(engine): its command-line host"
commit_path .config/mise.toml "# chore: a non-binary tool pin"
commit_path README.md "docs: readme"
commit_path renovate.json "chore: renovate"
commit_path .coderabbit.yaml "chore: the CodeRabbit config"
# The crash report receiver, a Cloudflare Worker with its own deploy (#753).
commit_path Server/crash-report-receiver/src/index.ts "feat(server): the crash report receiver"
commit_path Server/crash-report-receiver/package-lock.json "chore(deps): the receiver's tools"
# The support page, static files with their own deploy too.
commit_path Server/support-page/public/index.html "docs(support): the help and privacy page"
commit_path Server/support-page/wrangler.jsonc "feat(server): where the page is served"
run
[ "$RUN_STATUS" -eq 0 ] || fail "13: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "no" ] || fail "13: said '$RUN_OUT', want no -- none of these paths reaches the binary"
pass "commits that touch only non-binary paths are no"

# 14. One source change among many non-binary ones is enough to ship. The
#     exclusions narrow the diff; they never veto it.
make_repo mixed
git tag build-201
commit_path docs/learnings/x.md "docs: a learning"
commit_path App/Sources/X.swift "fix(ui): a change"
commit_path App/Tests/XTests.swift "test: its test"
run
[ "$RUN_STATUS" -eq 0 ] || fail "14: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "yes" ] || fail "14: said '$RUN_OUT', want yes -- App/Sources changed"
pass "a source change among non-binary changes is yes"

# 15. The list is an EXCLUSION list, so what it does not name ships. Pinned
#     for the build inputs that live next to excluded siblings and would be
#     the easy mistake: a release script and an engine patch under Scripts/,
#     the toolchain pins in mise.toml, a new script beside the UI-test
#     helpers (they are named one by one, not by pattern), and a brand-new
#     top-level directory nobody has classified yet.
for spec in \
    "Scripts/archive.sh:a release script" \
    "Scripts/patches/woof.patch:an engine patch" \
    "Scripts/build-engine.sh:the engine build" \
    "mise.toml:a toolchain pin" \
    ".config/mise/config.toml:another mise config, which could pin a build tool" \
    "Scripts/build-mark-x.sh:a sibling of the icon pipeline's files" \
    "Scripts/ui-test-new.sh:an unclassified sibling of the UI-test helpers" \
    "Engine/x.c:engine source" \
    "Server/another-service/index.ts:a sibling of the crash report receiver" \
    "NewThing/x.swift:an unclassified new directory"; do
    path="${spec%%:*}"; what="${spec#*:}"
    make_repo "binary-$(echo "$path" | tr '/.' '--')"
    git tag build-201
    commit_path "$path" "change $what"
    run
    [ "$RUN_STATUS" -eq 0 ] || fail "15: $path exited $RUN_STATUS: $RUN_ERR"
    [ "$RUN_OUT" = "yes" ] || fail "15: $path said '$RUN_OUT', want yes -- $what goes into the binary"
done
pass "paths not named in the exclusion list ship, including a new top-level one"

# 16. A path that is excluded at one depth is not excluded at another: a
#     README inside App/Sources matches `*.md` and stays out, but
#     Scripts/test-helpers.sh is a suite only by the `test-*.sh` pattern, and
#     Scripts/testing-notes.txt is not a suite at all.
make_repo pattern-edges
git tag build-201
commit_path Scripts/testing-notes.txt "chore: not a suite"
run
[ "$RUN_OUT" = "yes" ] || fail "16: Scripts/testing-notes.txt said '$RUN_OUT', want yes -- it is not a test-*.sh suite"
make_repo pattern-edges-md
git tag build-201
commit_path App/Sources/README.md "docs: a nested readme"
run
[ "$RUN_OUT" = "no" ] || fail "16: a nested README.md said '$RUN_OUT', want no -- *.md matches at any depth"
pass "the exclusion patterns match where intended and nowhere else"

# 17. The re-run of an old run (review of pull request 448). Commit A's run
#     lost a test job, so nothing shipped from it; B merged and shipped
#     build-307. Re-running A's failed job re-runs its release, at A. By
#     ancestry alone build-307 is invisible from A, the nearest tag is
#     build-306, A changed a source file, and the old answer was `yes`:
#     A archived and uploaded as build 308, an older tree than 307.
make_repo rerun-of-an-old-run
git tag build-306
mkdir -p App/Sources; echo a > App/Sources/a.swift; git add -A; git commit -qm "A: source"
A="$(git rev-parse HEAD)"
echo b > App/Sources/b.swift; git add -A; git commit -qm "B: source"
git tag build-307
git checkout -q "$A"
run
[ "$RUN_STATUS" -eq 0 ] || fail "17: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "no" ] || fail "17: an older commit than build-307 said '$RUN_OUT'; it would ship as build 308"
case "$RUN_ERR" in *"behind build-307"*) ;; *) fail "17: stderr does not say which build HEAD is behind: $RUN_ERR" ;; esac
pass "a commit behind the newest shipped build is no, and says which build"

# 18. Newest by NUMBER, not as text: behind build-10 with build-9 nearer is
#     still behind. Sorted as text build-9 is the "newest", it is reachable,
#     and the stale commit ships.
make_repo rerun-across-two-digits
git tag build-9
mkdir -p App/Sources; echo a > App/Sources/a.swift; git add -A; git commit -qm "A: source"
A="$(git rev-parse HEAD)"
commit "B"
git tag build-10
git checkout -q "$A"
run
[ "$RUN_STATUS" -eq 0 ] && [ "$RUN_OUT" = "no" ] || fail "18: behind build-10 said '$RUN_OUT' (status $RUN_STATUS): $RUN_ERR"
case "$RUN_ERR" in *"behind build-10"*) ;; *) fail "18: measured against the wrong build: $RUN_ERR" ;; esac
pass "behind is judged against the highest build number, not the lexically largest tag"

# 19. An annotated tag is a build too. Compared as a tag object it never
#     equals HEAD and is never an ancestor of anything.
make_repo rerun-annotated
git tag build-306
mkdir -p App/Sources; echo a > App/Sources/a.swift; git add -A; git commit -qm "A: source"
A="$(git rev-parse HEAD)"
commit "B"
git tag -a -m "build 307" build-307
run
[ "$RUN_STATUS" -eq 0 ] && [ "$RUN_OUT" = "no" ] || fail "19: at an annotated build tag said '$RUN_OUT' (status $RUN_STATUS): $RUN_ERR"
[ -z "$RUN_ERR" ] || fail "19: HEAD at the newest build was called behind it: $RUN_ERR"
git checkout -q "$A"
run
[ "$RUN_STATUS" -eq 0 ] && [ "$RUN_OUT" = "no" ] || fail "19: behind an annotated build tag said '$RUN_OUT' (status $RUN_STATUS): $RUN_ERR"
pass "an annotated build tag is read as the commit it names"

# 20. The refusal must not spread. The newest build tagged OFF the line HEAD
#     is on (a retry from another commit) is neither ahead nor behind; HEAD
#     still measures from its own nearest tag and ships. Refusing here would
#     stop every release for good behind a `no` that looks like a quiet week.
make_repo newest-build-off-the-line
git tag build-306
BASE="$(git rev-parse HEAD)"
git checkout -q -b retry
commit "a retry"
git tag build-307
git checkout -q -b line "$BASE"
mkdir -p App/Sources; echo a > App/Sources/a.swift; git add -A; git commit -qm "main: source"
run
[ "$RUN_STATUS" -eq 0 ] || fail "20: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "yes" ] || fail "20: a commit beside the newest build, not behind it, said '$RUN_OUT'"
pass "a newest build that is on another line does not stop a release"

# 21. And a tag that only looks like a build (build-notes) is not the newest
#     build: it sorts above every number and would otherwise make every
#     commit before it stale.
make_repo not-a-build-number
git tag build-306
mkdir -p App/Sources; echo a > App/Sources/a.swift; git add -A; git commit -qm "A: source"
A="$(git rev-parse HEAD)"
commit "later"
git tag build-notes
git checkout -q "$A"
run
[ "$RUN_STATUS" -eq 0 ] || fail "21: exited $RUN_STATUS: $RUN_ERR"
[ "$RUN_OUT" = "yes" ] || fail "21: a non-numeric build-* tag was taken for a shipped build: '$RUN_OUT' $RUN_ERR"
pass "a build-* tag with no number is not a shipped build to be behind"

echo "All release-due tests passed."
