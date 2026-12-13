@import XCTest;
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>

// Launches the app with its os_log mirror to standard error turned off
// (issue #669).
//
// xcodebuild launches the app under test with OS_ACTIVITY_DT_MODE set, which
// makes every os_log line a synchronous writev to the app's standard error as
// well. That descriptor is a pty which xcodebuild reads on a utility-priority
// queue, and almost everything written to it is XCTest's own automation
// logging from inside the app, on the main thread: 340 MB in one iPad shard.
// When the runner is short of CPU the reader falls behind, the pty fills, and
// the app's main thread sleeps in writev once per log line, so an
// accessibility query that takes a second takes a minute and the test fails
// on "Timed out while evaluating UI query". See
// docs/learnings/os-log-mirror-blocks-the-app-under-test.md.
//
// With the variable set to NO the app writes none of that to the pty.
// XCTest's lines are not lost: they are logged at the default level and are
// in the simulator's log, which every CI run uploads. A debug-level line (the
// app has one, in WADDrop.swift) was printed by the mirror and may not be
// kept in that log; that is not verified, and the switch below is how to see
// it. What the engine prints still goes to standard output and error as
// before.
//
// It is done by replacing -[XCUIApplication launch], in +load, rather than
// by a line in each test, because the tests launch the app from more than a
// hundred places and one that forgot would fail only on a slow runner. It is
// Objective-C because +load needs no registration: a Swift principal class
// would have to be named in App/project.yml, and a change to that file makes
// a TestFlight build due (Scripts/release-due.sh).
//
// A test that sets OS_ACTIVITY_DT_MODE itself keeps its value. To get the
// mirror back for a whole run, set WADDLE_UITEST_KEEP_OS_LOG_MIRROR=1 in the
// runner's environment:
//
//   TEST_RUNNER_WADDLE_UITEST_KEEP_OS_LOG_MIRROR=1 xcodebuild test ...
//
// The check is App/UITests/TargetAppLogMirrorTests.swift.

static NSString *const WaddleLogMirrorVariable = @"OS_ACTIVITY_DT_MODE";

@interface XCUIApplication (WaddleLogMirror)
@end

@implementation XCUIApplication (WaddleLogMirror)

+ (void)load {
    Method original = class_getInstanceMethod(self, @selector(launch));
    Method replacement = class_getInstanceMethod(self, @selector(waddle_launchWithoutLogMirror));
    if (original == NULL || replacement == NULL) {
        // Fail where it can be read, not as a query timeout on a slow runner.
        [NSException raise:NSInternalInconsistencyException
                    format:@"-[XCUIApplication launch] is not there to replace"];
    }
    method_exchangeImplementations(original, replacement);
}

- (void)waddle_launchWithoutLogMirror {
    const char *keep = getenv("WADDLE_UITEST_KEEP_OS_LOG_MIRROR");
    BOOL keepMirror = keep != NULL && strcmp(keep, "1") == 0;
    if (!keepMirror && self.launchEnvironment[WaddleLogMirrorVariable] == nil) {
        NSMutableDictionary<NSString *, NSString *> *environment = [self.launchEnvironment mutableCopy];
        environment[WaddleLogMirrorVariable] = @"NO";
        self.launchEnvironment = environment;
    }
    // The implementations are exchanged, so this is XCTest's -launch.
    [self waddle_launchWithoutLogMirror];
}

@end
