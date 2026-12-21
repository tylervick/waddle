# On iPadOS 27.2 the stray column outlives the bounce that used to close it

Issue #731, measured 2026-12-20 on iPad Pro 13-inch (M4) simulators (Xcode
27.1; iOS 27.0 build 24A434 and iOS 27.2 build 24B114), the model's inputs
and the split view's state logged to a file in the app's container.
Background: `swiftui-inspector-writes-its-own-binding.md`, "Refusing the
write is not always enough".

`PlayTabTests.testASheetSwipedAwayDoesNotComeBackAsTheColumnWhenTheWindowWidens`
narrows the window with a page open, swipes the sheet away and widens the
window. On widening, SwiftUI puts an empty column up and writes `true`; the
model accepts it and takes it back with animations off
(`ShelfPanelModel.closeStrayColumn`), which until now made SwiftUI take the
column down. The model's side was the same in every run on both runtimes:

```
27.075 windowWidthChanged(isRegular: true, becameRegular: true) content=nil
27.075 systemSetPresented(true) content=nil     accepted
27.262 stray column taken back                  isPresented = false
```

What UIKit then showed, 0.6 s on (`isShowing(.inspector)`, and the content
column's trailing inset):

| | the column after the take-back |
|---|---|
| iOS 27.0, 1 logged run | gone, inset 0 |
| iOS 27.2, 9 logged runs | still showing in 7, inset 280; gone in 2 |
| iOS 27.2 on CI's runner, 1 logged run (50682240766) | still showing, inset 280 |

Where it stayed, it stayed: the shelf's Add button ended at x 738 in a
1,032 pt window ten seconds later, beside 280 pt of nothing, until a panel
was next opened. All three of CI's 27.2 runs without the fix failed on it
(jobs 156339636633 and 156368885459, and the logged run above). Whether SwiftUI had carried the sheet over itself when the
window narrowed, or the model had put it up, made no difference (one stray
run and one clean run of each kind).

Why 27.2 does not act on the take-back is not established. Nothing the model
can write fixes it, since the binding already reads `false` and SwiftUI does
not look again.

**What does.** `ColumnInsetRepair`'s settled check already asked the split
view whether the column was showing, to leave its inset alone. Now a column
showing while none is wanted (`columnIsStray`) is hidden through the split
view, `hide(.inspector)`, which is the state SwiftUI believes it is in. In
the 5 logged runs where the column stayed, one hide took it down each time
(gone at the next check, 0.6 s later), and the test passed 6 of 6; with
the logging out, 3 of 3 on 27.2 and 2 of 2 on 27.0. A player
sees the empty column for about 0.8 s after the window widens, then the
shelf takes the window.

**What the check needs to run.** It is scheduled when the shelf is redrawn
with a new `columnIsWanted`, which the model's accept-and-take-back always
causes. It is *not* scheduled by UIKit putting a column up on its own: in a
unit test that called `show(.inspector)` on a hosted `ShelfStack`, neither
`safeAreaInsetsDidChange` nor anything else reached the repair's view, and
the column stayed for the 5 s the test waited.
`ColumnInsetRepairTests.testAColumnLeftUpWithNothingOpenIsTakenDown` asks for
the check itself, and is red with the hide taken out on 27.0 as well, so the
repair is pinned on every CI leg, not only where the runtime misbehaves.

**Reproducing it.** One run proves nothing on 27.2: the first local run
passed. Of the nine logged runs the first three found it twice, and all
nine found it seven times.
