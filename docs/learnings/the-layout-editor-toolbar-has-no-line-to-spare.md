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

## A column of five, or of four, covers the buttons under it

At the two largest accessibility sizes on a closed iPhone Duo or a 360 pt
phone, with a button selected, the old column of three words plus the size
control already ended 11.4 pt above the previous-weapon button. A line at
that size is 61 pt. `testTheChromeNeverCoversAButtonAtItsDefaultPlace`
failed nine ways on a column of five lines, and a column of four with the
arrows sharing a line cannot pass either: three gaps and both paddings would
have to come to 25 pt between them.

The column is therefore still three lines: Cancel, a menu, Done. The menu
(`ellipsis.circle`, "More") holds Undo, Redo and Reset's two choices. Before
adding anything to this toolbar, run that test: the room is gone.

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

`TouchLayoutEditorToolbarTests` measures all three arrangements at every
text size and holds the column to three lines
(`testTheColumnIsThreeLinesAtEveryTextSize`).
`TouchLayoutEditorTests.testUndoAndRedoWorkFromTheMenuAtTheLargestTextSize`
launches at the largest accessibility size and takes every choice from the
menu by its identifier.

**Provenance:** issue #676, 2026-12-13.
