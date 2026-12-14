# The layout editor's toolbar has no line to spare, and a menu's `Section` drops identifiers

Found 2026-12-13 adding Undo and Redo to the layout editor's toolbar (issue
#676). The issue asked for five controls in the pill where there were three,
and for the row to give way to a column where it does not fit, as it already
did. Both halves of that were measured wrong the first time.

## A fifth control does not fit the row at the default text size

Measured in a hosting controller at each `DynamicTypeSize`, with the gap
between neighbours at the 18 pt it had for three words:

| text size | row of five | band between MAP and MENU |
|---|---|---|
| large (default) | 281 pt | 272 (iPhone 18 Pro), 266 (closed Duo), 242 (13 mini) |
| extra-extra-extra-large | 340 pt | the same |
| accessibility 5 | 640 pt | 724 on an open Duo, 823 on a 13" iPad |

So an ordinary phone held upright had lost the row at the size nobody
changes. The gap is 12 pt now, which brings the row to 257 pt, and each
button's touch area takes in half the gap on either side so that the arrows
are not 19 pt targets. Above the default size a phone gets two rows: the
three words as they were, over the two arrows.

## A fourth line covers the buttons under it in two places, so the column is three

At the largest accessibility size on a closed iPhone Duo and on a 360 pt
phone, with the previous-weapon button selected, the old column of three
words plus the size control already ended 11.4 pt above that button. A line
at that size is 61 pt. `testTheChromeNeverCoversAButtonAtItsDefaultPlace`
failed nine ways on a column of five lines, at the two largest sizes. A
column of four (the arrows sharing a line) fails in those two places only,
and passes at every other size and window: the reviewer of pull request 684
measured that, after the first version of this file said four lines "cannot
pass" from the arithmetic of one case.

The toolbar picks its arrangement by width alone, so that it is the same
size alone as in the chrome, and so it cannot be four lines where there is
height and three where there is not. What it does instead is keep every
column to three lines and put Undo, Redo and Reset on the middle one:

| arrangement | where |
|---|---|
| Cancel / Undo Redo Reset / Done | an upright phone at accessibility 1 to 3 |
| the same, Reset as a symbol | an upright phone at accessibility 4 and 5 |
| Cancel / a menu / Done, Undo and Redo in the menu | accessibility 5 on a 360 pt phone, and narrower windows |

The arrows and a symbol need 243 pt at the largest size; the bands are 272,
266 and 242 pt. So Undo and Redo are out of sight in one place among the
windows the editor is shown in, and
`testUndoAndRedoAreInTheMenuOnlyWhereTheArrowsDoNotFitTheBand` holds it to
that one. Before adding anything to this toolbar, run that test and the
chrome's: the room is gone.

Two things to take from it. A limit worked out from the tightest case says
nothing about the others, so say which case it was. And when a control has
to give way, shrinking it (a word to a symbol) comes before hiding it.

## A line under the toolbar: it shrinks, then it goes, and the limit is taken under its own width

Issue #677 asked for a line under the toolbar naming the layout on screen
("Upright layout"), which is also a menu. Added as one more line in the
chrome's stack, it failed `testTheChromeNeverCoversAButtonAtItsDefaultPlace`
thirty ways. Three separate things were wrong.

- **The words are wider than the band.** "Upright layout" with the menu's
  mark needs about 375 pt at the largest text size, in a band of 242 to
  272 pt. So the label has three forms and is the first that fits: both
  words and the mark, the name and the mark, the name alone. One line
  always.
- **In four places there is no line to give it.** With a button selected at
  the largest text size: the closed Duo and the 360 pt phone upright with
  the previous-weapon button (the 11 pt case above), and the 360 pt phone
  sideways with either button, where the toolbar and the size control are
  already taller than the window. There the label is left out, after the
  hint. Touching the canvas away from a button brings it back.
  `testTheLabelIsLeftOutOnlyWhereThereIsNoRoomForIt` holds it to those.
- **The limit was being taken under the toolbar's width.** The chrome was
  measured as one box, and sideways from the third accessibility size the
  toolbar is a row 490 to 620 pt wide: it reaches over the weapon buttons,
  so the room "under the chrome" came out at about 190 pt and nothing ever
  fitted. `ViewThatFits` then draws its last choice, which was right while
  the last choice was everything but the hint, and would have dropped the
  label on every phone held sideways at those sizes, where the column under
  the toolbar is 320 pt wide with nothing under it at all.
  `TouchLayoutEditorChromeFit` now measures the toolbar and the column
  apart, and the hint is held to the size control's width so that it does
  not widen the column.

What to take from it: when `ViewThatFits` falls back to its last choice,
nothing says so, and a limit that is too strict looks exactly like a screen
with no room. Print which choice was drawn before believing it.

## A button in a `Section` inside a `Menu` loses its accessibility identifier

The first version of that menu put Reset's choices under
`Section("Reset") { … }`. On the iOS 27.0 simulator XCUITest then saw

```
Button, identifier: 'layoutEditorUndoButton', label: 'Undo', Disabled,
Button, identifier: 'layoutEditorRedoButton', label: 'Redo', Disabled,
Button, label: 'Default Layout',
Button, label: 'As It Was', Disabled,
```

The two outside the section kept their identifiers and the two inside it
had none. The same two buttons in a menu with no section keep theirs, and
so do they after a `Divider()`, which is what the menu uses now.

## The check

`TouchLayoutEditorToolbarTests` measures all five arrangements at every
text size, holds every column to three lines
(`testEveryColumnIsThreeLinesAtEveryTextSize`), and fails a toolbar that
passed over an arrangement the band had room for.
`TouchLayoutEditorTests.testUndoAndRedoWorkAtTheLargestTextSize` launches at
the largest accessibility size and takes every choice by its identifier.

**Provenance:** issue #676, 2026-12-13; review of pull request 684, 2026-12-14; issue #677, 2026-12-14.
