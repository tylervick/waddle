# A UI test can hand the app a file by its path in the runner's bundle

On the simulator, the app under test can read files inside the UI-test
runner's own bundle. Pass the path in a launch environment variable and the
app opens it like any other path. The data container and the runner bundle
are both plain host directories under
`~/Library/Developer/CoreSimulator/Devices/<udid>/data/`, and the simulator
does not sandbox reads between them. Measured on the iOS 27.0 runtime
(Xcode 27.1) for issue #504: the app copied `freedoom1.wad` and
`freedoom2.wad` (28 MB each) from
`WaddleUITests-Runner.app/PlugIns/WaddleUITests.xctest/` into its own
`Documents/WADs`. This does not work on a device, where the runner is a
separate container.

This is how `XCUIApplication.provideFreedoom()` works
(`App/UITests/XCTestCase+UIHelpers.swift`). It sets `WADDLE_TEST_FREEDOOM_DIR`,
and `LibraryService.installFreedoomForTest(from:)` imports the files. Use the
same pattern for any large fixture. The launch environment is the wrong place
for one, and `Scripts/provision-test-wads.sh`'s `simctl get_app_container`
route needs the host, so a test cannot do it for itself.

Since issue #505 the app bundles no Freedoom, so the seam is the only way a
UI test gets it. Five things about it that are easy to trip on:

- **A launch without it has no Freedoom of its own.** With
  `WADDLE_RESET_STORE` that is a new install: the welcome card over the Get
  Freedoom tile, and no `playFreedoom1`
  (`PlayTabTests.testANewInstallOffersFreedoomUnderTheWelcomeCard`). Without
  the reset, whatever an earlier launch imported is still there. Set the seam
  on every `XCUIApplication` in a test that plays Freedoom after a reset,
  including relaunches and cleanup launches. No UI test taps Get: that would
  download 24 MB from GitHub.
- **It resets the store, because the store outlives the class.** The app's
  Documents and SwiftData store persist on the simulator from one test class
  to the next, and `installFreedoomForTest` keeps an existing Freedoom row, so
  its saves survive too. `LegacySaveLoadTests` left `suspend.dsg` on Freedoom
  Phase 1; the next launch without `WADDLE_RESET_STORE` showed that game as
  the Continue hero, the grid dropped its `playFreedoom1` tile, and every
  class that taps it failed, but only when nothing that reset ran in between
  (issue #602: 28 failures on `main` after `SaveSurfaceNumberTests` landed
  next to them in class order). So `provideFreedoom()` sets
  `WADDLE_RESET_STORE` itself; pass `keepingStore: true` only on a relaunch
  that reads back what an earlier launch in the same test stored, or on a
  launch that needs WADs provisioned by hand or by a script. Adoption deletes
  the loose original, so a reset would leave such a WAD for one run only:
  `DemoLoopReplayTests`, `GlobalsDiffProbeTests`, `RealWADTests`, the whole
  `DuoLayoutSweepTests` and, since #505 put it on the seam,
  `ScreenshotCaptureTests` (its map sets come from `capture-screenshots.sh`'s
  warm-up, and `testB` needs `testA`'s game as the last played) keep the
  store.
- **Freedoom alone is factory state.** `LibraryService.isFactoryState()`
  holds while the library has nothing but the Freedoom the app offers (by
  content, however it arrived), no other game and no save. So a reset launch
  with the seam draws the welcome card over the Freedoom tiles, as a player
  who has just tapped Get sees it, and every reset test that taps a first-row
  tile does so under the card. (Between #504 and #505 imported Freedoom ended
  factory state and none of them did.)
  `EngineSmokeTests.testFirstRowTileStartsASessionUnderTheWelcomeCard` is the
  test that requires the card to be there.
- **Two more seams reach the states a UI test otherwise cannot.**
  `WADDLE_TEST_NETWORK=offline` fails every download request as a device
  with no connection does (`OfflineURLProtocol`), so a test can tap Get for
  real and touch no network
  (`PlayTabTests.testGetFreedoomOfflineSaysSoAndCanBeTriedAgain`). No test
  taps Get online. `WADDLE_TEST_FREEDOOM_FILES_MISSING=1`, with the Freedoom
  seam, removes the stored files and keeps the rows, games and saves: the
  library of a player who updated from a build that bundled Freedoom
  (`testAFreedoomGameWithoutItsFileOffersTheDownloadOnEveryLaunchRoute`).
- **The files are in the UI-test runner only.** The unit-test bundle is
  embedded in `Waddle.app`, so a WAD among its resources would be in the app:
  `BundleInfoTests.testTheAppBundleCarriesNoGameData` fails on it. A unit test
  that needs the real bytes reads them from the checkout by path
  (`FreedoomFixture.shippedRelease`).
