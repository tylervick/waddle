#if DEBUG
import notify
import UIKit

/// Offers to keep a feedback report whenever the tester takes a system
/// screenshot (issue #690). Off unless Settings > Feedback Capture is on, and
/// with it off the notification is not observed at all.
///
/// The notification carries no image, so the app draws its own picture of
/// the window the moment it arrives and reads the state that goes in
/// `report.json` with it (`FeedbackSnapshot`). Nothing is written until the
/// tester taps Add to Feedback on the banner, and the game is never paused.
@MainActor
final class FeedbackCapture {
    static let shared = FeedbackCapture(store: storeForThisLaunch(), banner: bannerForThisLaunch())

    nonisolated static let userDefaultsKey = "feedbackCapture"

    /// iOS delivers the notification twice for one screenshot, back to back
    /// on the main thread (measured on an iPhone Duo;
    /// docs/learnings/a-capture-on-the-screenshot-notification-gets-the-game-frame.md).
    /// One that arrives this soon after the last was dealt with is that
    /// second delivery. Counted from the end of the capture, which itself
    /// takes tens of milliseconds, and far shorter than a person needs to
    /// take another screenshot.
    static let duplicateInterval: Duration = .milliseconds(500)

    let banner: FeedbackBanner

    private let defaults: UserDefaults
    private let center: NotificationCenter
    private let store: FeedbackReportStore
    private let now: () -> ContinuousClock.Instant
    private let takeSnapshot: (FeedbackCapture) -> FeedbackSnapshot?
    private let hinge = FeedbackHinge()
    private weak var library: LibraryService?

    private var observer: NSObjectProtocol?
    private var testTrigger: Int32?
    private var lastHandled: ContinuousClock.Instant?
    /// The capture on offer. Nil once it is added, dismissed or timed out.
    private var pending: FeedbackSnapshot?
    /// Counts captures, so a save that finishes after a newer screenshot
    /// does not write "Saved report" over that one's offer.
    private var captures = 0

    init(defaults: UserDefaults = .standard, center: NotificationCenter = .default,
         store: FeedbackReportStore, banner: FeedbackBanner = FeedbackBanner(),
         now: @escaping () -> ContinuousClock.Instant = { .now },
         takeSnapshot: @escaping (FeedbackCapture) -> FeedbackSnapshot? = { $0.snapshotOfTheScreen() }) {
        self.defaults = defaults
        self.center = center
        self.store = store
        self.banner = banner
        self.now = now
        self.takeSnapshot = takeSnapshot
    }

    /// Called once the launcher is up; a second window's call changes nothing.
    func start(library: LibraryService) {
        self.library = library
        installTestTrigger()
        settingDidChange()
    }

    /// Starts or stops observing to match the setting. The switch calls it.
    func settingDidChange() {
        guard defaults.bool(forKey: Self.userDefaultsKey) else {
            if let observer { center.removeObserver(observer) }
            observer = nil
            pending = nil
            banner.hide()
            return
        }
        hinge.attach()
        guard observer == nil else { return }
        observer = center.addObserver(forName: UIApplication.userDidTakeScreenshotNotification,
                                      object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenshotTaken() }
        }
    }

    private func screenshotTaken() {
        if let lastHandled, now() - lastHandled < Self.duplicateInterval { return }
        defer { lastHandled = now() }
        guard let snapshot = takeSnapshot(self) else { return }
        captures += 1
        pending = snapshot
        banner.offer(add: { [weak self] in self?.addToFeedback() },
                     dropped: { [weak self] in self?.pending = nil })
    }

    private func snapshotOfTheScreen() -> FeedbackSnapshot? {
        hinge.attach()
        return FeedbackSnapshot.take(library: library, pose: hinge.pose)
    }

    private func addToFeedback() {
        guard let snapshot = pending else { return }
        pending = nil
        let capture = captures
        let store = store
        Task {
            // Encoding the PNG takes 0.1 to 0.3 s on a phone: off the main
            // thread, or the game stands still for it.
            let saved = await Task.detached(priority: .userInitiated) {
                guard let png = snapshot.image.pngData() else { return false }
                return (try? store.save(snapshot.report, screenshotPNG: png)) != nil
            }.value
            guard capture == captures else { return }
            banner.say(saved ? "Saved report" : "Couldn't save the report")
        }
    }

    // MARK: Test seams

    /// The Darwin notification a UI test posts in place of a screenshot,
    /// which nothing can take in a simulator.
    nonisolated static let testScreenshotNotification = "com.tylervick.waddle.test.screenshot"

    /// Passes it on as UIKit's own, twice, as a phone does. Whether anything
    /// listens is still the setting's business.
    private func installTestTrigger() {
        guard testTrigger == nil else { return }
        var token: Int32 = 0
        let status = notify_register_dispatch(Self.testScreenshotNotification, &token, .main) { _ in
            MainActor.assumeIsolated {
                for _ in 0..<2 {
                    NotificationCenter.default.post(
                        name: UIApplication.userDidTakeScreenshotNotification,
                        object: UIApplication.shared)
                }
            }
        }
        if status == NOTIFY_STATUS_OK { testTrigger = token }
    }

    /// `WADDLE_TEST_FEEDBACK_DIR` keeps a UI test's reports in a folder the
    /// test can read, and out of the simulator's own.
    private static func storeForThisLaunch() -> FeedbackReportStore {
        guard let path = ProcessInfo.processInfo.environment["WADDLE_TEST_FEEDBACK_DIR"] else {
            return FeedbackReportStore()
        }
        return FeedbackReportStore(diagnosticsDirectory: URL(fileURLWithPath: path, isDirectory: true))
    }

    /// `WADDLE_TEST_FEEDBACK_BANNER_SECONDS` keeps the offer up that long:
    /// on a slow runner one lookup and a tap can take more than five seconds.
    private static func bannerForThisLaunch() -> FeedbackBanner {
        let seconds = ProcessInfo.processInfo.environment["WADDLE_TEST_FEEDBACK_BANNER_SECONDS"]
        return FeedbackBanner(offerDuration: seconds.flatMap(TimeInterval.init) ?? FeedbackBanner.offerDuration)
    }
}
#endif
