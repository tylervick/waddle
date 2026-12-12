import XCTest
@testable import Waddle

/// Issue #597: `M_ArrayDelete` (Engine/woof/src/m_array.c) moved the tail
/// from element `n` instead of element `i + n`, so deleting any index but the
/// first removed the wrong element: unbinding the second of three inputs on
/// an action unbound the third (upstream fabiangreffrath/woof#3075, fixed in
/// `beceb3c6`, backported here). Each case runs the engine's own function
/// through `WoofIOS_DebugArrayDelete` and checks which elements survive and
/// in what order.
final class EngineArrayDeleteTests: XCTestCase {

    func testDeletingTheFirstOfFiveKeepsTheOtherFourInOrder() {
        XCTAssertEqual(EngineArrayProbe.survivors(ofCount: 5, deletingAt: 0), [1, 2, 3, 4])
    }

    /// The case the old line got wrong: it left `[0, 1, 1, 2]`.
    func testDeletingAMiddleElementOfFiveRemovesExactlyThatOne() {
        XCTAssertEqual(EngineArrayProbe.survivors(ofCount: 5, deletingAt: 2), [0, 1, 3, 4])
    }

    /// Every index of a four-element array, the size the issue names as the
    /// smallest that shows a duplicate.
    func testDeletingEachIndexOfFourRemovesExactlyThatOne() {
        for index in 0..<4 {
            XCTAssertEqual(EngineArrayProbe.survivors(ofCount: 4, deletingAt: index),
                           (0..<4).filter { $0 != index },
                           "deleting index \(index) of [0, 1, 2, 3]")
        }
    }

    func testDeletingTheLastOfFiveKeepsTheFirstFourInOrder() {
        XCTAssertEqual(EngineArrayProbe.survivors(ofCount: 5, deletingAt: 4), [0, 1, 2, 3])
    }

    /// Upstream's report: three inputs on Fire, the middle one unbound.
    func testDeletingTheMiddleOfThreeKeepsTheOuterTwo() {
        XCTAssertEqual(EngineArrayProbe.survivors(ofCount: 3, deletingAt: 1), [0, 2])
    }

    /// `array_delete_n`, which the same line serves. Nothing in the engine
    /// calls it with a span over one today.
    func testDeletingASpanFromTheMiddleRemovesExactlyThatSpan() {
        XCTAssertEqual(EngineArrayProbe.survivors(ofCount: 6, deletingAt: 1, span: 3), [0, 4, 5])
        XCTAssertEqual(EngineArrayProbe.survivors(ofCount: 6, deletingAt: 3, span: 3), [0, 1, 2])
    }

    func testDeletingTheOnlyElementLeavesNothing() {
        XCTAssertEqual(EngineArrayProbe.survivors(ofCount: 1, deletingAt: 0), [])
    }

    /// The seam refuses what would read or write outside the array, so a
    /// wrong test argument cannot pass as a result.
    func testTheSeamRefusesAnIndexOutsideTheArray() {
        XCTAssertNil(EngineArrayProbe.survivors(ofCount: 4, deletingAt: 4))
        XCTAssertNil(EngineArrayProbe.survivors(ofCount: 4, deletingAt: 3, span: 2))
        XCTAssertNil(EngineArrayProbe.survivors(ofCount: 4, deletingAt: -1))
    }
}
