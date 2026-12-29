import Network
import XCTest
import notify

/// Issue #750: the "Waddle closed unexpectedly" sheet against the real app,
/// with a listener on this Mac's loopback standing in for the receiver. The
/// simulator shares the Mac's loopback, so the app's own `URLSession`
/// reaches it; what the listener counts is what the app really sent.
///
/// The simulator delivers no MetricKit payload, so each test plants the
/// committed payload's JSON in the app's store through the Debug-only
/// `WADDLE_TEST_CRASH_PAYLOAD` seam, and turns the feature on with the
/// loopback-only `WADDLE_TEST_CRASH_REPORT_URL` (no build has an endpoint
/// configured yet). The numbers in the comments are the issue's Definition
/// of done; `CrashReportModelTests` holds the same rules without a screen.
final class CrashReportTests: XCTestCase {

    /// The report the committed payload makes, spelled out (this target
    /// cannot import the app, and should not read the answer from it).
    private static let report = """
        Waddle crash report
        App: 1.8 (392)
        iOS: iPhone OS 27.1 (24B83)
        Device: iPhone19,4
        Exception type: 1
        Exception code: 0
        Signal: 11
        Termination reason: Namespace SIGNAL, Code 11 Segmentation fault: 11
        Objective-C exception class: NSRangeException
        Period: 2026-12-22 00:00:00 to 2026-12-22 23:59:00
        Crashed thread (5 frames):
        libsystem_kernel.dylib 0x85b8 9B1E5C2D-7A3F-3E4B-8C6D-0A1B2C3D4E5F
        libsystem_c.dylib 0x77000 C4D5E6F7-0819-3A2B-9C3D-4E5F60718293
        Waddle 0x1a2d3c 5A8C3E1B-9D2F-4C6A-B7E0-1F2A3B4C5D6E
        Waddle 0x8048 5A8C3E1B-9D2F-4C6A-B7E0-1F2A3B4C5D6E
        dyld 0x6514 D1E2F3A4-B5C6-3D7E-8F90-A1B2C3D4E5F6
        """

    private static let failureText = "Couldn't send the report. Nothing was sent. You can try again now, "
        + "or Waddle will offer it the next time you open the app."

