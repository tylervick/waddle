import XCTest

/// Issue #750, rule 14: the engine must not catch the signals that are a
/// crash.
///
/// iOS writes the crash report MetricKit later hands the app only while a
/// fatal signal keeps its default action. Upstream's `I_Signal()`
/// (`i_exit.c`) installs a handler for `SIGABRT`, `SIGFPE`, `SIGILL` and
/// `SIGSEGV` that runs engine teardown and re-raises; its one caller is the
/// `i_main.c` this build leaves out. Nothing else checked that it stays
/// uncalled. The engine reads each disposition with `sigaction` as a session
/// reaches its game loop (`WoofIOS_DebugSignalDispositions`), and the app
/// shows the line after the session under `WADDLE_DEBUG_SIGNALS`.
final class CrashSignalDispositionTests: XCTestCase {

    @MainActor
    func testAnEngineSessionLeavesTheFatalSignalsAlone() throws {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "8"
        app.launchEnvironment["WADDLE_DEBUG_SIGNALS"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90), "launcher UI never appeared")

        let tile = app.buttons["playFreedoom1"]
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "Freedoom tile missing")
        tile.tap()
        let exitLabel = app.staticTexts["engineExitLabel"]
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90), "the engine never returned to the launcher")
        XCTAssertEqual(exitLabel.label, "Engine exited: 0")

        let dispositions = app.staticTexts["signalDispositionsLabel"]
        XCTAssertTrue(dispositions.waitForExistence(timeout: 5), "the session reported no signal dispositions")
        XCTAssertEqual(dispositions.label,
                       "segv=default bus=default abrt=default ill=default fpe=default trap=default",
                       "something catches a crash signal during an engine session, so iOS may not write the report")
    }
}
