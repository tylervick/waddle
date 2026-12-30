import XCTest
import notify

/// The Debug-only feedback capture in the running app: the banner over a
/// game and over the layout editor (issue #690), the note sheet its Add Note
/// opens, and the Feedback Reports list in Settings (issue #691).
///
/// Nothing can take a real screenshot in a simulator, so the test posts a
/// Darwin notification and the app posts UIKit's own for it, twice, as a
/// phone does. The app keeps the reports in a folder of the test's
/// (`WADDLE_TEST_FEEDBACK_DIR`), which the simulator lets both read.
final class FeedbackCaptureSessionTests: XCTestCase {

    private var folder: URL!

    private var reports: [URL] {
        let all = try? FileManager.default.contentsOfDirectory(
            at: folder.appendingPathComponent("Feedback"), includingPropertiesForKeys: nil)
        return (all ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("feedback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor
    private func launch(feedbackCapture: Bool? = true, halfOpen: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_TEST_FEEDBACK_DIR"] = folder.path
        app.launchEnvironment["WADDLE_TEST_FEEDBACK_BANNER_SECONDS"] = "120"
        app.launchEnvironment["WADDLE_FORCE_TOUCH_OVERLAY"] = "1"
        app.launchEnvironment["WADDLE_TEST_WARP"] = "1"
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "5"
        app.holdAutoquit()
        if halfOpen { app.launchEnvironment["WADDLE_TEST_HALF_OPEN"] = "1" }
        app.launchArguments += ["-debugHUD", "YES"]
        // A launch argument hides what the switch writes, so nil leaves the
        // setting to the switch.
        if let feedbackCapture {
            app.launchArguments += ["-feedbackCapture", feedbackCapture ? "YES" : "NO"]
        }
        app.launch()
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared")
        return app
    }

    private func takeScreenshot() {
        notify_post("com.tylervick.waddle.test.screenshot")
    }

    /// A screenshot, then Add Note: returns with the sheet up.
    @MainActor
    private func openSheet(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        takeScreenshot()
        let add = app.buttons["feedbackAddButton"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "no banner", file: file, line: line)
        add.tap()
        XCTAssertTrue(app.buttons["feedbackSaveButton"].waitForExistence(timeout: 10),
                      "Add Note opened no sheet", file: file, line: line)
    }

    /// Save, and wait for the report folder and "Saved report".
    @MainActor
    private func save(_ app: XCUIApplication, expecting count: Int,
                      file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["feedbackSaveButton"].tap()
        XCTAssertTrue(waitUntil(timeout: 10) { self.reports.count == count },
                      "Save left \(reports.count) reports, not \(count)", file: file, line: line)
        XCTAssertTrue(waitUntil(timeout: 10) { !app.buttons["feedbackSaveButton"].exists },
                      "Save left the sheet up", file: file, line: line)
    }

    private func reportJSON(_ folder: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: folder.appendingPathComponent("report.json"))) as? [String: Any])
    }

    /// Settings > About > Feedback Reports, from the launcher.
    @MainActor
    private func openFeedbackReports(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["touchSchemeMenu"].tap()
        let about = app.buttons["aboutButton"]
        scrollTo(about, in: app, swiping: app.collectionViews["settingsList"], file: file, line: line)
        about.tap()
        let row = app.buttons["feedbackReportsButton"]
        XCTAssertTrue(app.collectionViews["aboutView"].waitForExistence(timeout: 5), file: file, line: line)
        scrollTo(row, in: app, swiping: app.collectionViews["aboutView"], file: file, line: line)
        row.tap()
        XCTAssertTrue(app.collectionViews["feedbackReportsList"].waitForExistence(timeout: 5),
                      "Feedback Reports never opened", file: file, line: line)
    }

    @MainActor
    private func reportRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.collectionViews["feedbackReportsList"].buttons.matching(identifier: "feedbackReportRow")
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func startLevel(_ app: XCUIApplication) {
        app.buttons["playFreedoom1"].tap()
        let hud = app.staticTexts["sessionDebugHUD"]
        XCTAssertTrue(hud.waitForExistence(timeout: 60), "the session never started")
        XCTAssertTrue(waitUntil(timeout: 60) { self.levelTime(hud) > 35 }, "the level never ran")
    }

