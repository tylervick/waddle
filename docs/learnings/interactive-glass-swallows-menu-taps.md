# Interactive glass swallows a tap on a context menu shown over it

Seen 2026-12-16 on the iOS 27.0 simulator (iPhone 18 Pro, 24A434), Xcode 27.1,
while turning the shell's buttons into glass capsules (#708).

At the largest accessibility text size, a shelf tile's long-press menu opens
over the welcome card's Add Your Games button. With that button's glass made
`.interactive()`, a tap on the menu's "Details" did nothing: the menu stayed
open, the game page did not open, and neither did the importer under it.
`GamePageTests.testTheMenuRowsAtAnAccessibilitySizeBehaveLikeTheSystemPicker`
failed at "game page never appeared". It failed again and again, so this was
not a flake.

- Dropping `.interactive()` made the same test pass, with nothing else changed.
- Apple's own `.buttonStyle(.glassProminent)` failed the same way, so the
  fault is the platform's interactive glass, not a custom style.
- It matters wherever a menu, sheet edge or popover can sit over a glass
  button, at any text size; AX5 is simply where the test found it.

So `WaddlePrimaryButtonStyle` and `WaddleSecondaryButtonStyle` use plain glass
and draw the press themselves from `isPressed` (`WaddleButtonPress`: grow 4%,
brighten, spring; under Reduce Motion only brighten). The GamePageTests menu
test is the check. Re-test before reaching for `.interactive()` or
`.glassProminent` on a later iOS.
