# SwiftUI's inspector writes to its own binding, and where it is attached matters

`ShelfPanelModel` and `ContentView` host the shelf's panel (a game's page or
Settings beside the library, issue #372) in a SwiftUI `.inspector`. Three
things about the inspector were learned on the simulator on 2026-11-10 (Xcode
27.1; iPhone Duo on iOS 27.1, iPad Pro 13-inch and iPhone 17 Pro Max on iOS
27.0), each by getting it wrong first.

## It has to be attached outside the navigation stack

Attached to the shelf inside its `NavigationStack`, on an open iPhone Duo the
shelf's principal toolbar item (the wordmark) is centred across both columns
and straddles the divider, and after a rotation the column disappears while
its Done button stays in the shelf's bar. Attached to the `NavigationStack`
itself, from the root view, it is a clean trailing column when the Duo is
open and a sheet with its own bar when closed. So the state it shows has to
live somewhere both the root and the shelf can reach.

## It writes `true` to `isPresented` with nothing open

On a regular-width window the inspector writes `true` to its binding a moment
after launch, unprompted. Logged on the iPad:

```
PANELPROBE get false          (x12)
PANELPROBE set true content=nil class=Optional(regular)
PANELPROBE get true           (x18)
```

A binding wired straight to a stored `Bool` accepts that, and the app shows
an empty column beside the shelf on every iPad and on a large iPhone in
landscape. This shipped to `main` for an hour (#375) because every capture
taken before the merge had a panel open on purpose; nobody looked at the
shelf with nothing open on a wide window.

The binding's setter must refuse a `true` it has nothing to show for
(`ShelfPanelModel.systemSetPresented`).

## It also writes `false` then `true` across a fold, and that one is real

When an iPhone Duo folds or unfolds with the panel open, the column is torn
down and put back as a sheet (or the reverse), and the binding sees `false`
then `true`. If "presented" is derived from "has content", the `false` clears
the content and the `true` has nothing to present: the panel is lost on the
first fold. Content and presentation are separate properties for that reason,
and only an explicit close forgets the content.

## Refusing the write is not always enough

Unfold a Duo with nothing open and the window goes from compact to regular
width. SwiftUI puts an empty column up, writes `true`, has it refused, and
does not look at the binding again: the column stays. It only takes a column
down for a change it can observe.

So in the moments after the window becomes regular width, a `true` with
nothing to show is *accepted*, which makes the model and SwiftUI agree that
the column is up, and taken back about a frame later with animations
disabled. At launch and on a phone's rotation into landscape, refusing alone
is enough, and accepting there would flash a column at every launch, which
is why the two cases are told apart by whether the window has just changed
width.

On iPadOS 27.2 the take-back is itself not always acted on, and the column
stays with the binding reading `false`: `ios-27-2-keeps-the-stray-column-up.md`
(issue #731).

## UIKit brings the column back at the next launch, and can leave its inset behind

Issue #496, measured 2026-11-26 to 11-28 on an open iPhone Duo simulator held
wide (iOS 27.1, Xcode 27.1), with real gear taps through
`Scripts/duo-pose-device-hub.sh touch`.

**Where it is saved.** UIKit saves a split view's columns in two places:
the app's user defaults (`com.apple.UIKit.UISplitViewController.Root`, where
`secondaryEdgeSplitViewControllerColumn` reads 4, the inspector, while a
panel is up), and the scene's saved state
(`Library/Saved Application State/<bundle>.savedState/<session>/internalUserInfo.data`,
the same dictionary, written when the scene deactivates or goes to the
background; `userInfo.data` beside it holds only SwiftUI's scene id).

**Which copy brings it back is not established.** In one of my probe runs
(kill path) every launch read 4 in the defaults and only the launches whose
scene copy also read 4 got the column back, which looked like the scene's
copy deciding. The third review of pull request 554 contradicts that: 10 of
`main`'s 11 strays there had the scene copy at 2 (one scene session folder
per app, so the right file was read), most of them on the kill path. So the
column can come back with either copy saying so, and why it comes back on
one launch and not the next is not known. Do not build a fix on either
copy: the earlier versions of pull request 554 edited the defaults copy, and
that fixed only the `WADDLE_OPEN_PANEL` seam.

**What a stray is.** In every launch that gets the column back, SwiftUI
writes `true`, `systemSetPresented` refuses it, and by 0.8 s UIKit reports
the inspector hidden (`isShowing(.inspector)` false, its view out of the
window). Usually the content column's trailing safe-area inset goes back to
the window's own (84 pt on the Duo). In a stray it stays at the column's
width, 364 pt, for good (still 364 at 6 s), and the shelf and its bar are
laid out inside it: the wordmark centred over the left 587 pt beside an
empty band. Nothing of ours sets that inset (`additionalSafeAreaInsets` was
0 throughout).

**What did not work.**
- Editing the defaults copy before the scene connects (the first versions of
  pull request 554: removing the key, or rewriting 4 to 2). It fixed the
  `WADDLE_OPEN_PANEL` seam, and with real taps it was no better than `main`,
  and worse after a trip to the background (counts below).
- Forcing a layout of the split view (`setNeedsLayout`, `layoutIfNeeded`):
  the inset stayed 364.
- `ignoresSafeArea(.container, edges: .trailing)` outside the shelf's
  `NavigationStack`: the stack is a UIKit navigation controller, which takes
  its safe area from UIKit, not from SwiftUI's modifiers.
- Showing and hiding the inspector in one pass: the hide was dropped and the
  column stayed up, a stray every time.

**What does.** Changing the content column's `additionalSafeAreaInsets`
makes UIKit work its safe area out again, and the leftover 364 goes.
`ColumnInsetRepair` sits inside the shelf (`ShelfStack`) and, when no column
is wanted (`ShelfPanelModel.columnIsWanted`), none is showing, and the
content column is still inset more than the window, moves the additional
inset by a point and back on the next turn. It acts on the leftover inset,
whatever restored the column. Public API only, and nothing UIKit saved is
touched, so a width the player dragged the inspector to on an iPad is kept
(410.5 pt and 409.5 pt before and after a relaunch, in two separate runs).

What a player sees when it acts (third review, video of the inner display):
the shelf first draws at the stray width, as every launch that gets the
column back does on `main` too; about 0.45 s later it snaps to full width in
one step, with about 30 ms (two frames) where the card and tiles are already
full width and the wordmark is about 10 pt left of centre. The settled
picture is pixel-identical to a normal launch.

All counts with real gear taps through the hook, a launch counted only after
one with Settings confirmed open. "Kill" is killed in front and relaunched;
"background" is sent to the background (another app, or the other build in
an interleaved run) and killed at its next turn.

| Run | Path, design | `main` | defaults key removed | defaults rewritten 4 → 2 | this repair |
|---|---|---|---|---|---|
| first review | kill, sequential | 2 of 30 | 0 of 36 | – | – |
| second review | kill, sequential | 3 of 28 | 3 of 59 | 7 of 99 | – |
| second review | seam, sequential | 4 of 30 | – | 0 of 30 | – |
| second review | background, interleaved | 0 of 31 | 7 of 31 | 5 of 31 | – |
| mine | background, interleaved (two blocks) | 6 of 78 | – | 5 of 39 | 0 of 78 (11 repairs) |
| mine | kill, interleaved | 0 of 39 | – | 0 of 39 | 0 of 39 |
| mine | first relaunch after erasing the device | 0 of 3 | – | 0 of 3 | 0 of 3 |
| third review | kill, interleaved | 10 of 22 | – | – | 0 of 23 |
| third review | background, interleaved | 1 of 23 | – | – | 0 of 22 |

The rate on `main` moves a lot between runs and paths (0 of 39 to 10 of 22
on the same kill path), for reasons not found. The repair had none in the 165
counted launches of the two runs that measured it, the "this repair" column
above: 120 of mine (78 background, 39 kill, and 3 first relaunches after an
erase) and the third review's 45 (23 kill, 22 background). Without the 3
after an erase, 162. Every repair I logged
read 364 against 84 before it and 84 after.

**How to measure it.** Only real taps through the hook, the builds side by
side under their own bundle ids and interleaved, and the background path
(open Settings, switch to another app, then kill) as well as the kill path:
the seam and sequential blocks both hid the result here. A launch counts only
if the launch before it had Settings confirmed open on screen.

## A sheet the player swipes away is one more `false`

Issue #579, measured 2026-11-29 (Xcode 27.1; iPad Pro 13-inch (M4) and
iPhone 18 Pro Max on iOS 27.0, iPhone Duo on iOS 27.1).