    private var server: CaptureServer!

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try CaptureServer()
    }

    override func tearDown() {
        server.stop()
    }

    // MARK: Launching

    private enum Plant {
        /// A fresh store with the crash in it, as a launch after a crash.
        case atLaunch
        /// A fresh store; the crash arrives when `deliverPayload()` is called.
        case onSignal
        /// The store as the last launch left it.
        case keep
    }

    private func payload() throws -> String {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "metrickit-crash-payload",
                                                           withExtension: "json"))
        return try Data(contentsOf: url).base64EncodedString()
    }

    /// `endpoint` nil leaves the build's own (empty) endpoint in charge.
    @MainActor
    private func launch(_ plant: Plant, endpoint: String?,
                        environment: [String: String] = [:]) throws -> XCUIApplication {
        endEngineSessionIfRunning()
        let app = XCUIApplication()
        app.provideFreedoom(keepingStore: plant == .keep)
        if plant != .keep {
            app.launchEnvironment["WADDLE_TEST_CRASH_REPORT_RESET"] = "1"
            app.launchEnvironment["WADDLE_TEST_CRASH_PAYLOAD"] = try payload()
        }
        if plant == .onSignal { app.launchEnvironment["WADDLE_TEST_CRASH_PAYLOAD_ON_SIGNAL"] = "1" }
        if let endpoint { app.launchEnvironment["WADDLE_TEST_CRASH_REPORT_URL"] = endpoint }
        app.launchEnvironment.merge(environment) { _, new in new }
        app.launch()
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90), "launcher UI never appeared")
        return app
    }

    /// `CrashReportTestSeams.deliverNotification`, spelled out.
    private func deliverPayload() {
        notify_post("com.tylervick.waddle.test.deliver-crash-payload")
    }

    // MARK: The sheet

    @MainActor
    private func send(_ app: XCUIApplication) -> XCUIElement { app.buttons["crashReportSend"] }

    @MainActor
    private func waitForSheet(_ app: XCUIApplication, timeout: TimeInterval = 30, _ message: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(send(app).waitForExistence(timeout: timeout), message, file: file, line: line)
    }

    /// The sheet is not there and does not come: watched for as long as the
    /// app takes to raise one over a clear shelf several times over.
    @MainActor
    private func assertNoSheet(_ app: XCUIApplication, for seconds: TimeInterval = 6, _ message: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(send(app).waitForExistence(timeout: seconds), message, file: file, line: line)
    }

    @MainActor
    private func enter(_ text: String, into identifier: String, in app: XCUIApplication,
                      file: StaticString = #filePath, line: UInt = #line) {
        let field = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "\(identifier) missing", file: file, line: line)
        if !field.isHittable { app.swipeUp() }
        field.tap()
        // Return ends the note and takes the keyboard off the buttons.
        field.typeText(text + "\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5),
                      "Return left the keyboard up", file: file, line: line)
    }

    /// Whether the sheet's note field holds `text`. An empty field's value
    /// is its placeholder.
    @MainActor
    private func noteHolds(_ text: String, in app: XCUIApplication,
                           file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let field = app.descendants(matching: .any).matching(identifier: "crashReportNote").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "crashReportNote missing", file: file, line: line)
        return (field.value as? String) == text
    }

    /// Brings a button of the sheet into reach (the keyboard covers the
    /// sheet's lower half) and taps it.
    @MainActor
    private func tapSheetButton(_ identifier: String, in app: XCUIApplication,
                                file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(identifier) missing", file: file, line: line)
        let sheet = app.scrollViews["crashReportSheet"]
        var swipes = 0
        while !button.isHittable, swipes < 6 {
            sheet.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(button.isHittable, "\(identifier) cannot be reached", file: file, line: line)
        button.tap()
    }

    /// Settings, About, scrolled to the Diagnostics rows.
    @MainActor
    private func openAbout(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let gear = app.buttons["touchSchemeMenu"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10), "gear missing", file: file, line: line)
        gear.tap()
        let about = app.buttons["aboutButton"]
        if !about.waitForExistence(timeout: 2) {
            let settings = app.collectionViews["settingsList"]
            XCTAssertTrue(settings.waitForExistence(timeout: 5), "Settings never opened", file: file, line: line)
            scrollTo(about, in: app, swiping: settings, file: file, line: line)
        }
        about.tap()
        let list = app.collectionViews["aboutView"]
        XCTAssertTrue(list.waitForExistence(timeout: 5), "About never opened", file: file, line: line)
        scrollTo(app.buttons["exportDiagnosticsButton"], in: app, swiping: list, file: file, line: line)
    }

    @MainActor
    private func openLastCrashReport(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        openAbout(app, file: file, line: line)
        let row = app.buttons["lastCrashReportRow"]
        scrollTo(row, in: app, swiping: app.collectionViews["aboutView"], file: file, line: line)
        row.tap()
        waitForSheet(app, "Last Crash Report opened no sheet", file: file, line: line)
    }

    private func assertNothingSent(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(server.connectionCount, 0, "a connection was made by: \(step)", file: file, line: line)
    }

    // MARK: Tests

    /// 5, 3, 6, 7, 8, 12. No connection is made by launching, the sheet
    /// appearing, typing a note, leaving and returning, Not Now,
    /// relaunching, opening Last Crash Report or Don't Ask Again. Send makes
    /// exactly one, carrying the note and the text on the sheet. The sheet
    /// asks for no name.
    @MainActor
    func testNothingIsSentUntilSendAndThenOneRequest() throws {
        var app = try launch(.atLaunch, endpoint: server.url)
        waitForSheet(app, "a stored crash raised no sheet over a clear shelf")
        assertNothingSent("launching, or the sheet appearing")

        // The sheet shows the whole report, and says what Send will do.
        let reportText = app.staticTexts["crashReportText"]
        XCTAssertTrue(reportText.waitForExistence(timeout: 5))
        XCTAssertEqual(reportText.label, Self.report)
        XCTAssertTrue(app.staticTexts["Waddle closed unexpectedly"].exists)
        XCTAssertTrue(app.staticTexts["Send transmits your note and the report above to Waddle's developer, and nothing else. It does not say who you are."].exists)

        // 6. Reports are anonymous: the sheet has no name field, its one
        // field is the note, and Send is ready without anything typed.
        XCTAssertFalse(app.textFields["crashReportName"].exists, "the sheet asks for a name")
        let sheet = app.scrollViews["crashReportSheet"]
        XCTAssertEqual(sheet.textFields.count + sheet.textViews.count, 1, "the sheet has a field besides the note")
        XCTAssertTrue(send(app).isEnabled, "Send is disabled before anything is typed")
        enter("opening the red door", into: "crashReportNote", in: app)
        assertNothingSent("typing a note")

        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        waitForSheet(app, timeout: 10, "the sheet did not survive leaving the app")
        sleep(2)
        assertNothingSent("leaving and returning to the app")

        tapSheetButton("crashReportNotNow", in: app)
        XCTAssertTrue(send(app).waitForNonExistence(timeout: 5), "Not Now left the sheet up")
        sleep(2)
        assertNothingSent("Not Now")

        // 3. Offered once: the same store, relaunched, raises nothing.
        app = try launch(.keep, endpoint: server.url)
        assertNoSheet(app, "a crash already offered was offered again")
        assertNothingSent("relaunching")

        // 12. Last Crash Report opens the same sheet, with nothing kept
        // from the abandoned one.
        openLastCrashReport(app)
        XCTAssertEqual(app.staticTexts["crashReportText"].label, Self.report)
        XCTAssertFalse(noteHolds("opening the red door", in: app), "an abandoned sheet's note was remembered")
        assertNothingSent("opening Last Crash Report")

        tapSheetButton("crashReportDontAsk", in: app)
        XCTAssertTrue(send(app).waitForNonExistence(timeout: 5), "Don't Ask Again left the sheet up")
        let toggle = app.switches["askCrashReportsToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0", "Don't Ask Again left the switch on")
        assertNothingSent("Don't Ask Again")

        // Send: one request.
        app.buttons["lastCrashReportRow"].tap()
        waitForSheet(app, "Last Crash Report opened no sheet with the switch off")
        enter("opening the red door", into: "crashReportNote", in: app)
        assertNothingSent("filling in the sheet again")
        tapSheetButton("crashReportSend", in: app)
        XCTAssertTrue(app.staticTexts["Sent. Thank you."].waitForExistence(timeout: 20),
                      "the sheet never said the report was sent")
        XCTAssertTrue(send(app).waitForNonExistence(timeout: 10), "the sheet stayed up after a sent report")
        sleep(2)
        XCTAssertEqual(server.connectionCount, 1, "Send made other than one connection")
        XCTAssertEqual(server.requests.count, 1)

        // 7. What went: a JSON POST of exactly four members.
        let request = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(request.requestLine, "POST /v1/crash-report HTTP/1.1")
        XCTAssertEqual(request.headers["content-type"], "application/json")
        XCTAssertEqual(request.headers["user-agent"], "Waddle")
        XCTAssertEqual(request.headers["accept-language"], "*")
        XCTAssertEqual(request.headers["accept"], "*/*")
        XCTAssertNil(request.headers["cookie"])
        XCTAssertNil(request.headers["authorization"])
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["schema", "name", "note", "report"])
        XCTAssertEqual(body["schema"] as? Int, 1)
        // The fixed word the receiver's schema still requires; no name is asked for.
        XCTAssertEqual(body["name"] as? String, "anonymous")
        XCTAssertEqual(body["note"] as? String, "opening the red door")
        XCTAssertEqual((body["report"] as? String).map { Data($0.utf8) }, Data(Self.report.utf8))

        // 8. Sent is spent: the sheet can be read again, not sent again.
        app.buttons["lastCrashReportRow"].tap()
        waitForSheet(app, "Last Crash Report opened no sheet for a sent crash")
        XCTAssertTrue(app.staticTexts["crashReportStatus"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["crashReportStatus"].label, "Sent. Thank you.")
        XCTAssertFalse(send(app).isEnabled, "Send can be tapped twice for one crash")
        // 11. And nothing typed was kept.
        XCTAssertFalse(noteHolds("opening the red door", in: app), "a sent report's note was kept")
        XCTAssertEqual(server.connectionCount, 1)
    }

    /// 9, 11. A `500` leaves the sheet up with the failure text and nothing
    /// tries again, however long the sheet stays. The next launch offers the
    /// crash again, and a second tap of Send is the second
    /// request. So does a connection dropped with no answer.
    @MainActor
    func testAFailedSendStaysFailedUntilThePlayerSendsAgain() throws {
        server.reply = .status(500)
        var app = try launch(.atLaunch, endpoint: server.url)
        waitForSheet(app, "a stored crash raised no sheet over a clear shelf")
        tapSheetButton("crashReportSend", in: app)

        let status = app.staticTexts["crashReportStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 20), "a failed send said nothing")
        XCTAssertEqual(status.label, Self.failureText)
        XCTAssertTrue(send(app).exists, "the sheet closed on a failed send")
        XCTAssertTrue(send(app).isEnabled, "the player cannot try again")
        sleep(8)
        XCTAssertEqual(server.connectionCount, 1, "a failed send was retried by itself")

        app = try launch(.keep, endpoint: server.url)
        waitForSheet(app, "a crash whose send failed was not offered at the next launch")
        sleep(3)
        XCTAssertEqual(server.connectionCount, 1, "the relaunch sent the report by itself")

        // The second attempt is dropped with no answer at all.
        server.reply = .drop
        tapSheetButton("crashReportSend", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 30), "a dropped connection said nothing")
        XCTAssertEqual(status.label, Self.failureText)
        sleep(5)
        XCTAssertEqual(server.connectionCount, 2, "a dropped send was retried by itself")

        // The third goes through, and ends it.
        server.reply = .status(204)
        tapSheetButton("crashReportSend", in: app)
        XCTAssertTrue(app.staticTexts["Sent. Thank you."].waitForExistence(timeout: 20))
        XCTAssertTrue(send(app).waitForNonExistence(timeout: 10))
        XCTAssertEqual(server.connectionCount, 3)

        app = try launch(.keep, endpoint: server.url)
        assertNoSheet(app, "a sent crash was offered again")
        XCTAssertEqual(server.connectionCount, 3)
    }

    /// 10. With no endpoint configured, which is every build until issue
    /// #753's receiver exists, the feature is dormant: no sheet for a stored
    /// crash and no rows in About. And with an override that is not
    /// loopback the sheet's Send reaches nothing.
    @MainActor
    func testDormantWithoutAnEndpoint() throws {
        var app = try launch(.atLaunch, endpoint: nil)
        assertNoSheet(app, for: 8, "a build with no endpoint raised the sheet")
        openAbout(app)
        XCTAssertTrue(app.buttons["exportDiagnosticsButton"].exists)
        XCTAssertFalse(app.switches["askCrashReportsToggle"].exists, "a dormant build shows the switch")
        XCTAssertFalse(app.buttons["lastCrashReportRow"].exists, "a dormant build shows Last Crash Report")

        // A documentation address (RFC 5737): were it used, nothing answers.
        app = try launch(.atLaunch, endpoint: "http://192.0.2.1:9/v1/crash-report")
        waitForSheet(app, "an override that is not loopback should leave the sheet working")
        tapSheetButton("crashReportSend", in: app)
        let status = app.staticTexts["crashReportStatus"]
        // At once: no request is made, so there is no timeout to wait out.
        XCTAssertTrue(status.waitForExistence(timeout: 5), "Send to nowhere did not fail at once")
        XCTAssertEqual(status.label, Self.failureText)
        assertNothingSent("an override that is not loopback")
    }

    /// 4. A crash that arrives while Settings is up waits for the shelf to
    /// be clear, and its sheet comes up when Settings has gone. Settings is
    /// a sheet on a compact window and the inspector's column on a
    /// regular-width one (an iPad), which is no presentation at all.
    @MainActor
    func testTheSheetWaitsWhileAnotherSheetIsUp() throws {
        try assertTheSheetWaitsForSettings(environment: [:])
    }

    /// 4. The same with the launcher in two halves (a half-open Duo, by the
    /// `WADDLE_TEST_HALF_OPEN` seam), where Settings is the lower half.
    @MainActor
    func testTheSheetWaitsWhileSettingsIsTheLowerHalf() throws {
        try assertTheSheetWaitsForSettings(environment: ["WADDLE_TEST_HALF_OPEN": "1"])
    }

    @MainActor
    private func assertTheSheetWaitsForSettings(environment: [String: String]) throws {
        let app = try launch(.onSignal, endpoint: server.url, environment: environment)
        if environment["WADDLE_TEST_HALF_OPEN"] == "1" {
            XCTAssertTrue(app.otherElements["launcherLowerHalf"].waitForExistence(timeout: 10),
                          "the launcher never parted in two")
        }
        // The gear where it is in the bar, and through the bar's More where
        // the system has moved it there, as on a bent iPhone Duo (#541).
        let gear = app.buttons["touchSchemeMenu"]
        let more = app.buttons["BottomOverflowBarButtonItem"]
        let deadline = Date().addingTimeInterval(10)
        while !gear.exists, !more.exists, Date() < deadline { usleep(200_000) }
        if gear.exists {
            gear.tap()
        } else {
            XCTAssertTrue(more.exists, "the shelf's bar has neither Settings nor More")
            more.tap()
            let item = app.buttons.matching(
                NSPredicate(format: "identifier == 'touchSchemeMenu' OR label == 'Settings'")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "the bar's More has no Settings")
            item.tap()
        }
        XCTAssertTrue(app.collectionViews["settingsList"].waitForExistence(timeout: 5))

        deliverPayload()
        assertNoSheet(app, for: 8, "the crash sheet came up over Settings")
        XCTAssertTrue(app.collectionViews["settingsList"].exists, "Settings went away under the test")

        app.buttons["Done"].tap()
        waitForSheet(app, timeout: 15, "the crash sheet never came once Settings had closed")
        assertNothingSent("a sheet that waited")
    }

    /// 4. A crash that arrives during a game is not offered over the game;
    /// its sheet comes up once the session has ended and the shelf is back.
    @MainActor
    func testTheSheetNeverInterruptsAGame() throws {
        let app = try launch(.onSignal, endpoint: server.url,
                             environment: ["WADDLE_AUTOQUIT_SECONDS": "10", "WADDLE_AUTOQUIT_HOLD": "1"])
        let tile = app.buttons["playFreedoom1"]
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "Freedoom tile missing")
        tile.tap()
        let started = Date()
        while !engineSessionIsRunning(), Date().timeIntervalSince(started) < 60 { usleep(100_000) }
        XCTAssertTrue(engineSessionIsRunning(), "the session never started")

        deliverPayload()
        sleep(8)
        XCTAssertTrue(engineSessionIsRunning(), "the session ended under the test")
        XCTAssertFalse(send(app).exists, "the crash sheet came up during a game")

        XCTAssertTrue(endEngineSessionIfRunning())
        XCTAssertTrue(app.staticTexts["engineExitLabel"].waitForExistence(timeout: 60),
                      "the engine never returned to the launcher")
        waitForSheet(app, timeout: 20, "the crash sheet never came once the game had ended")
        assertNothingSent("a sheet that waited for a game")
    }
}

