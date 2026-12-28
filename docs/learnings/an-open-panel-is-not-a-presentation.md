# An open panel is not a presentation

Written 2026-12-24 from the review of pull request 756 (issue #750).

The crash sheet goes up only over a clear shelf, and "is anything over the
shelf" was asked of UIKit: does any window's root have a
`presentedViewController`. On an iPhone that covers Settings, because
Settings is a sheet there. On a regular-width window (an iPad) Settings and
a game's page open in the inspector's column, and on a half-open iPhone Duo
in the lower half. Neither is a presentation, so UIKit reported nothing and
the crash sheet came up beside an open Settings.

- **Anything that asks "is the shelf clear" must also ask
  `ShelfPanelModel.panel != nil`.** That is nil for the resting page the
  lower half shows with nothing open, which is not something the player
  opened. `CrashReportOffer.ShelfState.panelIsOpen` carries it.
- **A UI test that opens Settings is three different tests by device.** The
  pull request's UI check runs on an iPhone only; the iPad and Duo legs run
  on `main`. `CrashReportTests.testTheSheetWaitsWhileAnotherSheetIsUp`
  passed on the iPhone and failed 2 of 2 on an iPad. Run a new UI class that
  touches Settings or a game's page on an iPad simulator before the pull
  request, and pose the lower half with `WADDLE_TEST_HALF_OPEN=1`, which
  works on any device (`testTheSheetWaitsWhileSettingsIsTheLowerHalf`).
- On a Duo simulator a half-open shelf's bar moves the gear into More
  (issue #541), so `touchSchemeMenu` is not in the bar there.
