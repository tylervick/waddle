import UIKit

/// The root of a window the app puts over everything else it shows: the
/// feedback capture's banner and sheet, and the layout editor that runs over
/// the paused game (issue #748). Each covers the screen, so UIKit may ask
/// its controller what only the window under it knows
/// (docs/learnings/an-overlay-window-that-answers-for-the-one-below-must-not-ask-the-keyboard.md).
/// It answers for that window, so the
/// status bar does not come back over a session while the banner is up, the
/// safe area does not move with it, and the sheet turns only as the screen
/// under it would.
class OverlayWindowController: UIViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The controller on top in the highest visible window under this one
    /// that is not one of these, presentations included. Only windows
    /// under it: the keyboard's, above, asks this one the same questions,
    /// and asking it back recursed until the stack ran out.
    private var below: UIViewController? {
        guard let window = view.window, let scene = window.windowScene else { return nil }
        var top: UIWindow?
        for other in scene.windows where other !== window && !other.isHidden
            && other.windowLevel <= window.windowLevel
            && !(other.rootViewController is OverlayWindowController) {
            if let top, top.windowLevel > other.windowLevel { continue }
            top = other
        }
        var controller = top?.rootViewController
        while let presented = controller?.presentedViewController, !presented.isBeingDismissed {
            controller = presented
        }
        return controller
    }

    private func below(_ child: (UIViewController) -> UIViewController?) -> UIViewController? {
        var controller = below
        while let next = controller.flatMap(child) { controller = next }
        return controller
    }

    override var prefersStatusBarHidden: Bool {
        below(\.childForStatusBarHidden)?.prefersStatusBarHidden ?? super.prefersStatusBarHidden
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        below(\.childForStatusBarStyle)?.preferredStatusBarStyle ?? super.preferredStatusBarStyle
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        below(\.childForHomeIndicatorAutoHidden)?.prefersHomeIndicatorAutoHidden
            ?? super.prefersHomeIndicatorAutoHidden
    }

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        below(\.childForScreenEdgesDeferringSystemGestures)?.preferredScreenEdgesDeferringSystemGestures
            ?? super.preferredScreenEdgesDeferringSystemGestures
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        below?.supportedInterfaceOrientations ?? super.supportedInterfaceOrientations
    }
}
