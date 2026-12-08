# A stand-in Doom IWAD without `E3M1` is the shareware episode

The engine tells the shareware episode by the file's name first (`iwads[]` in
`d_iwad.c`: `doom1.wad` is shareware whatever it holds, `doomu.wad` and
`freedoom1.wad` are retail), and for any other name by content: a Doom IWAD
with `E1M1` and neither `E3M1` nor `E4M1` (`CheckIWAD` in `d_main.c`). It
ends a session that loads any other file with one, so the app never makes one
a map set's base (`LibraryService.isSharewareEpisode`, issues #575 and #581).

A unit test's stand-in built as `makeWAD(magic: "IWAD", lumps: ["E1M1",
"THINGS"])` is therefore the shareware episode to both. That is what the
fixture's Freedoom Phase 1 was by content until #581 (its name spares it, a
copy the store renames is not spared), and a test's own `mygame.wad` still is.

- A stand-in for a registered Doom, or for Freedoom Phase 1, needs `E3M1` in
  its lumps. `FreedoomFixture` has it; a test's own IWAD must add it when a
  map set is meant to pair with it.
- A stand-in that is not a WAD at all (`Data(repeating: 0xAB, count: 16)`)
  cannot be read, and the callers rule on that differently: the switch off
  Freedoom and the one-time pass treat it as refusing (`isNoBaseToMoveTo`),
  import's first pairing does not (`pairBase`, and `pairWaitingMapSets` with it), since a base whose file is
  missing must still pair when it is the family's only one.
- Adding the lump made the fixture's Phase 1 sixteen bytes larger than its
  Phase 2. `BundledFreedoomCopyTests.testWithoutRoomNothingIsWrittenAndTheNextLaunchCopies`
  had sized "no room" from Phase 1 alone, which was right only while the two
  were the same size; it failed with Phase 2 copied. A threshold taken from
  one fixture file is a guess about the others.

**Provenance:** issue #581, 2026-11-29.
