# A view that draws from the file system keeps its first answer

A SwiftUI body is re-run when its inputs change or when something it read
through Observation changes. Whether a file exists is neither. A view that
asks the disk inside its body gets an answer once and keeps it.

Issue #505's second review found it on the shelf: a Freedoom tile drew a
"Needs download · 24.1 MB" badge from `LibraryService.needsFreedoomDownload`,
which ends in `FileManager.fileExists`. After the download landed the shelf
refreshed its own state, and rebuilt the tile with the same `game` and
`library`, so SwiftUI saw nothing new and did not run the tile's body. The
badge stayed through a whole session, while the button's accessibility label,
computed in the shelf's body, was right. `TitleArtView` had the same shape:
`.task(id: game.id)` read the art once per game, so a game whose file arrived
later kept its blank tile.

Refreshing the parent does not fix it, and neither does posting a
notification the parent listens to: the child is not re-evaluated unless one
of *its* inputs or observed values moves.

What does: hand the child what it draws as inputs, from a parent that
reloads them when the files change. `ShelfView.refresh()` (run on
`.libraryDidChange`) sets, together with its games, which of them need the
download and the library's `filesRevision`; `PlayableTileView` takes
`needsDownload` and `filesRevision`, and `TitleArtView`'s `.task` has the
revision in its id, so the art is read again. `LibraryService.filesChanged()`
moves the revision wherever a file is stored, repointed or deleted, and a
watch on the store's folder (`startWatchingStore`) does it, and posts
`.libraryDidChange`, for changes made outside the app.

**Not an Observation dependency inside the child.** The first fix made the
revision `@Observable` and read it in `fileStatus`, so every body that asked
about a file re-ran by itself. It worked, and it crashed: deleting a game's
file in Files moved the revision, SwiftUI re-ran the shelf's tile for that
game before the shelf had dropped it from its list, and the tile's body read
a property of a deleted SwiftData model, which traps
(`Game.fileIDs.getter` under `ForEachChild.updateValue`). A `ForEach` child
is updated one last time with whatever its own dependencies invalidate, and
a model object that has been deleted cannot be read at all. Inputs set in
the same state change that replaces the list cannot outlive their row.
`FilesScreenTests.testDeletingFreedoomWithASaveAsksFirstAndTheTileOffersItBack`
caught it. (`Game.isGone`, issue #574, is the question to ask before reading a
game a view may still be holding; it does not make an Observation
dependency on such a view a good idea.)

Two things that hid it:

- **The accessibility label was right.** A UI test that reads a button's
  label is reading its parent's body. Assert the thing drawn: the badge has
  its own identifier (`needsDownloadBadge`).
- **The test ran offline.** The files never arrived, so "after they arrive"
  was never on screen. `WADDLE_TEST_FREEDOOM_FILES_RETURN_AFTER` puts them
  back while the shelf is up, with no network.

The checks: `PlayTabTests.testTheNeedsDownloadBadgeGoesWhenTheFilesArrive`
watches the badge go;
`UnbundledFreedoomTests.testTheFilesRevisionMovesWhenAFileArrivesOrGoes` and
`testAFileRemovedOutsideTheAppIsNoticedWhileItRuns` hold the revision and
the notification to it.

**Provenance:** issue #505, pull request #565, 2026-11-29.
