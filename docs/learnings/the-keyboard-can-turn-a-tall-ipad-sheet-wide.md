# The keyboard can make a tall iPad sheet wider than it is tall

The feedback sheet (issue 691) lays out side by side when it is wider than
tall, and stacked otherwise, and it decided that from a `GeometryReader`
that avoids the keyboard. On a 13" iPad in portrait the content under the
sheet's bar is 936 × 1248 pt; the keyboard comes in as a 371 pt bottom
inset and leaves 936 × 877, which is wider than tall. So the first tap on the note brought the keyboard up, the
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
focus, the moment the keyboard comes up. Inside a `NavigationStack` the
keyboard reaches the content as an ordinary bottom inset, not as the
`.keyboard` region: a background `Color.clear.ignoresSafeArea(.keyboard)`
read with `onGeometryChange` was tried first and measured 936 × 877 too.

What was measured on the 13" iPad, portrait, iOS 27.0:

| | `GeometryReader` size | its `safeAreaInsets` | hosting view bounds | hosting view `safeAreaInsets` |
|---|---|---|---|---|
| keyboard down | 936 × 1248 | top 64 | 936 × 1312 | 0 |
| keyboard up | 936 × 877 | top 64, bottom 371 | 936 × 1312 | 0 |

So the hosting view's safe area never holds the keyboard, and the
content's bottom inset beyond it is the keyboard's. `FeedbackSheetShape`
adds that back to the content's height and keeps the old test otherwise.
Do not use the hosting view's bounds instead: they include the 64 pt bar,
so a sheet within a bar's height of square changes layout.

## The check

`FeedbackCaptureSessionTests`' typing tests on `ui-tests.yml`'s iPad leg.
A pull request runs the classes it changes on the phone only (the iPad
re-runs only what the phone skips; `a-changed-ui-test-ran-first-on-main.md`),
so these failed first on `main`, in run 49931881127.

**Provenance:** 2026-12-16, iPad Pro 13-inch (M4) simulator, iOS 27.0,
after #706 merged.
