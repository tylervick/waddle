# A `TimelineView` behind a context menu swallows taps on the menu

Seen 2026-12-19 on the iOS 27.0 simulator (iPhone 18 Pro), Xcode 27.1, when
#709 put `WallBackdrop` behind the shelf. Its pool changed frame every 8/35 s
in a `TimelineView`. With a tile's long-press menu open, a tap on "Details"
sometimes did nothing: the menu stayed up and no page opened.

`PlayTabTests.testBaseGameDetailControlsOverridePersists`, repeated on one
simulator:

| Build | Failed |
|---|---|
| `main`, no backdrop | 0 of 10 |
| the pool in a `TimelineView` | 2 of 6 |
| the same, with the timeline stopped | 0 of 12 |
| the pool as a Core Animation keyframe animation | 0 of 16 |

The ticking view was only the shelf's background. It shares the shelf's
SwiftUI graph, and that was enough; why UIKit then drops the tap was not
found. It looks like an unlucky flake, so one red run is easy to wave off.

So decoration that moves for ever behind a screen with menus is animated
outside SwiftUI: `WallBackdropPictureView` gives its layer one keyframe
animation and SwiftUI is never asked to update. (The pool now turns for
about 2 s and settles, but the rule stands for anything that moves.) Run the test above with
`-test-iterations 10` before putting a `TimelineView` or a repeating timer
behind the shelf. `interactive-glass-swallows-menu-taps.md` is the same
symptom from another cause.
