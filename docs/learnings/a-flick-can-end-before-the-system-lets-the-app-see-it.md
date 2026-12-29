# A flick can end before the system lets the app see it

`FilesScreenTests.testDeletingFreedoomWithASaveAsksFirstAndTheTileOffersItBack`
failed once on the iPad leg of `main` (run 52467464424, job 162323182470,
iPadOS 27.2) with "swiping the Freedoom row revealed no Delete action". The
row was there, `cell.swipeLeft()` was synthesized, and the row never moved.
The commit under test (#722) only changed the in-game buttons; the same test
had passed on every earlier run looked at (20 red runs searched, none with
this message).

## What happened

An app's gesture recognizers do not act on a touch until the system has said
the touch is not one of its own gestures. UIKit logs that word as an event it
does not deliver: `Evaluating dispatch of UIEvent ... shouldSend: 0 ...
systemGestureStateChange: 1` (`com.apple.UIKit`, category `EventDispatch`).
It comes from SpringBoard, normally 4 to 30 ms after the touch goes down.

`swipeLeft()` is a flick: 13 touch events in 0.2 s. In the failing job the
runner's load average was 117 (48 in the run before, which passed), and for
that one touch the word came 307 ms after the touch went down, 100 ms after
the finger had lifted. The list's pan sent no action while the finger moved
("send gesture actions" is logged per move on a good swipe, 11 times) and two
after it had gone. Every other drag in that class in the same job got its
answer in time.

Reproduced on a local iPad simulator (iPadOS 27.2) by stopping that
simulator's own SpringBoard for 400 ms in every 460 while the test swiped
(`kill -STOP` / `-CONT` on the one process, found under the device's
`launchd_sim`): the same two errors on the first run, with the same log shape
(13 events sent, no action during the touch, two after). Unstalled, the
flick passed 8 runs of 8.

## What to do

Do not flick a row open. `dragSwipeActionsOpen(on:)`
(`App/UITests/XCTestCase+DragRowOpen.swift`) presses, drags 40% of the row's
own width slowly (about 0.94 s on a 344 pt row) and holds, so the row opens
by where the finger rests. Under the same stall it passed 3 runs of 3, one of
them with the system's answer 488 ms into the drag. 40% leaves the actions
open on a phone and in an iPad's 376 pt column and stays short of the full
swipe, which would delete without the button the tests then tap.

The app is not at fault and was not changed: a finger is slower than 0.2 s
end to end only rarely, and a device's SpringBoard is not starved the way a
loaded runner's is.

## Reading it from a run's artifacts

The `simulator-log-*` artifact's `simulator.logarchive` holds the app's
`EventDispatch` lines, but a hosted runner's archive lacks the shared cache's
strings, so the messages print as `<compose failure [shared UUID]>`. The
shape still reads: a delivered event is three `EventDispatch` lines within a
millisecond, the system's word is one line alone, and a gesture's actions are
lines with no subsystem. Compare with the same `log show` on a local
simulator, where the text is there. In zsh call `/usr/bin/log`: `log` alone
is a shell builtin.
