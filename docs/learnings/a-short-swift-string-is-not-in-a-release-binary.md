# A Swift string of 15 bytes or fewer is not in a Release binary to be found

Searching a built app for a user-visible string is an obvious way to prove a
feature is not in it, and for a short string it proves nothing. Swift stores a
string of up to 15 UTF-8 bytes inside the `String` value itself, and an
optimised build writes those bytes as instruction operands, so they are never
next to each other in the file.

Measured for issue #689 with Xcode 27.1, one small SwiftUI app compiled for
arm64 iOS and searched for the same literals:

| Literal | Bytes | `-Onone` | `-O` |
|---|---|---|---|
| `Feedback Reports` | 16 | found | found |
| `Feedback Capture` | 16 | found | found |
| `Add to Feedback` | 15 | found | **not found** |

The Debug build finds all three, so a check tried out on a Debug build looks
right. A type's name is not dependable either: in the same `-O` build a small
struct was optimised away, name and all, while its code was still there.

What an optimised, stripped binary cannot hide is what it imports. The
screenshot notification stays in `nm -u`
(`_UIApplicationUserDidTakeScreenshotNotification`) and PencilKit in
`otool -L`.

`Scripts/check-feedback-capture-debug-only.sh` is the check for this feature.
It looks for the strings and the type names and also for those two imports,
and its source half refuses the strings outside `#if DEBUG` whatever their
length.
