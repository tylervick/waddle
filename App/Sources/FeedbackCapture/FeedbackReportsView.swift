#if DEBUG
import SwiftUI
import UIKit

/// The saved feedback reports as the app shows them (issue #691): listed,
/// opened and deleted from Settings > About > Diagnostics > Feedback Reports.
@MainActor
@Observable
final class FeedbackReportList {
    private let store: FeedbackReportStore
    private(set) var entries: [FeedbackReportStore.Entry] = []

    init(store: FeedbackReportStore) {
        self.store = store
    }

    func reload() {
        entries = store.list()
    }

    func read(id: String) -> FeedbackReportStore.StoredReport? {
        try? store.read(id: id)
    }

    /// Removes each report's folder. One that is already gone is not an
    /// error: the list is read again either way.
    func delete(ids: some Sequence<String>) {
        for id in ids { try? store.delete(id: id) }
        reload()
    }

    /// Removes the whole `Feedback` folder, the hidden folder a save cut
    /// short leaves included, which is why this is offered with no report
    /// in the list too.
    func deleteAll() {
        try? store.deleteAll()
        reload()
    }
}

/// About's row, with the count, and the caption under it.
struct FeedbackReportsRow: View {
    /// True in Settings' own stack, which navigates by value.
    let navigatesByRoute: Bool
    private var reports: FeedbackReportList { FeedbackCapture.shared.reports }

    var body: some View {
        Group {
            if navigatesByRoute {
                NavigationLink(value: SettingsPresentation.Route.feedbackReports) { label }
            } else {
                NavigationLink { FeedbackReportsView() } label: { label }
            }
        }
        .accessibilityIdentifier("feedbackReportsButton")
        .onAppear { reports.reload() }
        Text("Debug builds only. Feedback reports stay on this iPhone and are not part of Export Diagnostics.")
            .font(Theme.Typography.caption)
            .foregroundStyle(Color.appSecondaryText)
    }

    private var label: some View {
        LabeledContent("Feedback Reports", value: "\(reports.entries.count)")
    }
}

struct FeedbackReportsView: View {
    private var reports: FeedbackReportList { FeedbackCapture.shared.reports }
    @State private var selection = Set<String>()
    @State private var editMode = EditMode.inactive
    @State private var confirmDeleteAll = false

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(reports.entries) { entry in
                    NavigationLink {
                        FeedbackReportDetailView(id: entry.id)
                    } label: {
                        FeedbackReportRow(entry: entry)
                    }
                    .accessibilityIdentifier("feedbackReportRow")
                    .waddleRowSurface()
                }
                .onDelete { offsets in
                    reports.delete(ids: offsets.map { reports.entries[$0].id })
                }
            } footer: {
                Text("Each report is a folder in Waddle's own storage on this iPhone. Nothing is sent.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Color.appSecondaryText)
            }
            Section {
                Button("Delete All Reports", role: .destructive) { confirmDeleteAll = true }
                    .accessibilityIdentifier("feedbackDeleteAllButton")
                    .selectionDisabled()
            }
            .waddleRowSurface()
        }
        .waddleScrollSurface()
        .navigationTitle("Feedback Reports")
        .accessibilityIdentifier("feedbackReportsList")
        .environment(\.editMode, $editMode)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode.isEditing ? "Done" : "Edit") {
                    editMode = editMode.isEditing ? .inactive : .active
                    selection = []
                }
                .disabled(reports.entries.isEmpty && !editMode.isEditing)
                .accessibilityIdentifier("feedbackEditButton")
            }
            if editMode.isEditing {
                ToolbarItem(placement: .bottomBar) {
                    Button("Delete", role: .destructive) {
                        reports.delete(ids: selection)
                        selection = []
                        editMode = .inactive
                    }
                    .disabled(selection.isEmpty)
                    .accessibilityIdentifier("feedbackDeleteSelectedButton")
                }
            }
        }
        .confirmationDialog("Delete all feedback reports?", isPresented: $confirmDeleteAll,
                            titleVisibility: .visible) {
            Button("Delete All Reports", role: .destructive) { reports.deleteAll() }
                .accessibilityIdentifier("feedbackConfirmDeleteAllButton")
        } message: {
            Text("Every report folder on this iPhone is removed.")
        }
        .onAppear { reports.reload() }
    }
}

/// One report: its picture, the note's first line, and where and when.
struct FeedbackReportRow: View {
    let entry: FeedbackReportStore.Entry

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            FeedbackReportThumbnail(file: entry.folder.appendingPathComponent(
                FeedbackReportStore.screenshotFileName))
                .frame(width: 64, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Color.appSecondaryText)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        guard let report = entry.report else { return "Unreadable report" }
        return FeedbackReportText.firstLine(of: report.note) ?? "(no note)"
    }

    private var subtitle: String {
        guard let report = entry.report else { return entry.id }
        return FeedbackReportText.summary(of: report)
    }
}

