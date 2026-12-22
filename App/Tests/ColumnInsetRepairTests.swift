import SwiftUI
import XCTest
@testable import Waddle

/// Issue #496: what `ColumnInsetRepair` acts on, and that it can find what
/// it acts on.
@MainActor
final class ColumnInsetRepairTests: XCTestCase {
    // MARK: The decision

    /// The stray launch, as logged on an open iPhone Duo: no column wanted,
    /// none showing, and the content column still inset by the column's
    /// 364 pt where the window's own inset is 84.
    func testALeftoverColumnInsetIsRepaired() {
        XCTAssertTrue(ColumnInsetRepair.needsRepair(columnIsWanted: false, columnIsShowing: false,
                                                    contentTrailingInset: 364, windowTrailingInset: 84))
    }

    func testAnInsetThatIsTheWindowsOwnIsLeftAlone() {
        XCTAssertFalse(ColumnInsetRepair.needsRepair(columnIsWanted: false, columnIsShowing: false,
                                                     contentTrailingInset: 84, windowTrailingInset: 84))
        XCTAssertFalse(ColumnInsetRepair.needsRepair(columnIsWanted: false, columnIsShowing: false,
                                                     contentTrailingInset: 0, windowTrailingInset: 0))
    }

    /// With a panel open, or a column UIKit is still taking down, the inset
    /// is the column's and is right.
    func testAColumnThatIsWantedOrShowingKeepsItsInset() {
        XCTAssertFalse(ColumnInsetRepair.needsRepair(columnIsWanted: true, columnIsShowing: true,
                                                     contentTrailingInset: 364, windowTrailingInset: 84))
        XCTAssertFalse(ColumnInsetRepair.needsRepair(columnIsWanted: true, columnIsShowing: false,
                                                     contentTrailingInset: 364, windowTrailingInset: 84))
        XCTAssertFalse(ColumnInsetRepair.needsRepair(columnIsWanted: false, columnIsShowing: true,
                                                     contentTrailingInset: 364, windowTrailingInset: 84))
    }

    func testTheColumnIsWantedOnlyWhileOpenOnAWholeLauncher() {
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        XCTAssertFalse(model.columnIsWanted)
        model.panel = .settings
        XCTAssertTrue(model.columnIsWanted)
        model.foldChanged(isSplit: true)
        XCTAssertFalse(model.columnIsWanted, "in two halves the panel is the lower half, not a column")
        model.foldChanged(isSplit: false)
        model.panel = nil
        XCTAssertFalse(model.columnIsWanted)
    }

    // MARK: Finding the column

    /// The repair walks from a view inside the shelf up to the split view
    /// SwiftUI builds `.inspector` on, and asks it for its content column. If
    /// a later SwiftUI builds the inspector some other way, the repair finds
    /// nothing and does nothing, and the stray column of #496 can come back
    /// with nothing else noticing; this fails instead. A regular width is
    /// forced, so every leg looks for the column where the repair's work
    /// is. (A compact window has the split view as well, collapsed, with the
    /// inspector as a sheet.)
    func testTheRepairFindsTheInspectorsContentColumn() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let marker = MarkerView()
        let host = UIHostingController(rootView: NavigationStack {
            Color.clear.background { MarkerRepresentable(view: marker) }
        }
        .inspector(isPresented: .constant(false)) { Text("panel") })
        host.traitOverrides.horizontalSizeClass = .regular
        let keyBefore = scene.keyWindow
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            keyBefore?.makeKey()
        }
        let end = Date().addingTimeInterval(1)
        repeat {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        } while Date() < end

        XCTAssertNotNil(marker.window, "the marker never reached the window; the case proves nothing")
        let found = ColumnInsetRepair.contentColumn(containing: marker)
        XCTAssertNotNil(found, "no split view with a content column above the shelf: the repair would do nothing")
    }
}

