# A pinch starts as one finger on empty space, and a size measured from a moving centre chases itself

Found 2026-12-14 adding the resize handle and the pinch to the layout
editor's canvas (issue #678). Three things about
`TouchLayoutEditorCanvas`'s touch handling that the next gesture added to
it (#679, #680) will meet again.

## The first finger of a pinch is a touch on empty space

The pinch is made anywhere on the canvas, so its first finger usually
lands on nothing. Until #678 a touch on nothing cleared the selection the
moment it landed. Left that way, the second finger arrives to find nothing
selected, and the pinch does nothing: the gesture would only have worked
with the first finger on a button, which is the case it exists to avoid.

So a finger on empty space clears the selection when it **lifts**, and
not at all if a second finger joined it first. Any new gesture that begins
on empty space has to make the same choice.
`testAPinchWhoseFirstFingerIsOnEmptySpaceKeepsTheSelection` holds it.

## The handle measures from the centre the button had when the finger landed

The diameter is twice the finger's distance from the button's centre. Next
to an edge the layout's clamp moves the centre as the button grows, so the
centre the button is drawn at depends on the size being worked out from
it. Measured from the live centre, each movement of the finger gives a
size, the size moves the centre, and the next movement measures from
somewhere else. The handle drag keeps the centre it found at finger-down
(`Drag.resize(_, center:)`), and the stored offset is never written, which
is what "resizes and does not move" means in the table.

## What XCUITest can and cannot see of it

- A view with `isAccessibilityElement = false` and an
  `accessibilityIdentifier` is still found, as `otherElements[...]`, and
  its frame is right. That is how the UI test finds the handle without the
  handle becoming something VoiceOver stops on. While the view is hidden
  the element does not exist.
- `pinch(withScale:velocity:)` on the canvas did reach it as two touches
  on an iPhone 18 Pro simulator on iOS 27.0: FIRE went from 74.8 pt to
  142.4 pt at scale 1.5 and back to about 86 pt at 0.6. It was tried once,
  on that one device, and is not in the suite; the pinch's rules are in
  `TouchLayoutEditorResizeTests`, on the canvas's own entry points.

**Provenance:** issue #678, 2026-12-14.