    @MainActor
    private func levelTime(_ hud: XCUIElement) -> Int {
        let label = labelIfPresent(hud) ?? ""
        guard let range = label.range(of: " lt=") else { return 0 }
        return Int(label[range.upperBound...].prefix(while: \.isNumber)) ?? 0
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline { return false }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return true
    }

    @MainActor
    func testAScreenshotInAGameSavesAPictureOfTheGame() throws {
        let app = launch()
        startLevel(app)
        let hud = app.staticTexts["sessionDebugHUD"]

        takeScreenshot()
        let add = app.buttons["feedbackAddButton"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "no banner over the game")
        attach("feedback-banner-over-the-game")
        XCTAssertFalse(add.frame.intersects(app.buttons["menuButton"].frame), "the banner is on MENU")
        XCTAssertFalse(add.frame.intersects(app.buttons["automapButton"].frame), "the banner is on MAP")
        XCTAssertEqual(reports, [], "a report was saved before Add Note")
        let underTheBanner = levelTime(hud)
        XCTAssertTrue(waitUntil(timeout: 10) { self.levelTime(hud) > underTheBanner },
                      "the game stopped under the banner")

        // Add Note opens the sheet and pauses the level (issue #691): the
        // level's clock barely moves while the sheet is up.
        let opened = Date()
        let before = levelTime(hud)
        add.tap()
        let note = app.textFields["feedbackNoteField"]
        XCTAssertTrue(note.waitForExistence(timeout: 10), "Add Note opened no sheet over the game")
        XCTAssertEqual(reports, [], "a report was saved before Save")
        note.tap()
        note.typeText("The fire button sits under my thumb")
        Thread.sleep(forTimeInterval: 3)
        attach("feedback-sheet-over-the-game")
        app.buttons["feedbackSaveButton"].tap()
        XCTAssertTrue(waitUntil(timeout: 10) { self.reports.count == 1 }, "Save saved nothing")
        XCTAssertTrue(waitUntil(timeout: 10) { !app.buttons["feedbackSaveButton"].exists }, "the sheet stayed up")
        XCTAssertTrue(hud.waitForExistence(timeout: 5))
        let ticked = levelTime(hud) - before
        let elapsed = Date().timeIntervalSince(opened)
        XCTAssertLessThan(Double(ticked), elapsed * 35 / 2,
                          "\(ticked) tics went by in \(elapsed) s with the sheet up: the level was not paused")
        let afterTheSheet = levelTime(hud)
        XCTAssertTrue(waitUntil(timeout: 10) { self.levelTime(hud) > afterTheSheet + 35 },
                      "the level stayed paused after Save")
        XCTAssertTrue(waitUntil(timeout: 10) { !app.staticTexts["feedbackBannerText"].exists },
                      "\"Saved report\" never went away")
        XCTAssertEqual(reports.count, 1, "one screenshot became \(reports.count) reports")

        let report = try XCTUnwrap(reports.first)
        let json = try reportJSON(report)
        XCTAssertEqual(json["note"] as? String, "The fire button sits under my thumb")
        let state = XCTAttachment(contentsOfFile: report.appendingPathComponent("report.json"))
        state.name = "feedback-report-json"
        state.lifetime = .keepAlways
        self.add(state)
        let screen = try XCTUnwrap(json["screen"] as? [String: Any])
        XCTAssertEqual(screen["kind"] as? String, "session")
        XCTAssertEqual(screen["session"] as? String, "Freedoom Phase 1")
        XCTAssertTrue((screen["gameState"] as? String ?? "").hasPrefix("gs=level"), "\(screen)")

        let picture = report.appendingPathComponent("screenshot.png")
        let attachment = XCTAttachment(contentsOfFile: picture)
        attachment.name = "feedback-report-screenshot"
        attachment.lifetime = .keepAlways
        self.add(attachment)
        let lit = try litShareOfTheMiddle(of: picture)
        XCTAssertGreaterThan(lit, 0.2, "the saved picture is a black frame")

        // The phone turned with the banner up: it is still there, whole.
        takeScreenshot()
        let dismiss = app.buttons["feedbackDismissButton"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 1.5)
        attach("feedback-banner-over-the-game-landscape")
        XCTAssertTrue(dismiss.isHittable, "the turn lost the banner")
        XCTAssertTrue(app.frame.contains(dismiss.frame), "\(dismiss.frame) is off the screen")
        app.buttons["feedbackDismissButton"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !app.buttons["feedbackDismissButton"].exists },
                      "Dismiss left the banner up")
        XCTAssertEqual(reports.count, 1, "Dismiss saved a report")

