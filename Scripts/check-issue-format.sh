#!/bin/bash
# Verifies the house format of open GitHub issues. Two rules:
#
# 1. Every open issue the repository owner's account filed has a non-empty
#    `## Definition of done` and a non-empty `## Verification`, unless it
#    carries `needs:triage` or `standing`. Those two sections are what a
#    worker is started on (.claude/skills/waddle-filing-an-issue), and an
#    issue without them has no completion condition to measure against.
# 2. Every open `needs:owner` issue has a non-empty `## Needs the owner`
#    section. That label is only useful if the issue names the step that
#    needs the owner (a device, a decision, a credential, an approval) and
#    what would unblock it. A blocked issue with no stated reason cannot be
#    re-checked against the code, and that is how blocked reasons went stale
#    unnoticed (three of ten, reviewed 2026-11-20).
#
# Both are a floor: they prove the sections exist, not that they are good or
# still true.
#
# Rule 1 is keyed on the author because that is who files agent work: the
# owner and the agents working for them share one account (CLAUDE.md, "How
# work flows"). An issue from anyone else is not agent work and owes no
# format. `standing` marks the open issues that are channels and not tasks
# (Renovate's dashboard, the digest issues); it is the opt-out this rule
# lacked when it was dropped on 2026-11-20 with the unattended loop's
# `agent:eligible` label (docs/archive/unattended-loop/). The retired labels
# `agent:eligible` and `agent:blocked` are ignored here, so an issue still
# carrying one is treated like any other.
#
# `needs:triage` (issues filed from outside, e.g. by the in-app bug form) is
# deliberately not checked: those are written by the public, owe no format,
# and must never turn this workflow red. They are not agent work until the
# owner removes the label, so a format rule for them would buy nothing.
#
# This check depends on repo-wide mutable state -- the set of currently open
# issues -- not on the contents of any one diff, so it runs in its own workflow
# (.github/workflows/issue-format.yml) on issue events plus a weekly backstop.
# Inside ci.yml, one malformed issue turned main and every open pull request
# red with an error the author could not fix.
#
# Needs network and an authenticated `gh`. It skips cleanly when either is
# absent -- CI without a token must not fail here. But once `gh` is installed
# and authenticated, a failure of the query itself (expired/under-scoped
# token, network error, rate limit, or a cwd outside the repo) is NOT a skip
# -- it fails closed, same discipline Scripts/check-engine-fresh.sh documents
# in its own header.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

status=0
err() { echo "error: $*" >&2; status=1; }

# One query serves both rules.
#
# `gh` resolves the target repo from the current working directory, not from
# any argument -- the query below runs in a `cd "$ROOT"` subshell so it
# targets this repo even when the guard itself is invoked from elsewhere.
# `--limit 1000` overrides gh's default page size of 30.
#
# Numbers and bodies come back from a single list call, not one `gh issue
# view` per issue -- that used to cost one API request per open issue, and
# fed a bare `body="$(...)"` assignment that, under `set -e`, aborted the
# whole script on a transient failure with no `error:` line at all. Bodies
# are multi-line, so each one is base64-encoded and paired with its issue
# number on one tab-delimited line -- that survives an ordinary `while read`
# loop without losing the newlines the awk section-extraction below depends
# on.
# The owner's login decides which issues rule 1 covers. GitHub Actions gives
# it as GITHUB_REPOSITORY_OWNER; elsewhere it is asked of `gh`. It is put
# into the jq filter below, so anything but a plain login is refused.
owner_login() {
    if [ -n "${GITHUB_REPOSITORY_OWNER:-}" ]; then
        printf '%s\n' "$GITHUB_REPOSITORY_OWNER"
    else
        (cd "$ROOT" && gh repo view --json owner --jq .owner.login)
    fi
}