On a compact window the inspector is a sheet, and the player can swipe it
away. The binding gets `false`, exactly as when the system takes the panel
down, so the model kept the content and the page came back as the column
the next time the window was regular width. The write cannot say whose it
is. UIKit can: `presentationControllerDidDismiss` goes to the sheet's
presentation controller's delegate for a dismissal the player made, and
never for one made in code (a fold, a turn, a window widened).
`PanelSheetDismissal` listens there and `ShelfPanelModel.sheetDismissedByPlayer`
closes the panel. It arrives after the inspector's `false`, not before: the
`false` is written when the swipe is let go, and UIKit reports when the
sheet has gone, 1.6 s later on the iPhone simulator. For that long the
content is still held, so the model must take the two in either order.

Two things about that delegate:

- **SwiftUI does not use it.** The sheet is a `PresentationHostingController`
  under a `_UIFormSheetPresentationController` whose delegate is nil.
- **SwiftUI writes to it anyway.** On an iPad window narrowed, a delegate
  set as the sheet went up was still there at the swipe. On the iPhone 18
  Pro Max turned to portrait, where SwiftUI carries the panel over itself
  (`false`, then `true` 45 ms later), the delegate set during the swap was
  nil again within a third of a second, and the swipe was reported to
  nobody. The iPad test alone passed with that version. So the relay
  observes `delegate` (key-value observing fires for the setter) and puts
  itself back around whatever was written.

