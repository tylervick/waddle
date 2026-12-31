#!/bin/bash
# Refuses a tree in which a job could reach the owner's self-hosted runner by
# any road but the one ci.yml's unit-test legs take, or in which that road
# has lost one of the things that make it safe.
#
# The runner is a virtual machine on a Mac in the owner's house
# (docs/self-hosted-runner.md). The repository is public and belongs to a
# personal account, where nothing restricts which workflow may ask for a
# runner by its label: whatever names the label gets the machine. So the
# label is written in no file here. It lives in the repository variable
# MAIN_UNIT_TEST_RUNNERS, and one `runs-on` reads it, behind tests that were
# proven on a branch on 2026-12-30 (runs 52890653130 and 52890977945):
#
#   github.event_name == 'push' && github.ref == 'refs/heads/main'
#     first, so a pull request's run never reads the variable;
#   github.run_attempt == 1
#     so a re-run is back on GitHub's runners, which is the only way out of
#     a queue for a runner that is switched off (the watchdog presses it);
#   fromJSON(vars.MAIN_UNIT_TEST_RUNNERS || '{}')[matrix.slug]
#     so the variable chooses the legs, and unset means none;
#   || 'xcode-27'
#     last, for everything else.
#
# What is refused, all reported in one run:
#   1. A `runs-on:` in any workflow that is neither a plain GitHub label
#      (xcode-27, ubuntu-*, macos-*) nor that expression, character for
#      character with the spaces taken out. `self-hosted`, a list, a group,
#      another expression and another variable are all "neither": each is a
#      second road nobody decided on. A reordered or shortened copy of the
#      expression is refused the same way, which is what keeps the tests
#      above in front of the variable.
#   2. The expression anywhere but ci.yml's `unit-tests` job, or there more
#      than once. A workflow that holds a secret (the TestFlight archive)
#      must not run on a machine outside GitHub.
#   3. `secrets.`, `environment:` or `permissions:` inside that job: its
#      legs run where a later job could, in principle, find what an earlier
#      one left, so they hold nothing and take the workflow's read-only
#      token.
#   4. A cache `key:` in the setup action without the self-hosted suffix:
#      the two kinds of runner must never restore each other's builds.
#   5. A watchdog that has drifted from what it watches: its `workflows:`
#      must name ci.yml's `name:`, and it must read the same variable.
#
# What it does NOT see, so that an "ok" is not read for more than it is: a
# pull request that writes the runner's label into its own copy of a
# workflow still gets the runner for that run, whatever this says about it
# afterwards (the helper job that runs this goes red; the leg has already
# started). Only GitHub's approval setting for outside contributors stands
# in front of that, and the document says so.
#
# There is no skip path. A workflow directory with no ci.yml, a ci.yml with
# no `unit-tests` job, or a missing setup action or watchdog is a failure.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Overridable so the suite can point the guard at a fixture tree.
TREE="${RUNNER_SWITCH_ROOT:-$ROOT}"
WORKFLOWS="$TREE/.github/workflows"
CI_FILE="$WORKFLOWS/ci.yml"
WATCHDOG_FILE="$WORKFLOWS/self-hosted-queue-watchdog.yml"
ACTION_FILE="$TREE/.github/actions/setup-waddle-build/action.yml"

VARIABLE=MAIN_UNIT_TEST_RUNNERS
SWITCHED_JOB=unit-tests
# The one expression, with its spaces taken out.
# shellcheck disable=SC2016
BLESSED='${{github.event_name=='"'push'"'&&github.ref=='"'refs/heads/main'"'&&github.run_attempt==1&&fromJSON(vars.'"$VARIABLE"'||'"'{}'"')[matrix.slug]||'"'xcode-27'"'}}'
# shellcheck disable=SC2016
KEY_SUFFIX='${{runner.environment=='"'self-hosted'"'&&'"'-self-hosted'"'||'"''"'}}'

violations=0
err() {
    echo "error: $1" >&2
    violations=$((violations + 1))
}

for f in "$CI_FILE" "$WATCHDOG_FILE" "$ACTION_FILE"; do
    if [ ! -r "$f" ]; then
        echo "error: $f is not readable" >&2
        exit 1
    fi
done

