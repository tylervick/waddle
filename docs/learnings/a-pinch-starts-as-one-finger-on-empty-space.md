# A pinch starts as one finger on empty space, and a 44 pt target on a small button's ring covers the button

Found 2026-12-14 adding the resize handle and the pinch to the layout
editor's canvas (issue #678). Four things about
`TouchLayoutEditorCanvas`'s touch handling that the next gesture added to
it (#679, #680) will meet again. The second and third were wrong in the
first version and were found in review.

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

The radius changes by as much as the finger's distance from the button's
centre changes. Next to an edge the layout's clamp moves the centre as the
button grows, so the centre the button is drawn at depends on the size
being worked out from it. Measured from the live centre, each movement of
the finger gives a size, the size moves the centre, and the next movement
measures from somewhere else. The handle drag keeps the centre it found at
finger-down (`Drag.resize(_, center:…)`), and the stored offset is never
written, which is what "resizes and does not move" means in the table.

It also keeps how far from that centre the finger landed. The first
version set the diameter to twice the finger's distance outright, as the
issue said: a finger that landed anywhere in the handle's 44 pt but dead
on the ring made the size jump by up to 40 points on its first half-point
of movement, and left a step to undo (review of pull request 686). A grab
point is kept for a move for the same reason.

That was still not a tap. With the size following the change exactly,
0.3 pt along the radius took FIRE from 84 to 85 and left a one-point step,
and a real finger's tap moves more than that (second review). So the
first `handleDeadBand` (4 pt) of the change is left out: taken off it, not
jumped over, so the size starts from where it was as the finger leaves the
band, and comes back to it if the finger does.

## A 44 pt target on the ring of a button under 44 pt covers the button

The scale is under 1 on every phone, and MAP, MENU and the weapon buttons
are drawn at about 42.8 pt: a radius of 21.4 pt. The handle's centre is on
the ring, and its target was everything within 22 pt of that, asked before
the buttons. So the target took in the button's own centre, and dragging a
selected small button by its middle resized it to the largest size. The
unit tests missed it because they ran at the reference phone on its side,
where the scale is exactly 1 and the radius is 24 pt. A test of touch
geometry at one scale has tested one scale: these now run at 0.89, 1 and
1.57, upright and on the side.

What the handle takes now (`takesHandle(_:in:)`): the dot itself, always,
because it is drawn over everything; and the rest of the 22 pt only where
there is nothing else to touch, which is outside the selected button's own
circle and outside every other button's.

The same review found the dot of the next-weapon button lying half across
the previous-weapon button on a phone on its side: the two stand 8 pt
apart and the middle of the screen is past the other one. The dot faces
the middle where it is clear of the other buttons there, and is otherwise
turned round the ring to the nearest clear place still on the screen.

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

**Provenance:** issue #678 and the review of pull request 686, 2026-12-14.
