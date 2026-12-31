#!/bin/bash
# Tests for Scripts/check-runner-switch.sh.
#
# Case 1 runs the guard against the REAL tree, so that opening a second road
# to the self-hosted runner fails CI. Every other case copies the real
# workflows and setup action into $TMP, changes one thing, points the guard
# at the copy with RUNNER_SWITCH_ROOT and asserts that it then fails for
# that reason: the proof that case 1 is not passing vacuously. Nothing here
# reaches GitHub, and no runner label is written anywhere but in a copy.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

GUARD="$ROOT/Scripts/check-runner-switch.sh"
TREE="$TMP/tree"
CI="$TREE/.github/workflows/ci.yml"
ACTION="$TREE/.github/actions/setup-waddle-build/action.yml"
WATCHDOG="$TREE/.github/workflows/self-hosted-queue-watchdog.yml"

# The expression as ci.yml writes it. Held here as well as in the guard on
# purpose: a suite that read it from the guard would agree with any edit.
# shellcheck disable=SC2016
EXPR='${{ github.event_name == '"'push'"' && github.ref == '"'refs/heads/main'"' && github.run_attempt == 1 && fromJSON(vars.MAIN_UNIT_TEST_RUNNERS || '"'{}'"')[matrix.slug] || '"'xcode-27'"' }}'

