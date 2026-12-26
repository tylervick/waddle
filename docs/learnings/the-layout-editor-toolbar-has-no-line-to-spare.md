# The band the layout editor's toolbar stands in does not grow with the text, so its words must not either

Found 2026-12-13 and 2026-12-14 over three designs of the layout editor's
chrome (issues #676, #677 and #678).

## The room

The toolbar stands between MAP and MENU. What is left between them, less
8 pt on each side, is 243 pt on a 360 pt phone and 253 pt on an iPhone 13
mini held upright, and the two buttons do not move when the player's text
grows. A row of Cancel, two arrows, Reset and Done was 257 pt at the default
text size and 640 pt at the largest.

Making that fit took five arrangements of the same five controls chosen by
width, each held to three lines because a fourth covered the buttons under
it in two windows, and then a label under it with three forms of its own.
Every one of them passed its tests and the whole was still what the owner
called clunky. If a piece of chrome needs a table of arrangements, the
thing to change is what is in it.

## What it is now

Four symbols and "Done" in one row, whose text stops growing at
`TouchLayoutEditorToolbar.largestText` and is shown large on a long press
past that (`accessibilityShowsLargeContentViewer`), as the system's own bars
do. It is 242 pt at its largest. `TouchLayoutEditorToolbarTests` holds it to
one row inside the band in every window at every text size. One more symbol
does not fit: something has to come out first, or go in the layouts menu.

What had to grow with the text was on the card beside the control, which had
the screen to stand in and was placed by what it measured. The card is a chip
since issue #746 (`TouchLayoutEditorChip`, placed by
`TouchLayoutEditorChipSpot`): one capsule with one number in it, which grows
with the text up to `TouchLayoutEditorChip.largestText` and no further,
because the capsule is one line tall as the pill is.

## Two traps on the way

- **`ViewThatFits` says nothing when it falls back to its last choice**, and
  a limit that is too strict looks exactly like a screen with no room. A
  limit taken under the wrong width once had every phone held sideways at
  the last choice, unnoticed because the last choice was also right. Print
  which was drawn before believing it.
- **A button in a `Section` inside a `Menu` loses its accessibility
  identifier** on the iOS 27.0 simulator: XCUITest saw the label and no
  identifier for the two buttons inside the section, and both for the two
  outside it. A `Divider()` in place of the section keeps them.

**Provenance:** issues #676, #677 and #678, 2026-12-13 and 2026-12-14; reviews of pull requests 684 and 685.
