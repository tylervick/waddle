#if DEBUG
import SwiftUI
import UIKit

/// What the feedback sheet is editing: the capture taken with the
/// screenshot, and what the tester has typed and chosen so far (issue #691).
///
/// Held by `FeedbackCapture` for as long as the sheet is open, not by the
/// view, so a turn of the phone or a fold that builds the view again keeps
/// the note (docs/learnings/a-phones-turn-rebuilds-a-sheet-and-the-cover-over-it.md).
@MainActor
@Observable
final class FeedbackDraft {
    let snapshot: FeedbackSnapshot
    var note = ""
    /// The breadcrumbs and the session log's tail. On unless the tester
    /// switches it off for this report.
    var includesLogTail = true

    init(snapshot: FeedbackSnapshot) {
        self.snapshot = snapshot
    }
}

/// Puts the feedback sheet up and takes it down. A protocol so the capture's
/// tests can stand in for the window.
@MainActor
protocol FeedbackSheetPresenting: AnyObject {
    func present(_ draft: FeedbackDraft, save: @escaping @MainActor () -> Void,
                 cancel: @escaping @MainActor () -> Void)
    func dismiss()
}

/// The sheet, in a window of its own over SDL's and the launcher's, as the
/// banner is: it has to come up over a game, where nothing SwiftUI presents
/// from the launcher would show. The window becomes key while the sheet is
/// up so the note can be typed, and hands that back when it goes.
///
/// A sheet presented by UIKit is not presented again when the phone turns,
/// which a SwiftUI `.sheet` over a sheet is; the draft is kept outside the
/// view all the same.
@MainActor
final class FeedbackNoteSheet: FeedbackSheetPresenting {
    private(set) var window: UIWindow?
    private weak var previousKeyWindow: UIWindow?

    func present(_ draft: FeedbackDraft, save: @escaping @MainActor () -> Void,
                 cancel: @escaping @MainActor () -> Void) {
        guard window == nil, let scene = FeedbackSnapshot.launcherWindow?.windowScene else { return }
        previousKeyWindow = scene.keyWindow
        let root = FeedbackOverlayController()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        // Over SDL's window, and under its error box, which is at the alert
        // level, and under the banner, which says "Saved report" after.
        window.windowLevel = .alert - 1
        window.overrideUserInterfaceStyle = .dark
        window.makeKeyAndVisible()
        self.window = window

        let sheet = FeedbackSheetHostingController(draft: draft, save: save, cancel: cancel)
        sheet.modalPresentationStyle = .pageSheet
        // Cancel and Save are the ways out; a swipe could lose a note.
        sheet.isModalInPresentation = true
        root.present(sheet, animated: true)
    }

    func dismiss() {
        guard let window else { return }
        self.window = nil
        let previous = previousKeyWindow
        window.rootViewController?.dismiss(animated: true) {
            window.isHidden = true
            // The game's window gets the keyboard and the gamepad back; if
            // the session ended under the sheet, the launcher's does.
            if let previous, previous.windowScene != nil, !previous.isHidden {
                previous.makeKey()
            } else {
                FeedbackSnapshot.launcherWindow?.makeKey()
            }
        }
    }
}

/// What the sheet needs from UIKit to tell its shape without the keyboard
/// (docs/learnings/the-keyboard-can-turn-a-tall-ipad-sheet-wide.md).
///
/// Inside the sheet's NavigationStack the keyboard is one more inset at the
/// bottom of the content, so SwiftUI's size leaves it out: on a 13" iPad
/// in portrait the content under the bar is 936 × 1248 pt, and 936 × 877
/// with the keyboard up, which is wider than tall. The hosting view's own
/// safe area never holds the keyboard, so whatever the content's bottom
/// inset has beyond it is the keyboard's.
@MainActor
@Observable
final class FeedbackSheetShape {
    /// The hosting view's bottom safe-area inset: the home indicator, never
    /// the keyboard.
    var bottomInset: CGFloat = 0

    /// Wider than tall as the content would be with the keyboard down,
    /// which is the test the sheet made before the keyboard was allowed for.
    func isWide(_ geometry: GeometryProxy) -> Bool {
        let keyboard = max(0, geometry.safeAreaInsets.bottom - bottomInset)
        return geometry.size.width > geometry.size.height + keyboard
    }
}

