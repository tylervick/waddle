# XCUITest's slider `adjust` lifts the touch before the thumb arrives

`TouchLayoutEditorTests.testResizedButtonsSurviveRelaunchAndAreHitAtTheirNewSize`
failed on `main`'s iPad leg (run 48691802759) with "sliding to the smallest
size made the button bigger": after `slider.adjust(toNormalizedSliderPosition: 0)`
the previous-weapon button was 93.9 pt wide, from 72.7 pt, where 66.7 pt was
expected. The same code had passed twice. It read like the slider and the
button getting out of step. They had not.

## What happened

- **The touch was right.** The run's xcresult keeps every synthesized event
  (`xcresulttool export attachments`, the `Synthesized Event` files are keyed
  archives). The drag went down on the thumb at 518.4 pt and ended at 379.2 pt,
  the track's left end, exactly as asked.
- **The app agreed with itself.** The run's screen recording shows the thumb
  come to rest 15% along with the label reading 129%, which is 62 on the
  44 to 160 range and 93.9 pt on that iPad. Slider, label and button all said 62.
- **The slider had not caught up.** `adjust` is "press, hold, drag, and
  hold" with no hold at the end: the last move and the lift carry the same
  timestamp. On the iOS 27 simulator the thumb follows the touch rather than
  being placed by it (the recording shows it trailing: 215%, 177%, 135%, then
  129% for good), and the slider keeps whatever value the thumb had reached
  when the touch lifted. The runner's load average was 792.

It is not only load. On an idle Mac ten such drags from half way to the
bottom ended at 44 five times, 45 once, 46 three times and 50 once, and 50
is already a button bigger than it started: the failure, one run in ten, with
no load at all. The test's own `accuracy: 4` had been written around the
"two points short" it usually saw.

## What to do

Drag the thumb yourself and keep the touch down at the end:

```swift
let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: slider.normalizedSliderPosition, dy: 0.5))
let target = slider.coordinate(withNormalizedOffset: CGVector(dx: position, dy: 0.5))
thumb.press(forDuration: 0.25, thenDragTo: target, withVelocity: .default, thenHoldForDuration: 0.5)
```

Fifteen of fifteen held drags ended at 44, and the test passed three times
with forty busy-loop processes running beside it (load average over 400).
With the end reached exactly, the assertion went from `accuracy: 4` to `0.5`.

Do not answer a slider that stops short by widening the tolerance or by
retrying the job: the value is wherever the lift caught the thumb, which has
no bound. `ui-tests.yml`'s retry step was right to refuse this one.
