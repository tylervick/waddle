#if DEBUG
import UIKit

/// The capsule a screenshot puts up: "Screenshot taken", Add Note and
/// Dismiss (issue #690). Add Note opens the feedback sheet (issue #691).
///
/// In a window of its own, above SDL's and above the launcher with anything
/// it presents. The window exists only while the capsule is up, takes only
/// the touches that land on the capsule, and never becomes the key window,
/// so the game goes on underneath.
///
/// UIKit, not SwiftUI: during a session the main run loop turns only when the
/// engine pumps it, and the touch overlay is UIKit for the same reason.
@MainActor
final class FeedbackBanner {
    /// How long the offer, and then "Saved report", stays up.
    static let offerDuration: TimeInterval = 5
    static let noteDuration: TimeInterval = 2
    static let fadeDuration: TimeInterval = 0.3

    private let offerDuration: TimeInterval
    private(set) var window: FeedbackBannerWindow?
    private var expiry: Timer?

    init(offerDuration: TimeInterval = FeedbackBanner.offerDuration) {
        self.offerDuration = offerDuration
    }

    /// Puts the offer up in place of whatever is showing. `add` runs when it
    /// is taken up, with the capsule already gone, since what it opens
    /// covers the place; `dropped` when it is dismissed or times out.
    func offer(add: @escaping @MainActor () -> Void, dropped: @escaping @MainActor () -> Void) {
        let drop: @MainActor @Sendable () -> Void = { [weak self] in
            dropped()
            self?.fade()
        }
        show(FeedbackBannerContent(text: "Screenshot taken", actions: [
            .init(title: "Add Note", identifier: "feedbackAddButton", isProminent: true) { [weak self] in
                self?.hide()
                add()
            },
            .init(title: "Dismiss", identifier: "feedbackDismissButton", isProminent: false, perform: drop),
        ]), for: offerDuration, then: drop)
    }

    /// A line of text in the same place, gone after two seconds.
    func say(_ text: String) {
        show(FeedbackBannerContent(text: text, actions: []), for: Self.noteDuration) { [weak self] in
            self?.fade()
        }
    }

    func hide() {
        expiry?.invalidate()
        expiry = nil
        window?.isHidden = true
        window = nil
    }

    private func show(_ content: FeedbackBannerContent, for duration: TimeInterval,
                      then expired: @escaping @MainActor @Sendable () -> Void) {
        hide()
        guard let scene = FeedbackSnapshot.launcherWindow?.windowScene else { return }
        let window = FeedbackBannerWindow(windowScene: scene)
        window.rootViewController = FeedbackBannerController(content: content)
        // Over SDL's error box too, which is at the alert level.
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .dark
        // Not `makeKeyAndVisible`: the keyboard stays with the game.
        window.isHidden = false
        self.window = window
        UIAccessibility.post(notification: .announcement, argument: content.text)

        let timer = Timer(timeInterval: duration, repeats: false) { _ in
            MainActor.assumeIsolated { expired() }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiry = timer
    }

    private func fade() {
        expiry?.invalidate()
        guard let window else { return }
        window.isUserInteractionEnabled = false
        UIView.animate(withDuration: Self.fadeDuration, animations: { window.alpha = 0 }) { [weak self] _ in
            guard let self, self.window === window else { return }
            hide()
        }
    }
}

struct FeedbackBannerContent {
    struct Action {
        let title: String
        let identifier: String
        let isProminent: Bool
        let perform: @MainActor () -> Void
    }

    let text: String
    let actions: [Action]
}

/// Passes every touch that is not on the capsule to the windows below.
final class FeedbackBannerWindow: UIWindow {
    override var canBecomeKey: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let capsule = (rootViewController as? FeedbackBannerController)?.capsule,
              capsule.bounds.contains(capsule.convert(point, from: self)) else { return nil }
        return super.hitTest(point, with: event)
    }
}

/// Where the capsule goes, from what the system reports and nothing else.
@MainActor
enum FeedbackBannerPlacement {
    /// Below the top of the area, as the layout editor's toolbar is.
    static let topPadding = TouchLayoutEditorToolbar.topPadding
    /// Kept clear at each side of the area however large the text.
    static let sideMargin: CGFloat = 8

    /// The part of the window the capsule goes at the top of: the safe area,
    /// and on a half-open iPhone Duo only one side of the fold. With the
    /// fold across the window that is the lower half, where the controls
    /// are. Held like a book there is no lower half, and the top centre is
    /// on the fold itself, so it is the roomier side.
    static func area(bounds: CGRect, safeAreaInsets: UIEdgeInsets, hingePartiallyOpen: Bool,
                     divisions: [FoldDivision]) -> CGRect {
        let safe = bounds.inset(by: safeAreaInsets)
        if let split = HalfOpenSplit(bounds: bounds, hingePartiallyOpen: hingePartiallyOpen,
                                     divisions: divisions) {
            return safe.intersection(split.controlsArea)
        }
        guard hingePartiallyOpen,
              let fold = divisions.first(where: { $0.isActive && $0.frame.height > $0.frame.width })?.frame,
              fold.minX > safe.minX, fold.maxX < safe.maxX else { return safe }
        let left = CGRect(x: safe.minX, y: safe.minY, width: fold.minX - safe.minX, height: safe.height)
        let right = CGRect(x: fold.maxX, y: safe.minY, width: safe.maxX - fold.maxX, height: safe.height)
        return right.width > left.width ? right : left
    }

