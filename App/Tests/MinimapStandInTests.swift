import UIKit
import XCTest
@testable import Waddle

/// Issue #754: while the engine draws its corner minimap, the MAP button is
/// the minimap. `MinimapStandIn` decides where MAP goes from what the engine
/// reports; `OverlayButton.drawsNothing` is how MAP lies over the minimap
/// without drawing on it.
///
/// These replace `MinimapPlacementTests`, which held the minimap clear of
/// MAP when the two were separate things side by side.
@MainActor
final class MinimapStandInTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 956, height: 440)
    /// What the engine draws on a 956 x 440 phone: 72 x 60 units.
    private let minimap = CGRect(x: 90, y: 20, width: 132, height: 132)

    // MARK: Where MAP goes

    func testWithNoMinimapDrawnMapIsWhereTheLayoutHasIt() {
        var standIn = MinimapStandIn()
        // The switch off, strict mode, a WAD whose status bar has no minimap:
        // the engine reports none, whether or not the full map is up.
        XCTAssertEqual(standIn.placement(minimap: nil, fullMapUp: false, bounds: bounds), .ordinary)
        XCTAssertEqual(standIn.placement(minimap: nil, fullMapUp: true, bounds: bounds), .ordinary)
        XCTAssertEqual(standIn.placement(minimap: nil, fullMapUp: false, bounds: bounds), .ordinary)
    }

    func testWhileTheMinimapIsDrawnMapCoversIt() {
        var standIn = MinimapStandIn()
        XCTAssertEqual(standIn.placement(minimap: minimap, fullMapUp: false, bounds: bounds),
                       .overMinimap(minimap))
    }

    func testMapFollowsTheMinimapWhenItMoves() {
        var standIn = MinimapStandIn()
        _ = standIn.placement(minimap: minimap, fullMapUp: false, bounds: bounds)
        let turned = CGRect(x: 8, y: 80, width: 105, height: 105)
        XCTAssertEqual(standIn.placement(minimap: turned, fullMapUp: false, bounds: bounds),
                       .overMinimap(turned))
    }

    func testWhileTheFullMapHidesTheMinimapADiscStandsWhereItWas() {
        var standIn = MinimapStandIn()
        _ = standIn.placement(minimap: minimap, fullMapUp: false, bounds: bounds)
        let centre = CGPoint(x: minimap.midX, y: minimap.midY)
        // Held for as long as the map is up, however many polls that is.
        for _ in 0..<3 {
            XCTAssertEqual(standIn.placement(minimap: nil, fullMapUp: true, bounds: bounds),
                           .closeDisc(center: centre))
        }
    }

    func testClosingTheFullMapPutsMapBackOverTheMinimap() {
        var standIn = MinimapStandIn()
        _ = standIn.placement(minimap: minimap, fullMapUp: false, bounds: bounds)
        _ = standIn.placement(minimap: nil, fullMapUp: true, bounds: bounds)
        XCTAssertEqual(standIn.placement(minimap: minimap, fullMapUp: false, bounds: bounds),
                       .overMinimap(minimap))
    }

    func testAMinimapThatGoesAwayWithoutTheFullMapIsForgotten() {
        var standIn = MinimapStandIn()
        _ = standIn.placement(minimap: minimap, fullMapUp: false, bounds: bounds)
        // The level ended, or the player turned the minimap off in the
        // engine's own menu: MAP is the ordinary button again...
        XCTAssertEqual(standIn.placement(minimap: nil, fullMapUp: false, bounds: bounds), .ordinary)
        // ...and stays ordinary when the full map is opened from there.
        XCTAssertEqual(standIn.placement(minimap: nil, fullMapUp: true, bounds: bounds), .ordinary)
    }

    func testAnEmptyRectIsNoMinimap() {
        var standIn = MinimapStandIn()
        XCTAssertEqual(standIn.placement(minimap: CGRect(x: 90, y: 20, width: 0, height: 0),
                                         fullMapUp: false, bounds: bounds), .ordinary)
    }

    // MARK: The tap target

    func testATargetAsLargeAsTheMinimumIsTheMinimapItself() {
        XCTAssertEqual(MinimapStandIn.tapTarget(for: minimap, in: bounds), minimap)
    }

    func testASmallMinimapGetsTheMinimumTargetAboutItsCentre() {
        let small = CGRect(x: 100, y: 100, width: 30, height: 20)
        let target = MinimapStandIn.tapTarget(for: small, in: bounds)
        XCTAssertEqual(target.size, CGSize(width: 44, height: 44))
        XCTAssertEqual(target.midX, small.midX, accuracy: 0.001)
        XCTAssertEqual(target.midY, small.midY, accuracy: 0.001)
    }

    func testAGrownTargetStaysInsideTheOverlay() {
        let corner = CGRect(x: 2, y: 3, width: 20, height: 20)
        let target = MinimapStandIn.tapTarget(for: corner, in: bounds)
        XCTAssertEqual(target, CGRect(x: 0, y: 0, width: 44, height: 44))
        XCTAssertTrue(target.contains(corner))
    }

    // MARK: How far in from the corner the minimap may start

    func testTheOriginIsAMarginInsideTheSafeArea() {
        // A phone on its side: the notch side is 62 pt, nothing on top.
        XCTAssertEqual(MinimapStandIn.origin(bounds: bounds, safeAreaLeft: 62, safeAreaTop: 0),
                       CGPoint(x: 70, y: 8))
        // A closed Duo on its side keeps an 84 pt status column there.
        XCTAssertEqual(MinimapStandIn.origin(bounds: CGRect(x: 0, y: 0, width: 678, height: 466),
                                             safeAreaLeft: 84, safeAreaTop: 0),
                       CGPoint(x: 92, y: 8))
        // An iPad: a status bar on top, and the margin alone keeps the
        // rounded corner clear on the left.
        XCTAssertEqual(MinimapStandIn.origin(bounds: CGRect(x: 0, y: 0, width: 1376, height: 1032),
                                             safeAreaLeft: 0, safeAreaTop: 24),
                       CGPoint(x: 8, y: 32))
    }

    // MARK: The button lying over the minimap

    private func makeMap() -> OverlayButton {
        let button = OverlayButton(title: "MAP", size: 48) { _ in }
        button.accessibilityIdentifier = TouchOverlayControl.automap.rawValue
        return button
    }

    func testAButtonThatDrawsNothingTakesTouchesOverItsWholeFrame() {
        let button = makeMap()
        button.frame = minimap
        let corner = CGPoint(x: 4, y: 4)
        XCTAssertNil(button.hitTest(corner, with: nil), "a disc's corner is off the disc")
        button.drawsNothing = true
        XCTAssertTrue(button.hitTest(corner, with: nil) === button,
                      "a tap on the minimap's corner missed MAP")
        XCTAssertNil(button.hitTest(CGPoint(x: -1, y: 4), with: nil))
    }

    func testAButtonThatDrawsNothingDrawsNothing() {
        let button = makeMap()
        XCTAssertFalse(button.art.root.isHidden, "the premise: a button draws its art")
        button.drawsNothing = true
        // Everything a button draws is its art (issue #712): no fill, no
        // ring and no caption of its own to take away.
        XCTAssertTrue(button.art.root.isHidden, "MAP's disc and glyph are still drawn")
        XCTAssertNil(button.backgroundColor)
        XCTAssertEqual(button.layer.borderWidth, 0)
        XCTAssertEqual(button.subviews, [])
        // Not hidden and not transparent: either would stop its touches.
        XCTAssertFalse(button.isHidden)
        XCTAssertEqual(button.alpha, 1)
    }

    func testAButtonThatDrawsNothingIsStillMapToVoiceOverAndTests() {
        let button = makeMap()
        button.drawsNothing = true
        XCTAssertTrue(button.isAccessibilityElement)
        XCTAssertEqual(button.accessibilityLabel, "MAP")
        XCTAssertEqual(button.accessibilityTraits, [.button, .allowsDirectInteraction])
        XCTAssertEqual(button.accessibilityIdentifier, "automapButton")
    }

    func testAButtonGoesBackToADisc() {
        let button = makeMap()
        button.drawsNothing = true
        button.drawsNothing = false
        XCTAssertFalse(button.art.root.isHidden, "MAP's disc and glyph did not come back")
        XCTAssertNil(button.hitTest(CGPoint(x: 2, y: 2), with: nil))
    }

    // MARK: A control the player put in the minimap's corner keeps working

    func testAPointOnAnotherControlsDiscIsThatControls() {
        let fire = CGRect(x: 100, y: 30, width: 84, height: 84)
        XCTAssertTrue(MinimapStandIn.isOnAnotherControl(CGPoint(x: 142, y: 72), controls: [fire]))
        // The frame's corner is off the disc, so it is still the minimap's.
        XCTAssertFalse(MinimapStandIn.isOnAnotherControl(CGPoint(x: 103, y: 33), controls: [fire]))
        XCTAssertFalse(MinimapStandIn.isOnAnotherControl(CGPoint(x: 95, y: 25), controls: [fire]))
        XCTAssertFalse(MinimapStandIn.isOnAnotherControl(CGPoint(x: 142, y: 72), controls: []))
    }

    func testMapOverTheMinimapGivesWayToAControlLyingOnIt() {
        // FIRE dragged into the corner, under MAP in the drawing order, as
        // the overlay stacks them.
        let overlay = UIView(frame: bounds)
        let fire = OverlayButton(title: "FIRE", size: 84) { _ in }
        fire.frame = CGRect(x: 100, y: 30, width: 84, height: 84)
        let map = makeMap()
        map.frame = minimap
        map.drawsNothing = true
        overlay.addSubview(fire)
        overlay.addSubview(map)

        let onFire = CGPoint(x: fire.frame.midX, y: fire.frame.midY)
        let offFire = CGPoint(x: minimap.maxX - 4, y: minimap.maxY - 4)
        XCTAssertTrue(overlay.hitTest(onFire, with: nil) === map, "without the frames MAP covers FIRE")
        map.yieldsTo = [fire.frame]
        XCTAssertTrue(overlay.hitTest(onFire, with: nil) === fire, "FIRE under the minimap lost its touch to MAP")
        XCTAssertTrue(overlay.hitTest(offFire, with: nil) === map, "the rest of the minimap no longer opens the map")
        // A disc again, MAP is hit as a disc whatever was last set.
        map.drawsNothing = false
        XCTAssertTrue(overlay.hitTest(CGPoint(x: minimap.midX, y: minimap.midY), with: nil) === map)
    }

    // MARK: A finger on the minimap steers nothing

    func testATouchOnTheMinimapStartsNeitherTheStickNorATurn() {
        // The minimap is in the stick's column on a wide phone. MAP's frame
        // is what the router reads, and MAP's frame is the minimap.
        for scheme in TouchControlScheme.allCases {
            let router = TouchTrackRouter(overlayWidth: bounds.width, scheme: scheme,
                                          buttons: [TouchOverlayButtonState(frame: minimap)])
            for point in [CGPoint(x: minimap.midX, y: minimap.midY),
                          CGPoint(x: minimap.minX + 1, y: minimap.minY + 1),
                          CGPoint(x: minimap.maxX - 1, y: minimap.maxY - 1)] {
                XCTAssertEqual(router.route(point, stickTracking: false, turnTracking: false), .ignore,
                               "\(scheme): a touch at \(point) on the minimap was routed")
            }
        }
    }
}
