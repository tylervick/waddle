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
#   1. A `runs-on:` in any workflow that is neither one of GitHub's own
#      labels as this repository uses them (xcode-<n>, ubuntu-latest,
#      ubuntu-<n.n>, macos-latest, macos-<n>, with GitHub's size suffixes)
#      nor that expression, character for character with the spaces taken
#      out. `self-hosted`, a list, a group, another expression, another
#      variable and a made-up label that only starts like GitHub's are all
#      "neither": each is a second road nobody decided on. A reordered or
#      shortened copy of the expression is refused the same way, which is
#      what keeps the tests above in front of the variable.
#   1b. A job this cannot read a runner for. Every job must be a plain
#      two-space key under a plain `jobs:` line and have, at four spaces,
#      either `runs-on:` or a `uses:` of a workflow in this repository; and
#      the text `runs-on` may appear nowhere else outside a comment. YAML
#      has other spellings of the same job (`evil: { runs-on: x, ... }`,
#      `? runs-on`, a quoted or escaped key), GitHub reads them all, and
#      the first version of this read none of them and said ok (review of
#      pull request 803). They are refused as unreadable, not parsed.
#      For the same reason, under `jobs:` a line at four spaces must be a
#      plain key (`name:`, `steps:`), and no line may begin with a
#      double-quoted string holding a backslash: a `runs-on:` line that is
#      really the inside of a quoted `name:` running over several lines,
#      with the real key written `"runs\x2Don"` beside it, passed the second
#      version (second review of pull request 803).
#   2. The expression anywhere but ci.yml's `unit-tests` job, or there more
#      than once. A workflow that holds a secret (the TestFlight archive)
#      must not run on a machine outside GitHub.
#   3. Anything that hands the legs a value worth taking: the word
#      `secrets` in any form (`secrets.X`, `secrets[...]`,
#      `toJSON(secrets)`, `secrets: inherit`) inside that job OR in ci.yml
#      above `jobs:`, where an `env:` reaches every job; `environment:` or
#      `permissions:` inside that job; and workflow-level permissions other
#      than `contents: read`.
#   4. A cache the two kinds of runner would share: a cache `key:` in any
#      action under .github/actions or in the `unit-tests` job itself that
#      does not end in the self-hosted suffix, and any `restore-keys:` in
#      either, which would match across the suffix. Every local action is
#      read, not only the one the job uses today, so that a second action
#      with a cache of its own cannot be slipped under the job. An action
#      from another repository that caches by itself is not seen.
#   5. A watchdog that has drifted from what it watches: its `workflows:`
#      must name ci.yml's `name:`, it must read the same variable, and it
#      must hold exactly `actions: write` and `contents: read` on its one
#      job and nothing at workflow level; its `on:` must be `workflow_run`
#      of that workflow, `requested`, and nothing else (a `workflow_dispatch`
#      there is a way to point it at any run by hand); and nothing in it may
#      set a `ref:`, so its checkout stays main's copy of the script and
#      never the pushed commit's. It runs from main with the
#      repository's token for every push; a wider grant there is a wider
#      grant on a workflow no pull request ever exercises.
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

