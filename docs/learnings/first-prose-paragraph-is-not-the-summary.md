# A pull request body's first prose paragraph is not always its summary

Found 2026-12-05 by the 1.6 pre-submission checks (#632). TestFlight build 355
shipped this as its whole "In the app" section:

```text
In the app:
- No tests pinned the old behaviour, so none were changed.
```

`Scripts/whats-to-test.sh` took the first sentence of the first prose
paragraph anywhere in the body. #621's body opens `Closes #564`, then
`## What changed` and a bullet list; its summary is that list, and its first
prose paragraph is the test note after it. Ten of the 369 human-written
merged bodies up to that date gave a bullet of that kind: a review round's
opener (#619), a `## Tests` line, a rebase note, a line of YAML.

The rule now is about where the paragraph sits, not what it says. A paragraph
is the summary only before the body's first heading, or as the first thing
under that first heading (`## What`, then the summary: 70 of those 369 bodies).
After a list, table, code block, quote or image under the first heading, or
after any second heading, nothing is taken and the bullet is the commit
subject. Run over the same 369 bodies, that changed those ten and no others.

`Scripts/test-whats-to-test.sh` cases 49 to 49f pin it. Position is all it
reads, so two shapes still get through: a body whose first heading is itself
a reviewer's section with prose straight under it (`## Verification`, then a
sentence), and a body whose opening paragraph describes the failure rather
than the fix (#616's bullet in the same notes began
"BackgroundSuspendTests.test… failed on main at e3594cc"). 

Two more shapes lose a good summary to the subject, which is the safe
direction: an H1 title above `## Summary` (the summary is then under the
second heading), and a list, or a line starting with emphasis (`**Note:** …`,
read as a list item), between the first heading and the summary. A body with no headings at all is read as before: its first prose paragraph
is taken wherever it sits. The review of #658 listed these; none was changed.

The advice in
[stacked-pr-vanishes-from-whats-to-test.md](stacked-pr-vanishes-from-whats-to-test.md)
still holds: put the tester-facing sentence first, and read
`Scripts/whats-to-test.sh --print` before dispatching a build.
