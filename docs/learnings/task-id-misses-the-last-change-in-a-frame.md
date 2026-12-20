# `.task(id:)` can miss the last of several changes in one frame

Seen 2026-12-19 on the iOS 27.0 and 27.1 simulators, Xcode 27.1, in #709.
`WallBackdrop` composed its picture in `.task(id: layout)`. At the largest
accessibility text sizes the shelf's first layout passes measure one thing
after another (`onGeometryChange` into `@State`), so the backdrop's `body` ran
with three or four layouts within one frame. It ran with the last one too, but
the task was never started for it: the logs show a start for each earlier
layout and none for the last. The picture of an earlier pass stayed up, with
the pool behind the first tile row, and nothing asked again: not Home and
back, only a later change of layout.

`onChange(of:)` beside the task missed the same change, and there SwiftUI says
so in the console: "onChange(of: ...) action tried to update multiple times per
frame". `.task(id:)` drops it without a word.

So work that has to follow the latest value is not started from `.task(id:)` or
`onChange(of:)` where the value can settle over several layout passes. A
`UIViewRepresentable`'s `updateUIView` did get the last value, so
`WallBackdropPictureView.want(_:poolLimit:animates:)` asks for the picture
itself.

The check is
`ShelfBackdropTests.testThePictureIsTheLastLayoutsAtTheLargestTextSize`. It
hosts the real shelf and empties the picture cache first: with the right picture
already there it would pass with the fault still in.
