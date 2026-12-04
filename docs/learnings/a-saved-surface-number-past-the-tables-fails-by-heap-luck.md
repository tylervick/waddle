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

It writes 30000 over every wall texture, or every flat, in a good save. That
is far enough past every table that the read is never survivable: with the
wall guard removed both wall cases crashed with the issue's own stack
(`R_GetColumn + 28` from `R_RenderSegLoop + 1460`), and with the flat guard
removed both flat cases crashed in `V_CacheFlatNum` from `do_draw_plane`,
each on the first try. Every number is
overwritten rather than one, because a wall the player is not looking at is
never drawn.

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
