#!/bin/bash
# Posts NEW TestFlight feedback to a digest issue, once per submission, from a
# runner that keeps no state between runs (issue #192).
#
# Scripts/fetch-testflight-feedback.sh already prints what has not been seen
# before, tracking seen ids in a local state file. That file is correct for a
# human at a checkout and meaningless in a fresh CI container, where every
# scheduled run would re-report everything from the beginning of time. So
# here the DIGEST ISSUE IS THE STATE: every posted comment carries one hidden
# `<!-- tf-feedback-id: <id> -->` marker per submission it reports, and each
# run rebuilds the fetcher's state file from the markers already in the
# issue before fetching. Posting the comment is the output AND the write of
# the seen-state, in one step, so a run that fails anywhere before the post
# leaves the issue untouched and the next run re-surfaces the same
# submissions -- the fetcher's own append-after-output discipline, kept.
#
# Bounded twice: at most DIGEST_LIMIT submissions per comment, and the
# complete comment within DIGEST_BYTES characters (GitHub refuses a comment
# over 65,536; a TestFlight comment alone can be 4,000); the rest wait for
# the next run (and the comment says how many). A backlog or a broken run
# cannot flood the issue, and an oversized batch cannot wedge it.
#
# Usage: Scripts/testflight-feedback-digest.sh
# Env:
#   DIGEST_ISSUE   the digest issue's number (required)
#   DIGEST_REPO    owner/repo of that issue, a PRIVATE repository (default:
#                  tylervick/waddle-crash-reports); a public one is refused
#   DIGEST_LIMIT   max submissions per comment (default: 20)
#   DIGEST_BYTES   max characters in one comment, everything included
#                  (default: 60000)
#   GH_TOKEN       for `gh api` (issues: write on DIGEST_REPO; a workflow's own
#                  GITHUB_TOKEN reaches only the repository it runs in)
#   DIGEST_TRUSTED_AUTHORS  space-separated logins whose comments are read
#                  for markers (default: github-actions[bot], and the owner
#                  of DIGEST_REPO, whose token the workflow and a run from a
#                  person's checkout both post with). The set, not one login:
#                  each poster must see the other's markers, or each re-posts
#                  what the other did.
#                  A post that lands under a login outside it fails the run.
#   FETCH_SCRIPT   override the fetcher (tests use this)
#   plus whatever the fetcher needs: ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_PATH,
#   or ASC_JWT to override the token minter.
#
# What a tester wrote is private (the owner's decision, 2026-12-26). It goes to
# the digest issue and nowhere else: a DIGEST_REPO that is not private is
# refused before anything is fetched, and nothing a tester wrote is printed,
# because the log of a workflow run in a public repository is public too.
#
# The seen-state is still read only from comments by a trusted login, and
# everything a tester wrote is escaped before it is quoted: otherwise another commenter, or a tester's text, could carry a
# `<!-- tf-feedback-id: X -->` marker that hides submission X for good
# (docs/learnings/digest-markers-can-be-forged-by-quoted-text.md).
#
# Exit 0 with "No new feedback." when there is nothing to post. Non-zero,
# with an `error:` line, when the trusted set is empty or not GitHub logins,
# when the issue cannot be read (a failed listing must
# NOT read as "no comments yet" -- that would replay the whole backlog), when
# the fetcher fails, when the post fails, or when the post lands under a
# login outside the trusted set.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

REPO="${DIGEST_REPO:-tylervick/waddle-crash-reports}"
LIMIT="${DIGEST_LIMIT:-20}"
FETCH="${FETCH_SCRIPT:-$ROOT/Scripts/fetch-testflight-feedback.sh}"
ISSUE="${DIGEST_ISSUE:-}"
[ -n "$ISSUE" ] || { echo "error: DIGEST_ISSUE is not set (the digest issue's number)" >&2; exit 2; }
case "$ISSUE" in ''|*[!0-9]*) echo "error: DIGEST_ISSUE must be a number, got '$ISSUE'" >&2; exit 2 ;; esac
case "$LIMIT" in ''|*[!0-9]*|0) echo "error: DIGEST_LIMIT must be a positive number, got '$LIMIT'" >&2; exit 2 ;; esac
BYTES="${DIGEST_BYTES:-60000}"
case "$BYTES" in ''|*[!0-9]*|0) echo "error: DIGEST_BYTES must be a positive number, got '$BYTES'" >&2; exit 2 ;; esac

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STATE="$WORK/seen"
RENDER="$WORK/render.md"
BODY="$WORK/body.md"

