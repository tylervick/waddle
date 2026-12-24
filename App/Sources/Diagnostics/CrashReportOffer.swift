import Foundation
import Observation
import UIKit

extension Notification.Name {
    /// Posted, on any thread, after a diagnostic payload has been written to
    /// the store: there may be a crash to offer.
    static let diagnosticPayloadSaved = Notification.Name("WaddleDiagnosticPayloadSaved")
}

/// What has become of each stored crash, the remembered name and the About
/// switch (issue #750). All of it is `UserDefaults`, on this device; the
/// report text itself is never stored, and nothing records what was sent.
struct CrashReportLedger {
    enum State: String {
        /// The sheet was raised for it (or for a newer crash, which counts
        /// for the older ones), and no send has failed since.
        case offered
        /// The last Send for it failed. Offered again once at each later
        /// launch, until a sheet for it closes with no new attempt.
        case sendFailed
        case sent
    }

    static let statesKey = "crashReportStates"
    static let nameKey = "crashReportName"
    static let asksKey = "askToSendCrashReports"

    /// Whether the name is kept on this device after a successful send, to
    /// fill the field the next time. The issue's default; false asks afresh
    /// each time and is the whole change.
    static let remembersName = true

    let defaults: UserDefaults

    private var states: [String: String] {
        defaults.dictionary(forKey: Self.statesKey) as? [String: String] ?? [:]
    }

    func state(of key: String) -> State? { states[key].flatMap(State.init) }

    func set(_ state: State, for key: String) {
        var all = states
        all[key] = state.rawValue
        defaults.set(all, forKey: Self.statesKey)
    }

    /// Forgets crashes whose payloads retention has pruned.
    func keep(only keys: Set<String>) {
        let all = states
        let kept = all.filter { keys.contains($0.key) }
        if kept.count != all.count { defaults.set(kept, forKey: Self.statesKey) }
    }

    /// On unless the player turned it off.
    var asks: Bool {
        get { defaults.object(forKey: Self.asksKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.asksKey) }
    }

    var rememberedName: String {
        get { Self.remembersName ? defaults.string(forKey: Self.nameKey) ?? "" : "" }
        nonmutating set {
            if Self.remembersName, !newValue.isEmpty {
                defaults.set(newValue, forKey: Self.nameKey)
            } else {
                defaults.removeObject(forKey: Self.nameKey)
            }
        }
    }
}

/// Decides when the crash sheet is raised, and for which crash (issue #750).
///
/// A crash is offered once, by a sheet over a clear shelf: never over a
/// game, another sheet or an alert. Several unoffered crashes make one
/// sheet, for the newest. Nothing here sends anything; `CrashReportSheetModel`
/// does, when the player taps Send.
@MainActor
@Observable
final class CrashReportOffer {
    static let shared = CrashReportOffer()

    /// Posted on the main actor when `candidate` may have changed.
    nonisolated static let candidateMayHaveChanged = Notification.Name("WaddleCrashReportCandidateMayHaveChanged")

    let endpoint: CrashReportEndpoint
    let directory: URL
    let ledger: CrashReportLedger
    let sender: CrashReportSender

    /// Every crash in the store, oldest first.
    private(set) var crashes: [StoredCrash] = []
    /// About's switch. Off means no sheet is ever raised; capture, the
    /// export and Last Crash Report are unchanged by it.
    var asks: Bool {
        didSet {
            ledger.asks = asks
            NotificationCenter.default.post(name: Self.candidateMayHaveChanged, object: self)
        }
    }
    /// The sheet this raised, while it is up, and the view that shows it.
    private(set) var raised: CrashReportSheetModel?
    private(set) var presenter: UUID?
    /// Crashes this launch has already made its one offer for.
    @ObservationIgnored private var consideredThisLaunch: Set<String> = []
    @ObservationIgnored private var arrivals: NSObjectProtocol?

