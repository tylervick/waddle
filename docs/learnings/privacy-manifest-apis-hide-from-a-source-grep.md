# A required-reason API can hide from a source grep, and from `nm`

`App/PrivacyInfo.xcprivacy` went two months without the System boot time
category (issue #564) while the app called two APIs on that list: the touch
overlay's `ProcessInfo.processInfo.systemUptime`, and `mach_absolute_time()`
in SDL's timer inside the statically linked engine. Each hides from one of
the obvious ways of looking:

- A `git grep` of `App/Sources` never sees the engine or any vendored
  library. They are linked into the one app binary, so the app's manifest
  has to cover them too.
- `nm -u` on the binary never sees `systemUptime`. An Objective-C method is
  sent by selector, not linked, so it is only in the `__TEXT,__objc_methname`
  section (`otool -v -s __TEXT __objc_methname`).
- A Swift accessor such as `URLResourceValues.contentModificationDate` is an
  undefined Swift symbol, and reads only after `swift-demangle`.
- A Debug build keeps the app's code in `Waddle.debug.dylib`, not in the
  executable.

`Scripts/check-required-reason-apis.sh` reads all of those from a built
`Waddle.app` and fails when the manifest and the binary disagree in either
direction. CI runs it on the iPhone unit-test leg's build, and
`Scripts/archive.sh` runs it on the Release archive before export.

ZIPFoundation ships its own `PrivacyInfo.xcprivacy` in its resource bundle
(File timestamp, `0A2A.1`). The check reads only the app's manifest: in the
linked image a symbol cannot be traced back to the library that referenced
it, and the app's manifest needs File timestamp for the engine's `stat()`
anyway.
