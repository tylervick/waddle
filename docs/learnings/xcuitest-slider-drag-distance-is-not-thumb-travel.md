# A slider's thumb does not travel the distance an XCUITest drag does

`TouchLayoutEditorTests.testResizedButtonsSurviveRelaunchAndAreHitAtTheirNewSize`
failed on `main`'s iPad leg twice in three days, at different lines. First
(run 48691802759) "sliding to the smallest size made the button bigger":
after `slider.adjust(toNormalizedSliderPosition: 0)` the slider stood at 62
on its 44 to 160 range. Then, after pull request 650 had replaced `adjust`
with a drag that holds the touch for 0.5 s at its end (run 48951260817),
"FIRE is not at the largest size": 149, not 160.

Both times the app was right and the drag was the one asked for. The first
diagnosis, that the touch lifted before a trailing thumb arrived, did not
survive the second run, and the hold it prescribed was not a fix.

## What happened

- **The touch was right.** Each run's xcresult keeps every synthesized event
  (`xcresulttool export attachments`; the `Synthesized Event` files are keyed
  archives). In the second run the touch went down on the thumb at 471.3 pt,
  moved to 660 pt, the right end of the slider's frame, and lifted there
  0.5 s later.
- **The app agreed with itself.** The screen recording shows the label, the
  thumb and the button at the same value throughout.
- **The thumb stopped short with the touch still down.** In the recording the
  thumb reaches 163% and stays there, unmoving, for the whole 0.5 s hold, 68 pt
  behind a touch that is on the end of the track. When the touch lifts it
  moves on to 177% (149) and stops for good. Nothing was cut short by the
  lift: the hold was long enough for the thumb to settle, and it settled short.

On the iOS 27 simulator a slider's thumb is not placed under the touch. It
moves by some multiple of the distance the touch moves, and the multiple
depends on how fast the touch moves. On an idle iPad Pro 13-inch (M4)
simulator, the same 60 pt drag from the middle of a 288 pt slider, held 0.5 s
at its end, moved the thumb:

| Drag velocity (pt/s) | Thumb travel | Of the touch's |
| --- | --- | --- |
| 60 | 43 pt | 0.72 |
| `.slow` | 50 to 52 pt | 0.83 to 0.87 |
| `.default` | 59 to 61 pt | 0.98 to 1.01 |
| `.fast` | 91 to 93 pt | 1.52 to 1.56 |
| 5000 | 22 pt | 0.36 |

(A 2 s hold at `.default` gave 1.30 once; no hold at all, 0.94 and 0.98.)

How fast a synthesized touch reaches the app is the runner's load, so the
multiple is too. A drag from the thumb to the end of the track has almost no
room for it: the thumb's centre stops half a thumb short of the frame's end,
which is all the slack there is. From FIRE's default, 34% along, the thumb
has to travel 0.87 of the touch to arrive. On the failing run it travelled
0.75. Locally the same single held drag ended at 155, 154 and 158 of 160 at
60 pt/s, 150 pt/s and `.slow`, with nothing else running.

`adjust(toNormalizedSliderPosition:)` is the same drag with no hold, and
fails the same way.

## What to do

Do not trust any one drag to put a slider somewhere. Drag, read
`normalizedSliderPosition` back, and drag again from where the thumb stopped
until the reading is the one wanted, failing the test if it never is.
`slide(_:to:)` in `App/UITests/TouchLayoutEditorTests.swift` is the pattern:

- **An end is aimed past.** The thumb stops at the end however far the touch
  goes on, so the drag ends half a track beyond it (or at the window's edge).
  One drag then arrives at any multiple seen here; the loop covers the rest.
- **Anywhere else is approximate.** A middle position is accepted within a
  tenth of the track, corrected by further drags. Do not assert an exact
  value there.
- **Read it settled.** The thumb goes on moving for a moment after the lift,
  so the position is taken once two readings in a row agree.
- **Press inside the frame.** With the slider at its end, a press at
  normalized 1, the frame's very edge, and a drag from there did not move the
  slider: in the layout editor it closed the editor. The thumb's centre is
  half a thumb inside the frame; press there.

With it, at every velocity in the table, an end was reached in one drag and
read back as exactly 0 or 1, and the middle in one to four.

Do not answer a slider that stops short by widening the tolerance, by adding
a hold or a sleep, or by retrying the job: where the thumb stops has no
bound. `ui-tests.yml`'s retry step was right to refuse both runs.
