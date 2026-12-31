# Masking a query's exit status makes a guard fail open

`cmd || true` and `2>/dev/null` are how you stop `set -euo pipefail` aborting a
script on an expected non-zero exit. They also destroy the only evidence that
the command failed. When the command's *output* is then used to decide
something, a failure stops looking like a failure and starts looking like an
answer — usually the permissive one.

This has bitten this repo four times, in two different scripts:

1. **`loop-precheck.sh`, abandoned-worktree sweep.** `grep` with no match exits
   1; under `pipefail` inside `set -e` that aborted the entire precheck, with
   empty stdout *and* empty stderr. The run looked like a clean refusal. Fixed
   with `done || true` on the loop.
2. **`loop-precheck.sh`, claim-liveness check.** The timeline query was
   unpaginated, so a labeling event older than the newest 30 events was simply
   absent. Absent read as "no claim found" — age ~56 years — and the guard
   swept live claims. It failed open on exactly the issues the loop retries
   most.
3. **`loop-report.sh`, reconciliation (PR #66).** `commit_emails="$(gh api
   --paginate ... || true)"`. `gh` streams each page as it arrives, so a
   failure on page 2 still leaves page 1 in the variable. If page 1 was all
   agent-authored, the authorship gate passed on partial data and reconciled a
   PR that a later page might have shown carries a human commit. The sibling
   comments query was worse: a failed call produced `0`, recording a fabricated
   measurement of zero findings — indistinguishable in the report from a PR
   that was genuinely reviewed and found clean.
4. **`loop-report.sh`, the legacy live query (issue #68).** PR #66 fixed the
   shape above in the reconciliation path and deliberately left the same
   `gh api ... | grep -c ... || true` in the legacy branch — the one taken when
   a record predates `coderabbit_findings_first` entirely — rather than widen
   an unrelated PR. A failed call there still counted 0 and folded it into the
   findings total as an ordinary *scored* legacy record. Fixed by testing the
   status directly and giving a failed query its own counter and its own
   reported line, so "never successfully queried" stops reading as "queried,
   found clean". The lesson is about the leftover as much as the bug: a known
   instance of a fixed pattern, left in place and recorded as tracked
   separately, is one nobody is looking at.

## The rule

Decide what a *failure* means before you decide what the output means, and keep
the two separable. Test the status directly rather than masking it:

```bash
if out="$(gh api ... 2>/dev/null)"; then
    # succeeded — now interpret $out, including the empty case
else
    # failed — do not interpret $out at all
fi
```

The status of an assignment is the status of its command substitution, and
`set -e` is suspended inside an `if` condition, so this is safe and needs no
`|| true`.

Keep `|| true` only where the non-zero status is itself the expected, meaningful
answer and carries no failure information — `grep -c` returning 1 for "no
matches" is the canonical case. `loop-report.sh` keeps exactly that one and no
others, in both its reconciliation and its legacy paths.

## Empty output is not one thing

Once failure is separated out, a successful-but-empty result still needs its own
ruling, and it differs per query. In `loop-report.sh`:

- an empty **commits** list is impossible for a real PR, so it is treated as
  suspect and refuses reconciliation;
- an empty **comments** list is a fully-measured zero — CodeRabbit reviewed and
  found nothing Major/Critical — so it reconciles at 0.

Collapsing those two into one rule breaks the feature in one direction or the
other. A reviewer asked for the strict version of both; the comments half would
have discarded the only two working measurements the report has.

## The executable check

`Scripts/check-masked-gh-status.sh` enforces this for `gh api`, and runs in
`ci.yml`. It refuses `|| true` (discard) and `|| echo` (fabricate) on a command
containing `gh api`, and accepts `|| skip` / `|| err`, which handle the failure
instead of hiding it. Read that file for the exact rule and its limits rather
than restating them here.

Two things are worth knowing about why it took three occurrences to write it.

It was blocked for months on a real ambiguity: a naive lint cannot tell the
legitimate `grep -c ... || true` from the masked kind, and this file recorded
that as the reason it could not be written. What actually removed the blocker
was occurrence 4 — once no real `gh api` sat in a `grep -c` pipeline, "is `gh
api` in this pipeline" became an exact discriminator. The check did not need a
cleverer lint; it needed the code cleaned up first.

And it is verifiably not vacuous. Pointed at the tree before PR #66 it reports
three violations; pointed at the tree before issue #68's fix it reports the one
at `loop-report.sh:232`; pointed at `Scripts/` today it reports none.
`Scripts/test-check-masked-gh-status.sh` pins that last assertion against the
real directory, so a new masked call fails CI rather than waiting for a fourth
entry in the list above.

**Occurrence 5 (2026-09-19, issue #240): the mask was a grep pattern, not an
exit code.** `Scripts/upload.sh` already knew altool exits 0 on failure and
grepped the transcript for `ERROR ITMS-|error:`. App Store Connect's 409
"train version '1.1' is closed" rejection printed `ERROR:` in caps with no
`ITMS-` code, matched neither half, and the step went green -- twice in one
day (builds 254 and 255), each pushing a `build-N` tag for a binary Apple
never accepted, which in turn misled `release-due.sh` and the next build's
What-to-Test range. The pattern is now case-insensitive and also matches
`UPLOAD FAILED`, with a word boundary so a clean transcript's "no errors" and
"error-codes" URL do not trip it. `Scripts/test-upload.sh` pins the verbatim
2026-09-19 transcript as a fixture and the clean transcripts beside it, so the
guard is measured against the exact shape that got through rather than a
paraphrase. The lesson generalises: a detector that greps output is a mask
too, and its pattern must be tested against a real failing transcript, not a
hand-typed one.

## The converse: a status read as data that means "never ran"

Masking throws a failure away. The opposite mistake keeps the status and reads
too much into it. A test suite run as `"./$t" || rc=1` returns one number with
more than two meanings: 0 is "the assertions ran and held", an ordinary
non-zero is "they ran and one did not", and two values mean they never ran at
all:

- **126**: the file was found and could not be executed (`Permission denied`,
  a suite committed without `chmod +x`).
- **127**: the command was not found (a bad shebang, a missing interpreter, a
  typo'd name).

These are the two statuses POSIX reserves for "could not execute the command".
Anything that reads "non-zero" as "the check ran and noticed something" must
route them elsewhere, or it reports a detection for a check that never
started. Capture the real status (`status=0; "./$t" || status=$?`) and `case`
on it instead of folding everything into one flag; `[ -x "$t" ]` beforehand
rules out the common 126.

Do not widen the "never ran" bucket past those two:

- **128+n** is a process killed by signal n. A crash can be exactly the
  regression under test, so it stays an ordinary failure.
- **2** is what bash exits with on a syntax error, but it is not reserved for
  that: `grep` exits 2 for a real error, and so do many tools. Treating 2 as
  "never ran" swallows real failures.

Test runners have the same split one level up. `xcodebuild`'s exit status
cannot tell "a test failed" from "no simulator was available to run it on", so
a script that needs the difference checks the destination first
(`Scripts/check-simulator-available.sh`) instead of interpreting the status
afterwards.
