# A phone's turn rebuilds a sheet's content, and a cover over it comes back as a new view

Turning an iPhone with the layout editor open put every button back where
the saved layout had it, and Done then saved that (issue #649). The editor
was still on screen, so it looked as if it had only been laid out again. It
had been presented again.

## What happens

Settings is a sheet, Control Feel is a sheet over it, and the editor is a
`fullScreenCover` over Control Feel. Logged with `onAppear`/`onDisappear` on
each, on the iPhone 18 Pro simulator (iOS 27.0), for one turn to landscape:

```
27.695 Control Feel's form disappears
27.742 the window's size changes to 874 x 402
27.790 Control Feel's form appears
28.525 the editor disappears
28.533 the editor appears
```

- **Control Feel's content is built again**, 50 to 100 ms apart, with no
  animation. Settings under it is not: it never disappears.
- **The cover goes with the old content and is put up over the new**, three
  quarters of a second later. Its `isPresented` binding is never written, so
  nothing the app can see says it happened.
- **The cover's content is a new view with new `@State`.** The editor's
  working copy was `@State`, initialised from the saved layout.
- **Attaching the cover outside Control Feel's `NavigationStack` changes
  nothing.** It was tried; the log was the same.
- **An iPad does none of this.** Turned both ways with the editor open, the
  13" iPad logged two changes of the window's size and nothing else, and the
  test passes there without the fix. On a phone a turn changes the height
  class and a sheet changes form with it; that is the likely cause, and it
  was not taken further than that.

Issue #759 took it further: the sheet was attached inside Settings'
`NavigationStack`, and attached to the stack itself a turn no longer rebuilds
it (`a-sheet-attached-inside-a-navigation-stack-is-rebuilt.md`).

## The rule

State that must outlive a turn does not go in `@State` inside something
presented over a sheet. It goes where the flag that presents it lives, which
is `SettingsPresentation` here (`TouchLayoutEditorDraft`), the same place
`PanelPresentation.swift` already keeps what a fold would otherwise reset.
Loading the saved value is then the player's act of opening
(`openLayoutEditor`), not something the view does when it is built.

## What keeping the state exposed

The first run with the fix crashed on the turn. The selection now survived
too, so the new editor was presented with a button selected and built its
size `Slider` on the first layout pass, when the `GeometryReader` over it
still reports no size. A layout with no room has a size range of one value,
and `Slider(value:in:step:)` traps on a range narrower than its step
(`Normalizing.init(min:max:stride:)` in the crash report). Before, a new
editor never had a selection, so the slider was never built that early.
`TouchLayoutEditorCard.sliderRange` left the slider out until
there was a range. (The card and that slider went in issue #746. The handle
that resizes now is no `Slider`; in a window with no size it is hidden and
steps nothing, which `testTheHandleDoesNothingInAWindowWithNoSize` holds.)

Expect the same of anything else that was only ever built after the first
layout: once its state is kept, it is built with that state at once.

## The check

`TouchLayoutEditorTests.testUnsavedChangesSurviveTurningTheDevice` moves and
resizes FIRE, turns the phone there and back, and compares. With the working
copy back in `@State` it fails on the place, the size and the selection on
the phone. `TouchLayoutEditorDraftTests` holds the rules the draft keeps and
the slider's empty range.

**Provenance:** issue #649, 2026-12-12.
