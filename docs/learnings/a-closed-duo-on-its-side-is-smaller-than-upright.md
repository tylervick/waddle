# A closed iPhone Duo on its side lays out smaller than upright

The touch overlay's scale is `min(short / 402, long / 874)` over the window
less its safe area (`TouchOverlayLayout`). A closed iPhone Duo is 466 x 678 pt
with a status column 84 pt wide down one side, in every pose
(`iphone-duo-simulator-traps.md`, `GamePageActionRowTests.duoStatusColumn`).

- Upright the column comes off the short side: `min(382 / 402, 678 / 874)` is
  0.776.
- On its side it comes off the long side: `min(466 / 402, 594 / 874)` is
  0.680.

So the pose a game is most likely played in is the smaller one. A weapon
button is 37 pt upright and 33 pt on its side; in the pixel art's 2 pt cells
its disc is 9 cells in radius upright and 8 on its side.

Issue #745 worked its icon fit rule out at 0.776 only: "the full icon and its
outline fit the disc's bounding square" gave all six controls the full icon
upright, and gave MAP and both weapon buttons the simple one on the Duo's
side. The rule became "the icon fits the bounding square", and
`PixelControlArtTests.testEveryControlHasItsFullIconAtItsDefaultSize` holds
it for both poses.

When a rule about the overlay is checked "on the closed Duo", check
678 x 466 with the column as well as 466 x 678. `LiveDeviceOverlayLayoutTests`
pins 0.776 because a simulator boots upright; that figure is not the Duo's
smallest.