# copy: a fresh copy of the real files the guard reads.
copy() {
    rm -rf "$TREE"
    mkdir -p "$TREE/.github/workflows" "$TREE/.github/actions/setup-waddle-build"
    cp "$ROOT"/.github/workflows/*.yml "$TREE/.github/workflows/"
    cp "$ROOT/.github/actions/setup-waddle-build/action.yml" "$ACTION"
}

# replace_line <file> <a whole line> <new line>: replaces the one line that
# is exactly that. Fails the suite when no line or several are, so a case
# cannot pass because its edit quietly did nothing.
replace_line() {
    local n
    n="$(grep -cxF -- "$2" "$1" || true)"
    [ "$n" -eq 1 ] || fail "test bug: $n lines of $(basename "$1") are exactly '$2', wanted 1"
    awk -v want="$2" -v new="$3" '$0 == want { print new; next } { print }' "$1" > "$1.new"
    mv "$1.new" "$1"
}

# insert_after <file> <a whole line> <new line>: adds a line after it.
insert_after() {
    local n
    n="$(grep -cxF -- "$2" "$1" || true)"
    [ "$n" -eq 1 ] || fail "test bug: $n lines of $(basename "$1") are exactly '$2', wanted 1"
    awk -v want="$2" -v new="$3" '{ print } $0 == want { print new }' "$1" > "$1.new"
    mv "$1.new" "$1"
}

check() { env RUNNER_SWITCH_ROOT="$TREE" "$GUARD"; }

# refused <what> <text the error must contain>: the copy must fail, and for
# this reason.
refused() {
    local out
    if out="$(check 2>&1)"; then
        fail "$1: the guard said ok ($out)"
    fi
    case "$out" in
        *"$2"*) ;;
        *) fail "$1: refused, but not for '$2': $out" ;;
    esac
}
accepted() {
    local out
    out="$(check 2>&1)" || fail "$1: the guard refused it: $out"
}

# The line the switch is on, as the real ci.yml has it.
SWITCH_LINE="    runs-on: $EXPR"

# 1. The real tree. This is the case that bites in CI.
out="$("$GUARD" 2>&1)" || fail "the real tree is refused: $out"
case "$out" in
    "check-runner-switch: ok - "*) ;;
    *) fail "the real tree: unexpected output: $out" ;;
esac
pass "the real workflows, setup action and watchdog pass"

# 2. An untouched copy passes, so every refusal below is its one change.
copy
accepted "an untouched copy"
grep -qxF -- "$SWITCH_LINE" "$CI" || fail "test bug: ci.yml does not hold the switch as this suite spells it"
pass "an untouched copy passes"

# 3. The expression with a test taken out or moved. Each of these still
#    parses, still runs green with the variable unset, and lets something
#    through: a pull request reads the variable, a re-run queues again for a
#    runner that is away, or a leg nobody named lands on another label.
# shellcheck disable=SC2016
for variant in \
    '${{ github.ref == '"'refs/heads/main'"' && github.run_attempt == 1 && fromJSON(vars.MAIN_UNIT_TEST_RUNNERS || '"'{}'"')[matrix.slug] || '"'xcode-27'"' }}' \
    '${{ github.event_name == '"'push'"' && github.run_attempt == 1 && fromJSON(vars.MAIN_UNIT_TEST_RUNNERS || '"'{}'"')[matrix.slug] || '"'xcode-27'"' }}' \
    '${{ github.event_name == '"'push'"' && github.ref == '"'refs/heads/main'"' && fromJSON(vars.MAIN_UNIT_TEST_RUNNERS || '"'{}'"')[matrix.slug] || '"'xcode-27'"' }}' \
    '${{ fromJSON(vars.MAIN_UNIT_TEST_RUNNERS || '"'{}'"')[matrix.slug] && github.event_name == '"'push'"' && github.ref == '"'refs/heads/main'"' && github.run_attempt == 1 || '"'xcode-27'"' }}' \
    '${{ github.event_name == '"'push'"' || github.ref == '"'refs/heads/main'"' && github.run_attempt == 1 && fromJSON(vars.MAIN_UNIT_TEST_RUNNERS || '"'{}'"')[matrix.slug] || '"'xcode-27'"' }}' \
    '${{ github.event_name != '"'pull_request'"' && github.ref == '"'refs/heads/main'"' && github.run_attempt == 1 && fromJSON(vars.MAIN_UNIT_TEST_RUNNERS || '"'{}'"')[matrix.slug] || '"'xcode-27'"' }}' \
    '${{ github.event_name == '"'push'"' && github.ref == '"'refs/heads/main'"' && github.run_attempt == 1 && fromJSON(vars.MAIN_UNIT_TEST_RUNNERS || '"'{}'"')[matrix.slug] || '"'macos-15'"' }}' \
    '${{ github.event_name == '"'push'"' && github.ref == '"'refs/heads/main'"' && github.run_attempt == 1 && vars.MAIN_UNIT_TEST_RUNNERS || '"'xcode-27'"' }}' \
    '${{ github.event_name == '"'push'"' && github.ref == '"'refs/heads/main'"' && github.run_attempt == 1 && fromJSON(vars.OTHER_RUNNERS || '"'{}'"')[matrix.slug] || '"'xcode-27'"' }}' \
    '${{ vars.MAIN_UNIT_TEST_RUNNERS || '"'xcode-27'"' }}'
do
    copy
    replace_line "$CI" "$SWITCH_LINE" "    runs-on: $variant"
    refused "the expression changed to $variant" "neither a plain GitHub label"
done
pass "the expression with a test removed, reordered, negated or widened is refused"

# 3b. Its spacing is not pinned, and a trailing comment is not part of it.
copy
replace_line "$CI" "$SWITCH_LINE" "    runs-on:   $(printf '%s' "$EXPR" | sed 's/ && /  \&\&  /g')   # the switch"
accepted "the expression with other spacing and a comment"
pass "the expression's spacing and a trailing comment are free"

# 4. Other roads to a runner that is not GitHub's, in every spelling YAML
#    gives `runs-on`. Any one of them in any workflow is a job the owner's
#    Mac would take from whoever can start that workflow.
# shellcheck disable=SC2016
for value in 'self-hosted' '[self-hosted, macOS, ARM64]' 'waddle-mini' '${{ vars.RUNNER }}' \
             '${{ inputs.runner }}' '${{ matrix.os }}' '"self-hosted"' ''; do
    copy
    replace_line "$TREE/.github/workflows/cold-build.yml" "    runs-on: xcode-27" "    runs-on: $value"
    refused "cold-build.yml with runs-on: '$value'" "cold-build.yml:"
done
copy
replace_line "$TREE/.github/workflows/cold-build.yml" "    runs-on: xcode-27" '    "runs-on": self-hosted'
refused "a quoted runs-on key" "cold-build.yml:"
copy
cat > "$TREE/.github/workflows/new.yml" <<'YML'
name: New
on: workflow_dispatch
jobs:
  build:
    runs-on:
      group: default
      labels: [self-hosted]
    steps:
      - run: echo hi
YML
refused "a runs-on mapping in a new workflow" "new.yml:5"
pass "self-hosted, a list, a group, a bare label and any other expression are refused in any workflow"

# 4b. Plain GitHub labels are what every other job has, with or without a
#     comment. A label that only starts like one is not.
copy
replace_line "$TREE/.github/workflows/cold-build.yml" "    runs-on: xcode-27" "    runs-on: macos-15-xlarge  # bigger"
accepted "a plain macos label with a comment"
copy
replace_line "$TREE/.github/workflows/cold-build.yml" "    runs-on: xcode-27" "    runs-on: macos-\${{ vars.X }}"
refused "a label with an expression inside it" "cold-build.yml:"
pass "plain xcode-27, ubuntu-* and macos-* labels are accepted, and nothing spliced into one"

# 5. The switch on another job. helper-suites runs on every pull request
#    too, which is harmless by the expression; the archive job is the one
#    that must never leave GitHub, because it holds the signing certificate.
copy
replace_line "$TREE/.github/workflows/testflight.yml" "    runs-on: xcode-27" "$SWITCH_LINE"
refused "the archive job on the switch" "testflight.yml:"
out="$(check 2>&1 || true)"
case "$out" in *"exactly one may"*) ;; *) fail "the archive job on the switch: the second user is not counted ($out)" ;; esac
pass "the expression on any job but ci.yml's unit-tests is refused, by file and line"

# 5b. The switch taken off the unit tests altogether is a decision, and the
#     guard, the watchdog and the document go with it. Left behind, they
#     would describe a switch that does nothing.
copy
replace_line "$CI" "$SWITCH_LINE" "    runs-on: xcode-27"
refused "no job on the switch" "no job takes its runner from MAIN_UNIT_TEST_RUNNERS"
pass "a tree in which nothing reads the variable is refused, not quietly ok"

# 6. The switched job is handed something. Each is a way for a value worth
#    stealing to reach a machine outside GitHub.
copy
insert_after "$CI" "          SKIP_TESTING: \${{ matrix.skip-testing }}" "          API_KEY: \${{ secrets.API_KEY }}"
refused "a secret in the unit-test job" "reads a secret"
copy
insert_after "$CI" "$SWITCH_LINE" "    environment: app-store"
refused "an environment on the unit-test job" "names an environment"
copy
insert_after "$CI" "$SWITCH_LINE" "    permissions:"
refused "permissions on the unit-test job" "sets permissions of its own"
copy
replace_line "$CI" "  contents: read" "  contents: write"
refused "a workflow-level write token" "workflow-level permissions"
copy
insert_after "$CI" "  contents: read" "  actions: write"
refused "a second workflow-level permission" "workflow-level permissions"
pass "a secret, an environment, job permissions or a wider workflow token on the legs is refused"

# 6b. A comment in the job may say the word; a step in ANOTHER job may read
#     a secret (the Revyl jobs do).
copy
insert_after "$CI" "$SWITCH_LINE" "    # never give this job secrets.ANYTHING or an environment: of its own"
accepted "a comment that names secrets"
pass "a comment in the job, and secrets in other jobs, are not counted"

# 7. A cache key without the suffix: the two kinds of runner would restore
#    each other's engine. Either key alone is enough.
for key in engine-xcode deps-xcode; do
    copy
    n="$(grep -c "key: $key" "$ACTION" || true)"
    [ "$n" -eq 1 ] || fail "test bug: 'key: $key' is on $n lines of action.yml"
    # shellcheck disable=SC2016
    awk -v key="key: $key" 'index($0, key) { sub(/\$\{\{ runner\.environment[^}]*\}\}$/, "") } { print }' "$ACTION" > "$ACTION.new"
    mv "$ACTION.new" "$ACTION"
    refused "the $key key without the suffix" "does not end in the self-hosted suffix"
done
pass "a cache key that does not end in the self-hosted suffix is refused"

# 8. The watchdog and what it watches. GitHub matches `workflows:` by name
#    and says nothing when no workflow has it.
copy
replace_line "$CI" "name: CI" "name: Continuous integration"
refused "ci.yml renamed" "the watchdog would never start"
copy
replace_line "$WATCHDOG" '    workflows: ["CI"]' '    workflows: ["UI Tests"]'
refused "the watchdog watching another workflow" "the watchdog would never start"
copy
replace_line "$WATCHDOG" "          RUNNER_MAP: \${{ vars.MAIN_UNIT_TEST_RUNNERS }}" "          RUNNER_MAP: \${{ vars.SOMETHING_ELSE }}"
refused "the watchdog reading another variable" "the same variable ci.yml reads"
pass "a watchdog that watches another name or reads another variable is refused"

# 9. No skip path: a file the guard reads that is not there is a failure.
for missing in "$CI" "$WATCHDOG" "$ACTION"; do
    copy
    rm "$missing"
    if check >/dev/null 2>&1; then fail "a tree without $(basename "$missing") passed"; fi
done
pass "a missing ci.yml, watchdog or setup action is a failure"

echo "All check-runner-switch tests passed."
