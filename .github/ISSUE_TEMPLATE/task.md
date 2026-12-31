---
name: Task
about: A self-contained piece of work, written so it can be done from the issue alone
---

<!--
An issue is open to any agent unless it carries the needs:owner label. Write
all three sections below; whoever works this may have nothing else to go on.
Add a kind label (bug, enhancement, documentation, test, chore, deps). A size
label (size:xs, size:s, size:m) is optional.

If a step needs the owner (a device, a decision, a credential, an approval),
add the needs:owner label and a "## Needs the owner" section naming that step
and what would unblock it. A step done by hand states three things: the path
(which game, map and actions), what to capture (a screenshot or a recording),
and the form of the result (a yes/no table the owner fills in).

Scripts/check-issue-format.sh fails the Issue Format workflow on an issue
with nothing under "## Definition of done" or "## Verification", and on a
needs:owner issue with nothing under "## Needs the owner".
-->

## Definition of done

<!-- One sentence naming the condition that must become true. Name the observable
     change, not the activity: "ZipExtractor rejects any entry whose uncompressed
     size exceeds the cap, and a test proves it" -- not "fix the size cap".

     Then one line saying how it is checked:
       Checked by: a command | a person on a device | the owner's eye

     If it claims a number (a time, a size, a rate, a count), give the
     baseline, its date and the command that took it. No baseline yet? Then
     the first deliverable is the measurement, and the target is set from it. -->

## Verification

<!-- The exact command that demonstrates it, in a fenced block: `mise run test`,
     or something narrower. A repeat count is a number ("ten runs in a row"),
     never "several". Nothing is filled in for you here: a section left as
     this comment fails the Issue Format check. -->

## Provenance

<!-- Where this came from: the plan, review, or PR that deferred it. -->
