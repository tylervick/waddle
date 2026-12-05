# XCUITest against SwiftUI alerts and dialogs: three quirks, one file

A `TextField` placed inside a SwiftUI `.alert { }` content closure does not
forward its `.accessibilityIdentifier` to the `UIAlertController` UIKit
actually renders. The field is visible, focused, and holds the right value —
`app.textFields["myID"]` still never matches it, which reads exactly like the
alert never appeared unless you check the value/focus state directly. The fix
is to stop addressing the field by identifier and query the alert itself:
`app.alerts["<alert title>"].textFields.firstMatch`. Setting the identifier on
the `TextField` anyway is harmless — it documents intent even though nothing
resolves it — so leave it in place.

The second quirk lives in the same family: a `.confirmationDialog` button
surfaces **twice** in the accessibility hierarchy (the sparse-match dump shows
one `Button` with the target identifier nested directly inside another with
the same identifier and label), so `app.buttons["myAction"].tap()` fails with
"multiple matching elements found" rather than finding a unique element. Query
through `.firstMatch` instead: `app.buttons.matching(identifier: "myAction").firstMatch.tap()`.

The third: on an iPhone on iOS 27 a `.confirmationDialog` is drawn as a
popover, and its `role: .cancel` button is not drawn at all, identifier or
not. Waiting for it times out, which reads as the dialog not being up. The
cancel there is a tap outside the popover, on the `PopoverDismissRegion`
element, at a point clear of the popover itself:
`app.otherElements["PopoverDismissRegion"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()`.
Try the button first where a test may also run on a device that draws it
(`BackgroundSuspendTests.testAPageThatStartedASessionShowsItsSaveAndAsksBeforeABaseChange`).

**Provenance:** plan 2 Task 5, 2026-09-18; the third, issue #595, 2026-12-04
(iPhone 18 Pro, iOS 27.0).