# Prints what is under a level-two heading, up to the next one.
#
# The first rule strips a trailing \r so issues filed through the GitHub web
# form (CRLF bodies) match the same as API-created ones (LF only) --
# otherwise every heading here silently mismatches and every section reads
# as empty. A `## ` line inside a fenced block is not a heading. A line that
# opens with three backticks and has three more further along is a whole
# code span on one line (a command followed by prose), not the start of a
# block: taking it for one hid every heading after it.
section_of() { # body heading
    printf '%s\n' "$1" | awk -v h="## $2" '
        { sub(/\r$/, "") }
        /^[ \t]*```/ {
            rest = $0
            sub(/^[ \t]*`+/, "", rest)
            if (index(rest, "```") == 0) fence = !fence
        }
        !fence && $0 == h { inside = 1; next }
        !fence && inside && /^## / { exit }
        inside { print }
    '
}
# Blank means nothing but whitespace once HTML comments are taken out. The
# issue template's guidance is in HTML comments, so a section left as the
# template gave it has only a comment in it, and GitHub shows nothing there.
# A comment may run over several lines; one never closed hides the rest, as
# it does on the page.
is_blank() { # section
    [ -z "$(printf '%s\n' "$1" | awk '
        {
            line = $0; out = ""
            while (1) {
                if (hidden) {
                    i = index(line, "-->")
                    if (!i) break
                    line = substr(line, i + 3); hidden = 0
                } else {
                    i = index(line, "<!--")
                    if (!i) { out = out line; break }
                    out = out substr(line, 1, i - 1)
                    line = substr(line, i + 4); hidden = 1
                }
            }
            print out
        }' | tr -d '[:space:]')" ]
}

if ! command -v gh >/dev/null 2>&1; then
    echo "skip - gh not installed; issue format not checked"
elif ! gh auth status >/dev/null 2>&1; then
    echo "skip - gh not authenticated; issue format not checked"
elif ! owner="$(owner_login)" || ! printf '%s' "$owner" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9-]*$'; then
    err "could not read the repository owner's login -- issue format not verified."
# Deliberately UNFILTERED, with the labels applied in the --jq selector
# below (#171). `--label` resolves through GitHub's search index, which can
# omit an issue whose label is genuinely attached -- measured on this
# repository 2026-08-18, where a label query returned 8 issues against the
# label edge's 9, missing #79 since at least 2026-08-16. An issue it drops is
# never format-checked, and this check goes green having verified fewer issues
# than exist. See docs/learnings/label-filtered-issue-queries-omit-issues.md.
#
# One line per issue to check: its number, `owner-step` or `-` for rule 2,
# `house` or `-` for rule 1, and the body. A dash, not an empty field: tab is
# whitespace to `read`, and two tabs in a row would close up.
elif ! issues="$(cd "$ROOT" && gh issue list \
        --state open --limit 1000 --json number,body,labels,author \
        --jq '.[]
              | any(.labels[]; .name == "needs:owner") as $step
              | (.author.login == "'"$owner"'"
                 and (any(.labels[]; .name == "needs:triage" or .name == "standing") | not)) as $house
              | select($step or $house)
              | "\(.number)\t\(if $step then "owner-step" else "-" end)\t\(if $house then "house" else "-" end)\t\(.body // "" | @base64)"')"; then
    err "gh issue list failed -- could not verify issue format (bad token scope, network error, rate limit, or wrong repo)."
else
    checked=0
    while IFS=$'\t' read -r n step house body_b64; do
        [ -z "$n" ] && continue
        checked=$((checked + 1))
        body="$(printf '%s' "$body_b64" | base64 --decode)"
        if [ "$house" = "house" ]; then
            for heading in 'Definition of done' 'Verification'; do
                if is_blank "$(section_of "$body" "$heading")"; then
                    err "issue #$n has no content under '## $heading' -- say what must become true and the command or hand check that shows it, or label it standing if it is a channel and not a task."
                fi
            done
        fi
        if [ "$step" = "owner-step" ]; then
            if is_blank "$(section_of "$body" 'Needs the owner')"; then
                err "issue #$n is needs:owner but has no content under '## Needs the owner' -- name the step that needs the owner and what would unblock it."
            fi
        fi
    done <<< "$issues"
    echo "checked $checked open issues"
fi

exit "$status"