    /// Top centre of `area`, and inside it.
    static func frame(for size: CGSize, in area: CGRect) -> CGRect {
        CGRect(x: (area.midX - size.width / 2).rounded(), y: area.minY + topPadding,
               width: size.width, height: size.height)
    }
}

final class FeedbackBannerController: FeedbackOverlayController {
    /// The ways the words can stand, widest first. The first that fits
    /// between MAP and MENU is used, so those two can still be pressed.
    /// The capsule's measures, which are those of the layout editor's
    /// toolbar before it became one pill of symbols.
    private static let horizontalPadding: CGFloat = 16
    private static let columnCornerRadius: CGFloat = 22
    private static let rowSpacing: CGFloat = 18

    private enum Arrangement: CaseIterable {
        /// One line, in a capsule.
        case row
        /// The text over the two buttons.
        case twoLines
        /// One under another: the narrowest, and used when nothing fits.
        case column
    }

    let capsule = UIView()
    private let words = UIStackView()
    private let buttons = UIStackView()
    /// The fold's band turns active a moment after the hinge bends and
    /// nothing announces it, so the place is worked out again while the
    /// capsule is up. A turn of the phone comes through layout by itself.
    private var foldPoll: Timer?

    init(content: FeedbackBannerContent) {
        super.init()

        let label = UILabel()
        label.text = content.text
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.textAlignment = .center
        label.accessibilityIdentifier = "feedbackBannerText"

        words.addArrangedSubview(label)
        words.alignment = .center
        buttons.alignment = .center
        for action in content.actions { buttons.addArrangedSubview(Self.button(for: action)) }
        if !content.actions.isEmpty { words.addArrangedSubview(buttons) }

        capsule.backgroundColor = UIColor(white: 0.16, alpha: 1)
        capsule.layer.cornerCurve = .continuous
        capsule.accessibilityIdentifier = "feedbackBanner"
        // The words grow with the reader's text size up to where the longest
        // button still fits on one line across the narrowest iPhone.
        capsule.maximumContentSizeCategory = .accessibilityExtraLarge
        capsule.addSubview(words)
    }

    private static func button(for action: FeedbackBannerContent.Action) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = action.title
        configuration.baseForegroundColor = .white
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.titleTextAttributesTransformer = .init { incoming in
            var outgoing = incoming
            let body = UIFont.preferredFont(forTextStyle: .subheadline)
            outgoing.font = action.isProminent ? .systemFont(ofSize: body.pointSize, weight: .semibold) : body
            return outgoing
        }
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action.perform() })
        button.accessibilityIdentifier = action.identifier
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.minimumTapTarget).isActive = true
        return button
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(capsule)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { self.placeCapsule() }
        }
        RunLoop.main.add(timer, forMode: .common)
        foldPoll = timer
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        foldPoll?.invalidate()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        placeCapsule()
    }

    /// `WADDLE_TEST_HALF_OPEN=1`, the seam `TouchOverlayView` and
    /// `LauncherFoldReaderView` have: no simulator in CI has a hinge. The
    /// toggle that flips theirs mid-test is not followed here.
    private static let testHalfOpen =
        ProcessInfo.processInfo.environment["WADDLE_TEST_HALF_OPEN"] == "1"

    private var foldDivisions: [FoldDivision] {
        guard Self.testHalfOpen else { return view.feedbackFoldDivisions }
        return [FoldDivision(frame: CGRect(x: 0, y: view.bounds.midY - 20,
                                           width: view.bounds.width, height: 40), isActive: true)]
    }

    private func placeCapsule() {
        let area = FeedbackBannerPlacement.area(
            bounds: view.bounds, safeAreaInsets: view.safeAreaInsets,
            hingePartiallyOpen: Self.testHalfOpen || FeedbackHinge.pose == .partiallyOpen,
            divisions: foldDivisions)
        guard area.width > 0 else { return }

        let padding = CGSize(width: Self.horizontalPadding, height: 4)
        let band = TouchLayoutEditorToolbar.availableWidth(in: area.size)
        var size = CGSize.zero
        for arrangement in Arrangement.allCases {
            arrange(arrangement)
            let fitted = words.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            size = CGSize(width: fitted.width + padding.width * 2,
                          height: max(fitted.height + padding.height * 2, Theme.minimumTapTarget))
            capsule.layer.cornerRadius = arrangement == .row
                ? size.height / 2 : Self.columnCornerRadius
            if size.width <= band { break }
        }
        size.width = min(size.width, area.width - FeedbackBannerPlacement.sideMargin * 2)
        capsule.frame = FeedbackBannerPlacement.frame(for: size, in: area)
        words.frame = capsule.bounds.insetBy(dx: padding.width, dy: padding.height)
    }

    private func arrange(_ arrangement: Arrangement) {
        words.axis = arrangement == .row ? .horizontal : .vertical
        words.spacing = arrangement == .row ? Self.rowSpacing : 0
        buttons.axis = arrangement == .column ? .vertical : .horizontal
        buttons.spacing = arrangement == .column ? 0 : 10
    }
}

/// The root of a window the feedback capture puts over the app: the banner's
/// and the sheet's. Each covers the screen, so UIKit may ask its controller
/// what only the window under it knows. It answers for that window, so the
/// status bar does not come back over a session while the banner is up, the
/// safe area does not move with it, and the sheet turns only as the screen
/// under it would.
class FeedbackOverlayController: UIViewController {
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
            && !(other.rootViewController is FeedbackOverlayController) {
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
#endif
