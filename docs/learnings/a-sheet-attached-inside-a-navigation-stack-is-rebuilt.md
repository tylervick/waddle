# A sheet attached inside a `NavigationStack` is rebuilt when the app returns, and what it presents goes down with it

With the layout editor open, leaving the app and coming back took the editor
off the screen and put it back a moment later (issue #759, the owner's
report from an iPhone Duo). It was presented again: a new
`TouchLayoutEditorView`, with the layouts menu closed and the "Discard your
changes?" question gone, over the working copy `TouchLayoutEditorDraft` had
kept.

## What happens

Settings is a sheet with a `NavigationStack`, and Control Feel's `.sheet`
was attached to the `Form` inside that stack. The editor is a
`fullScreenCover` over Control Feel. Logged on `main` at `677c2466` with
`onAppear`/`onDisappear`, `Self._logChanges()` and the UIKit lifecycle
notifications, iPhone 18 Pro simulator (iOS 27.0), Home and back
(2026-12-26):

```
44.264 UISceneWillEnterForegroundNotification
44.314 Control Feel's form disappears
44.336 ControlFeelView: @self, @identity, _dismiss, ... changed
44.342 Control Feel's form appears
44.493 Control Feel's form disappears
44.503 ControlFeelView: @self, @identity, _dismiss, ... changed
44.508 Control Feel's form appears
44.701 UISceneDidActivateNotification
44.944 TouchLayoutEditorView: @self, @identity, _dismiss, __pill, ... changed
44.953 the editor disappears
44.958 the editor appears
```

- **The sheet's content gets a new identity** (`@identity`), twice, as the
  app enters the foreground. `PlayerSettingsView.body` does not run first,
  so nothing the app wrote asked for it, and Settings itself is not rebuilt.
- **What that content presents is dismissed and presented again**, here 0.7 s
  after the return: the cover's `isPresented` is never written.
- **Leaving does nothing on a phone.** `active → inactive → background`
  logged no rebuild, so an app merely taken inactive (Control Centre, a
  banner) is not the trigger.
- **A change of the window's size does the same**, which is what a turn is
  (`a-phones-turn-rebuilds-a-sheet-and-the-cover-over-it.md`), and on a
  closed iPhone Duo (iOS 27.1) the system makes one behind the app: 0.8 s
  after `didEnterBackground` the window went from 466 x 678 to the open
  display's 951 x 669 and back, and Control Feel and the editor were rebuilt
  then as well as on the return.
- **The App's `onChange(of: scenePhase)` is not involved.** With `WaddleApp`
  not reading `scenePhase` at all, the log was the same.
- **A screen pushed in the stack is not rebuilt.** In the lower half of a
  half-open Duo Control Feel is pushed, and the editor over it stayed up
  before the fix.

## The rule

Attach `.sheet` to the `NavigationStack`, not to the view inside it. With
Control Feel's sheet moved there and nothing else changed, the same run
logged nothing between the two notifications, the closed Duo's resize
rebuilt nothing, and a turn stopped rebuilding it too
(`testUnsavedChangesSurviveTurningTheDevice` logged the window's four
changes of size and no disappearance).

This was measured for one sheet: a sheet's own stack, presenting a second
sheet. The shelf's Settings sheet hangs inside the root window's stack and
was not rebuilt in any of these runs, so it is not every sheet inside every
stack. The other sheets attached inside a stack (`AboutView`'s,
`GamePageView`'s Add…) were not measured; they keep their state in
`SettingsPresentation` and `GamePagePresentation`, so a rebuild there would
show as a flicker and not as a loss.

State kept where the presenting flag lives (the turn's rule) is still right:
a fold takes a whole tree down whatever a sheet is attached to. But keeping
the state only hides a second presentation. Look for one with `onAppear` on
the presented view, not by whether its content survived.

## The check

`TouchLayoutEditorForegroundTests` opens the layouts menu, which is the
editor view's own state, leaves the app and returns, and requires the menu
still open, with the moved button, the selection and Undo as they were.
With the sheet back on the `Form` it fails on the menu having closed. On
the closed iPhone Duo simulator `XCUIDevice.shared.press(.home)` left the
app in the foreground with the editor up, so the test opens Safari over it
when Home has not worked.

**Provenance:** issue #759, 2026-12-26.