    init(endpoint: CrashReportEndpoint = .current,
         directory: URL = DiagnosticsPaths.directory,
         defaults: UserDefaults = .standard,
         sender: CrashReportSender = CrashReportSender()) {
        self.endpoint = endpoint
        self.directory = directory
        self.ledger = CrashReportLedger(defaults: defaults)
        self.sender = sender
        self.asks = ledger.asks
        reload()
        // iOS delivers a payload on a thread of its own, whenever it likes.
        arrivals = NotificationCenter.default.addObserver(
            forName: .diagnosticPayloadSaved, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    /// Reads the store again. A dormant build reads nothing.
    func reload() {
        guard !endpoint.isDormant else { return }
        crashes = StoredCrash.all(in: directory)
        ledger.keep(only: Set(crashes.map(\.key)))
        NotificationCenter.default.post(name: Self.candidateMayHaveChanged, object: self)
    }

    /// The newest stored crash, for About's Last Crash Report. Nil while
    /// the feature is dormant.
    var lastCrash: StoredCrash? { endpoint.isDormant ? nil : crashes.last }

    private func awaitsAnOffer(_ crash: StoredCrash) -> Bool {
        guard !consideredThisLaunch.contains(crash.key) else { return false }
        switch ledger.state(of: crash.key) {
        case nil, .sendFailed: return true
        case .offered, .sent: return false
        }
    }

    /// The crash the next sheet would be for: the newest never offered, or
    /// whose send failed at an earlier launch. Nil when there is none, the
    /// switch is off, or the feature is dormant.
    var candidate: StoredCrash? {
        guard !endpoint.isDormant, asks else { return nil }
        return crashes.last(where: awaitsAnOffer)
    }

    /// Raises the sheet for `candidate`, to be shown by `presenter`.
    /// Recording the offer is part of raising it: every crash waiting now
    /// has had its offer, whether or not the player answers this sheet.
    @discardableResult
    func raise(for presenter: UUID) -> CrashReportSheetModel? {
        guard raised == nil, let crash = candidate else { return nil }
        for waiting in crashes where awaitsAnOffer(waiting) {
            consideredThisLaunch.insert(waiting.key)
            // An older crash whose send failed keeps that state, and its
            // offer comes at a later launch. The one on this sheet starts
            // over: closing it with no new attempt ends it.
            if ledger.state(of: waiting.key) == nil || waiting.key == crash.key {
                ledger.set(.offered, for: waiting.key)
            }
        }
        let model = CrashReportSheetModel(crash: crash, offer: self)
        raised = model
        self.presenter = presenter
        return model
    }

    /// The sheet `presenter` was showing has gone, by a button or a swipe.
    func sheetClosed(by presenter: UUID) {
        guard self.presenter == presenter else { return }
        raised = nil
        self.presenter = nil
        NotificationCenter.default.post(name: Self.candidateMayHaveChanged, object: self)
    }

    /// A sheet for the newest stored crash whatever its state and whatever
    /// the switch says: About's Last Crash Report.
    func sheetForLastCrash() -> CrashReportSheetModel? {
        lastCrash.map { CrashReportSheetModel(crash: $0, offer: self) }
    }

    /// Don't Ask Again.
    func stopAsking() { asks = false }

    // MARK: When

    /// What decides whether a sheet may go up now.
    struct ShelfState: Equatable {
        var sessionIsRunning: Bool
        var appIsActive: Bool
        /// A sheet, alert, dialog, popover or cover is up in any window.
        var somethingIsPresented: Bool
        /// The shelf is the page on screen: no game's page is pushed.
        var shelfIsOnTop: Bool
        /// A panel is open beside or under the shelf: Settings or a game's
        /// page in the inspector column of a regular-width window, or in
        /// the lower half of a half-open Duo. It is no presentation, so
        /// UIKit does not report it. The resting page the lower half shows
        /// with nothing open is not one.
        var panelIsOpen: Bool
        /// The panel's trees are being swapped (a fold) and presentations
        /// are held until it settles.
        var presentationsAreHeld: Bool

        var isClear: Bool {
            !sessionIsRunning && appIsActive && !somethingIsPresented
                && shelfIsOnTop && !panelIsOpen && !presentationsAreHeld
        }
    }

    /// How often a waiting crash asks whether the shelf is clear.
    nonisolated static let pollInterval: Duration = .milliseconds(500)

    /// Runs until cancelled: while a crash waits for its offer, asks
    /// `shelfState` every `pollInterval` and raises the sheet once the shelf
    /// has been clear twice running; with none waiting, sleeps until
    /// something changes.
    ///
    /// Asked, not told: what can be over the shelf is a dozen sheets, alerts
    /// and dialogs owned by half as many views, an engine session and UIKit
    /// transitions, and a missed "it has gone" would leave the crash waiting
    /// for ever. Twice running, because a session that ends with an error
    /// sets its alert's state in one turn and presents it in the next, and
    /// the launch pass does the same.
    func watch(presenter: UUID, shelfState: @MainActor () -> ShelfState) async {
        var wasClear = false
        while !Task.isCancelled {
            // Subscribed before the check, so a change between the check
            // and the wait is not lost.
            let changes = NotificationCenter.default.notifications(named: Self.candidateMayHaveChanged)
            guard raised == nil, candidate != nil else {
                wasClear = false
                for await _ in changes { break }
                continue
            }
            let isClear = shelfState().isClear
            if isClear, wasClear {
                raise(for: presenter)
                wasClear = false
                continue
            }
            wasClear = isClear
            try? await Task.sleep(for: Self.pollInterval)
        }
    }

    /// Whether anything is presented over any of the app's windows, asked
    /// of UIKit: it is the one place every sheet, alert, dialog and popover
    /// passes through, whichever view put it up.
    static var somethingIsPresented: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }
}

/// One crash sheet: the fields, and the one thing that sends (issue #750).
@MainActor
@Observable
final class CrashReportSheetModel: Identifiable {
    enum Status: Equatable {
        case idle
        case sending
        case failed
        case sent
    }

