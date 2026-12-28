import UIKit
import XCTest
@testable import Waddle

/// Issue #750: the crash sheet's report, where it may be sent, the one
/// request that sends it, and when it is offered. The numbers in the
/// comments are the issue's Definition of done.

/// The committed payload, shaped like `MXDiagnosticPayload.jsonRepresentation()`
/// (`Fixtures/metrickit-crash-payload.json`), and payloads built from it.
enum CrashPayloadFixture {
    static func data() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: CrashReportTextTests.self)
            .url(forResource: "metrickit-crash-payload", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    static func json() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data()) as? [String: Any])
    }

    /// The fixture with its one crash changed by `edit`.
    static func edited(_ edit: (inout [String: Any]) -> Void) throws -> Data {
        var root = try json()
        var crashes = try XCTUnwrap(root["crashDiagnostics"] as? [[String: Any]])
        edit(&crashes[0])
        root["crashDiagnostics"] = crashes
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// The report the fixture must make, spelled out: nothing here is read
    /// back from the code under test.
    static let report = """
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
}

final class CrashReportTextTests: XCTestCase {

    /// 1. Exactly the allowlisted fields and the attributed thread's frames,
    /// in order, beginning `Waddle crash report`. The fixture's first call
    /// stack is another thread's, so taking the first one fails here; and
    /// its frames use both meanings `offsetIntoBinaryTextSegment` has been
    /// seen with (a distance, and a load address to subtract from `address`).
    func testTheFixtureMakesExactlyThisReport() throws {
        let reports = CrashReportText.reports(fromPayload: try CrashPayloadFixture.data())
        XCTAssertEqual(reports, [CrashPayloadFixture.report])
        XCTAssertTrue(reports[0].hasPrefix("Waddle crash report\n"))
    }

    /// 1. Planted values for the region format, the process id, the
    /// exception's message, format, arguments and name, the memory-region
    /// text, a second thread and the hang beside the crash: none is in it.
    func testNothingOutsideTheAllowlistIsInTheReport() throws {
        let payload = try CrashPayloadFixture.data()
        let raw = try XCTUnwrap(String(data: payload, encoding: .utf8))
        // The fixture really does carry them, or this would prove nothing.
        for planted in ["PLANTED-REGION", "424242", "PLANTED-MESSAGE", "planted-secret.wad",
                        "PLANTED-FORMAT", "PLANTED-ARGUMENT", "PLANTED-EXCEPTION-TYPE",
                        "PLANTED-EXCEPTION-NAME", "PLANTED-VM-INFO", "PlantedOtherThreadBinary",
                        "PlantedHangBinary", "com.tylervick.waddle", "arm64e"] {
            XCTAssertTrue(raw.contains(planted), "the fixture no longer plants \(planted)")
            for report in CrashReportText.reports(fromPayload: payload) {
                XCTAssertFalse(report.contains(planted), "\(planted) reached the report")
            }
        }
    }

    /// 1. At most 40 frames, counted from the crash.
    func testAtMostFortyFramesAreKept() throws {
        // Sixty frames, each the caller of the one before: MetricKit nests
        // a caller in its callee's `subFrames`.
        var frame: [String: Any]?
        for index in (0..<60).reversed() {
            var next: [String: Any] = ["binaryName": "Waddle", "offsetIntoBinaryTextSegment": 0x1000 + index,
                                       "address": 1, "binaryUUID": "5A8C3E1B-9D2F-4C6A-B7E0-1F2A3B4C5D6E"]
            if let frame { next["subFrames"] = [frame] }
            frame = next
        }
        let payload = try CrashPayloadFixture.edited { crash in
            crash["callStackTree"] = ["callStacks": [["threadAttributed": true,
                                                      "callStackRootFrames": [frame as Any]]]]
        }
        let report = try XCTUnwrap(CrashReportText.reports(fromPayload: payload).first)
        let frames = report.components(separatedBy: "\n").filter { $0.hasPrefix("Waddle 0x") }
        XCTAssertEqual(frames.count, 40)
        XCTAssertEqual(frames.first, "Waddle 0x1000 5A8C3E1B-9D2F-4C6A-B7E0-1F2A3B4C5D6E")
        XCTAssertEqual(frames.last, "Waddle 0x1027 5A8C3E1B-9D2F-4C6A-B7E0-1F2A3B4C5D6E")
        XCTAssertTrue(report.contains("Crashed thread (40 frames):"))
    }

    /// 2. A payload with no crash makes no report; one that cannot be
    /// parsed makes none and breaks nothing.
    func testAPayloadWithoutACrashMakesNoReport() throws {
        var hangOnly = try CrashPayloadFixture.json()
        hangOnly["crashDiagnostics"] = nil
        XCTAssertNotNil(hangOnly["hangDiagnostics"])
        XCTAssertEqual(CrashReportText.reports(fromPayload: try JSONSerialization.data(withJSONObject: hangOnly)), [])
        for unparsable in ["", "{", "[]", "null", "{\"crashDiagnostics\": 7}", "{\"crashDiagnostics\": [3, \"x\"]}",
                           "{\"crash\":true}"] {
            XCTAssertEqual(CrashReportText.reports(fromPayload: Data(unparsable.utf8)), [], unparsable)
        }
        XCTAssertEqual(CrashReportText.reports(fromPayload: Data([0xFF, 0x00, 0xFE])), [])
    }

    /// A crash with no stack marked as the crashed thread still makes a
    /// report, with no frames: another thread's stack is not a stand-in.
    func testNoAttributedThreadMeansNoFrames() throws {
        let payload = try CrashPayloadFixture.edited { crash in
            var tree = crash["callStackTree"] as! [String: Any]
            var stacks = tree["callStacks"] as! [[String: Any]]
            stacks[1]["threadAttributed"] = false
            tree["callStacks"] = stacks
            crash["callStackTree"] = tree
        }
        let report = try XCTUnwrap(CrashReportText.reports(fromPayload: payload).first)
        XCTAssertTrue(report.hasSuffix("Crashed thread (0 frames):"))
        XCTAssertFalse(report.contains("PlantedOtherThreadBinary"))
    }

    /// The report holds no file path: a termination reason that names one
    /// (dyld's "Library not loaded", whose path carries the install's
    /// container id) is cut before it.
    func testATerminationReasonIsCutAtAPath() throws {
        let payload = try CrashPayloadFixture.edited { crash in
            var meta = crash["diagnosticMetaData"] as! [String: Any]
            meta["terminationReason"] = "Namespace DYLD, Code 1 Library missing | Library not loaded: "
                + "/private/var/containers/Bundle/Application/PLANTED-CONTAINER/Waddle.app/Frameworks/X.dylib"
            crash["diagnosticMetaData"] = meta
        }
        let report = try XCTUnwrap(CrashReportText.reports(fromPayload: payload).first)
        XCTAssertTrue(report.contains("Termination reason: Namespace DYLD, Code 1 Library missing | Library not loaded: …\n"))
        XCTAssertFalse(report.contains("/"), report)
        XCTAssertFalse(report.contains("PLANTED-CONTAINER"))
    }

    /// A field is one line of bounded length, whatever iOS puts in it; a
    /// field of another type is "?"; a binary name cannot break a frame
    /// line into more columns.
    func testFieldsAreOneBoundedLine() throws {
        let payload = try CrashPayloadFixture.edited { crash in
            var meta = crash["diagnosticMetaData"] as! [String: Any]
            meta["osVersion"] = "line one\nApp: forged\r\nline three"
            meta["deviceType"] = String(repeating: "x", count: 5000)
            meta["signal"] = ["not": "a number"]
            meta["exceptionType"] = true
            crash["diagnosticMetaData"] = meta
            crash["callStackTree"] = ["callStacks": [["threadAttributed": true, "callStackRootFrames": [
                ["binaryName": "My App\nWaddle 0x1 FORGED", "offsetIntoBinaryTextSegment": 16,
                 "binaryUUID": "not-a-uuid"],
                ["binaryName": "Waddle", "offsetIntoBinaryTextSegment": 4_366_172_160, "address": 5],
            ]]]]
        }
        let lines = try XCTUnwrap(CrashReportText.reports(fromPayload: payload).first)
            .components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 13)
        XCTAssertEqual(lines[2], "iOS: line one App: forged line three")
        XCTAssertEqual(lines[3], "Device: " + String(repeating: "x", count: 200))
        XCTAssertEqual(lines[4], "Exception type: ?")
        XCTAssertEqual(lines[6], "Signal: ?")
        XCTAssertEqual(lines[11], "My_App_Waddle_0x1_FORGED 0x10 ?")
        // A load address above the frame's own address resolves to nothing.
        XCTAssertEqual(lines[12], "Waddle 0x? ?")
    }

    /// The store's crashes, oldest first, keyed by file and entry; files
    /// that hold no crash or cannot be parsed are passed over.
    func testStoredCrashesAreReadFromTheStore() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("crashstore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = DiagnosticsStore(directory: tmp)
        let first = try store.savePayloadData(try CrashPayloadFixture.data(),
                                              receivedAt: Date(timeIntervalSince1970: 1_770_000_000))
        try store.savePayloadData(Data("{not json".utf8), receivedAt: Date(timeIntervalSince1970: 1_770_000_100))
        var two = try CrashPayloadFixture.json()
        let crash = try XCTUnwrap((two["crashDiagnostics"] as? [Any])?.first)
        two["crashDiagnostics"] = [crash, crash]
        let second = try store.savePayloadData(try JSONSerialization.data(withJSONObject: two),
                                               receivedAt: Date(timeIntervalSince1970: 1_770_000_200))

        let crashes = StoredCrash.all(in: tmp)
        XCTAssertEqual(crashes.map(\.key), ["\(first.lastPathComponent)#0",
                                            "\(second.lastPathComponent)#0",
                                            "\(second.lastPathComponent)#1"])
        XCTAssertEqual(crashes.map(\.report), Array(repeating: CrashPayloadFixture.report, count: 3))
    }
}

final class CrashReportEndpointTests: XCTestCase {
    private let real = "https://reports.example.com/v1/crash-report"

    /// 10. Empty, missing, unparsable or not `https`: dormant.
    func testOnlyAnHTTPSEndpointIsLive() {
        for dormant in [nil, "", "   ", "not a url", "http://reports.example.com/v1/crash-report",
                        "ftp://reports.example.com/x", "https://", "reports.example.com/v1", "/v1/crash-report"] {
            XCTAssertEqual(CrashReportEndpoint.resolve(configured: dormant, testOverride: nil), .dormant,
                           dormant ?? "nil")
        }
        XCTAssertEqual(CrashReportEndpoint.resolve(configured: real, testOverride: nil),
                       .url(URL(string: real)!))
        XCTAssertEqual(CrashReportEndpoint.resolve(configured: " \(real)\n", testOverride: nil),
                       .url(URL(string: real)!))
    }

    /// The loopback override replaces the endpoint, also when none is
    /// configured, which is how the tests turn the feature on.
    func testALoopbackOverrideReplacesTheEndpoint() {
        for loopback in ["http://127.0.0.1:8123/v1/crash-report", "http://localhost:8123/v1/crash-report",
                         "http://127.0.0.1/x", "http://LOCALHOST/x"] {
            for configured in [nil, "", real] {
                XCTAssertEqual(CrashReportEndpoint.resolve(configured: configured, testOverride: loopback),
                               .url(URL(string: loopback)!), loopback)
            }
        }
    }

    /// 10. An override that is not loopback sends nowhere, and never falls
    /// back to the configured endpoint.
    func testAnOverrideThatIsNotLoopbackSendsNowhere() {
        for other in ["https://reports.example.com/v1/crash-report", "http://192.168.1.20:8123/x",
                      "http://127.0.0.1.example.com/x", "http://example.com/127.0.0.1", "https://127.0.0.1/x",
                      "http://user:pass@127.0.0.1/x", "http://[::1]:8123/x", "", "nonsense"] {
            XCTAssertEqual(CrashReportEndpoint.resolve(configured: real, testOverride: other), .nowhere, other)
            XCTAssertEqual(CrashReportEndpoint.resolve(configured: nil, testOverride: other), .nowhere, other)
        }
    }

    /// The build setting reaches the built `Info.plist`. The tests run in a
    /// Debug build, which must carry no address: with one, a test that
    /// forgot its loopback override, on any leg, would send to the receiver
    /// that keeps what it is sent. Only a Release build carries it
    /// (`App/project.yml`), and `Scripts/check-crash-report-endpoint.sh`
    /// reads that one from the archive.
    func testTheBuiltInfoPlistCarriesTheSetting() throws {
        let configured = try XCTUnwrap(
            Bundle.main.object(forInfoDictionaryKey: CrashReportEndpoint.infoPlistKey) as? String,
            "WaddleCrashReportURL is missing from the built Info.plist")
        #if DEBUG
        XCTAssertEqual(configured, "", "a Debug build carries a crash report address")
        XCTAssertEqual(CrashReportEndpoint.resolve(configured: configured, testOverride: nil), .dormant)
        #else
        guard case .url(let url) = CrashReportEndpoint.resolve(configured: configured, testOverride: nil) else {
            return XCTFail("WaddleCrashReportURL is not an https URL in a Release build: \(configured)")
        }
        XCTAssertEqual(url.scheme, "https")
        #endif
    }

    /// The address a Release build carries is one this code takes as live,
    /// whole: scheme, host and path as written, nothing added.
    func testTheReceiversAddressIsLive() throws {
        let shipped = "https://crash.waddle.page/v1/crash-report"
        guard case .url(let url) = CrashReportEndpoint.resolve(configured: shipped, testOverride: nil) else {
            return XCTFail("the receiver's address resolves to no endpoint")
        }
        XCTAssertEqual(url.absoluteString, shipped)
        let request = try XCTUnwrap(CrashReportSender.request(to: url, name: "n", note: "", report: "r"))
        XCTAssertEqual(request.url?.absoluteString, shipped)
        XCTAssertEqual(request.httpMethod, "POST")
        // A test launch aimed at it is aimed nowhere: it is not loopback.
        XCTAssertEqual(CrashReportEndpoint.resolve(configured: shipped, testOverride: shipped), .nowhere)
    }
}

/// The transport stub: answers every request the way the test says, and
/// keeps each request it saw, body included.
final class CrashReportStubProtocol: URLProtocol {
    enum Reply {
        case status(Int)
        case redirect(to: String)
        case fail(URLError.Code)
        /// No response at all, until the request times out.
        case silence
    }

    struct Seen {
        let url: String
        let method: String
        let headers: [String: String]
        let body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var reply: Reply = .status(204)
    nonisolated(unsafe) private static var seen: [Seen] = []

    static func reset(_ reply: Reply = .status(204)) {
        lock.withLock { self.reply = reply; seen = [] }
    }

    static func answer(_ reply: Reply) { lock.withLock { self.reply = reply } }
    static var requests: [Seen] { lock.withLock { seen } }

    static func sender(requestTimeout: TimeInterval = 10, totalTimeout: TimeInterval = 15) -> CrashReportSender {
        CrashReportSender(makeConfiguration: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [CrashReportStubProtocol.self]
            return configuration
        }, requestTimeout: requestTimeout, totalTimeout: totalTimeout)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // A session hands a protocol the body as a stream.
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else { break }
                body.append(buffer, count: read)
            }
            stream.close()
        }
        let reply: Reply = Self.lock.withLock {
            Self.seen.append(Seen(url: request.url?.absoluteString ?? "", method: request.httpMethod ?? "",
                                  headers: request.allHTTPHeaderFields ?? [:], body: body))
            return Self.reply
        }
        guard let url = request.url else { return }
        switch reply {
        case .status(let status):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "text/plain"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .redirect(let target):
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": target])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: target)!),
                                redirectResponse: response)
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .silence:
            break
        }
    }

    override func stopLoading() {}
}

final class CrashReportSenderTests: XCTestCase {
    private let endpoint = CrashReportEndpoint.url(URL(string: "https://reports.example.com/v1/crash-report")!)

    override func setUp() { CrashReportStubProtocol.reset() }

    /// 7. A POST with the JSON content type whose body has exactly the
    /// members `schema`, `name`, `note` and `report`; the report byte for
    /// byte; the fixed headers and no cookie; no identifier anywhere.
    @MainActor
    func testTheRequestCarriesOnlyWhatTheSheetShowed() async throws {
        let report = CrashPayloadFixture.report
        let sent = await CrashReportStubProtocol.sender()
            .send(name: "  Pinky \n", note: "on E1M3, opening the red door", report: report, to: endpoint)
        XCTAssertTrue(sent)

        XCTAssertEqual(CrashReportStubProtocol.requests.count, 1)
        let request = try XCTUnwrap(CrashReportStubProtocol.requests.first)
        XCTAssertEqual(request.url, "https://reports.example.com/v1/crash-report")
        XCTAssertEqual(request.method, "POST")

        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["schema", "name", "note", "report"])
        XCTAssertEqual(body["schema"] as? Int, 1)
        XCTAssertEqual(body["name"] as? String, "Pinky")
        XCTAssertEqual(body["note"] as? String, "on E1M3, opening the red door")
        XCTAssertEqual((body["report"] as? String).map { Data($0.utf8) }, Data(report.utf8))
        XCTAssertLessThanOrEqual(request.body.count, 32 * 1024)

        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        XCTAssertEqual(request.headers["User-Agent"], "Waddle")
        XCTAssertEqual(request.headers["Accept-Language"], "*")
        XCTAssertEqual(request.headers["Accept"], "*/*")
        // Nothing but the fixed set and what describes the body itself.
        let allowed: Set<String> = ["content-type", "user-agent", "accept-language", "accept", "content-length"]
        XCTAssertEqual(Set(request.headers.keys.map { $0.lowercased() }).subtracting(allowed), [])

        // The unit tests run inside the app, so this is the id the app
        // itself would have.
        let vendorID = try XCTUnwrap(UIDevice.current.identifierForVendor?.uuidString)
        let everything = (String(data: request.body, encoding: .utf8) ?? "")
            + request.headers.map { "\($0.key): \($0.value)" }.joined(separator: "\n") + request.url
        XCTAssertFalse(everything.localizedCaseInsensitiveContains(vendorID))
        XCTAssertFalse(everything.localizedCaseInsensitiveContains(UIDevice.current.name))
    }

    /// 8. Any `2xx` is a sent report.
    func testA2xxIsSuccess() async {
        for status in [204, 200, 299] {
            CrashReportStubProtocol.reset(.status(status))
            let sent = await CrashReportStubProtocol.sender().send(name: "n", note: "", report: "r", to: endpoint)
            XCTAssertTrue(sent, "\(status)")
            XCTAssertEqual(CrashReportStubProtocol.requests.count, 1)
        }
    }

    /// 9. Another status, a redirect, a dropped connection and a timeout
    /// are each a failed send of exactly one request: nothing is followed
    /// and nothing is tried again.
    func testEveryOtherOutcomeIsOneFailedRequest() async throws {
        let failures: [(String, CrashReportStubProtocol.Reply)] = [
            ("500", .status(500)), ("429", .status(429)), ("404", .status(404)), ("301", .status(301)),
            ("redirect", .redirect(to: "https://elsewhere.example.com/collect")),
            ("dropped", .fail(.networkConnectionLost)), ("offline", .fail(.notConnectedToInternet)),
            ("timeout", .silence),
        ]
        for (name, reply) in failures {
            CrashReportStubProtocol.reset(reply)
            let started = Date()
            let sent = await CrashReportStubProtocol.sender(requestTimeout: 1, totalTimeout: 2)
                .send(name: "n", note: "", report: "r", to: endpoint)
            XCTAssertFalse(sent, name)
            XCTAssertLessThan(Date().timeIntervalSince(started), 10, name)
            // Long enough for a retry or a followed redirect to show.
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(CrashReportStubProtocol.requests.map(\.url),
                           ["https://reports.example.com/v1/crash-report"], name)
        }
    }

    /// The timeouts the app uses, and no waiting for a connection.
    func testTheAppsTimeouts() {
        let sender = CrashReportSender()
        XCTAssertEqual(sender.requestTimeout, 10)
        XCTAssertEqual(sender.totalTimeout, 15)
    }

    /// 10. Dormant, or aimed at an override that is not loopback: no
    /// request at all. Nor with a name that is only spaces.
    func testNoRequestWithoutAnEndpointOrAName() async {
        for endpoint in [CrashReportEndpoint.dormant, .nowhere] {
            let sent = await CrashReportStubProtocol.sender().send(name: "n", note: "", report: "r", to: endpoint)
            XCTAssertFalse(sent)
        }
        let unnamed = await CrashReportStubProtocol.sender().send(name: " \n ", note: "", report: "r", to: endpoint)
        XCTAssertFalse(unnamed)
        XCTAssertEqual(CrashReportStubProtocol.requests.count, 0)
    }

    /// The limits the receiver holds: 80, 2000 and 16000, counted the
    /// strictest way, and a body of at most 32 KB.
    func testTheFieldLimits() throws {
        XCTAssertEqual(CrashReportLimits.clamp(String(repeating: "a", count: 81), to: 80).count, 80)
        XCTAssertEqual(CrashReportLimits.clamp("abc", to: 80), "abc")
        // Never through a character: 👍🏽 is four UTF-16 units.
        XCTAssertEqual(CrashReportLimits.clamp("ab👍🏽", to: 5), "ab")
        XCTAssertEqual(CrashReportLimits.name("  " + String(repeating: "n", count: 90) + "  ").count, 80)
        // The receiver trims with JavaScript's trim(), which takes U+FEFF
        // where Swift's whitespace set does not. A name it would find empty
        // is empty here, and one it would trim is sent already trimmed.
        XCTAssertEqual(CrashReportLimits.name("\u{FEFF}"), "")
        XCTAssertEqual(CrashReportLimits.name(" \u{FEFF}\n\u{FEFF} "), "")
        XCTAssertEqual(CrashReportLimits.name("\u{FEFF} Pinky \u{FEFF}"), "Pinky")
        XCTAssertEqual(CrashReportLimits.name("Pin\u{FEFF}ky"), "Pin\u{FEFF}ky")

        let url = URL(string: "https://reports.example.com/x")!
        let longNote = String(repeating: "é", count: 5000)
        let request = try XCTUnwrap(CrashReportSender.request(to: url, name: "n", note: longNote, report: "r"))
        let body = try JSONDecoder().decode(CrashReportSender.Body.self, from: try XCTUnwrap(request.httpBody))
        XCTAssertEqual(body.note.utf16.count, 2000)
        XCTAssertNil(CrashReportSender.request(to: url, name: "n", note: "",
                                               report: String(repeating: "r", count: 16_001)))
        // Within every field's limit and still too large for the body.
        XCTAssertNil(CrashReportSender.request(to: url, name: "n", note: "",
                                               report: String(repeating: "\u{1}", count: 16_000)))
    }
}

/// What the shelf says of itself, for a watch to ask.
@MainActor
private final class Shelf {
    var state = CrashReportOffer.ShelfState(sessionIsRunning: true, appIsActive: true,
                                            somethingIsPresented: false, shelfIsOnTop: true,
                                            panelIsOpen: false, presentationsAreHeld: false)
}

@MainActor
final class CrashReportOfferTests: XCTestCase {
    private var tmp: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private let endpoint = CrashReportEndpoint.url(URL(string: "https://reports.example.com/v1/crash-report")!)
    private let me = UUID()

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("crashoffer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        suite = "crashoffer-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        CrashReportStubProtocol.reset()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
        defaults.removePersistentDomain(forName: suite)
    }

    /// A launch: a new model over the same store and the same defaults.
    private func launch(endpoint: CrashReportEndpoint? = nil) -> CrashReportOffer {
        CrashReportOffer(endpoint: endpoint ?? self.endpoint, directory: tmp, defaults: defaults,
                         sender: CrashReportStubProtocol.sender(requestTimeout: 1, totalTimeout: 2))
    }

    @discardableResult
    private func plantCrash(at offset: Int = 0) throws -> URL {
        try DiagnosticsStore(directory: tmp).savePayloadData(
            try CrashPayloadFixture.data(), receivedAt: Date(timeIntervalSince1970: Double(1_770_000_000 + offset)))
    }

    /// 2. A hang-only payload and an unparsable one offer nothing.
    func testNoCrashNoOffer() throws {
        var hangOnly = try CrashPayloadFixture.json()
        hangOnly["crashDiagnostics"] = nil
        let store = DiagnosticsStore(directory: tmp)
        try store.savePayloadData(try JSONSerialization.data(withJSONObject: hangOnly), receivedAt: Date())
        try store.savePayloadData(Data("{\"crash\":true}".utf8), receivedAt: Date())
        let offer = launch()
        XCTAssertNil(offer.candidate)
        XCTAssertNil(offer.lastCrash)
        XCTAssertNil(offer.raise(for: me))
        XCTAssertNil(offer.sheetForLastCrash())
    }

    /// 3. A crash is offered once: after the sheet closes, a relaunch over
    /// the same store offers nothing. A payload saved later is offered.
    func testACrashIsOfferedOnce() throws {
        try plantCrash()
        var offer = launch()
        let sheet = try XCTUnwrap(offer.raise(for: me))
        XCTAssertEqual(sheet.report, CrashPayloadFixture.report)
        XCTAssertNil(offer.raise(for: me), "one sheet at a time")
        offer.sheetClosed(by: me)
        XCTAssertNil(offer.candidate)

        offer = launch()
        XCTAssertNil(offer.candidate, "offered again at the next launch")
        XCTAssertNotNil(offer.lastCrash, "About still has it")

        let later = try plantCrash(at: 60)
        offer.reload()
        XCTAssertEqual(offer.candidate?.key, "\(later.lastPathComponent)#0")
    }

    /// 3. The offer is recorded when the sheet goes up, not when it is
    /// answered: an app killed with the sheet open does not ask again.
    func testTheOfferIsRecordedWhenTheSheetIsRaised() throws {
        try plantCrash()
        XCTAssertNotNil(launch().raise(for: me))
        XCTAssertNil(launch().candidate)
    }

    /// Several unoffered crashes make one sheet, for the newest; the older
    /// ones count as offered.
    func testSeveralCrashesMakeOneSheetForTheNewest() throws {
        try plantCrash()
        try plantCrash(at: 60)
        let newest = try plantCrash(at: 120)
        var offer = launch()
        XCTAssertEqual(offer.raise(for: me)?.crash.key, "\(newest.lastPathComponent)#0")
        offer.sheetClosed(by: me)
        XCTAssertNil(offer.candidate)
        offer = launch()
        XCTAssertNil(offer.candidate)
    }

    /// 3. With the switch off none is offered, and the switch is kept;
    /// Last Crash Report opens it whatever the switch says. Back on, the
    /// crash it never offered is offered.
    func testTheSwitchOffOffersNothing() throws {
        try plantCrash()
        var offer = launch()
        XCTAssertTrue(offer.asks, "on by default")
        offer.asks = false
        XCTAssertNil(offer.candidate)
        XCTAssertNil(offer.raise(for: me))

        offer = launch()
        XCTAssertFalse(offer.asks)
        XCTAssertNil(offer.candidate)
        XCTAssertEqual(offer.sheetForLastCrash()?.report, CrashPayloadFixture.report)

        offer.asks = true
        XCTAssertNotNil(offer.candidate)
    }

    /// Don't Ask Again turns the switch off.
    func testDontAskAgainTurnsTheSwitchOff() throws {
        try plantCrash()
        let offer = launch()
        let sheet = try XCTUnwrap(offer.raise(for: me))
        sheet.stopAsking()
        offer.sheetClosed(by: me)
        XCTAssertFalse(launch().asks)
    }

    /// 4. The sheet goes up only over a clear shelf: no session, the app
    /// active, nothing presented, no page pushed, no panel open, no fold
    /// settling.
    func testOnlyAClearShelfTakesTheSheet() {
        let clear = CrashReportOffer.ShelfState(sessionIsRunning: false, appIsActive: true,
                                                somethingIsPresented: false, shelfIsOnTop: true,
                                                panelIsOpen: false, presentationsAreHeld: false)
        XCTAssertTrue(clear.isClear)
        var state = clear
        state.sessionIsRunning = true
        XCTAssertFalse(state.isClear)
        state = clear; state.appIsActive = false
        XCTAssertFalse(state.isClear)
        state = clear; state.somethingIsPresented = true
        XCTAssertFalse(state.isClear)
        state = clear; state.shelfIsOnTop = false
        XCTAssertFalse(state.isClear)
        // Settings or a game's page in the inspector column or the Duo's
        // lower half: on screen, and not a presentation.
        state = clear; state.panelIsOpen = true
        XCTAssertFalse(state.isClear)
        state = clear; state.presentationsAreHeld = true
        XCTAssertFalse(state.isClear)
    }

    /// 4. A waiting crash stays waiting while the shelf is covered, and its
    /// sheet goes up when the shelf is next clear.
    func testTheWatchWaitsForAClearShelf() async throws {
        try plantCrash()
        let offer = launch()
        let shelf = Shelf()
        let me = me
        let watch = Task { await offer.watch(presenter: me) { shelf.state } }
        defer { watch.cancel() }
        try await Task.sleep(for: .seconds(2))
        XCTAssertNil(offer.raised, "raised over a running session")
        XCTAssertNotNil(offer.candidate, "an offer nobody saw was recorded")

        shelf.state.sessionIsRunning = false
        let deadline = Date().addingTimeInterval(5)
        while offer.raised == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(offer.raised?.report, CrashPayloadFixture.report)
        XCTAssertEqual(offer.presenter, me)
    }

    /// A payload that arrives while the app is up wakes the watch.
    func testAPayloadThatArrivesLaterIsOffered() async throws {
        let offer = launch()
        let clear = CrashReportOffer.ShelfState(sessionIsRunning: false, appIsActive: true,
                                                somethingIsPresented: false, shelfIsOnTop: true,
                                                panelIsOpen: false, presentationsAreHeld: false)
        let me = me
        let watch = Task { await offer.watch(presenter: me) { clear } }
        defer { watch.cancel() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(offer.raised)

        try plantCrash()
        NotificationCenter.default.post(name: .diagnosticPayloadSaved, object: nil)
        let deadline = Date().addingTimeInterval(5)
        while offer.raised == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(offer.raised)
    }

    /// 6. Send is disabled while the name is empty or only spaces.
    func testSendNeedsAName() throws {
        try plantCrash()
        let sheet = try XCTUnwrap(launch().raise(for: me))
        XCTAssertEqual(sheet.name, "")
        XCTAssertFalse(sheet.canSend)
        sheet.name = "   \n"
        XCTAssertFalse(sheet.canSend)
        // Empty to the receiver, so no name here either.
        sheet.name = "\u{FEFF}"
        XCTAssertFalse(sheet.canSend)
        sheet.name = " Pinky"
        XCTAssertTrue(sheet.canSend)
    }

    /// 5. Nothing is requested by raising the sheet, filling it in, closing
    /// it, opening Last Crash Report, turning the switch, or relaunching.
    func testNoRequestBeforeSend() async throws {
        try plantCrash()
        var offer = launch()
        let sheet = try XCTUnwrap(offer.raise(for: me))
        sheet.name = "Pinky"
        sheet.note = "a note"
        sheet.fieldsChanged()
        offer.sheetClosed(by: me)
        let again = try XCTUnwrap(offer.sheetForLastCrash())
        again.name = "Pinky"
        again.fieldsChanged()
        again.stopAsking()
        offer = launch()
        offer.asks = true
        offer.reload()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(CrashReportStubProtocol.requests.count, 0)
    }

    /// 8. A `204` marks the crash sent: Send cannot be tapped twice for it,
    /// it is not offered again, and from About it reads as sent.
    func testASentCrashIsDone() async throws {
        try plantCrash()
        var offer = launch()
        let sheet = try XCTUnwrap(offer.raise(for: me))
        sheet.name = "Pinky"
        sheet.note = "red door"
        await sheet.send()
        XCTAssertEqual(sheet.status, .sent)
        XCTAssertEqual(sheet.statusText, "Sent. Thank you.")
        XCTAssertFalse(sheet.canSend)
        await sheet.send()
        XCTAssertEqual(CrashReportStubProtocol.requests.count, 1)

        let body = try JSONDecoder().decode(CrashReportSender.Body.self,
                                            from: try XCTUnwrap(CrashReportStubProtocol.requests.first).body)
        XCTAssertEqual(body, CrashReportSender.Body(name: "Pinky", note: "red door", report: sheet.report))

        offer.sheetClosed(by: me)
        offer = launch()
        XCTAssertNil(offer.candidate)
        let fromAbout = try XCTUnwrap(offer.sheetForLastCrash())
        XCTAssertEqual(fromAbout.status, .sent)
        XCTAssertFalse(fromAbout.canSend)
        await fromAbout.send()
        XCTAssertEqual(CrashReportStubProtocol.requests.count, 1)
    }

    /// 9. A failed send leaves the failure text and makes no second request
    /// by itself; the crash is offered again at the next launch, once, and
    /// a second tap of Send makes the second request.
    func testAFailedSendIsKeptAndNeverRetried() async throws {
        try plantCrash()
        for reply in [CrashReportStubProtocol.Reply.status(500), .status(429),
                      .redirect(to: "https://elsewhere.example.com/x"), .fail(.networkConnectionLost), .silence] {
            // Each outcome starts as a launch after a crash nobody has seen.
            defaults.removeObject(forKey: CrashReportLedger.statesKey)
            defaults.removeObject(forKey: CrashReportLedger.nameKey)
            CrashReportStubProtocol.reset(reply)
            var offer = launch()
            let sheet = try XCTUnwrap(offer.raise(for: me))
            sheet.name = "Pinky"
            await sheet.send()
            XCTAssertEqual(sheet.status, .failed)
            XCTAssertEqual(sheet.statusText, "Couldn't send the report. Nothing was sent. You can try again now, "
                           + "or Waddle will offer it the next time you open the app.")
            XCTAssertTrue(sheet.canSend, "the player may tap Send again")
            // However long the sheet stays open.
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(CrashReportStubProtocol.requests.count, 1, "retried by itself")

            // Not again in this launch, once the sheet has closed.
            offer.sheetClosed(by: me)
            XCTAssertNil(offer.candidate)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(CrashReportStubProtocol.requests.count, 1, "retried after closing")

            // The next launch offers it, and sends only on a tap.
            offer = launch()
            let second = try XCTUnwrap(offer.raise(for: me), "a failed send was not offered again")
            XCTAssertEqual(second.name, "", "a failed send remembered the name")
            XCTAssertEqual(CrashReportStubProtocol.requests.count, 1, "retried at launch")
            second.name = "Pinky"
            CrashReportStubProtocol.answer(.status(204))
            await second.send()
            XCTAssertEqual(second.status, .sent)
            XCTAssertEqual(CrashReportStubProtocol.requests.count, 2)
        }
    }

    /// A crash whose send failed is offered once per later launch, and Not
    /// Now on that later sheet, with no new attempt, ends it.
    func testNotNowAfterAFailedSendEndsIt() async throws {
        try plantCrash()
        CrashReportStubProtocol.reset(.status(500))
        var offer = launch()
        var sheet = try XCTUnwrap(offer.raise(for: me))
        sheet.name = "Pinky"
        await sheet.send()
        offer.sheetClosed(by: me)

        // A second failure at the next launch keeps it for the one after.
        offer = launch()
        sheet = try XCTUnwrap(offer.raise(for: me))
        sheet.name = "Pinky"
        await sheet.send()
        offer.sheetClosed(by: me)
        XCTAssertNil(offer.candidate, "offered twice in one launch")

        offer = launch()
        XCTAssertNotNil(offer.raise(for: me))
        offer.sheetClosed(by: me)
        XCTAssertNil(launch().candidate)
        XCTAssertEqual(CrashReportStubProtocol.requests.count, 2)
    }

    /// 10. Dormant: no candidate, no Last Crash Report, nothing read, and
    /// nothing recorded as offered for the day an endpoint exists.
    func testADormantBuildOffersNothing() throws {
        try plantCrash()
        let dormant = launch(endpoint: .dormant)
        XCTAssertNil(dormant.candidate)
        XCTAssertNil(dormant.lastCrash)
        XCTAssertNil(dormant.raise(for: me))
        XCTAssertNil(dormant.sheetForLastCrash())
        XCTAssertNotNil(launch().candidate)
    }

    /// 10. An override that is not loopback: the sheet works, Send fails,
    /// and no request is made anywhere.
    func testAnEndpointOfNowhereSendsNothing() async throws {
        try plantCrash()
        let sheet = try XCTUnwrap(launch(endpoint: .nowhere).raise(for: me))
        sheet.name = "Pinky"
        await sheet.send()
        XCTAssertEqual(sheet.status, .failed)
        XCTAssertEqual(CrashReportStubProtocol.requests.count, 0)
    }

    /// 11. The name is prefilled after a successful send, not after a
    /// failed or an abandoned one; clearing the field forgets it.
    func testTheNameIsRememberedOnlyAfterASend() async throws {
        try plantCrash()
        // Abandoned.
        var offer = launch()
        var sheet = try XCTUnwrap(offer.raise(for: me))
        sheet.name = "Abandoned"
        sheet.fieldsChanged()
        offer.sheetClosed(by: me)
        XCTAssertEqual(try XCTUnwrap(launch().sheetForLastCrash()).name, "")

        // Failed.
        CrashReportStubProtocol.reset(.status(500))
        sheet = try XCTUnwrap(launch().sheetForLastCrash())
        sheet.name = "Failed"
        await sheet.send()
        XCTAssertEqual(try XCTUnwrap(launch().sheetForLastCrash()).name, "")

        // Sent: trimmed, as it was sent.
        CrashReportStubProtocol.reset(.status(204))
        sheet = try XCTUnwrap(launch().sheetForLastCrash())
        sheet.name = "  Pinky "
        await sheet.send()
        try plantCrash(at: 60)
        offer = launch()
        sheet = try XCTUnwrap(offer.raise(for: me))
        XCTAssertEqual(sheet.name, "Pinky")

        // Changed without sending: the remembered one stays.
        sheet.name = "Pink"
        sheet.fieldsChanged()
        XCTAssertEqual(try XCTUnwrap(launch().sheetForLastCrash()).name, "Pinky")

        // Cleared: it is forgotten, with no send.
        sheet.name = ""
        sheet.fieldsChanged()
        XCTAssertEqual(try XCTUnwrap(launch().sheetForLastCrash()).name, "")
        XCTAssertNil(defaults.string(forKey: CrashReportLedger.nameKey))
    }

    /// The fields stop accepting text at the receiver's limits.
    func testTheFieldsStopAtTheirLimits() throws {
        try plantCrash()
        let sheet = try XCTUnwrap(launch().raise(for: me))
        sheet.name = String(repeating: "n", count: 200)
        sheet.note = String(repeating: "x", count: 5000)
        sheet.fieldsChanged()
        XCTAssertEqual(sheet.name.count, 80)
        XCTAssertEqual(sheet.note.count, 2000)
    }

    /// 12. Last Crash Report has a crash to open only when one is stored,
    /// and it is the newest.
    func testLastCrashReportIsTheNewestStoredCrash() throws {
        XCTAssertNil(launch().lastCrash)
        try plantCrash()
        let newest = try plantCrash(at: 60)
        let offer = launch()
        XCTAssertEqual(offer.lastCrash?.key, "\(newest.lastPathComponent)#0")
        XCTAssertEqual(offer.sheetForLastCrash()?.crash.key, "\(newest.lastPathComponent)#0")
    }

    /// A crash whose payload retention has pruned is forgotten too.
    func testPrunedCrashesLeaveTheLedger() throws {
        let file = try plantCrash()
        let offer = launch()
        XCTAssertNotNil(offer.raise(for: me))
        XCTAssertEqual((defaults.dictionary(forKey: CrashReportLedger.statesKey) ?? [:]).count, 1)
        try FileManager.default.removeItem(at: file)
        offer.reload()
        XCTAssertEqual((defaults.dictionary(forKey: CrashReportLedger.statesKey) ?? [:]).count, 0)
    }
}
