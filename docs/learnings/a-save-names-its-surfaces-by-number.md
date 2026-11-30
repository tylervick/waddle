# A save names its floors, ceilings and walls by number, and nothing checks the numbers

A save stores each sector's `floorpic` and `ceilingpic` and each wall's three
textures as numbers: positions in the flat and texture tables of whatever was
loaded when **the level was started** (`kf_file.c`, the sector and side
blocks). Loading reads them back unchecked. The one check on load,
`G_Signature` (`g_game.c`), sums the lengths of the saved map's own lumps, so
for a map the map set supplies it passes under any base.

Issue #585 asked for this to be confirmed by a run before the game page's
change-with-saves confirmation was reworded. The repo carries one IWAD of each
family, so the second IWAD was made from the first: `freedoom1.wad` with 40
flats added at the start of `F1_START`…`F1_END` and 40 entries added after the
first in `TEXTURE1`, which moves every later number by 40 and changes nothing
else. The game was a copy of Freedoom Phase 1 with
`App/UITests/Fixtures/freedoom-e1m1-znod.wad` (its own E1M1) added, played on
an iPhone 18 Pro simulator (iOS 27.0) on 2026-11-30, saved by backgrounding the
app, and resumed with Continue (`-loadgame 254`).

| Step | What came up |
| --- | --- |
| Save on Phase 1, change to the shifted IWAD, Continue | Loads with no question. Every floor, ceiling and wall is another picture. |
| Background again there (the save is written again), change back, Continue | The level is right again. |
| New game on the shifted IWAD, save, change to Phase 1, Continue | The app crashes: `EXC_BAD_ACCESS` in `R_GetColumn` under `R_RenderSegLoop`. |

What follows:

- **Saving again does not bake the wrong pictures in.** The numbers in memory
  are the ones that were loaded, and they are written back as they are. The
  save stays wrong for as long as the game stays on the other tables, and is
  right again the moment it is back on its own, overwritten or not. (The issue
  read the source as saying an overwritten save was lost; it is not.)
- **What a save belongs to is the tables its level was started under**, not the
  ones it was last written under. Progress to a new level after a change, and
  that level's saves belong to the new tables.
- **A number past the end of the smaller table is a crash, not a wrong
  picture.** Nothing bounds the numbers on load, so a save from the larger
  table takes the app down under the smaller one. This was seen in one
  direction with a made IWAD; no commercial IWAD was tried. Freedoom's
  `TEXTURE1` and `TEXTURE2` (801 and 162 entries) are larger than those of the
  IWADs it stands in for (general knowledge of those files, not read here), so a base change from Freedoom to one of them is the
  direction to expect it in.
- A save on a map that came from the old base itself is the other case: its
  signature fails, and a command-line load falls back to the title screen
  (`G_LoadGameErr`). Read from the source, not run.
- The same holds for a file-list change when the file added or removed brings
  texture tables or flats.

`GamePage.saveWarningMessage` is worded from this. If the engine ever checks
the numbers on load, or stores names, the message is the thing to revisit.

Seen on the way: a game page that started a session does not read its saves
again when the session ends, so it still offers Play rather than Continue and
applies a base change without asking. Leaving the page and opening it again
reads them.

**Provenance:** issue #585, 2026-11-30. The probe was a throwaway UI test and
is not in the tree; the steps above are all of it.