# One line per `runs-on:` that is not in a comment, tab-separated:
#   <file name> <line number> <job id, or - outside jobs:> <value, squeezed>
# Job ids are the two-space keys under `jobs:`, as check-release-gate.sh
# reads them. The value is everything after the colon with a trailing
# comment and all spaces removed; an empty value is a list or a mapping on
# the following lines, which rule 1 refuses as it stands.
runs_on_lines() {
    local f
    for f in "$WORKFLOWS"/*.yml "$WORKFLOWS"/*.yaml; do
        [ -f "$f" ] || continue
        awk -v name="$(basename "$f")" '
            /^jobs:[[:space:]]*$/ { injobs = 1; job = "-"; next }
            /^[^[:space:]#]/ { injobs = 0; job = "-" }
            injobs && /^  ["\047]?[A-Za-z0-9_.-]+["\047]?:[[:space:]]*(#.*)?$/ {
                job = $1; sub(/:.*$/, "", job); gsub(/["\047]/, "", job)
            }
            /^[[:space:]]*#/ { next }
            /^[[:space:]]*(- )?["\047]?runs-on["\047]?[[:space:]]*:/ {
                v = $0
                sub(/^[[:space:]]*(- )?["\047]?runs-on["\047]?[[:space:]]*:/, "", v)
                # A comment starts at a # that follows a space; none of the
                # values accepted below holds one.
                sub(/[[:space:]]+#.*$/, "", v)
                gsub(/[[:space:]]/, "", v)
                printf "%s\t%d\t%s\t%s\n", name, NR, (injobs ? job : "-"), v
            }
        ' "$f"
    done
}

LINES="$(runs_on_lines)"
if [ -z "$LINES" ]; then
    echo "error: no runs-on: found under $WORKFLOWS, so there is nothing to check (has the layout changed?)" >&2
    exit 1
fi

switched=0
plain=0
while IFS=$'\t' read -r file line job value; do
    [ -n "$file" ] || continue
    if [ "$value" = "$BLESSED" ]; then
        switched=$((switched + 1))
        # 2. Only the unit-test legs.
        if [ "$file" != ci.yml ] || [ "$job" != "$SWITCHED_JOB" ]; then
            err "$file:$line: the job '$job' takes its runner from the variable $VARIABLE. Only ci.yml's '$SWITCHED_JOB' job may: a job that holds a secret, or that a pull request can start, must stay on GitHub's runners"
        fi
        continue
    fi
    case "$value" in
        xcode-27|ubuntu-latest|macos-latest) plain=$((plain + 1)); continue ;;
    esac
    # A plain label is letters, digits, dots and dashes after a known prefix.
    case "$value" in
        ubuntu-*|macos-*)
            case "${value#*-}" in
                ''|*[!A-Za-z0-9.-]*) ;;
                *) plain=$((plain + 1)); continue ;;
            esac ;;
    esac
    # 1. Everything else.
    err "$file:$line: runs-on for the job '$job' is '${value:-(a list or mapping on the next lines)}', which is neither a plain GitHub label (xcode-27, ubuntu-*, macos-*) nor the one expression that reads $VARIABLE. A job reaches the self-hosted runner only through that expression in ci.yml's '$SWITCHED_JOB' job, written exactly as $(basename "$0") has it"
done <<< "$LINES"

if [ "$switched" -eq 0 ]; then
    err "no job takes its runner from $VARIABLE: ci.yml's '$SWITCHED_JOB' job must use the expression in $(basename "$0") (if the switch is being removed, remove this guard, its suite, the watchdog and docs/self-hosted-runner.md with it)"
elif [ "$switched" -gt 1 ]; then
    err "$switched jobs take their runner from $VARIABLE; exactly one may"
fi

# 3. The switched job holds nothing. Its lines are those after its key and
#    before the next two-space key or the end of `jobs:`; comments are not
#    read, so a comment may say the word.
job_block="$(awk -v want="$SWITCHED_JOB" '
    /^jobs:[[:space:]]*$/ { injobs = 1; next }
    /^[^[:space:]#]/ { injobs = 0; inblock = 0 }
    !injobs { next }
    /^  ["\047]?[A-Za-z0-9_.-]+["\047]?:[[:space:]]*(#.*)?$/ {
        job = $1; sub(/:.*$/, "", job); gsub(/["\047]/, "", job)
        inblock = (job == want); next
    }
    /^[[:space:]]*#/ { next }
    inblock { print }
' "$CI_FILE")"
if [ -z "$job_block" ]; then
    err "ci.yml has no '$SWITCHED_JOB' job (was it renamed? this guard names it in SWITCHED_JOB)"
else
    if grep -Eq '(^|[^A-Za-z0-9_])secrets[[:space:]]*[.[]' <<< "$job_block"; then
        err "ci.yml's '$SWITCHED_JOB' job reads a secret. Its legs can run on the self-hosted runner, which must be given nothing worth taking"
    fi
    if grep -Eq '^    ["\047]?environment["\047]?[[:space:]]*:' <<< "$job_block"; then
        err "ci.yml's '$SWITCHED_JOB' job names an environment, which is how a job is handed that environment's secrets; its legs can run on the self-hosted runner"
    fi
    if grep -Eq '^    ["\047]?permissions["\047]?[[:space:]]*:' <<< "$job_block"; then
        err "ci.yml's '$SWITCHED_JOB' job sets permissions of its own. Its legs can run on the self-hosted runner and take the workflow's read-only token, nothing wider"
    fi
fi
# ...and the workflow-level token is the read-only one.
workflow_permissions="$(awk '
    /^permissions:/ { inperm = 1; v = $0; sub(/^permissions:[[:space:]]*/, "", v); sub(/[[:space:]]*#.*$/, "", v); if (v != "") print v; next }
    /^[^[:space:]#]/ { inperm = 0 }
    inperm && !/^[[:space:]]*#/ && NF { v = $0; gsub(/[[:space:]]/, "", v); print v }
' "$CI_FILE" | tr '\n' ' ' | sed 's/ $//')"
if [ "$workflow_permissions" != "contents:read" ]; then
    err "ci.yml's workflow-level permissions are '${workflow_permissions:-(none stated)}', not 'contents: read' alone, and the '$SWITCHED_JOB' legs take them to the self-hosted runner"
fi

# 4. Every cache key in the setup action ends in the suffix.
keys="$(grep -nE '^[[:space:]]*key[[:space:]]*:' "$ACTION_FILE" | grep -v '^[0-9]*:[[:space:]]*#' || true)"
if [ -z "$keys" ]; then
    err "$(basename "$(dirname "$ACTION_FILE")")/action.yml has no cache key: to read (has the setup action stopped caching? then rule 4 of this guard goes with it)"
else
    while IFS= read -r keyline; do
        squeezed="$(printf '%s' "${keyline#*:}" | tr -d '[:space:]')"
        case "$squeezed" in
            *"$KEY_SUFFIX") ;;
            *) err "setup-waddle-build/action.yml:${keyline%%:*}: this cache key does not end in the self-hosted suffix, so a build made on the self-hosted runner and one made on GitHub's would restore each other" ;;
        esac
    done <<< "$keys"
fi

# 5. The watchdog watches this workflow and reads this variable.
ci_name="$(awk '/^name:/ { sub(/^name:[[:space:]]*/, ""); gsub(/["\047]/, ""); sub(/[[:space:]]+#.*$/, ""); print; exit }' "$CI_FILE")"
watched="$(awk '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*workflows:[[:space:]]*\[/ { v = $0; sub(/^[^[]*\[/, "", v); sub(/\].*$/, "", v); gsub(/["\047]/, "", v); print v; exit }
' "$WATCHDOG_FILE")"
if [ -z "$ci_name" ] || [ "$watched" != "$ci_name" ]; then
    err "self-hosted-queue-watchdog.yml watches the workflows [${watched:-none read}] and ci.yml is named '${ci_name:-(no name)}': GitHub matches them by name, so the watchdog would never start"
fi
for want in "vars.$VARIABLE != ''" "RUNNER_MAP: \${{ vars.$VARIABLE }}"; do
    if ! grep -v '^[[:space:]]*#' "$WATCHDOG_FILE" | grep -qF "$want"; then
        err "self-hosted-queue-watchdog.yml no longer has '$want': it must be switched by, and hand its script, the same variable ci.yml reads"
    fi
done

if [ "$violations" -ne 0 ]; then
    echo "check-runner-switch: $violations problem(s)" >&2
    exit 1
fi

echo "check-runner-switch: ok - $plain job(s) on plain GitHub labels, and ci.yml's '$SWITCHED_JOB' alone reads $VARIABLE"