**The report says which opening it is about.** It trails the swipe, so a
panel opened again before it lands would be closed by word of the sheet
that went. `ShelfPanelModel.opening` counts openings, the probe reads it
while its sheet is up (not while the sheet is leaving, when a newer opening
would overwrite it), and a report from an earlier opening closes nothing.

**Nothing a UI test can do on an iPad or an iPhone keeps a panel hidden any
more.** The swipe was the one gesture that did, and `KeptPanelTests` (#577)
used it, so with the swipe closing the panel those three passed with #577's
fix taken out (review of pull request 584). Narrowing an iPad's window in
steps (832, 752, 625, 375 pt) gave no `false` that was not paired with a
change of width class or followed by SwiftUI's own `true`. The state is
still real (on an open iPhone Duo held tall, a tap on the shelf beside the
panel; see the next section), so the tests reach it by a debug-only button
on the panel, `WADDLE_TEST_PANEL_TAKE_DOWN`, that writes the system's
`false`. When a change makes a gesture mean something new, look for the
tests that used the gesture to get somewhere else.

A check on one device was not enough here: the iPad's path and the large
iPhone's set the sheet up in a different order. `SwipedPanelTests` has both,
and CI's phone skips both (its landscape is compact), so the large iPhone's
is a local run.

## An open Duo turned to tall writes one `false`, and no width class changes

Issue #586, measured 2026-11-30 on an iPhone Duo simulator (iOS 27.1, Xcode
27.1), poses through `Scripts/duo-pose-device-hub.sh`, the model's inputs
logged to a file in the app's container.

An open Duo is regular width both ways up: 951x669 pt held wide, 669x951 pt
held tall. On the wide window the inspector is a column beside the shelf. On
the tall one UIKit draws it over the shelf's trailing side with the shelf
dimmed behind it, whether it was opened there or carried there. Turning from
wide to tall with a panel open, the model on `main` got:

```
23.083 systemSetPresented(false)     wide to tall, Settings open
       (nothing more; UIKit reports the inspector hidden)
```

No `windowWidthChanged`, and no `true`. The panel was down with its content
held. With Settings opened again on the tall window, three more quarter
turns:

```
(tall to wide)                       nothing written, the column stays
82.481 systemSetPresented(false)     wide to tall
86.944 systemSetPresented(true)      tall to wide
```

So only wide to tall takes the panel down, and SwiftUI puts it back only
when the window is wide again, if the content is still held then. A bend on
the way (`foldChanged` forgets a panel that is not open) lost it for good,
which is what the issue saw.

**What tells this `false` from any other is the window's size.** The root
reports it (`ContentView`'s `onGeometryChange`, safe area added back so the
keyboard does not count), and it arrived 6 to 7 ms after the `false` in
every turn logged. `ShelfPanelModel.windowSizeChanged` pairs the two in
either order, on a regular-width window only, and puts the panel back up
through `returnColumn`; the inspector was showing again 0.3 to 0.5 s after
the `false`. Sixteen wide-to-tall turns over four launches (three with
Settings opened by a real tap on the gear, one with a game's page by
`WADDLE_OPEN_PANEL`), and three more around two bends: the panel was up
after every one. From tall, half open put it in the lower half and flat
again brought it back, for Settings and for a page.