        releaseAutoquit()
        XCTAssertTrue(app.staticTexts["engineExitLabel"].waitForExistence(timeout: 90),
                      "engine never returned to the launcher")
    }

    /// The review of #706: the app resigns active with the sheet up over a
    /// paused level, and the engine opens its menu over that pause
    /// (`G_BackgroundPause`). Once the sheet and the menu are both gone the
    /// level must run again: closing the menu leaves `paused` alone, and the
    /// touch overlay has no pause key to lift it.
    @MainActor
    func testALevelPausedForTheSheetRunsAgainAfterABackgroundMenu() throws {
        let app = launch()
        startLevel(app)
        let hud = app.staticTexts["sessionDebugHUD"]
        openSheet(app)

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        XCTAssertTrue(app.buttons["feedbackSaveButton"].waitForExistence(timeout: 15),
                      "the sheet did not come back with the app")
        save(app, expecting: 1)

        XCTAssertTrue(hud.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 10) { self.hudField("menu", hud) != "off" },
                      "no menu after the return: \(labelIfPresent(hud) ?? "")")
        attach("feedback-background-menu-over-the-sheets-pause")
        app.buttons["menuButton"].tap()
        XCTAssertTrue(waitUntil(timeout: 10) { self.hudField("menu", hud) == "off" },
                      "MENU did not close the menu: \(labelIfPresent(hud) ?? "")")
        let closed = levelTime(hud)
        XCTAssertTrue(waitUntil(timeout: 10) { self.levelTime(hud) > closed + 35 },
                      "the level stayed paused once the sheet and the menu were gone: \(labelIfPresent(hud) ?? "")")
        attach("feedback-level-running-after-the-menu")

        releaseAutoquit()
        XCTAssertTrue(app.staticTexts["engineExitLabel"].waitForExistence(timeout: 90),
                      "engine never returned to the launcher")
    }

    /// The first word of the HUD's `menu=` field (in the `pad=` segment):
    /// `off`, or what is open.
    @MainActor
    private func hudField(_ name: String, _ hud: XCUIElement) -> String? {
        let label = labelIfPresent(hud) ?? ""
        guard let range = label.range(of: " \(name)=") else { return nil }
        return String(label[range.upperBound...].prefix(while: { !$0.isWhitespace }))
    }

    /// Half open, through the seam the overlay has: the fold is a 40 pt band
    /// across the middle, and the banner belongs under it with the controls.
    @MainActor
    func testHalfOpenTheBannerIsInTheLowerHalf() throws {
        let app = launch(halfOpen: true)
        startLevel(app)
        takeScreenshot()
        let add = app.buttons["feedbackAddButton"], text = app.staticTexts["feedbackBannerText"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "no banner over the game")
        attach("feedback-banner-half-open")
        let foldBottom = app.frame.midY + 20
        for element in [add, text, app.buttons["feedbackDismissButton"]] {
            XCTAssertGreaterThanOrEqual(element.frame.minY, foldBottom, "\(element) is on or above the fold")
            XCTAssertFalse(element.frame.intersects(app.buttons["menuButton"].frame), "the banner is on MENU")
            XCTAssertFalse(element.frame.intersects(app.buttons["automapButton"].frame), "the banner is on MAP")
        }
        add.tap()
        XCTAssertTrue(app.buttons["feedbackSaveButton"].waitForExistence(timeout: 10), "Add Note opened no sheet")
        attach("feedback-sheet-half-open")
        save(app, expecting: 1)
    }

    /// The layout editor is a full-screen cover over a sheet.
    @MainActor
    func testTheBannerIsReachableOverTheLauncherAndTheLayoutEditor() throws {
        let app = launch()
        takeScreenshot()
        XCTAssertTrue(app.buttons["feedbackDismissButton"].waitForExistence(timeout: 5), "no banner over the shelf")
        attach("feedback-banner-over-the-launcher")
        app.buttons["feedbackDismissButton"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !app.buttons["feedbackDismissButton"].exists })

        app.buttons["touchSchemeMenu"].tap()
        XCTAssertTrue(app.buttons["controlFeelButton"].waitForExistence(timeout: 10))
        app.buttons["controlFeelButton"].tap()
        XCTAssertTrue(app.buttons["editLayoutButton"].waitForExistence(timeout: 10))
        app.buttons["editLayoutButton"].tap()
        XCTAssertTrue(app.buttons["layoutEditor.fireButton"].waitForExistence(timeout: 10))

        takeScreenshot()
        XCTAssertTrue(app.buttons["feedbackAddButton"].waitForExistence(timeout: 5), "no banner over the editor")
        attach("feedback-banner-over-the-layout-editor")
        app.buttons["feedbackAddButton"].tap()
        XCTAssertTrue(app.buttons["feedbackSaveButton"].waitForExistence(timeout: 10), "Add Note opened no sheet")
        save(app, expecting: 1)
        let json = try String(contentsOf: XCTUnwrap(reports.first).appendingPathComponent("report.json"),
                              encoding: .utf8)
        XCTAssertTrue(json.contains("\"layoutEditor\""), json)
    }

    @MainActor
    func testWithTheSwitchOffAScreenshotShowsNothing() throws {
        let app = launch(feedbackCapture: false)
        takeScreenshot()
        XCTAssertFalse(app.staticTexts["feedbackBannerText"].waitForExistence(timeout: 3))
        XCTAssertEqual(reports, [])
    }

    /// The switch itself: it acts at once, without a relaunch.
    @MainActor
    func testTheSettingsSwitchTurnsItOnAndOff() throws {
        let app = launch(feedbackCapture: nil)
        app.buttons["touchSchemeMenu"].tap()
        let row = app.switches["feedbackCaptureToggle"]
        scrollTo(row, in: app, swiping: app.collectionViews["settingsList"])
        attach("feedback-capture-switch")
        func set(_ value: String) {
            if row.value as? String != value {
                row.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            }
            XCTAssertTrue(waitUntil(timeout: 5) { row.value as? String == value }, "the switch did not turn")
        }
        let banner = app.staticTexts["feedbackBannerText"]
        set("1")
        takeScreenshot()
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "switched on, a screenshot showed no banner")
        set("0")
        XCTAssertTrue(waitUntil(timeout: 5) { !banner.exists }, "switching off left the banner up")
        takeScreenshot()
        XCTAssertFalse(banner.waitForExistence(timeout: 3), "switched off, a screenshot showed the banner")
    }

    // MARK: The sheet and the list (issue #691)

    /// Save adds one row to Feedback Reports; Cancel adds none.
    @MainActor
    func testSaveAddsARowAndCancelAddsNone() throws {
        let app = launch()
        openSheet(app)
        attach("feedback-sheet-portrait")
        let note = app.textFields["feedbackNoteField"]
        note.tap()
        note.typeText("Cancelled")
        app.buttons["feedbackCancelButton"].tap()
        XCTAssertTrue(waitUntil(timeout: 10) { !app.buttons["feedbackCancelButton"].exists }, "Cancel left the sheet up")
        XCTAssertFalse(app.staticTexts["feedbackBannerText"].waitForExistence(timeout: 2), "Cancel said something")
        XCTAssertEqual(reports, [], "Cancel wrote a report")

        openSheet(app)
        app.textFields["feedbackNoteField"].tap()
        app.textFields["feedbackNoteField"].typeText("Saved one")
        save(app, expecting: 1)
        XCTAssertTrue(app.staticTexts["feedbackBannerText"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["feedbackBannerText"].label, "Saved report")
        let json = try reportJSON(XCTUnwrap(reports.first))
        XCTAssertEqual(json["note"] as? String, "Saved one")

        openFeedbackReports(app)
        attach("feedback-reports-list")
        XCTAssertEqual(reportRows(app).count, 1)
        XCTAssertTrue(reportRows(app).firstMatch.label.contains("Saved one"), reportRows(app).firstMatch.label)
        reportRows(app).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["feedbackReportNote"].waitForExistence(timeout: 5), "the report did not open")
        XCTAssertEqual(app.staticTexts["feedbackReportNote"].label, "Saved one")
        attach("feedback-report-detail")
    }

    /// The sheet and the note typed in it come through a turn of the phone.
    @MainActor
    func testTheSheetAndItsNoteSurviveATurn() throws {
        let app = launch()
        openSheet(app)
        let note = app.textFields["feedbackNoteField"]
        note.tap()
        note.typeText("Kept through a turn")
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 1.5)
        attach("feedback-sheet-landscape")
        XCTAssertTrue(note.waitForExistence(timeout: 5), "the turn took the sheet down")
        XCTAssertEqual(note.value as? String, "Kept through a turn")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(app.textFields["feedbackNoteField"].value as? String, "Kept through a turn")
        save(app, expecting: 1)
        XCTAssertEqual(try reportJSON(XCTUnwrap(reports.first))["note"] as? String, "Kept through a turn")
    }

    /// Swipe to delete takes one row and its folder; Delete All takes the
    /// rest, and is still offered with nothing left.
    @MainActor
    func testSwipeDeleteAndDeleteAllRemoveRowsAndFolders() throws {
        let app = launch()
        for _ in 0..<3 {
            let count = reports.count
            openSheet(app)
            save(app, expecting: count + 1)
            XCTAssertTrue(waitUntil(timeout: 10) { !app.staticTexts["feedbackBannerText"].exists })
        }
        openFeedbackReports(app)
        XCTAssertEqual(reportRows(app).count, 3)

        dragSwipeActionsOpen(on: reportRows(app).firstMatch)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "no Delete behind the swipe")
        delete.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { self.reportRows(app).count == 2 }, "the swipe deleted no row")
        XCTAssertEqual(reports.count, 2, "the row went and its folder stayed")

        let deleteAll = app.buttons["feedbackDeleteAllButton"]
        scrollTo(deleteAll, in: app, swiping: app.collectionViews["feedbackReportsList"])
        deleteAll.tap()
        // The dialog's button and the element around it both carry the id.
        let confirm = app.buttons.matching(identifier: "feedbackConfirmDeleteAllButton").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete All asked nothing")
        confirm.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { self.reportRows(app).count == 0 }, "Delete All left rows")
        XCTAssertEqual(reports, [], "Delete All left folders")
        XCTAssertTrue(deleteAll.waitForExistence(timeout: 5))
        XCTAssertTrue(deleteAll.isEnabled, "Delete All is gone with nothing listed")
        attach("feedback-reports-empty")
    }

    /// The share of pixels that are not black in the middle half of the
    /// picture, where the game is and no button is.
    private func litShareOfTheMiddle(of file: URL) throws -> Double {
        let image = try XCTUnwrap(UIImage(contentsOfFile: file.path)?.cgImage, "not a picture")
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var lit = 0, seen = 0
        for y in stride(from: height / 4, to: height * 3 / 4, by: 4) {
            for x in stride(from: width / 4, to: width * 3 / 4, by: 4) {
                let i = (y * width + x) * 4
                seen += 1
                if max(pixels[i], pixels[i + 1], pixels[i + 2]) > 16 { lit += 1 }
            }
        }
        return Double(lit) / Double(max(seen, 1))
    }
}