extension ColumnInsetRepairTests {
    /// The repair is only any use inside the shelf's content column, which
    /// is where `ShelfStack` puts it. Nothing CI runs can show the stray
    /// itself, so without this, taking the repair off the shelf (or moving
    /// it outside the column) would leave every test green and bring #496
    /// back. This hosts the app's own `ShelfStack` in a regular-width window
    /// and looks for the repair's view inside the column.
    func testTheShelfStackCarriesTheRepairInsideItsContentColumn() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let fixture = ShelfPreviewFixture.factory()
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let host = UIHostingController(rootView: ShelfStack(
            library: fixture.library, importer: fixture.importer,
            lastExitCode: .constant(nil), panelModel: model))
        host.traitOverrides.horizontalSizeClass = .regular
        let keyBefore = scene.keyWindow
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            keyBefore?.makeKey()
        }
        let end = Date().addingTimeInterval(1)
        repeat {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        } while Date() < end

        let repairs = Self.views(of: ColumnInsetRepair.RepairView.self, in: window)
        XCTAssertEqual(repairs.count, 1, "the shelf's stack no longer carries ColumnInsetRepair")
        let repair = try XCTUnwrap(repairs.first)
        XCTAssertNotNil(ColumnInsetRepair.contentColumn(containing: repair),
                        "the repair is not inside the inspector's content column, where the inset is left")

        // And it is told whether a column is wanted, not given a constant:
        // a constant true would switch it off with everything above green.
        XCTAssertFalse(repair.columnIsWanted, "with nothing open the repair must be free to act")
        model.panel = .settings
        let opened = Date().addingTimeInterval(1)
        repeat {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        } while Date() < opened
        XCTAssertTrue(repair.columnIsWanted, "with a panel open the repair must leave the column's inset alone")
    }

    // MARK: A column UIKit keeps up (issue #731)

    func testAColumnShowingWithNoneWantedIsStray() {
        XCTAssertTrue(ColumnInsetRepair.columnIsStray(columnIsWanted: false, columnIsShowing: true))
        XCTAssertFalse(ColumnInsetRepair.columnIsStray(columnIsWanted: true, columnIsShowing: true),
                       "an open panel's column is not stray")
        XCTAssertFalse(ColumnInsetRepair.columnIsStray(columnIsWanted: false, columnIsShowing: false))
        XCTAssertFalse(ColumnInsetRepair.columnIsStray(columnIsWanted: true, columnIsShowing: false),
                       "a column on its way up is not stray")
    }

    /// The stray of issue #731 as UIKit has it: nothing open, the binding
    /// false, and the split view showing its inspector column all the same.
    /// On iOS 27.2 SwiftUI leaves it there after a window widens; here UIKit
    /// is asked for the column directly, which leaves the same state on any
    /// runtime. Hosted in the app's own `ShelfStack`, so it is the shelf's
    /// repair that has to take it down.
    func testAColumnLeftUpWithNothingOpenIsTakenDown() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let fixture = ShelfPreviewFixture.factory()
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: true, becameRegular: false)
        let host = UIHostingController(rootView: ShelfStack(
            library: fixture.library, importer: fixture.importer,
            lastExitCode: .constant(nil), panelModel: model))
        host.traitOverrides.horizontalSizeClass = .regular
        let keyBefore = scene.keyWindow
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            keyBefore?.makeKey()
        }
        func pump(for seconds: TimeInterval, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            repeat {
                window.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            } while Date() < end && !done()
        }
        pump(for: 1)
        let repair = try XCTUnwrap(Self.views(of: ColumnInsetRepair.RepairView.self, in: window).first)
        let (split, _) = try XCTUnwrap(ColumnInsetRepair.contentColumn(containing: repair))
        XCTAssertFalse(split.isShowing(.inspector), "a column is up before the case has begun")

        // UIKit puts the column up at the window's next layout, so it is
        // laid out and read here, before the run loop turns again. A check
        // left waiting by the set-up above is a block on the main queue: on
        // a slow runner it came due in the first turn after `show`, hid the
        // column as it should, and a guard that polled through the run loop
        // for "up" then never saw it (issue #739).
        split.show(.inspector)
        window.layoutIfNeeded()
        XCTAssertTrue(split.isShowing(.inspector), "UIKit would not put the column up; the case proves nothing")
        XCTAssertFalse(model.columnIsWanted, "the model took the column for its own; the case proves nothing")

        // In the app the check follows the model's take-back of the column,
        // which redraws the shelf (`updateUIView`). Nothing has changed in
        // this model, so the check is asked for. The wait ends when the
        // column goes; its length is only what a red run costs, and a runner
        // that stalls for seconds must not make one.
        repair.scheduleCheck()
        pump(for: 30) { !split.isShowing(.inspector) }
        XCTAssertFalse(model.columnIsWanted, "the model took the column for its own; the case proves nothing")
        XCTAssertFalse(split.isShowing(.inspector),
                       "a column nobody wants stayed up beside the shelf (issue #731)")
        XCTAssertNil(model.panel, "taking the column down opened or kept a panel")
    }

    private static func views<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        var found: [T] = []
        if let match = view as? T { found.append(match) }
        for sub in view.subviews { found += views(of: type, in: sub) }
        return found
    }
}

private final class MarkerView: UIView {}

private struct MarkerRepresentable: UIViewRepresentable {
    let view: MarkerView
    func makeUIView(context: Context) -> MarkerView { view }
    func updateUIView(_ uiView: MarkerView, context: Context) {}
}
