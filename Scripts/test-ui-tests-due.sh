#!/bin/bash
# Tests for Scripts/ui-tests-due.sh.
#
# HERMETIC but for the last two cases: every other case builds a throwaway git
# repository in $TMP, copies the script under test into it, and runs it there
# behind a `gh` stub that answers from JSON fixtures through the real jq, so
# the script's own --jq expressions are what read them. Nothing reaches
# GitHub. The last two cases read the real checkout: the exclusion list
# against the files the UI tests are built and run from.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# See docs/learnings/git-fixtures-inherit-signing-config.md.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
# The no-repository case must not find the checkout this suite runs in.
export GIT_CEILING_DIRECTORIES="$TMP"

JQ="$(command -v jq)" || fail "this suite needs jq (the gh stub answers through it)"
GIT_DIR_OF="$(dirname "$(command -v git)")"

# The gh stub. It answers exactly the two queries the script makes, from
# $STUB/runs.json and $STUB/jobs-<run id>.json, and fails where a file named
# $STUB/fail-runs or $STUB/fail-jobs-<id> says to. Anything else is exit 64.
STUB="$TMP/stub"
mkdir -p "$STUB/bin"
cat > "$STUB/bin/gh" <<EOF
#!/bin/bash
set -euo pipefail
[ "\${1:-}" = api ] && [ "\${3:-}" = --jq ] && [ "\$#" -eq 4 ] \\
    || { echo "stub gh: unhandled args: \$*" >&2; exit 64; }
