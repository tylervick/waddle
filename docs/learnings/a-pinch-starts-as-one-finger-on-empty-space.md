# A pinch starts as one finger on empty space, and a tap is never on one point

Found 2026-12-14 in the touch handling of the layout editor's canvas
(`TouchLayoutEditorCanvas`, issue #678), which the next gesture added to it
(#680, #682) will meet again.

## The first finger of a pinch is a touch on empty space

The pinch is made anywhere on the canvas, so its first finger usually lands
on nothing. A touch on nothing used to clear the selection the moment it
landed. Left that way, the second finger arrives to find nothing selected,
and the pinch does nothing: it would only have worked with the first finger
on a button, which is the case it exists to avoid.

So a finger on empty space clears the selection when it **lifts**, and not
at all if a second finger joined it first. Any new gesture that begins on
empty space has to make the same choice.
`testAPinchWhoseFirstFingerIsOnEmptySpaceKeepsTheSelection` holds it.

## A tap moves

A button is chosen by tapping it and moved by dragging it, and a finger
that taps rolls a point or two. With every movement counted, choosing a
button nudged it, left a step to undo, and made leaving ask about changes
the player did not know they had made. A resize handle that was tried here
had the same fault: 0.3 pt took FIRE from 84 to 85. Nothing moves until the
finger has gone `moveSlop` from where it landed.

## A 44 pt target on a small button covers the button

The scale is under 1 on every phone, and MAP, MENU and the weapon buttons
are drawn at about 42.8 pt. A handle on the ring with a 44 pt target took in
the button's own centre, so dragging a selected small button by its middle
resized it. The unit tests missed it because they ran in the one window
where the scale is exactly 1. The handle is gone; the lesson for the tests
stays: touch geometry tried at one scale is tested at one scale, and these
run at 0.89, 1 and 1.57, upright and on the side.

**Provenance:** issue #678 and the reviews of pull request 686, 2026-12-14.