    static let failureText = "Couldn't send the report. Nothing was sent. You can try again now, or Waddle will offer it the next time you open the app."
    static let sentText = "Sent. Thank you."

    let crash: StoredCrash
    var name: String
    var note = ""
    private(set) var status: Status
    @ObservationIgnored private let offer: CrashReportOffer

    init(crash: StoredCrash, offer: CrashReportOffer) {
        self.crash = crash
        self.offer = offer
        self.name = offer.ledger.rememberedName
        // A crash already sent can be read again from About, not sent again.
        self.status = offer.ledger.state(of: crash.key) == .sent ? .sent : .idle
    }

    /// The exact text Send transmits.
    var report: String { crash.report }

    var isSending: Bool { status == .sending }

    /// Send needs a name, and is spent once the report has gone.
    var canSend: Bool {
        (status == .idle || status == .failed) && !CrashReportLimits.name(name).isEmpty
    }

    var statusText: String? {
        switch status {
        case .idle, .sending: return nil
        case .failed: return Self.failureText
        case .sent: return Self.sentText
        }
    }

    /// Holds the fields to what the receiver accepts, and forgets the
    /// remembered name once the player has cleared the field.
    func fieldsChanged() {
        let clampedName = CrashReportLimits.clamp(name, to: CrashReportLimits.maxNameLength)
        if clampedName != name { name = clampedName }
        let clampedNote = CrashReportLimits.clamp(note, to: CrashReportLimits.maxNoteLength)
        if clampedNote != note { note = clampedNote }
        if name.isEmpty, !offer.ledger.rememberedName.isEmpty { offer.ledger.rememberedName = "" }
    }

    /// The player tapped Send: one request. A failure is kept as a failure
    /// and nothing tries again until the player does.
    func send() async {
        guard canSend else { return }
        status = .sending
        let sentName = CrashReportLimits.name(name)
        let succeeded = await offer.sender.send(name: sentName, note: note, report: report,
                                                to: offer.endpoint)
        if succeeded {
            offer.ledger.set(.sent, for: crash.key)
            offer.ledger.rememberedName = sentName
            status = .sent
        } else {
            offer.ledger.set(.sendFailed, for: crash.key)
            status = .failed
        }
    }

    func stopAsking() { offer.stopAsking() }
}