# 1. Seen-state from the issue. Status tested directly (masked-exit-status
#    rule): a failed listing is an error, never an empty list. An EMPTY
#    successful listing is a fully measured zero -- the cold start.
#    Only comments by a trusted login count: anyone else's comment carrying a
#    marker would otherwise hide that submission for good, with nothing in the
#    digest or the log to show it.
TRUSTED="${DIGEST_TRUSTED_AUTHORS:-github-actions[bot] ${REPO%%/*}}"
#    Each login is spliced into the jq filter below, so each must be a plain
#    GitHub login; the filter is built only from logins that passed. Globbing
#    off for the split: `[bot]` is a bracket pattern, and a file named
#    github-actionsb in the working directory would replace the login.
FILTER=""
set -f
for login in $TRUSTED; do
    printf '%s' "$login" | grep -Eq '^[A-Za-z0-9-]+(\[bot\])?$' \
        || { echo "error: DIGEST_TRUSTED_AUTHORS must hold GitHub logins, got '$login'" >&2; exit 2; }
    FILTER="${FILTER:+$FILTER or }.user.login == \"$login\""
done
set +f
[ -n "$FILTER" ] || { echo "error: DIGEST_TRUSTED_AUTHORS is empty; no comment could be trusted" >&2; exit 2; }
# Asked of GitHub on every run, not assumed from the name: a repository can be
# made public later, and the help page promises testers this stays private.
if ! private="$(gh api "repos/$REPO" --jq .private)"; then
    echo "error: could not read whether $REPO is private; nothing fetched" >&2
    exit 1
fi
if [ "$private" != true ]; then
    echo "error: $REPO is not a private repository; testers' feedback is not posted to a public one" >&2
    exit 1
fi
if bodies="$(gh api "repos/$REPO/issues/$ISSUE/comments?per_page=100" --paginate \
        --jq ".[] | select($FILTER) | .body")"; then
    printf '%s\n' "$bodies" | grep -o '<!-- tf-feedback-id: [^ ]* -->' \
        | sed 's/<!-- tf-feedback-id: \(.*\) -->/\1/' > "$STATE" || :
else
    echo "error: could not read the digest issue $REPO#$ISSUE" >&2
    exit 1
fi

# 2. Fetch. The fetcher prints every submission not in STATE and appends the
#    ids to STATE afterwards; STATE is scratch here, the markers below are
#    what persists. The copy taken first is how step 3 knows which ids are
#    new without trusting the rendering's shape.
SEEN_BEFORE="$WORK/seen-before"
cp "$STATE" "$SEEN_BEFORE"
FEEDBACK_STATE="$STATE" "$FETCH" > "$RENDER" \
  || { echo "error: the feedback fetch failed; nothing posted" >&2; exit 1; }

# 3. Split the rendering into submissions (one `## <kind> <id>` heading
#    each), keep as many as fit LIMIT and the BYTES budget, and compose the
#    comment with a marker per kept id. Prints the number kept and the
#    number deferred on stdout.
#
#    A boundary is a heading line naming an id the fetcher JUST appended to
#    STATE (the ids in STATE now and not in SEEN_BEFORE) -- never a bare
#    `## ` prefix. Tester comments are printed verbatim with their newlines,
#    so a comment containing "## Steps" must stay inside its submission; a
#    bare prefix split would make it a submission of its own, and the real
#    one at the bound could be marked seen with its tail never posted.
#    Plain command with its stdout redirected, NOT `counts="$(python3 …)"`:
#    macOS bash 3.2 scans a heredoc inside $(…) for quotes, and the `$"` in
#    the regex below unbalanced them ("unexpected EOF while looking for
#    matching"). See docs/learnings/bash32-heredoc-inside-command-substitution.md.
RENDER="$RENDER" BODY="$BODY" LIMIT="$LIMIT" BYTES="$BYTES" \
SEEN_BEFORE="$SEEN_BEFORE" STATE_AFTER="$STATE" python3 - > "$WORK/counts" <<'PY' \
  || { echo "error: could not parse the fetcher's output" >&2; exit 1; }
import datetime, os, re, sys

limit = int(os.environ["LIMIT"])
budget = int(os.environ["BYTES"])

def ids(path):
    with open(path) as f:
        return {line.strip() for line in f if line.strip()}
new_ids = ids(os.environ["STATE_AFTER"]) - ids(os.environ["SEEN_BEFORE"])

# Everything after a heading is the fetcher's copy of what Apple returned,
# and the comment is a tester's own words: Markdown, HTML, `#1`, `@login`,
# fences. Escaping entities is not enough -- `# X` or `---` still makes a
# heading, a `- ` line a fake field, `#1` a cross-reference -- and entities
# are shown literally inside a tester's own backticks. So every line of the
# comment, and each one-line field, goes into a code span whose backtick
# delimiter is longer than any backtick run in it (the text cannot close
# it). Inside one, GitHub renders nothing: no heading, tag, mention or
# reference. One thing survives code: the markers
# are read back from the RAW body, so an HTML comment opener in the text is
# broken with a zero-width space, which a reader cannot see.
ZWSP = "\u200b"

def inert(text):
    return text.replace("<!--", "<!" + ZWSP + "--")

def ticks(text, least):
    return "`" * max(least, max((len(r) for r in re.findall(r"`+", text)), default=0) + 1)

def code_span(text):
    text = inert(text)
    t = ticks(text, 1)
    return f"{t} {text} {t}"