/// A listener on `127.0.0.1` that counts connections, keeps each request it
/// was sent, and answers the way the test says.
final class CaptureServer: @unchecked Sendable {
    enum Reply {
        case status(Int)
        /// The connection is closed with no answer.
        case drop
    }

    struct Request {
        let requestLine: String
        /// Lowercased names.
        let headers: [String: String]
        let body: Data
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "crash-report-capture-server")
    private let lock = NSLock()
    private var connections = 0
    private var received: [Request] = []
    private var currentReply = Reply.status(204)
    private var open: [NWConnection] = []
    private(set) var port: UInt16 = 0

    init() throws {
        let parameters = NWParameters.tcp
        // Loopback only: nothing off this Mac can reach it.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 10) == .success, let port = listener.port?.rawValue else {
            throw NSError(domain: "CaptureServer", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "the loopback listener never became ready"])
        }
        self.port = port
    }

    var url: String { "http://127.0.0.1:\(port)/v1/crash-report" }
    var connectionCount: Int { lock.withLock { connections } }
    var requests: [Request] { lock.withLock { received } }
    var reply: Reply {
        get { lock.withLock { currentReply } }
        set { lock.withLock { currentReply = newValue } }
    }

    func stop() {
        listener.cancel()
        lock.withLock { open }.forEach { $0.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        lock.withLock {
            connections += 1
            open.append(connection)
        }
        connection.start(queue: queue)
        read(connection, buffered: Data())
    }

    private func read(_ connection: NWConnection, buffered: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffered = buffered
            if let data { buffered.append(data) }
            if let request = Self.parse(buffered) {
                self.lock.withLock { self.received.append(request) }
                self.answer(connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffered: buffered)
            }
        }
    }

    /// A whole request, once the head and `Content-Length` bytes of body
    /// have arrived; nil until then.
    private static func parse(_ data: Data) -> Request? {
        guard let headEnd = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[..<headEnd.lowerBound], encoding: .utf8) else { return nil }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst()
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let body = data[headEnd.upperBound...]
        guard body.count >= Int(headers["content-length"] ?? "0") ?? 0 else { return nil }
        return Request(requestLine: requestLine, headers: headers, body: Data(body))
    }

    private func answer(_ connection: NWConnection) {
        switch reply {
        case .drop:
            connection.cancel()
        case .status(let status):
            let text = "HTTP/1.1 \(status) Status\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