# One record per fact about a workflow file, tab-separated:
#   ro <file> <line> <job> <value, squeezed>   a job's `runs-on:` at four spaces
#   bad <file> <line> <what is wrong>          a shape rule 1b refuses
# Job ids are the two-space keys under `jobs:`, as check-release-gate.sh
# reads them. The value is everything after the colon with a trailing
# comment and all spaces removed; an empty value is a list or a mapping on
# the following lines, which rule 1 refuses as it stands.
workflow_facts() {
    local f
    for f in "$WORKFLOWS"/*.yml "$WORKFLOWS"/*.yaml; do
        [ -f "$f" ] || continue
        awk -v name="$(basename "$f")" '
            function close_job() {
                if (job != "" && !has_runner)
                    printf "bad\t%s\t%d\tthe job \"%s\" has neither a runs-on: nor a uses: this can read at four spaces\n", name, jobline, job
                job = ""; has_runner = 0
            }
            /^jobs:[[:space:]]*(#.*)?$/ { jobs_keys++; injobs = 1; next }
            /^[^[:space:]#]/ { close_job(); injobs = 0 }
            /^[[:space:]]*#/ { next }
            /^[[:space:]]*$/ { next }
            injobs && /^  ["\047]?[A-Za-z0-9_.-]+["\047]?:[[:space:]]*(#.*)?$/ {
                close_job()
                job = $1; sub(/:.*$/, "", job); gsub(/["\047]/, "", job); jobline = NR
                next
            }
            # Any other line at job depth, or shallower, is a job (or a key)
            # in a spelling this does not read.
            injobs && /^ ? ?[^[:space:]]/ {
                close_job()
                printf "bad\t%s\t%d\ta line under jobs: that is not a plain job id: %s\n", name, NR, $0
                next
            }
            # Inside a job: a four-space line that is not a plain key is the
            # tail of a quoted scalar or a key in another spelling, and a
            # quoted string with an escape in it at the start of a line can
            # be a key that says anything.
            injobs && /^    [^[:space:]]/ && !/^    [A-Za-z][A-Za-z0-9_-]*:([[:space:]]|$)/ {
                printf "bad\t%s\t%d\ta line at job-key depth that is not a plain key: %s\n", name, NR, $0
                next
            }
            injobs && /^[[:space:]]*(-[[:space:]]+)?"[^"]*\\/ {
                printf "bad\t%s\t%d\ta line that begins with a quoted string holding an escape, which can spell any key: %s\n", name, NR, $0
                next
            }
            injobs && job != "" && /^    runs-on:/ {
                v = $0
                sub(/^    runs-on:/, "", v)
                # A comment starts at a # that follows a space; none of the
                # values accepted holds one.
                sub(/[[:space:]]+#.*$/, "", v)
                gsub(/[[:space:]]/, "", v)
                has_runner = 1
                printf "ro\t%s\t%d\t%s\t%s\n", name, NR, job, v
                next
            }
            injobs && job != "" && /^    uses:/ {
                v = $0; sub(/^    uses:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v)
                has_runner = 1
                if (v !~ /^\.\/\.github\/workflows\/[A-Za-z0-9_.-]+$/)
                    printf "bad\t%s\t%d\tthe job \"%s\" calls %s, a workflow outside this repository, whose runner this cannot read\n", name, NR, job, v
                next
            }
            tolower($0) ~ /runs-on/ {
                printf "bad\t%s\t%d\truns-on written where this cannot read it as a job key at four spaces: %s\n", name, NR, $0
            }
            END {
                close_job()
                if (jobs_keys != 1)
                    printf "bad\t%s\t0\t%d plain jobs: lines at the left margin, wanted exactly 1\n", name, jobs_keys
            }
        ' "$f"
    done
}

FACTS="$(workflow_facts)"
if ! grep -q "^ro$(printf '\t')" <<< "$FACTS"; then
    echo "error: no runs-on: found under $WORKFLOWS, so there is nothing to check (has the layout changed?)" >&2
    exit 1
fi

# 1b. Shapes that cannot be read.
while IFS=$'\t' read -r kind file line what; do
    [ "$kind" = bad ] || continue
    err "$file:$line: $what. Write every job as a two-space key under jobs: with runs-on: (or uses:) at four spaces, so that its runner can be checked"
done <<< "$FACTS"

# is_github_label <value>: GitHub's own runner labels, as this repository
# uses them, and the same with GitHub's size suffixes. Deliberately narrow: a
# made-up label that merely starts `macos-` is not one.
is_github_label() {
    printf '%s\n' "$1" | grep -Eq '^(xcode-[0-9]+|ubuntu-(latest|[0-9]+\.[0-9]+)(-arm)?|macos-(latest|[0-9]+)(-(large|xlarge|intel))?)$'
}

switched=0
plain=0
while IFS=$'\t' read -r kind file line job value; do
    [ "$kind" = ro ] || continue
    if [ "$value" = "$BLESSED" ]; then
        switched=$((switched + 1))
        # 2. Only the unit-test legs.
        if [ "$file" != ci.yml ] || [ "$job" != "$SWITCHED_JOB" ]; then
            err "$file:$line: the job '$job' takes its runner from the variable $VARIABLE. Only ci.yml's '$SWITCHED_JOB' job may: a job that holds a secret, or that a pull request can start, must stay on GitHub's runners"
        fi
        continue
    fi
    if is_github_label "$value"; then
        plain=$((plain + 1))
        continue
    fi
    # 1. Everything else.
    err "$file:$line: runs-on for the job '$job' is '${value:-(a list or mapping on the next lines)}', which is neither a plain GitHub label (xcode-<n>, ubuntu-<n.n>, macos-<n>, -latest) nor the one expression that reads $VARIABLE. A job reaches the self-hosted runner only through that expression in ci.yml's '$SWITCHED_JOB' job, written exactly as $(basename "$0") has it"
done <<< "$FACTS"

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
    # The bare word, in any case: `secrets.X`, `secrets[...]`,
    # `toJSON(secrets)` and `secrets: inherit` all hand something over, and
    # expressions are not case-sensitive.
    if grep -Eiq '(^|[^A-Za-z0-9_])secrets([^A-Za-z0-9_]|$)' <<< "$job_block"; then
        err "ci.yml's '$SWITCHED_JOB' job reads a secret. Its legs can run on the self-hosted runner, which must be given nothing worth taking"
    fi
    # 4, in the job itself: a cache step added here beside the setup action's.
    while IFS= read -r keyline; do
        [ -n "$keyline" ] || continue
        squeezed="$(printf '%s' "${keyline#*:}" | sed 's/[[:space:]]#.*$//' | tr -d '[:space:]')"
        case "$squeezed" in
            *"$KEY_SUFFIX") ;;
            *) err "ci.yml's '$SWITCHED_JOB' job has a cache key that does not end in the self-hosted suffix (${keyline#"${keyline%%[![:space:]]*}"}), so a build made on the self-hosted runner and one made on GitHub's would restore each other" ;;
        esac
    done < <(grep -E '^[[:space:]]*(- )?key[[:space:]]*:' <<< "$job_block" || true)
    if grep -Eq '^[[:space:]]*(- )?restore-keys[[:space:]]*:' <<< "$job_block"; then
        err "ci.yml's '$SWITCHED_JOB' job has a cache with restore-keys, which match by prefix and so across the self-hosted suffix"
    fi
    if grep -Eq '^    ["\047]?environment["\047]?[[:space:]]*:' <<< "$job_block"; then
        err "ci.yml's '$SWITCHED_JOB' job names an environment, which is how a job is handed that environment's secrets; its legs can run on the self-hosted runner"
    fi
    if grep -Eq '^    ["\047]?permissions["\047]?[[:space:]]*:' <<< "$job_block"; then
        err "ci.yml's '$SWITCHED_JOB' job sets permissions of its own. Its legs can run on the self-hosted runner and take the workflow's read-only token, nothing wider"
    fi
fi
# 3, above `jobs:`: an `env:` or `defaults:` there reaches every job, the
# legs included. Nothing at that level of ci.yml may say `secrets`.
if awk '/^jobs:[[:space:]]*(#.*)?$/ { exit } !/^[[:space:]]*#/ { print }' "$CI_FILE" \
        | grep -Eiq '(^|[^A-Za-z0-9_])secrets([^A-Za-z0-9_]|$)'; then
    err "ci.yml reads a secret above jobs: (a workflow-level env: or defaults:), which hands it to every job, the '$SWITCHED_JOB' legs on the self-hosted runner included. Give it to the one job that needs it"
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

# 4. Every cache key in every local action ends in the suffix. The setup
#    action must have one, or this rule has stopped reading anything.
keys="$(grep -nE '^[[:space:]]*(- )?key[[:space:]]*:' "$ACTION_FILE" | grep -v '^[0-9]*:[[:space:]]*#' || true)"
if [ -z "$keys" ]; then
    err "$(basename "$(dirname "$ACTION_FILE")")/action.yml has no cache key: to read (has the setup action stopped caching? then rule 4 of this guard goes with it)"
fi
for action in "$TREE"/.github/actions/*/action.yml "$TREE"/.github/actions/*/action.yaml; do
    [ -f "$action" ] || continue
    action_name="$(basename "$(dirname "$action")")/$(basename "$action")"
    keys="$(grep -nE '^[[:space:]]*(- )?key[[:space:]]*:' "$action" | grep -v '^[0-9]*:[[:space:]]*#' || true)"
    while IFS= read -r keyline; do
        [ -n "$keyline" ] || continue
        squeezed="$(printf '%s' "${keyline#*:}" | tr -d '[:space:]')"
        case "$squeezed" in
            *"$KEY_SUFFIX") ;;
            *) err "$action_name:${keyline%%:*}: this cache key does not end in the self-hosted suffix, so a build made on the self-hosted runner and one made on GitHub's would restore each other" ;;
        esac
    done <<< "$keys"
    if grep -v '^[[:space:]]*#' "$action" | grep -Eq '^[[:space:]]*(- )?restore-keys[[:space:]]*:'; then
        err "$action_name has a cache with restore-keys, which match by prefix and so across the self-hosted suffix"
    fi
done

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

# ...is started by that and nothing else. The lines of its `on:`, squeezed.
watchdog_on="$(awk '
    /^[[:space:]]*#/ { next }
    /^["\047]?on["\047]?:/ { inon = 1; v = $0; sub(/^[^:]*:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v); if (v != "") print v; next }
    /^[^[:space:]]/ { inon = 0 }
    inon && NF { v = $0; sub(/[[:space:]]+#.*$/, "", v); gsub(/[[:space:]]/, "", v); print v }
' "$WATCHDOG_FILE" | tr '\n' ' ' | sed 's/ $//')"
if [ "$watchdog_on" != "workflow_run: workflows:[\"$ci_name\"] types:[requested]" ]; then
    err "self-hosted-queue-watchdog.yml's on: is '${watchdog_on:-(none read)}', not workflow_run of [\"$ci_name\"], types [requested], alone. Another trigger (workflow_dispatch, a schedule) is a way to start a job that holds actions: write against a run of somebody's choosing"
fi
# ...and runs main's copy of its script. `workflow_run` checks out the default
# branch unless told otherwise; a ref: is how it would be told.
if grep -v '^[[:space:]]*#' "$WATCHDOG_FILE" | grep -Eq '^[[:space:]]*(- )?["\047]?(ref|repository)["\047]?[[:space:]]*:'; then
    err "self-hosted-queue-watchdog.yml sets a ref: or repository: for its checkout. It must run the script as it is on main, never the pushed commit's copy, with a token that can cancel and re-run"
fi

# ...and holds what it needs and no more. The lines of a `permissions:` key at
# the given indent, squeezed and sorted, joined by spaces.
permissions_at() { # <indent> <file>
    awk -v pad="$1" '
        /^[[:space:]]*#/ { next }
        index($0, pad "permissions:") == 1 {
            inperm = 1; v = $0; sub(/^[[:space:]]*permissions:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v)
            if (v != "") print v
            next
        }
        inperm && (index($0, pad " ") != 1 || !NF) { inperm = 0 }
        inperm { v = $0; sub(/[[:space:]]+#.*$/, "", v); gsub(/[[:space:]]/, "", v); print v }
    ' "$2" | sort | tr '\n' ' ' | sed 's/ $//'
}
watchdog_top="$(permissions_at "" "$WATCHDOG_FILE")"
watchdog_job="$(permissions_at "    " "$WATCHDOG_FILE")"
if [ "$watchdog_top" != "{}" ]; then
    err "self-hosted-queue-watchdog.yml's workflow-level permissions are '${watchdog_top:-(none stated)}', not '{}': every grant belongs on its one job, stated"
fi
if [ "$watchdog_job" != "actions:write contents:read" ]; then
    err "self-hosted-queue-watchdog.yml's job permissions are '${watchdog_job:-(none stated)}', not 'actions: write' and 'contents: read' alone. It runs from main for every push with the repository's token, and no pull request exercises it"
fi

if [ "$violations" -ne 0 ]; then
    echo "check-runner-switch: $violations problem(s)" >&2
    exit 1
fi

echo "check-runner-switch: ok - $plain job(s) on plain GitHub labels, and ci.yml's '$SWITCHED_JOB' alone reads $VARIABLE"
