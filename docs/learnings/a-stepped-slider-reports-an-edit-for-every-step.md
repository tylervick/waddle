# A `Slider` with a `step` reports an end of editing for every step of a slow drag

Found 2026-12-14 on the iOS 27.0 simulator, prototyping the layout editor's
card (issue #678).

`Slider(value:in:step:onEditingChanged:)` with `step: 1` was used to make one
touch one step to undo: editing begins, the value is written many times,
editing ends. In a UI test four drags of it left ten steps. Three were whole
drags. The fourth was a short, slow one, and its seven points were seven
steps: `onEditingChanged` had said false and true again between each.

Dropping `step:` and rounding in the binding's setter gives the same whole
values and one end of editing for each touch. The same test then counts as
many steps as touches. Waiting for the slider to rest before closing a step
also hid it, and was the wrong fix: it made two quick touches one step.

With no step, VoiceOver's swipe moves the slider by a tenth of its range, so
the card sets its own (`accessibilityAdjustableAction`).

`TouchLayoutEditorTests.testTheChipAndTheHandleChangeTheButtonTheyStandBeside`
counts the steps and the touches. Not tried on a device.

Since issue #746 the card is a chip and the size is a handle on the control,
which is not a `Slider`. The chip's opacity slider is the one this is about
now, and is the one that test touches.

**Provenance:** issue #678, 2026-12-14.
