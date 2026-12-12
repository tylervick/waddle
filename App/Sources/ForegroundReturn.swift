import SwiftUI

/// Tells a return from the background apart from the other ways a scene
/// becomes active, from the scene phases as they change.
///
/// The app's phase does not go from `.background` to `.active`. It passes
/// through `.inactive` on the way back, as it does on the way out: a press
/// of the home button and a return are `active → inactive → background`,
/// then `background → inactive → active` (the breadcrumb log of an iPhone
/// 18 Pro simulator on iOS 27.0, 2026-12-12). `WaddleApp` asked for
/// `oldPhase == .background, newPhase == .active`, which never held, so
/// what it does on a return (adopting files dropped into Documents, and
/// re-reading the store for files removed there, issue #622) never ran.
/// `.inactive` alone is not a return either: Control Centre and the app
/// switcher go `active → inactive → active` with the app on screen
/// throughout.
struct ForegroundReturn {
    private var wasInBackground = false

    /// Whether this change of phase completes a return from the background.
    /// Call it with every phase the scene moves to, in order.
    mutating func isReturn(to phase: ScenePhase) -> Bool {
        switch phase {
        case .background:
            wasInBackground = true
            return false
        case .active:
            defer { wasInBackground = false }
            return wasInBackground
        default:
            return false
        }
    }
}
