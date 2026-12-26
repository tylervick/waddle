import SwiftUI

/// "Waddle closed unexpectedly": the form a crash report is sent from
/// (issue #750).
///
/// Its order is the App Store label's condition, not taste. Apple lets a
/// submission like this go undeclared only when the name is displayed in
/// the form beside the data, it is clear what is collected, and the player
/// chooses each time. So the name is at the top and required, the report is
/// shown whole and is the exact text sent, one line names everything Send
/// transmits, and nothing leaves without a tap on Send.
struct CrashReportSheet: View {
    @Bindable var model: CrashReportSheetModel
    /// Closes the sheet. The presenter owns its state.
    let close: () -> Void

    static let title = "Waddle closed unexpectedly"
    static let introduction = "iOS saved a report of what the app was doing. You can send it to Waddle's developer. Nothing has been sent, and nothing is sent unless you tap Send."
    static let nameFootnote = "A nickname is fine. It is sent with the report."
    static let notePlaceholder = "What were you doing? (optional)"
    static let whatIsSent = "Send transmits your name, your note and the report above to Waddle's developer, and nothing else."
    /// How long "Sent. Thank you." stays up before the sheet closes.
    static let sentLinger: Duration = .milliseconds(1500)

    private enum Field { case name, note }
    @FocusState private var focus: Field?
    /// Send succeeded while this sheet was up.
    @State private var sentHere = false

    private var fieldsAreLocked: Bool { model.isSending || model.status == .sent }

    var body: some View {
        ScrollView {
            // Not lazy: every field and button is in the tree at once, for
            // VoiceOver's order and for a UI test
            // (docs/learnings/lazy-form-hides-rows-from-uitests.md).
            VStack(alignment: .leading, spacing: Theme.Spacing.base) {
                Text(Self.title)
                    .font(Theme.Typography.heroTitle)
                    .accessibilityAddTraits(.isHeader)
                Text(Self.introduction)
                    .font(Theme.Typography.secondary)

                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Your name")
                        .font(Theme.Typography.sectionHeader)
                    TextField("Your name", text: $model.name)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.nickname)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($focus, equals: .name)
                        .disabled(fieldsAreLocked)
                        .accessibilityIdentifier("crashReportName")
                    Text(Self.nameFootnote)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Color.appSecondaryText)
                }

                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("The report")
                        .font(Theme.Typography.sectionHeader)
                    ScrollView {
                        Text(verbatim: model.report)
                            .font(Theme.Typography.mono)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.Spacing.sm)
                            .accessibilityIdentifier("crashReportText")
                    }
                    .frame(maxHeight: 260)
                    .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 8))
                }

                TextField(Self.notePlaceholder, text: $model.note, axis: .vertical)
                    .lineLimit(2...6)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .focused($focus, equals: .note)
                    .disabled(fieldsAreLocked)
                    .accessibilityIdentifier("crashReportNote")

                if let status = model.statusText {
                    Text(status)
                        .font(Theme.Typography.secondary.weight(.semibold))
                        .foregroundStyle(model.status == .failed ? Color.appWarning : Color.primary)
                        .accessibilityIdentifier("crashReportStatus")
                }

                Text(Self.whatIsSent)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Color.appSecondaryText)

                Button {
                    Task { await model.send() }
                } label: {
                    HStack(spacing: Theme.Spacing.sm) {
                        if model.isSending { ProgressView() }
                        Text(model.isSending ? "Sending…" : "Send")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.waddlePrimary)
                .disabled(!model.canSend)
                .accessibilityIdentifier("crashReportSend")

                Button {
                    close()
                } label: {
                    Text("Not Now").frame(maxWidth: .infinity)
                }
                .buttonStyle(.waddleSecondary)
                .disabled(model.isSending)
                .accessibilityIdentifier("crashReportNotNow")

                Button("Don't Ask Again") {
                    model.stopAsking()
                    close()
                }
                .frame(maxWidth: .infinity, minHeight: Theme.minimumTapTarget)
                .disabled(model.isSending)
                .accessibilityIdentifier("crashReportDontAsk")
            }
            .padding(Theme.Spacing.base)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.appBackground)
        .accessibilityIdentifier("crashReportSheet")
        // A send in flight finishes or fails with the sheet still up, so
        // the player sees which.
        .interactiveDismissDisabled(model.isSending)
        .onChange(of: model.name) { model.fieldsChanged() }
        .onChange(of: model.note) {
            // A field that grows downward takes Return as a new line, and
            // the keyboard would stay over Send. Return ends the note here,
            // as Done ends the name; a pasted note keeps its lines.
            if focus == .note, model.note.hasSuffix("\n") {
                model.note.removeLast()
                focus = nil
            }
            model.fieldsChanged()
        }
        // Only a report sent from this sheet closes it: one already sent,
        // opened again from About, stays to be read. The wait is the view's
        // own task, so a sheet closed by hand in the meantime takes it along
        // and it cannot close the next sheet.
        .onChange(of: model.status) { _, status in
            if status == .sent { sentHere = true }
        }
        .task(id: sentHere) {
            guard sentHere else { return }
            try? await Task.sleep(for: Self.sentLinger)
            if !Task.isCancelled { close() }
        }
    }
}

