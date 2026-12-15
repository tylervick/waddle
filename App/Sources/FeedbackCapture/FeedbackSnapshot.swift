#if DEBUG
import UIKit
import WoofEngine

/// The app's own picture of the window and the state that goes with it, both
/// read when the screenshot notification arrives. By the time the banner is
/// tapped the game has moved on.
struct FeedbackSnapshot: Sendable {
    let report: FeedbackReport
    let image: UIImage

    /// The picture is drawn at 2x at most. At the iPhone Duo's own 3x it is
    /// a 4 to 7 MB PNG, for a report about where things are on the screen.
    static let maximumScale: CGFloat = 2

    /// Nil only when the app has no window.
    @MainActor
    static func take(library: LibraryService?, pose: FeedbackReport.HingePose?) -> FeedbackSnapshot? {
        let session = sessionWindow
        guard let window = session ?? launcherWindow else { return nil }
        let createdAt = Date.now
        let image = picture(of: window)

        let game = library?.gameInSession.flatMap { try? library?.game(id: $0) }
        // The layout of the shape the window is in, as the session draws it.
        let split = HalfOpenSplit(bounds: window.bounds, hingePartiallyOpen: FeedbackHinge.pose == .partiallyOpen,
                                  divisions: (window.rootViewController?.view ?? window).feedbackFoldDivisions)
        var touch = FeedbackReport.TouchSetup.current(
            shape: TouchLayoutShape(windowSize: window.bounds.size, split: split))
        let screen: FeedbackReport.Screen
        if session != nil {
            // The name as the breadcrumbs have it.
            screen = .session(name: BreadcrumbEvent.sanitized(game?.name ?? "unknown"),
                              gameState: String(cString: WoofIOS_DebugGameState()))
            // A game can have its own scheme, and that is what is on screen.
            touch.scheme = TouchControlScheme.effective(override: game?.schemeOverrideRaw).rawValue
        } else {
            screen = showsLayoutEditor(window) ? .layoutEditor : .launcher
        }

        let insets = window.safeAreaInsets
        return FeedbackSnapshot(
            report: FeedbackReport(
                note: "", createdAt: createdAt, screen: screen,
                window: FeedbackReport.Window(
                    size: FeedbackReport.Size(window.bounds.size),
                    orientation: FeedbackReport.Orientation(
                        window.windowScene?.effectiveGeometry.interfaceOrientation ?? .unknown),
                    safeArea: FeedbackReport.Insets(top: insets.top, left: insets.left,
                                                    bottom: insets.bottom, right: insets.right),
                    hinge: pose.map {
                        FeedbackReport.Hinge(
                            pose: $0,
                            foldBand: (window.rootViewController?.view ?? window)
                                .feedbackFoldDivisions.first.map(FeedbackReport.FoldBand.init))
                    },
                    engineState: session == nil ? nil : String(cString: WoofIOS_DebugWindowState())),
                touch: touch, build: .current),
            image: image)
    }

    /// SDL's window, while a session has one.
    @MainActor
    private static var sessionWindow: UIWindow? {
        guard EngineSession.isRunning, let pointer = WoofIOS_GetUIWindowPointer() else { return nil }
        return Unmanaged<UIWindow>.fromOpaque(pointer).takeUnretainedValue()
    }

    /// The window the launcher, its sheets and the layout editor are in. It
    /// is the app's first, and stays under SDL's during a session.
    @MainActor
    static var launcherWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { !($0 is FeedbackBannerWindow) }
    }

    /// `drawHierarchy` is the one call that gets the engine's Metal frame;
    /// `layer.render(in:)` gives black. The banner is in another window, so
    /// it is never in the picture.
    @MainActor
    private static func picture(of window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.traitCollection.displayScale, maximumScale)
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
    }

    @MainActor
    private static func showsLayoutEditor(_ view: UIView) -> Bool {
        view is TouchLayoutEditorCanvas || view.subviews.contains(where: showsLayoutEditor)
    }
}

extension FeedbackReport.Orientation {
    init(_ orientation: UIInterfaceOrientation) {
        switch orientation {
        case .portrait: self = .portrait
        case .portraitUpsideDown: self = .portraitUpsideDown
        case .landscapeLeft: self = .landscapeLeft
        case .landscapeRight: self = .landscapeRight
        default: self = .unknown
        }
    }
}

extension UIView {
    /// The fold's band as the system reports it for this view, active or not.
    var feedbackFoldDivisions: [FoldDivision] {
        guard #available(iOS 27.1, *) else { return [] }
        return reservedRegions(kind: .division, options: [.includeInactive])
            .map { FoldDivision(frame: $0.frame, isActive: $0.isActive) }
    }
}

/// Follows the hinge while Feedback Capture is on. The system hands out a
/// reading only when a view joins a window and when the hinge moves, so one
/// has to be listening before the screenshot is taken. Sits at the back of
/// the launcher's window, which is there for the life of the app.
@MainActor
final class FeedbackHinge {
    /// Nil on a device with no hinge.
    static private(set) var pose: FeedbackReport.HingePose?
    var pose: FeedbackReport.HingePose? { Self.pose }

    private weak var view: UIView?

    func attach() {
        guard #available(iOS 27.1, *), view?.window == nil,
              let window = FeedbackSnapshot.launcherWindow else { return }
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.addInteraction(UIHingeInteraction { _, update in
            Self.pose = update.hinge.map {
                switch $0.status {
                case .closed: .closed
                case .partiallyOpen: .partiallyOpen
                case .fullyOpen: .fullyOpen
                default: .unknown
                }
            }
        })
        window.insertSubview(view, at: 0)
        self.view = view
    }
}
#endif
