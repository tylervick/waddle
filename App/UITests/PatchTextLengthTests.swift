import XCTest

/// Issue #741: `DEH_TextStart` (`Engine/woof/src/deh_text.c`) trusted the two
/// lengths on a DeHackEd `Text` line. `Text -1 4` allocated `malloc(0)` and
/// wrote the terminator one byte before it; `Text -5 4` asked `malloc` for
/// `(size_t)-4`, got `NULL`, and wrote through it. A patch file the player
/// imports, or a `DEHACKED` lump in any PWAD, reaches that parser. Upstream
/// fixed it as a crash in `2e06c7fa` (fabiangreffrath/woof#3126), which Waddle
/// carries as a backport until the Woof pin contains it
/// (`Engine/WOOF_UPSTREAM.md`).
///
/// Each case loads a patch with `-deh` through `WADDLE_TEST_DEH_TEXT` and
/// plays one session of Freedoom Phase 1 to the title screen. What it checks
/// does not rest on heap layout: the engine must refuse the line with a
/// warning (`dehwarn`, counted in `DEH_PrintMessage`) and read on from the
/// very next line, so the `Misc` section that follows still applies
/// (`inithealth`, the value it sets).
///
/// Without the length check the `Text -1 4` case fails on that, every time:
/// the parser takes the four characters after the line as the replacement
/// text, which are the blank line and `Mis`, so the `Misc` section is never
/// seen and `inithealth` stays 100. The `Text -5 4` case then crashes
/// the app on the write through `NULL`.
final class PatchTextLengthTests: XCTestCase {

    private let autoquitSeconds = 8.0

    private static let header = """
        Patch File for DeHackEd v3.0
        Doom version = 21
        Patch format = 6


        """

    /// What must still apply after the refused lines.
    private static let miscSection = """
        Misc 0
        Initial Health = 150

        """

    /// The line the issue names: a negative "from" length.
    @MainActor
    func testANegativeFromLengthIsRefusedAndTheRestOfThePatchApplies() throws {
        try playPatch(Self.header + "Text -1 4\n\n" + Self.miscSection, refusedLines: 1, name: "from-1")
    }

    /// A "from" length whose allocation fails outright, and a negative "to"
    /// length after a "from" text that is read first.
    @MainActor
    func testAFailedAllocationAndANegativeToLengthAreRefusedToo() throws {
        try playPatch(Self.header + "Text -5 4\n\nText 4 -1\n\n" + Self.miscSection, refusedLines: 2, name: "from-5-to-1")
    }

    @MainActor
    private func playPatch(_ patch: String, refusedLines: Int, name: String,
                           file: StaticString = #filePath, line: UInt = #line) throws {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "\(Int(autoquitSeconds))"
        app.launchEnvironment["WADDLE_DEBUG_SESSION_START"] = "1"
        app.launchEnvironment["WADDLE_TEST_NOGUI"] = "1"
        app.launchEnvironment["WADDLE_TEST_DEH_TEXT"] = patch
        app.launchEnvironment["WADDLE_TEST_DEH_SESSIONS"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared", file: file, line: line)
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }

        play(app, name: name, file: file, line: line)
        let nowLabel = try XCTUnwrap(label(app, "dehNowLabel", name: name), file: file, line: line)
        let now = SessionStartStateTests.fields(nowLabel)

        XCTAssertEqual(now["dehfiles"], "1", "the -deh file was not loaded: \(nowLabel)", file: file, line: line)
        XCTAssertEqual(now["dehwarn"], "\(refusedLines)",
                       "each bad Text line should draw one warning and nothing else should: \(nowLabel)",
                       file: file, line: line)
        XCTAssertEqual(now["inithealth"], "150",
                       "the Misc section after the bad Text line never applied: \(nowLabel)",
                       file: file, line: line)
    }

    // MARK: - Session helpers (as OversizedDiskIconTests')

    private func label(_ app: XCUIApplication, _ identifier: String, name: String) -> String? {
        let element = app.staticTexts[identifier]
        guard element.waitForExistence(timeout: 5) else { return nil }
        let attachment = XCTAttachment(string: element.label)
        attachment.name = "\(name)-\(identifier)"
        attachment.lifetime = .keepAlways
        add(attachment)
        return element.label
    }

    /// Plays Freedoom Phase 1 for one autoquit window and requires a clean
    /// exit that lasted the whole window: an engine that crashed on the patch
    /// takes the app with it, and the exit label never appears.
    private func play(_ app: XCUIApplication, name: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        let tile = app.buttons["playFreedoom1"]
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "\(name): tile missing", file: file, line: line)
        let exitLabel = app.staticTexts["engineExitLabel"]
        let start = Date()
        tile.tap()
        XCTAssertTrue(exitLabel.waitForNonExistence(timeout: 15),
                      "\(name): previous exit label never cleared", file: file, line: line)
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90),
                      "\(name): engine never returned to the launcher", file: file, line: line)
        XCTAssertEqual(exitLabel.label, "Engine exited: 0",
                       "\(name): engine exit code was not 0", file: file, line: line)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(elapsed, autoquitSeconds - 1.0,
                                    "\(name): session died before its autoquit window (\(elapsed)s)",
                                    file: file, line: line)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(name)-shelf-after-session"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
