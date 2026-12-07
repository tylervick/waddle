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

- **Saving again on the loaded level does not bake the wrong pictures in.**
  The numbers in memory are the ones that were loaded, and they are written
  back as they are. Such a save stays wrong for as long as the game stays on
  the other tables, and is right again when it is back on its own (step 2 of
  the table). The issue read the source as saying any overwritten save was
  lost; this one is not.
- **Starting the level again is what changes a save's numbers, and ordinary
  play does it.** What a save belongs to is the tables its level was *set up*
  under (`p_setup.c` resolves names to numbers then), not the ones it was last
  written under. After a change, three things set a level up again and then
  write over the same files, `autosave.dsg` and `suspend.dsg`:
  finishing the level (`G_DoWorldDone` loads the next and autosaves), dying
  and restarting (`G_DoReborn`, "reload the level from scratch"), and New
  Game. From then on the save holds the new numbers, the level looks right,
  and it is changing *back* that breaks it. Step 3 of the table is the New
  Game case and was run: the same `suspend.dsg` that had gone there and back
  safely was rewritten under the other IWAD and then took the app down under
  Phase 1. The other two are read from the source (review of pull request
  #592), not run. So "changing back restores the saves" is true for a while
  and then false, with nothing on screen to say which; the first wording of
  the message promised it and the review caught it.
- A wrong texture can also leave a mark that outlives it: a floor or ceiling
  moved "by shortest texture" (`P_FindShortestTextureAround`) reads the
  texture's height through the saved number, stops somewhere else, and that
  height is saved. From the source (same review), not run.
- **A number past the end of the smaller table was a crash, not a wrong
  picture,** until issue #594. Nothing bounded the numbers on load, so a save
  from the larger table took the app down under the smaller one. This was
  seen in one direction with a made IWAD; no commercial IWAD was tried.
  Freedoom's `TEXTURE1` and `TEXTURE2` (801 and 162 entries) are larger than
  those of the IWADs it stands in for (general knowledge of those files, not
  read here), so a base change from Freedoom to one of them is the direction
  to expect it in. Every loader now keeps the level's own picture for a
  number the loaded game does not have (`R_SavedFlatNum`,
  `R_SavedTextureNum`; `SaveSurfaceNumberTests` is the check), so such a save
  loads with those surfaces as the map draws them and the rest still wrong.
- A save on a map that came from the old base itself is the other case: its
  signature fails, and a command-line load falls back to the title screen
  (`G_LoadGameErr`). Read from the source, not run.
- The same holds for a file-list change when the file added or removed brings
  texture tables or flats. A DeHackEd patch added or removed is a further
  case the message does not name: a save stores each thing's type, sprite and
  state by number too, so it can come back with other monsters or items (from
  the source, same review; no patch was built to show it).

`GamePage.saveWarningMessage` is worded from this. It says what may happen
and promises nothing about undoing it; the advice it gives is the one thing
that is always safe, Duplicate Instead, which makes the change on a copy with
a new id and leaves the original game and its saves folder alone
(`LibraryService.duplicate`). The engine now checks the numbers against the loaded
tables (#594), which turns the crash into wrong or reset pictures; "fail to
load" still covers the signature case above. If it ever stores names, the
message is the thing to revisit.

Seen on the way: a game page that started a session does not read its saves
again when the session ends, so it still offers Play rather than Continue and
applies a base change without asking. Leaving the page and opening it again
reads them. Issue #595.

**Provenance:** issue #585, 2026-11-30. The probe was a throwaway UI test and
is not in the tree; the steps above are all of it.
