import XCTest

/// The launch default in `TargetAppLogMirror.m` (issue #669): the app
/// under test is launched with its `os_log` mirror to standard error off.
///
/// These read the environment the launch was given, from the runner. They
/// fail when run with `WADDLE_UITEST_KEEP_OS_LOG_MIRROR=1`, which is the
/// switch that leaves the mirror on.
///
/// Their limit: this is the runner's own copy of the environment, so they
/// show the hook ran and set the variable, not that the app's mirror is off.
/// If a later Xcode stops honouring `NO` or renames the variable they stay
/// green. The sign then is the size of the app's
/// `StandardOutputAndStandardError` file in a result bundle; see
/// docs/learnings/os-log-mirror-blocks-the-app-under-test.md.
final class TargetAppLogMirrorTests: XCTestCase {
    private let variable = "OS_ACTIVITY_DT_MODE"

    @MainActor
    func testALaunchTurnsTheAppsLogMirrorOff() {
        let app = XCUIApplication()
        XCTAssertNil(app.launchEnvironment[variable],
                     "the default is applied at launch, not before")
        app.launch()
        XCTAssertEqual(app.launchEnvironment[variable], "NO",
                       "the app was launched with os_log mirrored to its standard error; " +
                       "is TargetAppLogMirror.m still compiled into the bundle?")
        app.terminate()
    }

    @MainActor
    func testALaunchKeepsAValueTheTestSet() {
        let app = XCUIApplication()
        app.launchEnvironment[variable] = "YES"
        app.launch()
        XCTAssertEqual(app.launchEnvironment[variable], "YES")
        app.terminate()
    }
}
