import SwiftUI
import UIKit
@testable import Waddle

/// The windows the layout editor is shown in, with the insets each has
/// there, for the tests of what it puts over its canvas. The iPhone Duo's
/// insets are the order of what its status column takes, not measured.
enum TouchLayoutEditorWindows {
    struct Window {
        let name: String
        let size: CGSize
        let insets: UIEdgeInsets
        var hasHinge = false

        @MainActor var space: TouchLayoutEditorSpace {
            TouchLayoutEditorSpace(size: CGSize(width: size.width - insets.left - insets.right,
                                                height: size.height - insets.top - insets.bottom), insets: insets)
        }
        var shape: TouchLayoutShape { TouchLayoutShape(windowSize: size) }
    }

    static let phones = [
        Window(name: "iPhone 18 Pro upright", size: CGSize(width: 402, height: 874),
               insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)),
        Window(name: "iPhone 18 Pro sideways", size: CGSize(width: 874, height: 402),
               insets: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
        Window(name: "iPhone 13 mini upright", size: CGSize(width: 375, height: 812),
               insets: UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0)),
        Window(name: "iPhone 13 mini sideways", size: CGSize(width: 812, height: 375),
               insets: UIEdgeInsets(top: 0, left: 50, bottom: 21, right: 50)),
    ]
    static let duo = [
        Window(name: "closed Duo", size: CGSize(width: 466, height: 678),
               insets: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84), hasHinge: true),
        Window(name: "closed Duo, turned", size: CGSize(width: 678, height: 466),
               insets: UIEdgeInsets(top: 0, left: 84, bottom: 20, right: 0), hasHinge: true),
        Window(name: "open Duo", size: CGSize(width: 951, height: 669),
               insets: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84), hasHinge: true),
        Window(name: "open Duo, turned", size: CGSize(width: 669, height: 951),
               insets: UIEdgeInsets(top: 0, left: 84, bottom: 20, right: 0), hasHinge: true),
    ]
    static let pads = [
        Window(name: "11-inch iPad upright", size: CGSize(width: 834, height: 1210),
               insets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
        Window(name: "11-inch iPad sideways", size: CGSize(width: 1210, height: 834),
               insets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
        Window(name: "13-inch iPad upright", size: CGSize(width: 1032, height: 1376),
               insets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
        Window(name: "13-inch iPad sideways", size: CGSize(width: 1376, height: 1032),
               insets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
    ]
    static let all = phones + duo + pads

    /// What `view` takes of `offered` at `size`.
    @MainActor static func fitted(_ view: some View, _ size: DynamicTypeSize, offered: CGSize) -> CGSize {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, size)).sizeThatFits(in: offered)
    }
}
