import SwiftUI

extension View {
    /// Keeps the safe area still while the navigation bar minimizes under a
    /// scroll (iOS 27). A screen that lays itself out from its own height
    /// inside the safe area otherwise relays out on every frame of a scroll
    /// wherever the bar minimizes (issue #624). Nothing before iOS 27
    /// minimizes the bar, so there it changes nothing.
    @ViewBuilder
    func barMinimizationKeepsTheSafeArea() -> some View {
        if #available(iOS 27.0, *) {
            toolbarMinimizationSafeAreaAdjustment(.disabled, for: .navigationBar)
        } else {
            self
        }
    }
}
