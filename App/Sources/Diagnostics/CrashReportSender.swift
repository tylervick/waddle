import Foundation

/// The limits of a crash report's request, which the receiver holds too
/// (issue #753). Change them together.
enum CrashReportLimits {
    static let schema = 1
    static let maxNameLength = 80
    static let maxNoteLength = 2000
    static let maxReportLength = 16_000
    static let maxBodyBytes = 32 * 1024

    /// `text` cut to at most `limit` UTF-16 code units, never through the
    /// middle of a character. UTF-16 because it is the largest of the ways
    /// a receiver might count a string's length (code units, code points,
    /// characters), so text that passes here passes any of them.
    static func clamp(_ text: String, to limit: Int) -> String {
        guard text.utf16.count > limit else { return text }
        var cut = text
        while cut.utf16.count > limit { cut.removeLast() }
        return cut
    }

    /// What is trimmed from a name's ends: Swift's whitespace and newlines,
    /// and U+FEFF, which they leave out and the receiver's `trim()` takes.
    /// Without it a pasted name of nothing but U+FEFF was a name here and
    /// empty there, so Send was offered and refused with `400` every time
    /// (`Server/crash-report-receiver/README.md`, "The name's trimming").
    private static let nameTrim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))

    /// The name as it is sent: trimmed, then cut to the limit. Empty
    /// whenever the receiver would find it empty.
    static func name(_ typed: String) -> String {
        clamp(typed.trimmingCharacters(in: nameTrim), to: maxNameLength)
    }
}

/// Sends one crash report: one HTTPS POST per call, and nothing else, ever
/// (issue #750).
///
/// It is called only from the crash sheet's Send. It does not retry, queue,
/// or run in the background, and it follows no redirect, so a report can
/// only reach the configured host. Every one of those is a condition of the
/// App Store label staying "Data Not Collected"; see the issue's table
/// before changing any.
struct CrashReportSender: Sendable {
    /// The whole body. No other member is ever added: what is sent is what
    /// the sheet showed.
    struct Body: Codable, Equatable {
        var schema = CrashReportLimits.schema
        let name: String
        let note: String
        let report: String
    }

    /// Tests hand in a configuration whose `protocolClasses` stub the
    /// network; the app uses a plain ephemeral one.
    var makeConfiguration: @Sendable () -> URLSessionConfiguration = { .ephemeral }
    /// How long the server may stay silent.
    var requestTimeout: TimeInterval = 10
    /// How long the whole send may take.
    var totalTimeout: TimeInterval = 15

    /// The fixed headers: `LinkDownloader`'s, which `PRIVACY.md` lists, and
    /// the two that describe the body and the answer.
    static let requestHeaders: [String: String] = LinkDownloader.requestHeaders.merging([
        "Accept": "*/*",
        "Content-Type": "application/json",
    ]) { _, new in new }

    /// The request for one report, or nil when it would break the contract
    /// (an empty name, or a body over the size limit, which the sheet's
    /// field limits already rule out).
    static func request(to url: URL, name: String, note: String, report: String) -> URLRequest? {
        let body = Body(name: CrashReportLimits.name(name),
                        note: CrashReportLimits.clamp(note, to: CrashReportLimits.maxNoteLength),
                        report: report)
        guard !body.name.isEmpty, report.utf16.count <= CrashReportLimits.maxReportLength,
              let data = try? JSONEncoder().encode(body),
              data.count <= CrashReportLimits.maxBodyBytes else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = data
        request.httpShouldHandleCookies = false
        for (field, value) in requestHeaders { request.setValue(value, forHTTPHeaderField: field) }
        return request
    }

    /// Makes the one request. True for any `2xx`; false for everything
    /// else: another status, a redirect, a timeout, any transport error, or
    /// an endpoint that is not a URL to send to.
    func send(name: String, note: String, report: String, to endpoint: CrashReportEndpoint) async -> Bool {
        guard case .url(let url) = endpoint,
              let request = Self.request(to: url, name: name, note: note, report: report) else { return false }
        let configuration = LinkDownloader.hardened(makeConfiguration())
        configuration.httpAdditionalHeaders = Self.requestHeaders
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = totalTimeout
        // With no network the send fails at once; it never waits to go out
        // later, when the player is no longer looking at the sheet.
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard let (_, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return false }
        return (200..<300).contains(status)
    }
}

/// A redirect is answered with "no": the task ends with the `3xx` itself,
/// which `send` counts as a failure.
private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
