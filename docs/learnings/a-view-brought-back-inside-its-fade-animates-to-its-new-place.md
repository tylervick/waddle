# A view brought back inside its fade animates to its new place

Measured 2026-12-26 on pull request 751's head (`7ce1c5e2`), iPhone Duo
simulator, iOS 27.1 (issue 758).

The layout editor shows its chip with

```swift
if let control = draft.selection, !isChipAway { TouchLayoutEditorPlacedChip(…).transition(.opacity) }
…
.animation(.easeOut(duration: 0.15), value: isChipAway)
```

and reads as "the chip fades out and in, and nothing else is animated". It is
not so. A touch on another control sets `isHolding` and the new selection in
one update, and a tap lifts in under 0.15 s. SwiftUI then does not insert a
new chip: the one still fading out is brought back, with the new control's
place, in an update the animation applies to. So it slid from one control to
the other as it faded in: nine frames, eight places between. The card before
the chip did the same, and its name changed width on the way, which is what
the owner saw as an arrow sliding.

Two things follow.

- An `.animation(_:value:)` on a container animates everything that changes
  in the same update as the value, not the value's own effect. What must not
  move says so itself: `.transaction { $0.animation = nil }` on the placed
  chip, inside the `.transition`, which keeps the fade.
- It can be tested. `TouchLayoutEditorChipMotionTests` puts the editor in a
  window, touches through the canvas, and reads where the chip's `UISlider`
  is drawn (`layer.presentation()`) every few milliseconds: SwiftUI moves
  the UIKit views it hosts frame by frame, so the places between show up.
  A recording of the simulator stepped frame by frame shows it to the eye.
