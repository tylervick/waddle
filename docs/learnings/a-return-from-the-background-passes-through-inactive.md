# A return from the background passes through `.inactive`

`scenePhase` does not go from `.background` to `.active`. Leaving is
`active → inactive → background`, and coming back is
`background → inactive → active`: two changes each way, with `.inactive`
between them. The app's breadcrumb log (`BreadcrumbLog`, `scene: a -> b`)
shows it on every home-button press and return (iPhone 18 Pro simulator,
iOS 27.0, 2026-12-12).

`WaddleApp` ran its return-from-the-background work under

```swift
guard oldPhase == .background, newPhase == .active else { return }
```

which no change of phase ever satisfied. The guard was there from 2026-07-28
(`add96f75`), in front of an adoption pass for files dropped into Documents
behind the app, and the store recheck added beside it in #565 for files
removed while the app was suspended never ran either. Nothing failed, because
nothing tested the return: the unit tests called `storeMayHaveChangedOnDisk()`
and `adoptLooseFiles()` themselves.

Two things kept it hidden once the store's folder was watched (#565):

- **The watch covers the same case on a simulator.** A file removed from
  `Documents/WADs/` behind the app raises the folder's event, and the shelf
  updates on return with the foreground recheck dead. An app sent to the
  background by a UI test was still `runningBackground`, not suspended, 30
  seconds later, so a UI test cannot make the case the recheck is for. The
  test that tells the two apart removes a file from a folder nothing
  watches: a SoundFont, with the Files screen up.
- **`.inactive → .active` is not a return.** Control Centre and the app
  switcher do that with the app on screen. Remember having been in the
  background; do not key on `.inactive`.

**Fixing a dead guard switches on whatever was behind it.** The adoption pass
had never run on a return, so nobody had asked what it does to a file the
Files app is still copying in. It has no test of "complete": a partial `.wad`
or `.zip` is rejected and moved to Import Failed under the writer, and a
partial `.sf2` passes the 12-byte header check, is stored truncated, and the
original deleted (review of #660). A launch rarely coincides with a copy; a
return is what a player does while one runs. So #660 took the adoption call
out and kept the recheck, which only re-reads, and adoption on return is
issue #661. Before making dead code live, read it as new code.

The check: `ForegroundReturn` holds the rule and `ForegroundReturnTests` the
sequences;
`FilesChangedBehindTheAppTests.testASoundFontDeletedBehindTheAppLeavesFilesWhenItReturns`
fails with the old guard.

A UI test can also reach the app's container: on the simulator every app's
data container is a folder beside the runner's own (`NSHomeDirectory()`'s
parent), and `.com.apple.mobile_container_manager.metadata.plist` in each
names its bundle id (`MCMMetadataIdentifier`). That is how the same class
deletes and writes files "from outside the app".

**Provenance:** issue #622, 2026-12-12.
