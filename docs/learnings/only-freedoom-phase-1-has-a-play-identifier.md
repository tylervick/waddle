# Only Freedoom Phase 1's tile is `playFreedoom1`; there is no `playFreedoom2`

`ShelfView.accessibilityID(for:)` gives one tile a special identifier: the
base game named "Freedoom Phase 1" is `playFreedoom1`. Every other tile,
Freedoom Phase 2 included, is `game-<name>`: `game-Freedoom Phase 2`.

`playFreedoom2` reads as if it must exist, and comments have used it
(`LibraryService.installFreedoomForTest` named both). A test that asks for it
fails where it waits for the tile, which is loud. The quiet case is the
negative: `XCTAssertFalse(app.buttons["playFreedoom2"].exists)` passes on
every shelf there is, so it checks nothing. Issue #505's new-install test was
written that way first and passed; the mistake showed only because another
test in the same change waited for the same identifier and timed out.

Two more things the same change met in the Files delete confirmation:

- A SwiftUI alert's button is in the tree twice, one inside the other, with
  the same identifier and label. `alert.buttons["Delete"].tap()` fails with
  "Multiple matching elements found"; take `.firstMatch`.
- A swipe action's button and an alert's button can share a label
  ("Delete"). Address the alert's through the alert, by identifier.

When asserting that something is absent, first see the same query find the
thing on a screen where it is present.

**Provenance:** issue #505, 2026-11-28
(`PlayTabTests.testANewInstallOffersFreedoomUnderTheWelcomeCard`,
`FilesScreenTests.testDeletingFreedoomWithASaveAsksFirstAndTheTileOffersItBack`).
