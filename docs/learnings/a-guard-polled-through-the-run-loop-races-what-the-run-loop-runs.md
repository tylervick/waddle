# A guard polled through the run loop races what the run loop runs

Issue #739, 2026-12-21. Background: `ios-27-2-keeps-the-stray-column-up.md`.

`ColumnInsetRepairTests.testAColumnLeftUpWithNothingOpenIsTakenDown` puts the
inspector's column up through UIKit, checks that it is up (so the case means
something), and then waits for the shelf's repair to take it down. It failed
in 3 of the first 11 CI unit legs that ran it, always at the "is it up"
guard, on runners whose load average was in the hundreds.

The guard was a poll: `show(.inspector)`, then lay out the window and turn
the run loop for 20 ms, then look. Two facts made that a race.

- The column is up as soon as the window is laid out after `show`
  (`isShowing(.inspector)` read false straight after `show` and true after
  one `window.layoutIfNeeded()`, with no turn of the run loop; iPad Pro
  13-inch and iPhone 18 Pro simulators, iOS 27.2).
- The repair's check is a block on the main queue, 0.6 s after the last
  thing that asked for one, and hosting the shelf asks for several. Locally
  set-up asks within 0.1 s, so the check has run long before the test's
  one-second settle ends. On the failing runners set-up's own log lines were
  spread over 0.2 to 0.8 s, which puts the check at the end of that second.

So on a slow runner the poll's first step laid the window out (column up),
its second turned the run loop (the waiting check ran, found a column nobody
wanted and hid it), and its third looked and found no column, for the two
seconds it kept looking. The app was right; the failing logs show the
column's own log lines about 1.1 to 1.4 s in, where a passing run has them.
Stalling the main thread past a waiting check just before `show` produced
the same failure, with the same message, on the old test (1 run in 3; why the
other two passed was not looked into), and never on the new one. The new test passed 80 times in 80
on each of the two simulators, 50 of them beside 16 busy loops on a 10-core
Mac (load average up to 390), and is red 3 times in 3 with the repair's
`hide` taken out.

**What works.** Read the precondition in the same turn that makes it true:
`show`, `layoutIfNeeded`, assert, with no run loop in between, so nothing
queued can run first. Then wait for the event the test is about (the column
going), ending the wait on the event and making the limit generous, since
its length is only what a red run costs.

**The general trap.** A test that turns the run loop also runs the code
under test's own queued work, on that work's timetable. "Wait until the
precondition holds" is only safe when nothing queued can undo the
precondition; otherwise establish it synchronously, or hold the queued work
back.

## The same day's other red: a notification with no object

`UnbundledFreedoomTests.testComingBackToTheForegroundRechecksTheFiles` failed
once (`0 is not equal to 1`). It waited for any `.libraryDidChange`, which is
posted with no object by every library in the process, the host app's
included, and by imports and deletes. One arrived before this library's own
(0.25 s after the call), and the test read the revision too early. Which
poster it was the log does not say. The wait now counts only a post that
finds this library's `filesRevision` moved (`libraryChange(after:)`), which
is the order the library works in. Posting a stray notification first made
the old test fail 3 times in 3 and the new one pass.
