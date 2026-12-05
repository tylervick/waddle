# A saved surface number just past the tables fails by heap luck; test with one far past

Measured on 2026-11-30 fixing issue #594 (a save's flat and texture numbers
were read back unchecked, and after a base change one can lie past the end of
the loaded game's tables). The check is `SaveSurfaceNumberTests`; this file
says why it writes 30000 rather than loading a real save from another IWAD.

## What a real cross-base save did

The stand-in IWAD from the issue (Freedoom Phase 1 with 40 flats and 40
`TEXTURE1` entries added, so every later number moves up by 40) was handed to
the app as Freedoom through `WADDLE_TEST_FREEDOOM_DIR`, E1M1 was played and
saved by backgrounding, and that save was resumed under the real Freedoom
Phase 1 through `WADDLE_TEST_SUSPEND_SAVE` and Continue. The save held 44
flat numbers at or past the real game's 246 flat lumps (up to 269) and 94
wall texture numbers at or past its 963 textures (up to 974). With the guards removed:

- **Flats, on a clean install:** the session ended at once in `I_Error`,
  alert text `3442 >= numlumps`. `flattranslation[]` read past its end gave a
  number that `W_CacheLumpNum` refused. An engine error, not a crash.
- **Walls, with the flats guarded:** nothing. The session loaded, drew E1M1
  for twelve seconds and exited 0. A number eleven past the end of
  `texturewidth[]` reads whatever the heap put next to it, and in that run
  what it read was survivable. The issue's `EXC_BAD_ACCESS` in `R_GetColumn`
  is the same read on a day the neighbour was not.

So the issue's crash is real and its steps are right, but they do not crash
every time, and "it loaded" on one run says nothing.

## What the test does instead

It writes 30000 over every wall texture, or every flat, in a good save, so
the read lands far from the tables and nearly always fails. Nearly, not
always. With the guards removed (2026-11-30 and again 2026-12-04):

- **Walls, current format:** crashed every run, with the issue's own stack
  (`R_GetColumn` from `R_RenderSegLoop + 1460`).
- **Walls, Waddle 1.3 format:** crashed in two runs of three on 2026-12-04;
  the third loaded and played on. The renderer reads
  `texturetranslation[30000]` before `R_GetColumn`, and when the heap there
  holds a small number it draws that texture instead.
- **Flats:** the current format ended in `I_Error` (`6572 >= numlumps`) on
  2026-12-04 and crashed in `V_CacheFlatNum` from `do_draw_plane` on
  2026-11-30; the 1.3 format crashed. The test fails on both, because it asserts
  the outcome rather than the absence of a crash.

Every number is overwritten rather than one, because a wall the player is not
looking at is never drawn. A test that passes with a guard removed has not
proved the guard is unneeded: re-run it before concluding anything.

So the test no longer leans on the crash. `surfaceProbe`
(`WoofIOS_DebugSurfaceState`) counts the floors and ceilings that are not a
drawable flat and the walls past the texture table, and every case asserts
both are 0 after the load, which fails whether or not that run survived.

## In range is not enough for a flat

`numflats` counts every lump between `F_START` and `F_END`, the inner
markers `F1_START` ... `F3_END` among them: Freedoom Phase 1's flats 0 and
241 to 245 are zero-length lumps. A saved number landing on one passed a
range check, and `R_DrawSpan` crashed on the NULL `V_CacheFlatNum` gave it
(found by the review of pull request #601, 2026-12-04). Upstream's `[crispy]`
guard in p_saveg.c checks the lump length for this reason; `R_FlatIsDrawable`
is the shared check. A flat's number can also be `NO_TEXTURE` (-1), a flat
the level names and the WADs lack, which is legitimate and kept.

## Rules

- An out-of-bounds *read* in the engine is as heap-dependent as the write in
  [an-engine-heap-overflow-surfaces-at-a-later-free.md](an-engine-heap-overflow-surfaces-at-a-later-free.md).
  Prove a guard against an index far out of range, not one a real file
  happens to produce.
- The same bad save can end in `I_Error` or in a crash depending on which
  table is read first. Assert on the outcome the player should get (in the
  level, `Engine exited: 0`, no alert), not on the absence of one failure.
- A save is tied to its map by `G_Signature` only, a sum of the map's own
  lump lengths. Any number in it that indexes something outside the map
  (flats, textures) must be checked against the loaded game on load;
  `R_SavedFlatNum` and `R_SavedTextureNum` (r_data.c) are where.

## Never judge a flat through the lump cache

`lumpcache[]` holds two different things for a PNG flat: the raw lump when
`W_CacheLumpNum` filled it, and the decoded 64x64 pixels once
`V_CacheFlatNum` has run (it records their size in `lumpinfo[].fmt_size`).
The first version of `R_FlatIsDrawable` looked for the PNG signature through
`W_CacheLumpNum`. After `R_PrecacheLevel` every PNG flat in the level was
judged undrawable (`badpic=364` on E1M1, found by the review of pull request
#604, 2026-12-04), so a normal save lost its in-play flat changes; and where
the cache was empty it filled it with raw PNG bytes, which the next
`V_CacheFlatNum` returns undecoded. Read a lump's bytes for a check with
`W_ReadLumpSize` into your own buffer, and read the *whole* lump: a lump in a
pk3 cannot be read in part (miniz refuses a buffer smaller than the entry, and
`W_ZIP_Read` turns that into `I_Error`). `testAnUnmodifiedSaveLoadsUnchangedWhenTheFlatsArePNGs`
is the check.

