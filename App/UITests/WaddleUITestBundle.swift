import XCTest

/// The UI test bundle's principal class (`NSPrincipalClass` in
/// App/project.yml): XCTest creates one when it loads the bundle, before any
/// test runs.
///
/// It gives every test one more teardown step, ending the engine session the
/// test left running (`endEngineSessionIfRunning()`, issue #646). The engine
/// ignores `SIGTERM` during a session, so a test that ends with one up hands
/// the next test a launch that must terminate a running session, and that
/// waits on a `SIGKILL` from Xcode which on CI sometimes never comes
/// (docs/learnings/terminate-during-an-engine-session.md). The session need
/// not be the test's intent to leave: a test that fails halfway leaves one
/// too.
///
/// An observer, not a base class, so that no test class can be written
/// without it, and so that the scripts which find test classes by their
/// `XCTestCase` superclass (`Scripts/check-ui-test-shards.sh`,
/// `Scripts/check-red-green.sh`) keep finding them.
/// `EngineSmokeTests.testATestLeftMidSessionIsEndedBeforeTheAppIsTerminated`
/// fails if this class was never created.
///
/// The block is registered before `setUp`, so it runs after every teardown
/// block the test itself registers. One of those that launches the app
/// calls `endEngineSessionIfRunning()` itself first.
@objc(WaddleUITestBundle)
final class WaddleUITestBundle: NSObject, XCTestObservation {

    /// Tests the teardown step has been registered on, in this process.
    nonisolated(unsafe) private(set) static var testsCovered = 0

    override init() {
        super.init()
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        Self.testsCovered += 1
        let name = testCase.name
        testCase.addTeardownBlock {
            let asked = Date()
            guard EngineSessionControl.endIfRunning() else { return }
            // One line per test that left a session up, in the run's log.
            print(String(format: "[engine-session-teardown] %@ left a session running; ended in %.1f s",
                         name, Date().timeIntervalSince(asked)))
        }
    }
}
