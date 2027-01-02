import Foundation

/// The limits of a crash report's request, which the receiver holds too
/// (issue #753). Change them together.
enum CrashReportLimits {
    static let schema = 1
    static let maxReportLength = 16_000
    static let maxBodyBytes = 32 * 1024
}

/// Sends one crash report: one HTTPS POST per call, and nothing else, ever
/// (issue #750).
///
/// It is called only from the crash sheet's Send. It does not retry, queue,
/// or run in the background, and it follows no redirect, so a report can
/// only reach the configured host. The App Store label declares exactly
/// this: Crash Data, not linked to the player. A report sent any other way,
/// or one carrying anything that says who sent it, would make the label and
/// `PRIVACY.md` untrue.
struct CrashReportSender: Sendable {
    /// The whole body. No other member is ever added. The report is the one
    /// thing a player sends, and it is the text the sheet showed; `name` and
    /// `note` are there only because the receiver's schema 1 requires all
    /// four members, and they are the same in every report.
    struct Body: Codable, Equatable {
        var schema = CrashReportLimits.schema
        /// Always `anonymousName`.
        var name = CrashReportSender.anonymousName
        /// Always empty: the sheet has no field to type in. The receiver
        /// requires the member and accepts it empty
        /// (`Server/crash-report-receiver/src/contract.ts`).
        var note = ""
        let report: String
    }

    /// What every report carries as its `name`. Reports are anonymous: the
    /// sheet asks for no name. The receiver's schema 1 still requires the
    /// member, 1 to 80 characters long, and answers `400` without it
    /// (`Server/crash-report-receiver/src/contract.ts`), so the app sends
    /// this fixed word until the receiver accepts a report with no name.
    static let anonymousName = "anonymous"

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
    /// (a report over its limit, which `CrashReportText` never makes).
    static func request(to url: URL, report: String) -> URLRequest? {
        let body = Body(report: report)
        guard report.utf16.count <= CrashReportLimits.maxReportLength,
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
    func send(report: String, to endpoint: CrashReportEndpoint) async -> Bool {
        guard case .url(let url) = endpoint,
              let request = Self.request(to: url, report: report) else { return false }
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
