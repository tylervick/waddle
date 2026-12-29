import Foundation

/// Where a crash report is sent, as this build is configured (issue #750).
///
/// The endpoint is the build setting `WADDLE_CRASH_REPORT_URL`
/// (`App/project.yml`), which reaches the app as `WaddleCrashReportURL` in
/// its `Info.plist`. While it is empty the whole feature is dormant: no
/// sheet, no About rows, no request. The project sets it empty for every
/// configuration. Only the shipped archive carries the receiver's address
/// (`Server/crash-report-receiver`), given to it by `Scripts/archive.sh`:
/// a Debug build is dormant unless a test aims it at loopback, and any
/// other Release build (profiling, Xcode's own) is dormant always.
/// `Scripts/check-crash-report-endpoint.sh` holds this.
enum CrashReportEndpoint: Equatable, Sendable {
    /// Nothing is configured, or what is configured is not an `https` URL:
    /// the feature does not exist in this build.
    case dormant
    /// Reports go here, and nowhere else.
    case url(URL)
    /// A test override that is not loopback (DEBUG only). The sheet works
    /// and Send fails without a request: a build aimed at a capture server
    /// must never reach the real one, so there is no fallback.
    case nowhere

    static let infoPlistKey = "WaddleCrashReportURL"
    static let testOverrideKey = "WADDLE_TEST_CRASH_REPORT_URL"

    var isDormant: Bool { self == .dormant }

    /// This launch's endpoint.
    static let current: CrashReportEndpoint = {
        let configured = Bundle.main.object(forInfoDictionaryKey: infoPlistKey) as? String
        #if DEBUG
        return resolve(configured: configured,
                       testOverride: ProcessInfo.processInfo.environment[testOverrideKey])
        #else
        return resolve(configured: configured, testOverride: nil)
        #endif
    }()

    /// `testOverride` is the launch environment's value in a DEBUG build and
    /// always nil in Release. When present it decides alone, also over an
    /// empty `configured`, which is how the tests turn the feature on.
    static func resolve(configured: String?, testOverride: String?) -> CrashReportEndpoint {
        if let testOverride {
            return loopback(testOverride).map(CrashReportEndpoint.url) ?? .nowhere
        }
        guard let url = parsed(configured), url.scheme?.lowercased() == "https" else { return .dormant }
        return .url(url)
    }

    private static func parsed(_ text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text), let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// `http://127.0.0.1[:port]/…` or `http://localhost[:port]/…`, and
    /// nothing else: no other host, no `https`, no user or password.
    private static func loopback(_ text: String) -> URL? {
        guard let url = parsed(text), url.scheme?.lowercased() == "http",
              let host = url.host(), host == "127.0.0.1" || host.lowercased() == "localhost",
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}
