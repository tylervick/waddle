# "Critical process xctest crashed in (null)" on a UI test is another session's test process

On 2026-12-27, on a Mac several workers were testing on at once, UI tests
failed with nothing but this, sometimes several times in one test:

```
<unknown>:0: error: -[WaddleUITests.AdjustControlsSessionTests testAStickHeldOnEnteringIsLetGo] : Critical process xctest crashed in (null)
```

The test ran to its end and none of its own assertions failed. The summary
line says `with N failures (0 unexpected)`, and the test is still marked
failed. An unchanged test (`TouchControlsTests
testAutomapDragPansAndPinchZooms`) got the same message in the same run.

## Why

XCTest watches for crash reports while a UI test runs and blames the test
for any it thinks matters. `xctest` is the agent that hosts test bundles
with no host app. Waddle has none: its unit tests are hosted by the app and
its UI tests by `WaddleUITests-Runner`. The reports in
`~/Library/Logs/DiagnosticReports/xctest-*.ips` named a bundle that is not
in this repository, aborting in its `setUp`, in the coalition of a simulator
that was not this session's
(`"coalitionName" : "com.apple.CoreSimulator.SimDevice.<another UDID>"`).
The watch is for the whole Mac, not for one simulator, so a private
simulator does not keep it out.

## What to do

- Read the failure messages in the result bundle
  (`xcresulttool get test-results tests`). If the only one is this, the test
  did not fail: run that test again and report that it was run again.
- To see whose process it was, read the newest `xctest-*.ips` for its
  `coalitionName` and the crashing thread's image. The crash logs XCTest
  attaches to the test are often one line, "CrashReporter did not produce
  detailed crashlog, most likely because of rate limiting".
- It is not a reason to change the test or the app. A crash of `Waddle`
  itself is reported under its own name.
