import SwiftUI
import UIKit

/// Hears the player dismiss the inspector's sheet (issue #579).
///
/// On a compact window the shelf's panel is the inspector's sheet, and the
/// player can swipe it away. SwiftUI reports that as `false` on the
/// inspector's binding, the same write it makes when the system takes the
/// panel down (a fold, a turn, a window changing width), and
/// `ShelfPanelModel` keeps what the panel showed across those. Kept across a
/// swipe too, the page came back as the column when the window next became
/// regular width.
///
/// UIKit tells the two apart: `presentationControllerDidDismiss` is called
/// for a dismissal the player made (a swipe, the accessibility escape) and
/// never for one made in code. It goes to the delegate of the sheet's
/// presentation controller, so this puts one there.
///
/// SwiftUI does not listen there itself, but it does write to it (measured
/// 2026-11-29, iOS 27.0). The sheet is a `PresentationHostingController`
/// under a form sheet controller whose delegate is nil. On an iPad window
/// narrowed, a delegate set as the sheet went up was still there when the
/// sheet was swiped. On an iPhone 18 Pro Max turned to portrait it was nil
/// again a third of a second later, after the inspector's own `true`, and
/// the swipe was reported to nobody. So what is installed watches the
/// property and puts itself back when something else is written. And since
/// a controller has only the one delegate, it is a relay: it passes every
/// message on to whatever delegate was written, if any, and reports the
/// player's dismissal first. It holds that delegate weakly, as the
/// controller did, and the controller owns the relay.
///
/// It sits inside the panel's content and looks at the view controller that
/// content is in. As a column that controller is not presented, and nothing
/// is done. If SwiftUI stops presenting the inspector's sheet through a
/// presentation controller, there is nowhere to listen, the model hears
/// nothing, and a swiped sheet is kept as before: `PanelSheetDismissalTests`
/// fails on every leg, and `SwipedPanelTests` on the iPad's.
struct PanelSheetDismissal: UIViewRepresentable {
    /// Which opening of the panel the sheet shows
    /// (`ShelfPanelModel.opening`).
    let opening: Int
    /// Called on the main actor when the player has dismissed the sheet,
    /// before a delegate the relay wraps hears of it, with the opening the
    /// sheet was showing.
    let onDismissedByPlayer: @MainActor (Int) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.opening = opening
        view.onDismissedByPlayer = onDismissedByPlayer
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.opening = opening
        view.onDismissedByPlayer = onDismissedByPlayer
        view.install()
    }

    final class ProbeView: UIView {
        var opening = 0
        var onDismissedByPlayer: @MainActor (Int) -> Void = { _ in }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            install()
        }

        /// Puts the relay on the presentation controller of the sheet this
        /// view is in, if it is in one and the relay is not there already.
        /// Asked again at every update: SwiftUI may set its delegate after
        /// this view has reached the window, or set it again.
        ///
        /// The report says which opening the sheet was showing, as of the
        /// last time this was asked while the sheet was up. Not once the
        /// sheet is on its way out: a panel opened again while a swiped
        /// sheet is still leaving updates this view too, and that sheet's
        /// report must go on naming the opening it showed.
        func install() {
            guard window != nil, let presented = Self.presentedController(containing: self),
                  !presented.isBeingDismissed,
                  let controller = presented.presentationController else { return }
            let shown = opening
            PanelSheetDismissal.install(on: controller) { [weak self] in self?.onDismissedByPlayer(shown) }
        }

        /// The presented view controller this view is inside, or nil when
        /// it is in none (the inspector as a column).
        static func presentedController(containing view: UIView) -> UIViewController? {
            var responder: UIResponder? = view
            while let next = responder {
                if let controller = next as? UIViewController {
                    var top = controller
                    while let parent = top.parent { top = parent }
                    return top.presentingViewController == nil ? nil : top
                }
                responder = next.next
            }
            return nil
        }
    }

    private static var relayKey: UInt8 = 0

    /// Wraps `controller`'s delegate in a relay that calls `report` when the
    /// player dismisses the presentation. A relay already in place gets the
    /// new `report`. With no delegate to wrap the relay is the delegate.
    @MainActor
    static func install(on controller: UIPresentationController, report: @escaping @MainActor () -> Void) {
        if let relay = objc_getAssociatedObject(controller, &relayKey) as? Relay {
            relay.report = report
            relay.takeTheDelegatesPlace(on: controller)
            return
        }
        let relay = Relay(report: report)
        // The controller's `delegate` is weak; this is what keeps the relay
        // for as long as the controller.
        objc_setAssociatedObject(controller, &relayKey, relay, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        relay.takeTheDelegatesPlace(on: controller)
        relay.watch(controller)
    }

    /// Stands in for a presentation controller's delegate: answers for
    /// every selector the wrapped delegate answers for and forwards it
    /// there, and reports the player's dismissal on the way through.
    ///
    /// The forwarding has one hazard, which cannot arise today. The wrapped
    /// delegate is held weakly, as the controller held it. If UIKit noted
    /// which selectors its delegate answers when the delegate was set, and
    /// the wrapped delegate were then released, a message UIKit still
    /// believed in would reach the relay with nowhere to go, and raise
    /// where the bare weak delegate would have swallowed it. Nothing is
    /// ever wrapped now: the inspector's sheet has no delegate and SwiftUI
    /// writes only nil (`PanelSheetDismissalTests` fails if that changes,
    /// which is the moment to settle this: whether UIKit does note them
    /// was not tested).
    final class Relay: NSObject, UISheetPresentationControllerDelegate {
        private(set) weak var wrapped: (any UIAdaptivePresentationControllerDelegate)?
        var report: @MainActor () -> Void
        private var observation: NSKeyValueObservation?

        init(report: @escaping @MainActor () -> Void) {
            self.report = report
        }

        /// Makes this the controller's delegate, around whatever is there.
        @MainActor
        func takeTheDelegatesPlace(on controller: UIPresentationController) {
            guard controller.delegate !== self else { return }
            wrapped = controller.delegate
            controller.delegate = self
        }

        /// Puts the relay back whenever something else is written to the
        /// controller's delegate, around what was written. SwiftUI does
        /// write to it: see the type's comment.
        @MainActor
        func watch(_ controller: UIPresentationController) {
            observation = controller.observe(\.delegate) { [weak self] controller, _ in
                MainActor.assumeIsolated { self?.takeTheDelegatesPlace(on: controller) }
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            report()
            wrapped?.presentationControllerDidDismiss?(presentationController)
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (wrapped?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if let wrapped, wrapped.responds(to: selector) { return wrapped }
            return super.forwardingTarget(for: selector)
        }
    }
}

