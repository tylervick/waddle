# iOS 27.2 insets a form row's content 20 pt, not 16, and a tap aimed by the card misses

Issue #730, measured 2026-12-20 on iPhone 18 Pro simulators (Xcode 27.1; iOS
27.0 build 24A434 and iOS 27.2 build 24B114), the game page's Touch layout
row in its 370 pt card (x 16 to 386).

| | iOS 27.0 | iOS 27.2 |
|---|---|---|
| The system's menu `Picker` row, default text size (its frame) | x 32 to 370 | x 36 to 366 |
| The hand-built `MenuPickerRow`'s label, accessibility XXXL | x 32 to 370 | x 36 to 366 |
| The element carrying `schemePicker` at XXXL | x 16 to 386 (the card) | x 16 to 386 (the card) |
| A tap 17 pt inside the card's trailing edge (x 369) | opens the menu | opens nothing |
| A tap 25 pt inside it (x 361) | opens the menu | opens the menu |
| A tap 10 pt inside it (x 376) | opens nothing | opens nothing |

Both rows, the system's and ours, answered every one of those taps alike on
each runtime. So the app did not change: the system moved a row's content in
by 4 pt a side, and the row that takes a touch is that content, on both.

`testTheMenuRowsAtAnAccessibilitySizeBehaveLikeTheSystemPicker` tapped at
0.95 of the `schemePicker` element's width. At the accessibility sizes that
element is the whole card, so the tap was 18.5 pt from the card's edge: 2.5 pt
inside the content on 27.0, 1.5 pt outside it on 27.2. It failed on the
iPhone and the iPad there with "a touch on the row's empty end did not open
the menu".

Two things to carry away:

- **The element with the identifier is not the touch target.** A `Menu` in a
  `Form` row given `accessibilityIdentifier` reports the cell's frame; the
  button inside it (`row.buttons.firstMatch`) is the menu's label and is what
  a touch has to land on. The system's `Picker` at the default size reports
  the content's frame directly. Aim a coordinate tap by the inner button, and
  a width check on the outer element only measures the card.
- **Do not place a tap by a fraction of a card and expect a margin.** The
  inset is the system's and moved in a point release. The test now holds the
  hand-built row's control to the system row's own left and right edges, read
  at the default size in the same run, and taps 4 pt inside the control's
  trailing edge.
