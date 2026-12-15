import XCTest
import notify

/// The Debug-only feedback capture (issue #690) in the running app: the
/// banner over a game and over the layout editor, and the report it saves.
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
        XCTAssertEqual(reports, [], "a report was saved before Add to Feedback")
        let before = levelTime(hud)
        add.tap()
        XCTAssertTrue(waitUntil(timeout: 10) { self.reports.count == 1 }, "Add to Feedback saved nothing")
        XCTAssertTrue(waitUntil(timeout: 10) { self.levelTime(hud) > before }, "the game stopped under the banner")
        XCTAssertTrue(waitUntil(timeout: 10) { !app.staticTexts["feedbackBannerText"].exists },
                      "\"Saved report\" never went away")
        XCTAssertEqual(reports.count, 1, "one screenshot became \(reports.count) reports")

        let report = try XCTUnwrap(reports.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: report.appendingPathComponent("report.json"))) as? [String: Any])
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
        XCTAssertTrue(waitUntil(timeout: 10) { self.reports.count == 1 }, "Add to Feedback saved nothing")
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
        XCTAssertTrue(waitUntil(timeout: 10) { self.reports.count == 1 }, "Add to Feedback saved nothing")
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