/// Turns only as the screen under it would, as its window's root does.
final class FeedbackSheetHostingController: UIHostingController<FeedbackSheetView> {
    private let shape: FeedbackSheetShape

    init(draft: FeedbackDraft, save: @escaping @MainActor () -> Void,
         cancel: @escaping @MainActor () -> Void) {
        let shape = FeedbackSheetShape()
        self.shape = shape
        super.init(rootView: FeedbackSheetView(draft: draft, shape: shape, save: save, cancel: cancel))
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder aDecoder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        let bottom = view.safeAreaInsets.bottom
        if shape.bottomInset != bottom { shape.bottomInset = bottom }
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        presentingViewController?.supportedInterfaceOrientations ?? super.supportedInterfaceOrientations
    }
}

/// The capture sheet: the picture, a note, and a list of what the report
/// will hold, with nothing in the report that is not on the list.
struct FeedbackSheetView: View {
    @Bindable var draft: FeedbackDraft
    let shape: FeedbackSheetShape
    let save: @MainActor () -> Void
    let cancel: @MainActor () -> Void
    @FocusState private var noteFocused: Bool

    static let notePlaceholder = "What felt wrong? Type, or use the keyboard's microphone to dictate."
    static let caption = "Saved on this iPhone, in Waddle's own storage. Nothing is sent anywhere. Reports are copied off later over the cable."

    /// One row of "What will be saved", in the order of the list.
    struct Item: Identifiable {
        let title: String
        let detail: String
        var id: String { title }
    }

    static let items: [Item] = [
        Item(title: "Screenshot", detail: "The app's own picture of the screen when the screenshot was taken."),
        Item(title: "Note", detail: "What you type above."),
        Item(title: "Screen", detail: "Which screen it was, and the game's state."),
        Item(title: "Touch layout", detail: "The control scheme, moved and resized buttons, and touch tuning."),
        Item(title: "Window", detail: "Its size and orientation, the safe area, and the hinge."),
        Item(title: "Build", detail: "The app and iOS versions, the device, and the build's commit."),
    ]
    static let logTailTitle = "Log tail"
    static let logTailDetail = "The last lines of the app's and the engine's logs. Can include WAD file names. Switch off to leave them out of this report."

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                if shape.isWide(geometry) {
                    // Landscape: the picture beside the note and the list.
                    // With the keyboard up there is no room for the list.
                    HStack(alignment: .top, spacing: 0) {
                        thumbnail
                            .frame(width: geometry.size.width * 0.38)
                            .padding([.leading, .top], Theme.Spacing.base)
                        form(thumbnailInside: false, list: !noteFocused)
                    }
                } else {
                    form(thumbnailInside: true, list: true)
                }
            }
            .background(Color.appBackground)
            .navigationTitle("Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancel)
                        .accessibilityIdentifier("feedbackCancelButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .tint(Color.appAccent)
                        .accessibilityIdentifier("feedbackSaveButton")
                }
            }
        }
        .accessibilityIdentifier("feedbackSheet")
    }

    private var thumbnail: some View {
        Image(uiImage: draft.snapshot.image)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: Theme.Spacing.sm, style: .continuous))
            .accessibilityLabel("Screenshot")
            .accessibilityIdentifier("feedbackThumbnail")
    }

    private func form(thumbnailInside: Bool, list: Bool) -> some View {
        Form {
            if thumbnailInside {
                Section {
                    thumbnail
                        .frame(maxWidth: .infinity, maxHeight: 200)
                        .listRowBackground(Color.clear)
                }
            }
            Section {
                TextField(Self.notePlaceholder, text: $draft.note, axis: .vertical)
                    .lineLimit(3...8)
                    .focused($noteFocused)
                    .accessibilityIdentifier("feedbackNoteField")
            } footer: {
                if !list { captionText }
            }
            if list {
                Section {
                    ForEach(Self.items) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                            Text(item.detail)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(Color.appSecondaryText)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Toggle(isOn: $draft.includesLogTail) {
                        Text(Self.logTailTitle)
                        Text(Self.logTailDetail)
                    }
                    .accessibilityIdentifier("feedbackLogTailToggle")
                } header: {
                    WaddleSectionHeader("What will be saved")
                } footer: {
                    captionText
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var captionText: some View {
        Text(Self.caption)
            .font(Theme.Typography.caption)
            .foregroundStyle(Color.appSecondaryText)
    }
}
#endif