**On the tall window a tap on the dimmed shelf dismisses the panel, and the
model keeps it.** Not changed here. UIKit takes the overlay down and the
inspector writes `false` with nothing beside it, so the content is held,
and the `true` SwiftUI writes on the next turn to wide brings the panel
back (seen once, 2026-11-30: `false` at the tap, `true` 13 s later at the
turn). It is the player's dismissal, like the compact sheet's swipe (#579),
and it is not a sheet, so `PanelSheetDismissal` does not hear of it. It is
also the one gesture found that leaves a panel taken down and kept.

**`ignoresSafeArea()` on a background did not give the window's size.** A
`Color.clear.ignoresSafeArea()` in the root's `background` reported 867x635
on the 951x669 window, and 951x553 for a moment in the middle of a turn.
Adding the proxy's `safeAreaInsets` back to its `size` reports 951x669.

## Do not close it on a timer

The first workaround bounced the binding on a timer after the width change
(wait 120 ms, write `true`, wait 60 ms, write `false`). It passed two
unfolds in a row and then failed on the first unfold after a fresh launch:
the system put its column up *after* the bounce had already run. Reacting to
SwiftUI's own write has nothing to race. Both orders are handled, the write
arriving after the width change and just before it.

A workaround for a transition has to be tried on the first transition after
launch, more than once. Three fresh launches each unfolded twice is what
`ShelfPanelModel` was checked against; the captures were compared by
measuring the region where the column appears, not by eye.

## A kept panel outlives the page that closed, and an iPad window shows it without a Duo

Issue #574, measured 2026-11-29 on an iPad Pro 13-inch (M4) simulator, iOS
27.0, Xcode 27.1.

The model keeps `content` through every `false` the inspector writes, and a
player's swipe on the compact sheet is one of them: it is not Done, so it is
not `panel = nil`. After it the panel is down and still held. Opening the same
game again on the compact window pushes a page, and that page's `onClose`
closes the pushed page only. So anything that removes the game from there
(its own Hide from Shelf or Delete Game) left the panel's copy behind, and
the system's next `true` put it back up: for a deleted game, a page of
controls on a row the store no longer had.

**What removes a game has to tell the model, not close what it can see.**
`ShelfPanelModel.gameDeleted` and `gameHidden` are called from the shelf's
menu and from the page's own buttons, whichever page that is.

**And a remover nobody thought of must not be able to skip that.** Deleting
an imported IWAD in Settings' Files deletes its base game and told nobody
(review of pull request 577). With that game's panel kept, widening brought
the page back and the app crashed: the page's `onAppear` read `Game.fileIDs`
on the deleted row, which traps inside SwiftData (`name` and `id` had read
fine on the way there, so the page got as far as being drawn). Two things
hold now. The shelf's reload tells the model which games are left
(`shelfReloaded`), since every change to the library reloads the shelf
whatever made it. And a page asks `Game.isGone` before it reads its game,
and closes if so. Either alone passes the test; with neither the app
crashes.

**The sequence needs no fold.** An iPad window narrowed by SpringBoard's
resize grabber and widened again makes the same writes: page open as the
column, narrow to 375 pt (the page is the sheet), swipe the sheet away by its
bar, do the thing on the pushed page, widen. On widening SwiftUI writes
`true`, and whatever is still held comes up at once. `KeptPanelTests` is the
check, and its helpers are `WindowWidthPanelTests`'. A swipe begun in the
sheet's content scrolls the form instead; begin it on the bar, level with
Done.

With nothing removed, the swiped-away sheet comes back as the column too when
the window widens. That is the keeping doing what it was built for across a
fold, applied to a dismissal the player made; nothing pins it either way.
The model cannot tell the swipe from the system's `false` by the write
alone, only by what does or does not follow it. Issue #579 has the two ways
to tell them apart and what each has to be checked against.

Not established: the same on an iPhone Duo closed and opened. Device Hub had
no window that day and the hook pressed nothing. The seam
`WADDLE_TEST_HALF_OPEN` is no substitute: through half open the model forgets
a panel that is not open (`foldChanged`), so only closed straight to open
could show it.

## What to check when touching this

Look at the shelf **with nothing open** on a regular-width window, at launch
and after each transition into regular width: an iPad, a large iPhone rotated
to landscape, and a Duo unfolded. Then with a panel open through a fold and
back, and through a quarter turn of the open Duo and back. `WADDLE_OPEN_PANEL` opens a panel at launch for a capture, since
nothing synthetic can long-press a tile on the open Duo
(`iphone-duo-simulator-traps.md`).

`ShelfPanelTests` pins the model's half of these behaviours. It cannot see
a column on a screen (`geometry-tests-cannot-see-the-screen.md`).
