import SwiftUI
import UIKit

/// Clears a trailing safe-area inset that the inspector's column leaves on
/// the shelf after UIKit has hidden the column (issue #496), and takes down
/// a column UIKit keeps up after the model has closed it (issue #731).
///
/// UIKit saves the inspector's column (in the app's user defaults and with
/// the scene) and can bring it back at the next launch, before anything of
/// ours runs; which saved copy does it is not established. SwiftUI refuses it
/// (`ShelfPanelModel.systemSetPresented`) and UIKit hides it again, but on
/// an open iPhone Duo it sometimes leaves the content column's trailing
/// safe-area inset at the column's width (364 pt) for good: the shelf and
/// its bar stay laid out in the left of the window beside an empty band.
/// Measured on the simulator, 2026-11-28: the inspector reported hidden and
/// out of the window, the inset still 364 six seconds later, and a forced
/// layout of the split view did not change it.
///
/// Changing the content column's `additionalSafeAreaInsets` makes UIKit
/// work its safe area out again, without the column. So when no column is
/// wanted, none is showing and the content column's trailing inset is still
/// larger than the window's, this moves the additional inset by a point and
/// back on the next turn. It acts on the leftover inset, whatever brought
/// the column back. Public API only; nothing UIKit saved is touched. A
/// player sees one snap to full width about 0.45 s after the first frame,
/// with the wordmark briefly (about 30 ms) off centre during it, where
/// without it the shelf would stay squeezed until a panel next opened.
///
/// ## And the column itself, when UIKit keeps one up (issue #731)
///
/// On iOS 27.2 the column can stay up after the model has closed it. An iPad
/// window narrowed with a page open, the sheet it became swiped away, the
/// window widened: SwiftUI puts an empty column up and writes `true`, the
/// model accepts that and takes it back a frame later
/// (`ShelfPanelModel.closeStrayColumn`), which is the change SwiftUI acts
/// on, and on 27.2 it does not act on it. The binding reads false, the model
/// has nothing open, and UIKit goes on showing a 280 pt column with nothing
/// in it beside a shelf squeezed to the rest (iPad Pro 13-inch simulator,
/// 2026-12-20: in 7 of 9 logged runs on 27.2 and not in the one on 27.0;
/// all three of CI's 27.2 runs failed on it). Nothing
/// the model can write brings it down, since the binding already says what
/// it wants.
///
/// So the same check that looks for a leftover inset looks for a leftover
/// column: none wanted, one showing, and the split view is told to hide it.
/// It is the state SwiftUI already believes it is in. The check runs once
/// things have settled (`settle`), so a player sees the empty column for
/// about 0.8 s after the window widens and then the shelf takes the window.
struct ColumnInsetRepair: UIViewRepresentable {
    /// Whether the panel model wants the column up (`columnIsWanted`).
    let columnIsWanted: Bool

    func makeUIView(context: Context) -> RepairView {
        let view = RepairView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: RepairView, context: Context) {
        view.columnIsWanted = columnIsWanted
        view.scheduleCheck()
    }

    /// The split view SwiftUI's inspector is built on, and its content
    /// column, found from a view inside the shelf. Nil when there is none: a
    /// SwiftUI that no longer builds the inspector this way, in which case
    /// the repair does nothing (`ColumnInsetRepairTests` says so on every CI
    /// leg).
    ///
    /// A compact window has the split view too, collapsed, and it is found
    /// there: the check runs, and `isShowing(.inspector)` is true while the
    /// panel is up as a sheet. So the stray-column branch can act on a
    /// compact window. It does not take a wanted sheet down, because
    /// `columnIsWanted` is true for as long as the model has the panel up;
    /// after the player swipes the sheet away the check read the inspector
    /// as not showing and hid nothing (iPad window at 375 pt, 2026-12-20).
    static func contentColumn(containing view: UIView) -> (UISplitViewController, UIViewController)? {
        var responder: UIResponder? = view
        while let next = responder {
            if let split = next as? UISplitViewController {
                guard let content = split.viewController(for: .secondary), view.isDescendant(of: content.view)
                else { return nil }
                return (split, content)
            }
            responder = next.next
        }
        return nil
    }

    /// The decision, as a function a test can call.
    nonisolated static func needsRepair(columnIsWanted: Bool, columnIsShowing: Bool,
                                        contentTrailingInset: CGFloat, windowTrailingInset: CGFloat) -> Bool {
        !columnIsWanted && !columnIsShowing && contentTrailingInset > windowTrailingInset + 1
    }

    /// Whether UIKit is showing a column the model does not want: closed, or
    /// never opened, and still up once things have settled (issue #731).
    nonisolated static func columnIsStray(columnIsWanted: Bool, columnIsShowing: Bool) -> Bool {
        !columnIsWanted && columnIsShowing
    }

    final class RepairView: UIView {
        var columnIsWanted = false
        private var pending: DispatchWorkItem?
        /// Repairs since the last time nothing needed one: a guard against
        /// a nudge that does not take, which must not loop.
        private var attempts = 0
        private static let maxAttempts = 3
        /// Hides of a stray column since the last time none was up, limited
        /// the same way: a column that will not go must not be argued with
        /// for ever.
        private var strayHides = 0
        /// Long enough for UIKit to have finished hiding a column it brought
        /// back: the stray inset was there to stay by 0.8 s after launch.
        private static let settle: TimeInterval = 0.6

        override func didMoveToWindow() {
            super.didMoveToWindow()
            scheduleCheck()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            scheduleCheck()
        }

        func scheduleCheck() {
            pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.check() }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle, execute: work)
        }


        private func trailing(_ insets: UIEdgeInsets) -> CGFloat {
            effectiveUserInterfaceLayoutDirection == .rightToLeft ? insets.left : insets.right
        }

        private func check() {
            guard let window, let found = ColumnInsetRepair.contentColumn(containing: self) else { return }
            let (split, content) = found
            if ColumnInsetRepair.columnIsStray(columnIsWanted: columnIsWanted,
                                               columnIsShowing: split.isShowing(.inspector)) {
                guard strayHides < Self.maxAttempts else { return }
                strayHides += 1
                split.hide(.inspector)
                // Looked at again: for whether it went, and for the inset a
                // column can leave behind as it goes.
                scheduleCheck()
                return
            }
            strayHides = 0
            let needed = ColumnInsetRepair.needsRepair(
                columnIsWanted: columnIsWanted,
                columnIsShowing: split.isShowing(.inspector),
                contentTrailingInset: trailing(content.view.safeAreaInsets),
                windowTrailingInset: trailing(window.safeAreaInsets))
            guard needed else { attempts = 0; return }
            guard attempts < Self.maxAttempts else { return }
            attempts += 1
            let original = content.additionalSafeAreaInsets
            var nudged = original
            nudged.right += 1
            content.additionalSafeAreaInsets = nudged
            DispatchQueue.main.async {
                content.additionalSafeAreaInsets = original
            }
        }
    }
}