/// Raises the crash sheet over the shelf when a crash is waiting and the
/// shelf is clear (`CrashReportOffer.watch`). On the shelf, which knows
/// whether a game's page is pushed over it and whether a panel is open.
struct CrashReportOfferModifier: ViewModifier {
    let library: LibraryService
    let shelfIsOnTop: Bool
    let panelIsOpen: Bool
    let presentationsAreHeld: Bool

    private var offer: CrashReportOffer { .shared }
    /// Which window's shelf this is: one sheet, on the shelf that raised it.
    @State private var presenter = UUID()

    private struct Inputs: Equatable {
        let shelfIsOnTop: Bool
        let panelIsOpen: Bool
        let presentationsAreHeld: Bool
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { offer.presenter == presenter ? offer.raised : nil },
                set: { if $0 == nil { offer.sheetClosed(by: presenter) } }
            )) { model in
                CrashReportSheet(model: model) { offer.sheetClosed(by: presenter) }
            }
            // Started again when what the shelf knows changes; the rest is
            // asked each time.
            .task(id: Inputs(shelfIsOnTop: shelfIsOnTop, panelIsOpen: panelIsOpen,
                             presentationsAreHeld: presentationsAreHeld)) {
                guard !offer.endpoint.isDormant else { return }
                let library = library
                let shelfIsOnTop = shelfIsOnTop
                let panelIsOpen = panelIsOpen
                let presentationsAreHeld = presentationsAreHeld
                await offer.watch(presenter: presenter) {
                    CrashReportOffer.ShelfState(
                        sessionIsRunning: EngineSession.isRunning || library.gameInSession != nil,
                        appIsActive: UIApplication.shared.applicationState == .active,
                        somethingIsPresented: CrashReportOffer.somethingIsPresented,
                        shelfIsOnTop: shelfIsOnTop,
                        panelIsOpen: panelIsOpen,
                        presentationsAreHeld: presentationsAreHeld)
                }
            }
    }
}

/// About's two rows under Diagnostics: the switch, and the newest stored
/// crash. Neither exists while the feature is dormant.
struct CrashReportAboutRows: View {
    let open: (CrashReportSheetModel) -> Void

    private var offer: CrashReportOffer { .shared }
    /// Read once, when About appears. A row that came or went while the
    /// list is up would be a row inserted into or deleted from a section
    /// carrying `waddleRowSurface()`, which crashed UIKit on iOS 27.2
    /// (docs/learnings/list-row-background-is-a-row-trait.md).
    @State private var hasCrash = CrashReportOffer.shared.lastCrash != nil

    var body: some View {
        if !offer.endpoint.isDormant {
            Toggle("Ask to Send Crash Reports", isOn: Bindable(offer).asks)
                .accessibilityIdentifier("askCrashReportsToggle")
            if hasCrash {
                Button("Last Crash Report") {
                    if let model = offer.sheetForLastCrash() { open(model) }
                }
                .accessibilityIdentifier("lastCrashReportRow")
            }
        }
    }
}

#if DEBUG
import notify

/// Test-only seams, same `WADDLE_*` family as `WaddleApp.init`'s; compiled
/// out of Release. Neither `MXDiagnosticPayload` nor `MXCrashDiagnostic` has
/// a public initializer and the simulator delivers none, so a UI test plants
/// a payload's JSON in the store the way the subscriber would have.
enum CrashReportTestSeams {
    /// Removes every stored diagnostic payload and the feature's defaults.
    static let resetKey = "WADDLE_TEST_CRASH_REPORT_RESET"
    /// A payload's `jsonRepresentation()`, base64 encoded, saved at launch.
    static let payloadKey = "WADDLE_TEST_CRASH_PAYLOAD"
    /// Set beside it: the payload is saved when the test posts
    /// `deliverNotification` instead, as iOS delivers one while the app is
    /// already up, over whatever is on screen then.
    static let payloadOnSignalKey = "WADDLE_TEST_CRASH_PAYLOAD_ON_SIGNAL"
    static let deliverNotification = "com.tylervick.waddle.test.deliver-crash-payload"

    static func apply(environment: [String: String] = ProcessInfo.processInfo.environment,
                      defaults: UserDefaults = .standard) {
        if environment[resetKey] != nil {
            for file in DiagnosticsStore.payloadFiles(in: DiagnosticsPaths.directory) {
                try? FileManager.default.removeItem(at: file)
            }
            for key in [CrashReportLedger.statesKey, CrashReportLedger.nameKey, CrashReportLedger.asksKey] {
                defaults.removeObject(forKey: key)
            }
        }
        guard let encoded = environment[payloadKey], let payload = Data(base64Encoded: encoded) else { return }
        if environment[payloadOnSignalKey] != nil {
            // Off the main thread, as MetricKit's own delivery is.
            var token: Int32 = 0
            notify_register_dispatch(deliverNotification, &token, .global()) { _ in
                DiagnosticsMetricSubscriber.shared.saveDiagnosticPayloadData(payload)
            }
        } else {
            DiagnosticsMetricSubscriber.shared.saveDiagnosticPayloadData(payload)
        }
    }
}
#endif