/// The words the list and the detail use for a report's state.
enum FeedbackReportText {
    /// The first line with anything on it, or nil for no note.
    static func firstLine(of note: String) -> String? {
        note.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    /// "Freedoom Phase 1 · Landscape · 7:03 PM": the screen, the window's
    /// shape and the time.
    static func summary(of report: FeedbackReport) -> String {
        [screen(report.screen), shape(report.window),
         report.createdAt.formatted(date: .abbreviated, time: .shortened)]
            .joined(separator: " · ")
    }

    static func screen(_ screen: FeedbackReport.Screen) -> String {
        switch screen {
        case .session(let name, _): name
        case .layoutEditor: "Layout editor"
        case .launcher: "Launcher"
        }
    }

    /// Portrait or landscape, by the window's own size, and half open when
    /// the hinge was.
    static func shape(_ window: FeedbackReport.Window) -> String {
        let shape = window.size.width > window.size.height ? "Landscape" : "Portrait"
        return window.hinge?.pose == .partiallyOpen ? "\(shape), half open" : shape
    }
}

/// A report's picture, read off the main thread at the size it is shown.
struct FeedbackReportThumbnail: View {
    let file: URL
    var maximumPixels: CGFloat = 256
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Spacing.xs, style: .continuous)
                .fill(Color.appSurface)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Spacing.xs, style: .continuous))
            }
        }
        .accessibilityHidden(true)
        .task(id: file) {
            let file = file, size = CGSize(width: maximumPixels, height: maximumPixels)
            image = await Task.detached(priority: .utility) {
                guard let full = UIImage(contentsOfFile: file.path) else { return nil }
                let scale = min(1, size.width / max(full.size.width, full.size.height))
                return full.preparingThumbnail(of: CGSize(width: full.size.width * scale,
                                                          height: full.size.height * scale)) ?? full
            }.value
        }
    }
}

/// One report, read-only: the picture, the note and the state it saved.
struct FeedbackReportDetailView: View {
    let id: String
    @State private var stored: FeedbackReportStore.StoredReport?
    @State private var loaded = false

    var body: some View {
        List {
            if let stored {
                Section {
                    if let screenshot = stored.screenshot {
                        FeedbackReportThumbnail(file: screenshot, maximumPixels: 1200)
                            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 320)
                            .listRowBackground(Color.clear)
                    }
                }
                Section {
                    Text(stored.report.note.isEmpty ? "(no note)" : stored.report.note)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("feedbackReportNote")
                } header: {
                    WaddleSectionHeader("Note")
                }
                .waddleRowSurface()
                Section {
                    state(stored)
                } header: {
                    WaddleSectionHeader("Saved state")
                }
                .waddleRowSurface()
            } else if loaded {
                Text("This report can't be read by this build. It can still be deleted from the list.")
                    .foregroundStyle(Color.appSecondaryText)
                    .waddleRowSurface()
            }
        }
        .waddleScrollSurface()
        .navigationTitle(stored.map { FeedbackReportText.screen($0.report.screen) } ?? "Report")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("feedbackReportDetail")
        .onAppear {
            stored = FeedbackCapture.shared.reports.read(id: id)
            loaded = true
        }
    }

    @ViewBuilder
    private func state(_ stored: FeedbackReportStore.StoredReport) -> some View {
        let report = stored.report
        let window = report.window
        LabeledContent("Taken", value: report.createdAt.formatted(date: .abbreviated, time: .standard))
        LabeledContent("Screen", value: FeedbackReportText.screen(report.screen))
        if case .session(_, let gameState) = report.screen {
            LabeledContent("Game state", value: gameState)
        }
        LabeledContent("Window", value: String(format: "%.0f × %.0f pt, %@", window.size.width,
                                                window.size.height, window.orientation.rawValue))
        LabeledContent("Safe area", value: String(format: "%.0f %.0f %.0f %.0f", window.safeArea.top,
                                                   window.safeArea.left, window.safeArea.bottom,
                                                   window.safeArea.right))
        if let hinge = window.hinge {
            LabeledContent("Hinge", value: hinge.pose.rawValue)
        }
        if let engine = window.engineState {
            LabeledContent("Engine window", value: engine)
        }
        LabeledContent("Controls", value: report.touch.scheme)
        LabeledContent("Moved buttons", value: "\(report.touch.layoutOffsets.count)")
        LabeledContent("Resized buttons", value: "\(report.touch.layoutDiameters.count)")
        LabeledContent("Weapon selector", value: report.touch.weaponSelector)
        LabeledContent("Build", value: "\(report.build.appVersion) (\(report.build.commit), \(report.build.branch))")
        LabeledContent("Device", value: "\(report.build.device), iOS \(report.build.iosVersion)")
        LabeledContent("Log tail", value: stored.breadcrumbs != nil || stored.sessionTail != nil
                       ? "Included" : "Left out")
    }
}
#endif
