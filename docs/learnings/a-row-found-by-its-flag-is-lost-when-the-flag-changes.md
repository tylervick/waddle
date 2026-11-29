# A row the seeder finds by its flag is lost to it once the flag changes

`LibraryService.seedBundledContentIfNeeded` finds a Freedoom row again on
each launch by **filename and `isBundled == true`**, and inserts a new
bundled row when it finds none while the bundle carries the file. Issue
#562 turns those rows into imported rows (the bytes copied into the store,
`isBundled = false`), so the very next launch's lookup misses them, and the
seeder would add a second bundled row beside each copy: two Freedoom Phase 1
tiles, one of them with no saves. #507's review saw the same shape from the
other side; the test seam `installFreedoomForTest` already had to collapse
such duplicates.

Two things follow for any change that moves a row out of the set a seeder
looks it up in:

1. The seeder has to be told the row still exists. #562 keeps a record of the
   rows it copied (`LibraryService.providedFreedoomKey`, row id to the
   bundled file), written *before* the row is saved, and the seeder skips an
   entry whose copied row is still in the store.
2. Key that guard on the rows, not on the record alone. A record in
   `UserDefaults` outlives a store it no longer describes: the unit-test host
   runs the real app, whose record names its own rows, and every test's
   in-memory store reads the same standard defaults. A guard on "this entry
   was ever copied" stopped those stores being seeded at all: tried on
   2026-11-28, it failed 25 tests across `LibraryServiceTests` and
   `GameServiceTests`, none of them about the copy.

The same fix keeps everything else that read `isBundled` to mean "the app's,
not the player's" (factory state, delete, the Files label, pairing, usage
buckets) on `LibraryService.cameWithTheApp`, so the copy changes nothing the
player sees. `BundledFreedoomCopyTests` is the check:
`testASecondLaunchChangesNothingAndAddsNoRow` fails without the guard, and
`testARecordNamingNoRowHereDoesNotStopSeeding` fails with a guard on the
record alone.
