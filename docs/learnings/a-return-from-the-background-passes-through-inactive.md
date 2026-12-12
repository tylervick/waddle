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
(`add96f75`): a file dropped into Documents behind the app was not adopted
until the next launch, and the store recheck added beside it in #565 for
files removed while the app was suspended never ran either. Nothing failed,
because nothing tested the return: the unit tests called
`storeMayHaveChangedOnDisk()` and `adoptLooseFiles()` themselves.

Two things kept it hidden once the store's folder was watched (#565):

- **The watch covers the same case on a simulator.** A file removed from
  `Documents/WADs/` behind the app raises the folder's event, and the shelf
  updates on return with the foreground recheck dead. An app sent to the
  background by a UI test was still `runningBackground`, not suspended, 30
  seconds later, so a UI test cannot make the case the recheck is for. The
  test that tells the two apart drops a file into `Documents`, which nothing
  watches.
- **`.inactive → .active` is not a return.** Control Centre and the app
  switcher do that with the app on screen. Remember having been in the
  background; do not key on `.inactive`.

The check: `ForegroundReturn` holds the rule and `ForegroundReturnTests` the
sequences; `FilesChangedBehindTheAppTests.testAFileDroppedBehindTheAppIsAdoptedWhenItReturns`
fails with the old guard.

A UI test can also reach the app's container: on the simulator every app's
data container is a folder beside the runner's own (`NSHomeDirectory()`'s
parent), and `.com.apple.mobile_container_manager.metadata.plist` in each
names its bundle id (`MCMMetadataIdentifier`). That is how the same class
deletes and writes files "from outside the app".

**Provenance:** issue #622, 2026-12-12.
