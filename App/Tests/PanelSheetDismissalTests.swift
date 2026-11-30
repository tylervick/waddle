import SwiftUI
import XCTest
@testable import Waddle

/// Issue #579: `PanelSheetDismissal` hears UIKit say the player dismissed
/// the inspector's sheet, and can find the sheet it listens to.
@MainActor
final class PanelSheetDismissalTests: XCTestCase {
    // MARK: The relay

    /// Stands in for SwiftUI's delegate.
    private final class Recorder: NSObject, UIAdaptivePresentationControllerDelegate {
        var log: [String] = []
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            log.append("didDismiss")
        }
        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            log.append("shouldDismiss")
            return false
        }
    }

    private func makeController() -> (UIPresentationController, UIViewController, UIViewController) {
        let presented = UIViewController()
        let presenting = UIViewController()
        return (UIPresentationController(presentedViewController: presented, presenting: presenting),
                presented, presenting)
    }

    /// The player's dismissal is reported, and before the wrapped delegate
    /// hears of it: the model has closed the panel by the time SwiftUI
    /// writes its `false`.
    func testThePlayersDismissalIsReportedBeforeTheWrappedDelegateHearsOfIt() throws {
        let (controller, presented, presenting) = makeController()
        _ = (presented, presenting)
        let recorder = Recorder()
        controller.delegate = recorder
        PanelSheetDismissal.install(on: controller) { recorder.log.append("report") }

        let delegate = try XCTUnwrap(controller.delegate)
        XCTAssertTrue(delegate is PanelSheetDismissal.Relay)
        delegate.presentationControllerDidDismiss?(controller)
        XCTAssertEqual(recorder.log, ["report", "didDismiss"])
    }

    /// Everything else the wrapped delegate answers still reaches it, and
    /// what it does not answer the relay does not claim to.
    func testEveryOtherMessageStillReachesTheWrappedDelegate() throws {
        let (controller, presented, presenting) = makeController()
        _ = (presented, presenting)
        let recorder = Recorder()
        controller.delegate = recorder
        PanelSheetDismissal.install(on: controller) {}

        let delegate = try XCTUnwrap(controller.delegate)
        XCTAssertEqual(delegate.presentationControllerShouldDismiss?(controller), false)
        XCTAssertEqual(recorder.log, ["shouldDismiss"])
        XCTAssertNil(delegate.presentationControllerWillDismiss?(controller) as Void?,
                     "the relay answers for a message the wrapped delegate does not take")
        XCTAssertFalse((delegate as AnyObject).responds(
            to: #selector(UIAdaptivePresentationControllerDelegate.presentationControllerDidAttemptToDismiss(_:))))
    }

    /// Installed twice (the probe asks at every update), there is still one
    /// relay, around the first delegate, with the newest report.
    func testInstallingAgainKeepsOneRelayAndTakesTheNewReport() throws {
        let (controller, presented, presenting) = makeController()
        _ = (presented, presenting)
        let recorder = Recorder()
        controller.delegate = recorder
        PanelSheetDismissal.install(on: controller) { recorder.log.append("first") }
        let relay = try XCTUnwrap(controller.delegate as? PanelSheetDismissal.Relay)
        PanelSheetDismissal.install(on: controller) { recorder.log.append("second") }

        XCTAssertTrue(controller.delegate === relay)
        XCTAssertTrue(relay.wrapped === recorder)
        relay.presentationControllerDidDismiss(controller)
        XCTAssertEqual(recorder.log, ["second", "didDismiss"])
    }

    /// SwiftUI writes to its sheet's delegate after the relay is in place
    /// (nil, on a large iPhone turned to portrait, and the swipe went
    /// unreported). Whatever is written, the relay is the delegate again,
    /// around what was written.
    func testTheRelayPutsItselfBackWhenTheDelegateIsWrittenOver() throws {
        let (controller, presented, presenting) = makeController()
        _ = (presented, presenting)
        var reports = 0
        PanelSheetDismissal.install(on: controller) { reports += 1 }
        let relay = try XCTUnwrap(controller.delegate as? PanelSheetDismissal.Relay)

        controller.delegate = nil
        XCTAssertTrue(controller.delegate === relay, "cleared, the relay did not come back")
        XCTAssertNil(relay.wrapped)
        controller.delegate?.presentationControllerDidDismiss?(controller)
        XCTAssertEqual(reports, 1)

        let recorder = Recorder()
        controller.delegate = recorder
        XCTAssertTrue(controller.delegate === relay, "replaced, the relay did not come back")
        XCTAssertTrue(relay.wrapped === recorder, "the delegate written over the relay was dropped")
        controller.delegate?.presentationControllerDidDismiss?(controller)
        XCTAssertEqual(reports, 2)
        XCTAssertEqual(recorder.log, ["didDismiss"])
    }

    /// The controller's delegate is weak. The relay has to live as long as
    /// the controller with nothing else holding it.
    func testTheControllerKeepsTheRelay() {
        let (controller, presented, presenting) = makeController()
        _ = (presented, presenting)
        var reported = false
        PanelSheetDismissal.install(on: controller) { reported = true }
        controller.delegate?.presentationControllerDidDismiss?(controller)
        XCTAssertTrue(reported, "the relay was released as soon as it was installed")
    }

    // MARK: Finding the sheet

    /// The app's own `ShelfStack` on a compact window with a panel open:
    /// the inspector is a sheet, the probe inside the panel finds the
    /// sheet's presentation controller and puts the relay on it, and the
    /// relay's report closes the panel in the model. If a later SwiftUI
    /// presents the inspector's sheet some other way, the model would hear
    /// nothing and keep a swiped sheet, with only the iPad's UI test
    /// noticing; this fails on every leg instead.
    func testThePanelsSheetCarriesTheRelayAndItsReportClosesThePanel() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let fixture = ShelfPreviewFixture.factory()
        let model = ShelfPanelModel()
        model.windowWidthChanged(isRegular: false, becameRegular: false)
        let host = UIHostingController(rootView: ShelfStack(
            library: fixture.library, importer: fixture.importer,
            lastExitCode: .constant(nil), panelModel: model))
        host.traitOverrides.horizontalSizeClass = .compact
        let keyBefore = scene.keyWindow
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            keyBefore?.makeKey()
        }
        func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            repeat {
                window.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            } while Date() < end && !done()
        }
        spin(0.5)
        model.panel = .settings
        spin(5) { host.presentedViewController?.presentationController?.delegate is PanelSheetDismissal.Relay }

        let sheet = try XCTUnwrap(host.presentedViewController,
                                  "a compact window's inspector is not a presented sheet; the case proves nothing")
        let controller = try XCTUnwrap(sheet.presentationController)
        let relay = try XCTUnwrap(controller.delegate as? PanelSheetDismissal.Relay,
                                  "the panel's sheet does not carry the relay: a swipe would not be heard")

        // Nothing of SwiftUI's is wrapped. If this fails SwiftUI has begun
        // to use its sheet's delegate, and the relay's forwarding carries
        // real messages for the first time: read the hazard on `Relay`.
        XCTAssertNil(relay.wrapped, "SwiftUI now sets a delegate on the inspector's sheet")

        relay.presentationControllerDidDismiss(controller)
        XCTAssertNil(model.content, "the report did not close the panel")
        XCTAssertFalse(model.isPresented)
    }
}
