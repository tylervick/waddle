# An overlay window that answers for the window below must not ask the keyboard's

The feedback capture's banner and sheet (issues 690 and 691) each sit in a
window of their own that covers the screen. UIKit asks the topmost
full-screen window's root controller about the status bar, the home
indicator and which way the screen may turn, so `FeedbackOverlayController`
answers each question by asking the controller on top of the highest visible
window that is not its own.

That was fine for the banner, which never takes the keyboard. The sheet does:
it becomes the key window so the note can be typed. The first UI test that
typed into it crashed the app with `EXC_BAD_ACCESS`, "Thread stack size
exceeded due to excessive recursion". The crash report's main thread, over
and over:

```
FeedbackOverlayController.supportedInterfaceOrientations.getter
-[UIViewController __supportedInterfaceOrientations]
-[UIApplicationRotationFollowingController supportedInterfaceOrientations]
-[UIInputWindowController supportedInterfaceOrientations]
-[UITrackingElementWindowController supportedInterfaceOrientations]
FeedbackOverlayController.supportedInterfaceOrientations.getter
```

The keyboard's windows (`UIInputWindowController`, at a far higher level than
anything the app makes) follow the key window's rotation, so they ask the
sheet's controller. The highest visible window that is not the sheet's own
is the keyboard's, so the sheet asked it back.

## The rule

A controller that answers for "the window below" looks only at windows at or
below its own level (`windowLevel <= window.windowLevel`), and skips the
other overlay windows. Anything above it may be following it, and asking
that is a cycle.

## The check

`FeedbackCaptureSessionTests.testSaveAddsARowAndCancelAddsNone` and
`testTheSheetAndItsNoteSurviveATurn` type into the sheet. Without the level
filter in `FeedbackOverlayController.below`, both end in this crash as soon
as the keyboard comes up.

**Provenance:** issue 691, 2026-12-15, iPhone 18 Pro simulator, iOS 27.0.
