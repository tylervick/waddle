# Specs and plans: a historical record

Frozen 2026-12-30. The files under `specs/` and `plans/` are the designs and
step-by-step plans the app was built from, between July and November 2026.
They are kept because code comments, learnings and pull requests cite them.

**They are not the backlog and not the state of the app.**

- GitHub issues are the live backlog (`CLAUDE.md`, "How work flows"). Work
  starts from an issue's Definition of done and Verification sections, not
  from a plan here.
- A `**Status:**` line in a spec was true on the day it was written. Several
  still say "pending" for work that shipped long ago.
- The `- [ ]` checkboxes in the plans were never ticked as work landed, so an
  unticked box says nothing.
- A plan's opening note telling an agent to carry it out task by task was for
  the session that wrote it. Do not act on it now.

Do not bring these files up to date. If one is wrong about the app, the app
and `docs/learnings/` are right.

The specs and plans of the unattended loop, retired 2026-11-20, are in
`docs/archive/unattended-loop/`.

## If a new spec is written

Put it under `specs/` with these two lines under the title, and leave the
record of progress to its issues:

```
**Status:** open | implemented (PR #N) | superseded by <file> | parked
**Success measure:** what will be true, and how it is checked: a command,
a person on a device, or the owner's eye. A number names its baseline.
```