echo "\$2" >> "$STUB/calls"
case "\$2" in
    "repos/o/r/actions/workflows/ui-tests.yml/runs?branch=main&event=push&status=success&per_page=20")
        [ ! -e "$STUB/fail-runs" ] || { echo "stub gh: HTTP 502" >&2; exit 1; }
        "$JQ" -r "\$4" "$STUB/runs.json" ;;
    repos/o/r/actions/runs/*/jobs\\?per_page=100)
        id="\${2#repos/o/r/actions/runs/}"; id="\${id%%/*}"
        [ ! -e "$STUB/fail-jobs-\$id" ] || { echo "stub gh: HTTP 502" >&2; exit 1; }
        "$JQ" -r "\$4" "$STUB/jobs-\$id.json" ;;
    *) echo "stub gh: unhandled url: \$2" >&2; exit 64 ;;
esac
EOF
chmod +x "$STUB/bin/gh"

reset_stub() { rm -f "$STUB"/runs.json "$STUB"/jobs-*.json "$STUB"/fail-* "$STUB/calls"; }

# runs <id> <sha> [<id> <sha> ...], newest first, as the API lists them.
runs() {
    local out="" sep=""
    while [ "$#" -gt 0 ]; do
        out="$out$sep{\"id\":$1,\"head_sha\":\"$2\"}"; sep=","; shift 2
    done
    echo "{\"workflow_runs\":[$out]}" > "$STUB/runs.json"
}

# A run that ran both legs' shards, each with the conclusion given.
shard_jobs() { # run id, then four conclusions
    cat > "$STUB/jobs-$1.json" <<EOF
{"jobs":[
 {"name":"Plan UI test jobs","conclusion":"success"},
 {"name":"Build for UI tests","conclusion":"success"},
 {"name":"UI tests (shard 1 of 2)","conclusion":"$2"},
 {"name":"UI tests (shard 2 of 2)","conclusion":"$3"},
 {"name":"UI tests (iPad, shard 1 of 2)","conclusion":"$4"},
 {"name":"UI tests (iPad, shard 2 of 2)","conclusion":"$5"}]}
EOF
}

# A run the script answered `no` for: green, and no shard ran.
skipped_jobs() { # run id
    cat > "$STUB/jobs-$1.json" <<EOF
{"jobs":[
 {"name":"Plan UI test jobs","conclusion":"success"},
 {"name":"Build for UI tests","conclusion":"skipped"},
 {"name":"UI tests","conclusion":"skipped"}]}
EOF
}

make_repo() { # name
    d="$TMP/$1"; mkdir -p "$d/Scripts" "$d/App/Sources" "$d/docs"; cd "$d"
    git init -q .
    cp "$ROOT/Scripts/ui-tests-due.sh" Scripts/ui-tests-due.sh
    chmod +x Scripts/ui-tests-due.sh
    echo app > App/Sources/App.swift
    git add -A; git commit -qm base
}

# change <path> : commit a change to one file, creating it if need be.
change() {
    mkdir -p "$(dirname "$1")"; echo "$RANDOM$RANDOM" >> "$1"
    git add -A; git commit -qm "change $1"
}

sha() { git rev-parse HEAD; }

# Runs the script in the current fixture. Extra arguments are `env` settings.
run() {
    RUN_OUT=""; RUN_STATUS=0
    RUN_OUT="$(env PATH="$STUB/bin:$GIT_DIR_OF:/usr/bin:/bin" GH_TOKEN=stub \
        GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=999 "$@" \
        ./Scripts/ui-tests-due.sh 2>"$TMP/stderr")" || RUN_STATUS=$?
    RUN_ERR="$(cat "$TMP/stderr")"
}

expect() { # verdict, what
    [ "$RUN_STATUS" -eq 0 ] || fail "$2: exited $RUN_STATUS ($RUN_ERR)"
    [ "$RUN_OUT" = "$1" ] || fail "$2: expected '$1', got '$RUN_OUT' ($RUN_ERR)"
    pass "$2"
}

expect_error() { # text the error must contain, what
    [ "$RUN_STATUS" -ne 0 ] || fail "$2: exited 0 with '$RUN_OUT'"
    # No verdict on a failure: the caller reads stdout only when the exit is 0,
    # and a `no` printed before an error would be one `|| true` from a skip.
    [ -z "$RUN_OUT" ] || fail "$2: printed '$RUN_OUT' as well as failing"
    case "$RUN_ERR" in *"$1"*) ;; *) fail "$2: error does not say '$1': $RUN_ERR" ;; esac
    pass "$2"
}

# 1. The reason this exists: the suite passed, and the merges since changed
#    only the release path, docs and a shell suite. Nothing to run.
reset_stub; make_repo release-only
base="$(sha)"
change Scripts/archive.sh
change Scripts/bundled-notices.tsv
change Scripts/check-bundled-notices.sh
change Scripts/test-check-bundled-notices.sh
change docs/learnings/x.md
change README.md
runs 10 "$base"; shard_jobs 10 success success success success
run
expect no "release-path, docs and suite changes since the last green run answer no"

# 2. An app change answers yes, however many unseen paths came with it.
change App/Sources/App.swift
run
expect yes "an app change since the last green run answers yes"
case "$RUN_ERR" in *"App/Sources/App.swift"*) ;; *) fail "the reason does not name the changed file: $RUN_ERR" ;; esac
pass "the reason names what changed"

# 3. Defined by exclusion: a script nobody has classified is seen.
reset_stub; make_repo new-script
base="$(sha)"
change Scripts/brand-new-helper.sh
runs 10 "$base"; shard_jobs 10 success success success success
run
expect yes "a new script in Scripts/ answers yes until it is classified"

# 4. `*.md` means the top level. Markdown under App/ is bundled.
reset_stub; make_repo nested-md
base="$(sha)"
change App/Resources/Licenses/NOTICE.md
runs 10 "$base"; shard_jobs 10 success success success success
run
expect yes "Markdown under App/ answers yes"

# 5. A UI test, the workflow, and the shard list are all seen.
for path in App/UITests/PlayTabTests.swift .github/workflows/ui-tests.yml \
            .github/ui-test-shards.txt Scripts/prepare-ui-test-simulator.sh mise.toml; do
    reset_stub; make_repo "seen-$(basename "$path")"
    base="$(sha)"
    change "$path"
    runs 10 "$base"; shard_jobs 10 success success success success
    run
    expect yes "a change to $path answers yes"
done

# 6. A run answered `no` is green and tested nothing: it is never the base.
#    Here the app changed, the run for that merge was replaced while pending
#    (issue #590), and the next merge changed only docs and was answered no.
#    Measured from that run, this docs merge would be `no` as well and the
#    app change would never be tested.
reset_stub; make_repo skipped-run-is-no-base
tested="$(sha)"
change App/Sources/App.swift
change docs/a.md
answered_no="$(sha)"
change docs/b.md
runs 12 "$answered_no" 10 "$tested"
skipped_jobs 12; shard_jobs 10 success success success success
run
expect yes "a green run that ran no shard is not measured from"

# 7. Nor is a run with a shard that did not succeed, should the API ever
#    list one as green.
reset_stub; make_repo red-shard-is-no-base
tested="$(sha)"
change App/Sources/App.swift
partly="$(sha)"
change docs/b.md
runs 12 "$partly" 10 "$tested"
shard_jobs 12 success success cancelled success; shard_jobs 10 success success success success
run
expect yes "a run with a shard that did not succeed is not measured from"

# 8. The run asking is never its own base: a re-run of a green run would
#    otherwise find itself and answer no for whatever it was about to test.
reset_stub; make_repo own-run
tested="$(sha)"
change App/Sources/App.swift
runs 999 "$(sha)" 10 "$tested"
shard_jobs 999 success success success success; shard_jobs 10 success success success success
run
expect yes "the asking run is not its own base"

# 9. No green run that ran the shards at all (the first run after this
#    lands, or twenty answered-no runs in a row): run the suite.
reset_stub; make_repo no-base
runs 12 "$(sha)"; skipped_jobs 12
run
expect yes "no run to measure from answers yes"
reset_stub; make_repo no-runs
runs
run
expect yes "an empty run list answers yes"

# 10. The tested commit is not in the checkout (a shallow clone), or HEAD
#     does not descend from it (main rewritten, an old commit re-run).
reset_stub; make_repo missing-base
runs 10 0123456789abcdef0123456789abcdef01234567
shard_jobs 10 success success success success
run
expect yes "a tested commit missing from the checkout answers yes"
reset_stub; make_repo not-an-ancestor
git checkout -q -b side; change docs/side.md; side="$(sha)"
git checkout -q -; change docs/main.md
runs 10 "$side"; shard_jobs 10 success success success success
run
expect yes "a tested commit HEAD does not descend from answers yes"

# 11. A failed query is not an answer. Each of these read as an empty list
#     would be `yes` today; pinned as an error so a later edit cannot make
#     one of them the permissive `no`.
reset_stub; make_repo runs-query-fails
runs 10 "$(sha)"; shard_jobs 10 success success success success
touch "$STUB/fail-runs"
run
expect_error "could not list the green runs" "a failed run query fails closed"
rm "$STUB/fail-runs"; touch "$STUB/fail-jobs-10"
run
expect_error "could not list the jobs of run 10" "a failed job query fails closed"

# 12. No gh at all is a failed query like any other (the script has no
#     separate check for it), and no repository name or repository is an
#     error of its own.
reset_stub; make_repo no-gh
RUN_OUT=""; RUN_STATUS=0
mkdir -p "$TMP/no-gh-bin"
printf '#!/bin/bash\necho "gh: command not found" >&2\nexit 127\n' > "$TMP/no-gh-bin/gh"; chmod +x "$TMP/no-gh-bin/gh"
RUN_OUT="$(env PATH="$TMP/no-gh-bin:$GIT_DIR_OF:/usr/bin:/bin" GITHUB_REPOSITORY=o/r ./Scripts/ui-tests-due.sh 2>"$TMP/stderr")" || RUN_STATUS=$?
RUN_ERR="$(cat "$TMP/stderr")"
expect_error "could not list the green runs" "a gh that cannot run fails closed"
run GITHUB_REPOSITORY=
expect_error "GITHUB_REPOSITORY is not set" "a missing repository name fails closed"
mkdir -p "$TMP/bare/Scripts"; cp "$ROOT/Scripts/ui-tests-due.sh" "$TMP/bare/Scripts/"; cd "$TMP/bare"
run
expect_error "no HEAD commit" "no repository fails closed"

# 13. LIVE: every Scripts/ file the real list names still exists. An entry
#     that outlives its file excuses whatever is next given that name.
cd "$ROOT"
named=()
while IFS= read -r spec; do
    path="${spec#:(exclude,glob)}"
    [ "$path" != "$spec" ] || fail "an entry is not an (exclude,glob) pathspec: $spec"
    case "$path" in
        Scripts/test-\*.sh) ;;
        Scripts/*)
            case "$path" in *[*?[]*) fail "a Scripts/ entry other than the suites is a pattern: $path" ;; esac
            [ -f "$path" ] || fail "the list names $path, which does not exist"
            named+=("$path") ;;
    esac
done < <(Scripts/ui-tests-due.sh --print-not-seen)
[ "${#named[@]}" -gt 0 ] || fail "the list names no script; --print-not-seen is broken"
pass "every script the list names exists (${#named[@]})"

# 14. LIVE: none of them is reached from what the UI tests are built and run
#     from. The roots are ui-tests.yml, the setup-waddle-build action and
#     App/project.yml; a script is reached when a root, or a script already
#     reached, names it outside a whole-line comment. (Comments are left out
#     because they name a script's CALLERS as often as its callees:
#     engine-fingerprint.sh's header lists archive.sh as a consumer.) Any
#     other mention counts, in a string or a trailing comment too: that errs
#     towards refusing, which is the safe side. A failure means the entry
#     must come off the list, or the mention is stale and should go.
code() { grep -v '^[[:space:]]*#' "$1" || true; }
corpus="$TMP/corpus"
{ code .github/workflows/ui-tests.yml; code App/project.yml; } > "$corpus"
while IFS= read -r f; do code "$f" >> "$corpus"; done < <(git ls-files .github/actions)
[ -s "$corpus" ] || fail "the roots are empty"
reached=" "
grew=1
while [ "$grew" -eq 1 ]; do
    grew=0
    while IFS= read -r f; do
        case "$reached" in *" $f "*) continue ;; esac
        # The suites run nowhere in a UI job. The script under test is named
        # by ui-tests.yml, and its text is the list itself: walked, it would
        # "reach" every script it excludes.
        case "$f" in Scripts/test-*.sh|Scripts/ui-tests-due.sh) continue ;; esac
        if grep -qF -- "$(basename "$f")" "$corpus"; then
            reached="$reached$f "; grew=1
            if grep -Iq . "$f"; then code "$f" >> "$corpus"; fi
        fi
    done < <(git ls-files Scripts)
done
case "$reached" in *" Scripts/prepare-ui-test-simulator.sh "*) ;; *) fail "the reach walk did not find prepare-ui-test-simulator.sh, which ui-tests.yml runs; the walk is broken" ;; esac
for path in "${named[@]}"; do
    [ "$path" != Scripts/ui-tests-due.sh ] || continue
    case "$reached" in
        *" $path "*) fail "$path is on the not-seen list, but something the UI tests are built or run from names it" ;;
    esac
done
pass "no script on the list is reached from ui-tests.yml, the setup action or App/project.yml"

# 15. LIVE: the same for everything else on the list. Nothing the UI tests
#     are built or run from (the same roots, and every script the walk
#     reached) may name a shell suite, a directory the list excludes whole,
#     or a top-level file it excludes. `docs/` and `Design/` are looked for
#     as paths, a file by its name; whole-line comments do not count, as
#     above. A failure means the entry must come off the list.
others=0
while IFS= read -r spec; do
    path="${spec#:(exclude,glob)}"
    case "$path" in
        Scripts/test-\*.sh)
            while IFS= read -r f; do
                if grep -qF -- "$(basename "$f")" "$corpus"; then
                    fail "$f is a suite the list excludes, but something the UI tests are built or run from names it"
                fi
                others=$((others + 1))
            done < <(git ls-files 'Scripts/test-*.sh') ;;
        Scripts/*) ;;
        */\*\*)
            dir="${path%\*\*}"
            if grep -qE -- "(^|[^A-Za-z0-9_.-])${dir//./\\.}" "$corpus"; then
                fail "the list excludes $dir whole, but something the UI tests are built or run from names a path in it"
            fi
            others=$((others + 1)) ;;
        *)
            while IFS= read -r f; do
                # As a whole name: fetch-freedoom.sh's COPYING_SRC and its
                # `-iname 'COPYING*'` are Freedoom's licence inside the zip,
                # not this repository's COPYING.
                if grep -qE -- "(^|[^A-Za-z0-9_.*-])${f//./\\.}([^A-Za-z0-9_.*-]|\$)" "$corpus"; then
                    fail "$f is a top-level file the list excludes, but something the UI tests are built or run from names it"
                fi
                others=$((others + 1))
            done < <(git ls-files -- ":(glob)$path") ;;
    esac
done < <(Scripts/ui-tests-due.sh --print-not-seen)
[ "$others" -gt 10 ] || fail "the walk over the other entries checked only $others names; it is broken"
pass "no suite, excluded directory or excluded top-level file is named there either ($others checked)"

echo "All ui-tests-due tests passed."
