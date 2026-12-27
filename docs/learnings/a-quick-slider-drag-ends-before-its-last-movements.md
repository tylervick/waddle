# A quick drag of a `Slider` ends before its last movements, which come after as edits of their own

Found 2026-12-16 on the iOS 27.0 simulator, after UI Tests on pull request 703
counted three undo steps for two touches of the layout editor card's size
slider. The test passed locally five times in a row; on CI it failed once.

A trace of `onEditingChanged` and the binding's setter, on one quick drag
from the middle of the track past its end:

- editing begins, five values are written up to about 0.8 of the range;
- editing ends, with the finger still short of where the drag ends;
- 40 ms later: editing begins, one value is written, editing ends;
- 70 ms after that, the same again.

Locally the two late edits wrote the value already there, so no step came of
them, and the thumb stayed at about 0.7. On CI the thumb ended at 0.8: a late
edit carried a newer value and became a step of its own. A player who flicks
the slider gets the same. Ending the drag well inside the window instead of 2
pt from its edge changed nothing.

The fix is in the draft (`TouchLayoutEditorDraft.slide(began:)`): an edit that
begins within `slideRejoin` (half a second) of the end of one that changed
something, with nothing else done between, reopens that step instead of
starting one. Only the same slider of the same control rejoins: the card's
Size and Opacity sliders shared `slide(began:)`, and a size then an opacity
within the window are still two steps. (The size has been a handle on the
control since issue #746, and the opacity slider is on the chip; the rule
and `slide(began:)` are as they were.) The clock is the time since the device
started (`ProcessInfo.systemUptime`), which setting the wall clock back cannot
move. The cost is the one the stepped-slider learning warns of
(`a-stepped-slider-reports-an-edit-for-every-step.md`): two deliberate touches
of one slider less than half a second apart are one step. The window is kept
short for that reason, and anything else done in between ends the touch for
good.

`TouchLayoutEditorDraftTests.testTheLateEditsOfOneQuickDragOfTheSliderAreItsStep`
replays the trace with a set clock. Tests that make two touches in a row must
move the draft's clock (`now`) between them, as
`TouchLayoutEditorHistoryTests.slide(_:through:draft:)` does. Not tried on a
device.

**Provenance:** pull request 703, 2026-12-16.
