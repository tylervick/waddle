# The keyboard can make a tall iPad sheet wider than it is tall

The feedback sheet (issue 691) lays out side by side when it is wider than
tall, and stacked otherwise, and it decided that from a `GeometryReader`
that avoids the keyboard. On a 13" iPad in portrait the page sheet is
936 × 1312 pt; the keyboard takes 403 pt off its height, which leaves it
wider than tall. So the first tap on the note brought the keyboard up, the
sheet switched to its side-by-side layout, SwiftUI built the note's field
again, and the new field did not have the keyboard. On an iPhone, portrait
stays taller than wide with the keyboard up, so nothing changed there.

In the simulator's log it is two different `SwiftUI.VerticalTextView`
addresses in "Deferring focus update to item", about 160 ms after
"Show keyboard", with "End asserting activeInput modality (... responder:(nil))"
in between. XCUITest reports it as `Failed to synthesize event: Neither
element nor any descendant has keyboard focus` on the `typeText` after a
`tap()` that worked.

## The rule

A SwiftUI layout that picks its shape from its own size sees the size
less the keyboard, and anything focused inside it is built again, without
focus, the moment the keyboard comes up. Take the shape from somewhere the
keyboard does not reach: `FeedbackSheetHostingController` reads its view's
bounds in `viewDidLayoutSubviews` into `FeedbackSheetShape`. A background
`Color.clear.ignoresSafeArea(.keyboard)` read with `onGeometryChange` was
tried first and did not work: it measured 936 × 877 too.

## The check

`FeedbackCaptureSessionTests`' typing tests on `ui-tests.yml`'s iPad leg.
A pull request runs the classes it changes on the phone only (the iPad
re-runs only what the phone skips; `a-changed-ui-test-ran-first-on-main.md`),
so these failed first on `main`, in run 49931881127.

**Provenance:** 2026-12-16, iPad Pro 13-inch (M4) simulator, iOS 27.0,
after #706 merged.