def spanned(text, indent):
    # One code span per line, not a fenced block: GitHub shows a fence with
    # white-space: pre, so a long paragraph became one sideways-scrolling
    # line, while a code span wraps. splitlines(), not split("\n"):
    # CommonMark also ends a line at a lone \r, and text after one would
    # start at column 0, outside the list item, live. Lines of a paragraph
    # are joined by a trailing-backslash hard break; a blank line starts a
    # new paragraph inside the list item.
    paras, cur = [], []
    for line in text.splitlines():
        if line.strip():
            cur.append(indent + code_span(line))
        elif cur:
            paras.append(cur)
            cur = []
    if cur:
        paras.append(cur)
    out = []
    for p in paras:
        if out:
            out.append("")
        out += [l + "\\" for l in p[:-1]] + [p[-1]]
    return out

heading = re.compile(r"^## (Screenshot feedback|Crash feedback) (\S+)$")
field = re.compile(r"^- ([a-z]+): ?(.*)$")

class Section:
    def __init__(self, sid, head):
        self.sid, self.head = sid, head
        self.fields = []      # (label, value): the one-line fields before the comment
        self.comment = None   # the tester's text, every line of it
        self.cut = False

    def add(self, line):
        m = field.match(line)
        if self.comment is None and m and m.group(1) != "comment":
            self.fields.append((m.group(1), m.group(2)))
        elif self.comment is None and m:
            self.comment = m.group(2)
        elif self.comment is None and not line.strip():
            pass
        elif self.comment is None:
            # Not the fetcher's shape: keep it, but only as inert text.
            self.comment = line
        else:
            self.comment += "\n" + line

    def render(self):
        out = [self.head] + [f"- {k}: {code_span(v)}" for k, v in self.fields]
        if self.comment is not None:
            out.append("- comment:")
            out.append("")
            out += spanned(self.comment, "  ") or ["  -"]
        if self.cut:
            out.append("  _... (truncated: the submission is larger than one comment allows)_")
        return "\n".join(out)

sections = []
with open(os.environ["RENDER"]) as f:
    for line in f:
        line = line.rstrip("\n")
        m = heading.match(line)
        if m and m.group(2) in new_ids:
            sections.append(Section(m.group(2), line))
        elif sections:
            sections[-1].add(line)

today = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")
MARK = "<!-- tf-feedback-id: {} -->\n"

def body(kept, deferred):
    n = len(kept)
    out = [f"### TestFlight feedback, {today}: {n} new submission{'s' if n != 1 else ''}\n\n"]
    for sec in kept:
        out.append(sec.render() + "\n\n")
    if deferred:
        out.append(f"_{deferred} more submission{'s' if deferred != 1 else ''} waiting; the next run posts them._\n\n")
    for sec in kept:
        out.append(MARK.format(sec.sid))
    return "".join(out)

def size(text):
    # Bytes, not characters: conservative against GitHub's character limit,
    # and what `wc -c` measures when the suite checks the posted body.
    return len(text.encode("utf-8"))

def truncated(sec, deferred):
    # A single submission larger than the whole budget would block the queue
    # forever; cut its comment until the complete body fits, and say so. The
    # cut is made in the text, before fencing, so the fence always closes.
    sec.cut = True
    while True:
        over = size(body([sec], deferred)) - budget
        if over <= 0 or not sec.comment:
            return sec
        sec.comment = sec.comment[:max(0, len(sec.comment) - over)]

# Greedy: add submissions while the COMPLETE body (header, deferred line and
# markers included) stays within the budget. GitHub rejects a comment over
# 65,536 characters, and a rejected post marks nothing seen, so an oversized
# batch would be retried identically every day and never drain.
kept = []
total = len(sections)
for i, section in enumerate(sections[:limit]):
    candidate = kept + [section]
    if size(body(candidate, total - len(candidate))) <= budget:
        kept = candidate
        continue
    if not kept:
        kept = [truncated(section, total - 1)]
    break
deferred = total - len(kept)

if kept:
    with open(os.environ["BODY"], "w") as out:
        out.write(body(kept, deferred))
print(len(kept), deferred)
PY
counts="$(cat "$WORK/counts")"
kept="${counts% *}"; deferred="${counts#* }"

if [ "$kept" = 0 ]; then
    echo "No new feedback."
    exit 0
fi

# 4. Post. This is the output and the state write in one; a failure here
#    leaves the issue exactly as it was, and the next run starts over.
if ! poster="$(gh api -X POST "repos/$REPO/issues/$ISSUE/comments" -F body=@"$BODY" --jq .user.login)"; then
    echo "error: could not post the digest comment to $REPO#$ISSUE; nothing was marked seen" >&2
    exit 1
fi
# The markers just posted count only if the next run trusts this login. One
# outside the set would re-post the same submissions every day, so say so.
case " $TRUSTED " in
    *" $poster "*) ;;
    *) echo "error: the digest was posted as '$poster', which is not in DIGEST_TRUSTED_AUTHORS ('$TRUSTED'); the next run will not see its markers -- add '$poster' to it" >&2
       exit 1 ;;
esac
# Counts only: this line is in a public log.
echo "Posted $kept submission(s) to $REPO#$ISSUE ($deferred deferred to the next run)."
