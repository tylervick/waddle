import UIKit
import XCTest
@testable import Waddle

/// Issue #765: where the map goes when there is room for it outside the
/// picture, and that there is none where there is not.
final class MapStripTests: XCTestCase {
    private func layout(_ size: CGSize, insets: UIEdgeInsets = .zero, picture: CGRect? = nil,
                        controlsArea: CGRect? = nil,
                        overrides: TouchOverlayLayoutOverrides = .none) -> TouchOverlayLayout {
        let bounds = CGRect(origin: .zero, size: size)
        return TouchOverlayLayout(bounds: bounds, safeAreaInsets: insets, hudReserve: 0,
                                  overrides: overrides,
                                  pictureRect: picture ?? TouchOverlayLayout.predictedPictureRect(in: bounds),
                                  controlsArea: controlsArea)
    }

    private func strip(_ layout: TouchOverlayLayout) -> CGRect? {
        MapStrip.rect(band: layout.mapStripBand,
                      controls: TouchOverlayControl.allCases.map { layout.frame(for: $0) })
    }

    private func assertClear(_ rect: CGRect, of layout: TouchOverlayLayout,
                             file: StaticString = #filePath, line: UInt = #line) {
        for control in TouchOverlayControl.allCases {
            XCTAssertFalse(rect.intersects(layout.frame(for: control)),
                           "the strip \(rect) is under \(control) at \(layout.frame(for: control))",
                           file: file, line: line)
        }
    }

    // MARK: Laptop posture

    /// A Duo standing half open: 669 x 951, the fold's band at y 455.5 to 495.5.
    private var halfOpen: TouchOverlayLayout {
        let size = CGSize(width: 669, height: 951)
        let above = CGRect(x: 0, y: 0, width: 669, height: 455.5)
        return layout(size, picture: TouchOverlayLayout.predictedPictureRect(in: above),
                      controlsArea: CGRect(x: 0, y: 495.5, width: 669, height: 455.5))
    }

    func testHalfOpenTheStripIsInTheTopOfTheLowerHalfBetweenMapAndMenu() throws {
        let layout = halfOpen
        let rect = try XCTUnwrap(strip(layout))
        XCTAssertGreaterThanOrEqual(rect.minY, 495.5 + MapStrip.gap, "the strip is on the fold")
        XCTAssertLessThanOrEqual(rect.maxY, 495.5 + MapStrip.maximumHeight + 2 * MapStrip.gap)
        XCTAssertGreaterThan(rect.minX, layout.frame(for: .automap).maxX)
        XCTAssertLessThan(rect.maxX, layout.frame(for: .menu).minX)
        XCTAssertGreaterThanOrEqual(rect.width, 400)
        XCTAssertGreaterThanOrEqual(rect.height, 120)
        assertClear(rect, of: layout)
    }

    // MARK: Upright

    func testUprightPhoneTheStripIsAboveThePictureBelowTheTopRow() throws {
        let layout = layout(CGSize(width: 440, height: 956),
                            insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0))
        let picture = TouchOverlayLayout.predictedPictureRect(in: CGRect(x: 0, y: 0, width: 440, height: 956))
        let rect = try XCTUnwrap(strip(layout))
        XCTAssertLessThanOrEqual(rect.maxY, picture.minY - MapStrip.gap + 0.001)
        XCTAssertGreaterThanOrEqual(rect.minY, 62)
        XCTAssertEqual(rect.height, MapStrip.maximumHeight)
        // Tall enough a band that the strip passes under MAP and the menu
        // button and takes the width.
        XCTAssertEqual(rect.width, 440 - 2 * MapStrip.gap, accuracy: 0.001)
        assertClear(rect, of: layout)
    }

    func testClosedDuoTheStripIsBetweenMapAndMenu() throws {
        // 466 x 678 with a 4:3 picture: the band is too short to pass under
        // the top row, so the strip stands between its two buttons.
        let layout = layout(CGSize(width: 466, height: 678),
                            insets: UIEdgeInsets(top: 44, left: 0, bottom: 20, right: 0))
        let rect = try XCTUnwrap(strip(layout))
        XCTAssertGreaterThan(rect.minX, layout.frame(for: .automap).maxX)
        XCTAssertLessThan(rect.maxX, layout.frame(for: .menu).minX)
        XCTAssertGreaterThanOrEqual(rect.width, MapStrip.minimumWidth)
        assertClear(rect, of: layout)
    }

    func testUprightPadTheStripIsNoWiderThanItsMaximumAndCentred() throws {
        let layout = layout(CGSize(width: 1032, height: 1376),
                            insets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0))
        let rect = try XCTUnwrap(strip(layout))
        XCTAssertEqual(rect.width, MapStrip.maximumWidth)
        XCTAssertEqual(rect.height, MapStrip.maximumHeight)
        XCTAssertEqual(rect.midX, 516, accuracy: 0.001)
        assertClear(rect, of: layout)
    }

    // MARK: Nowhere

    func testWideWindowsHaveNoStrip() {
        for (size, insets) in [
            (CGSize(width: 956, height: 440), UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
            (CGSize(width: 1376, height: 1032), UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
            (CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84)),
        ] {
            let layout = layout(size, insets: insets)
            XCTAssertNil(strip(layout), "\(size): a strip with the picture filling the window")
        }
    }

    /// The picture rect is the engine's, read on a quarter-second poll, and
    /// a turn lays the overlay out at once. For that moment the layout has
    /// the new window and the old picture. An upright picture in a wide
    /// window put a band, and so the strip, across the middle of the game.
    func testAPictureLeftOverFromAnotherShapeOfWindowGivesNoStrip() {
        let upright = CGRect(x: 0, y: 0, width: 440, height: 956)
        let wide = CGSize(width: 956, height: 440)
        let stale = TouchOverlayLayout.predictedPictureRect(in: upright)
        XCTAssertGreaterThan(stale.minY, 200, "the fixture is not an upright picture")
        let turned = layout(wide, insets: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62),
                            picture: stale)
        XCTAssertNil(turned.mapStripBand)
        XCTAssertNil(strip(turned), "a strip over the picture while the device turns")
        // The other way round there never was one: a wide picture starts at
        // the top of the window.
        let staleWide = TouchOverlayLayout.predictedPictureRect(in: CGRect(origin: .zero, size: wide))
        let back = layout(upright.size, insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0),
                          picture: staleWide)
        XCTAssertNil(strip(back))
    }

    func testAnUprightWindowWithTooLittleAboveThePictureHasNoStrip() {
        // 4:3 is the picture's own shape, so nothing is left above it; a
        // little taller leaves a band too short to draw in.
        for size in [CGSize(width: 600, height: 450), CGSize(width: 600, height: 620)] {
            let layout = layout(size)
            XCTAssertNil(strip(layout), "\(size): \(String(describing: layout.mapStripBand))")
        }
    }

    func testNoBandNoStrip() {
        XCTAssertNil(MapStrip.rect(band: nil, controls: []))
    }

    func testABandTooShortHasNoStrip() {
        let band = CGRect(x: 0, y: 50, width: 400, height: MapStrip.minimumHeight + 2 * MapStrip.gap - 1)
        XCTAssertNil(MapStrip.rect(band: band, controls: []))
        let enough = CGRect(x: 0, y: 50, width: 400, height: MapStrip.minimumHeight + 2 * MapStrip.gap)
        XCTAssertEqual(MapStrip.rect(band: enough, controls: [])?.height, MapStrip.minimumHeight)
    }

    func testWhatTheControlsLeaveTooNarrowHasNoStrip() {
        let band = CGRect(x: 0, y: 0, width: 300, height: 120)
        let left = CGRect(x: 8, y: 20, width: 60, height: 60)
        let right = CGRect(x: 232, y: 20, width: 60, height: 60)
        // 300 - 2 x (8 + 60 + 8) = 148, under the minimum.
        XCTAssertNil(MapStrip.rect(band: band, controls: [left, right]))
        XCTAssertNotNil(MapStrip.rect(band: band, controls: [left]))
    }

    // MARK: Controls the player moved

    func testTheStripKeepsClearOfAControlMovedIntoTheBand() throws {
        // FIRE dragged up into the band's right half.
        let plain = halfOpen
        let before = try XCTUnwrap(strip(plain))
        let fire = CGRect(x: before.maxX - 120, y: before.minY + 20, width: 91, height: 91)
        let controls = TouchOverlayControl.allCases.map { $0 == .fire ? fire : plain.frame(for: $0) }
        let rect = try XCTUnwrap(MapStrip.rect(band: plain.mapStripBand, controls: controls))
        XCTAssertFalse(rect.intersects(fire))
        XCTAssertLessThanOrEqual(rect.maxX, fire.minX - MapStrip.gap + 0.001)
        // Narrower than the cap now, so it starts right beside MAP.
        XCTAssertEqual(rect.minX, plain.frame(for: .automap).maxX + MapStrip.gap, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(rect.width, MapStrip.minimumWidth)
    }

    func testAControlOutsideTheStripsRowsDoesNotCutIt() throws {
        let band = CGRect(x: 0, y: 0, width: 400, height: 300)
        let whole = try XCTUnwrap(MapStrip.rect(band: band, controls: []))
        let above = CGRect(x: 8, y: 8, width: 52, height: 52)
        XCTAssertEqual(MapStrip.rect(band: band, controls: [above]), whole)
    }

    // MARK: The view

    @MainActor
    func testTheStripViewTakesNoTouchesAndStartsHidden() {
        let view = MapStripView(frame: CGRect(x: 0, y: 0, width: 400, height: 150))
        XCTAssertFalse(view.isUserInteractionEnabled)
        XCTAssertTrue(view.isHidden)
        XCTAssertNil(view.hitTest(CGPoint(x: 200, y: 75), with: nil))
        XCTAssertEqual(view.accessibilityIdentifier, "mapStrip")
        XCTAssertEqual(view.accessibilityLabel, "Map")
    }

    // MARK: The one decision (`MapPlacement`)

    private func placement(_ layout: TouchOverlayLayout, _ size: CGSize, insets: UIEdgeInsets = .zero,
                           controlsHidden: Bool = false) -> MapPlacement {
        MapPlacement.decide(layout: layout, bounds: CGRect(origin: .zero, size: size),
                            safeAreaInsets: insets, controlsHidden: controlsHidden)
    }

    /// Upright there is a strip, and it is `MapStrip`'s; on its side there
    /// is none. Either way the corner is given, a margin in from the safe
    /// area: it is where the minimap goes the moment there is no strip.
    func testThePlacementIsTheStripWhereThereIsOneAndTheCornerAlways() throws {
        let tall = CGSize(width: 440, height: 956)
        let insets = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        let upright = layout(tall, insets: insets)
        let decided = placement(upright, tall, insets: insets)
        XCTAssertEqual(decided.strip, try XCTUnwrap(strip(upright)))
        XCTAssertEqual(decided.corner, CGPoint(x: 8, y: 70))

        let wide = CGSize(width: 956, height: 440)
        let wideInsets = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
        let sideways = placement(layout(wide, insets: wideInsets), wide, insets: wideInsets)
        XCTAssertNil(sideways.strip)
        XCTAssertEqual(sideways.corner, CGPoint(x: 70, y: 8))
    }

    /// A controller or a hardware keyboard hides the overlay, and a hidden
    /// overlay draws no strip: the minimap is the engine's, in the picture.
    func testHiddenControlsHaveNoStrip() {
        let tall = CGSize(width: 440, height: 956)
        let upright = layout(tall)
        XCTAssertNotNil(placement(upright, tall).strip, "the fixture has no strip")
        XCTAssertNil(placement(upright, tall, controlsHidden: true).strip)
    }

    /// Hiding the overlay lays nothing out, so the overlay decides again
    /// there and then; left to a later pass, the engine went on handing the
    /// map to a strip nobody could see.
    @MainActor
    func testHidingTheOverlayTakesTheStripAwayAtOnce() throws {
        let view = TouchOverlayView(gamepad: TouchGamepad(), scheme: .modern, tuning: .default,
                                    debugHUDEnabled: false, layouts: TouchOverlayLayoutSet())
        view.frame = CGRect(x: 0, y: 0, width: 440, height: 956)
        view.layoutIfNeeded()
        let strip = try XCTUnwrap(view.subviews.first { $0.accessibilityIdentifier == "mapStrip" })
        XCTAssertGreaterThanOrEqual(strip.frame.width, MapStrip.minimumWidth, "the fixture has no strip")

        view.isHidden = true
        XCTAssertEqual(strip.frame, .zero, "a hidden overlay still claims a strip")
        view.isHidden = false
        XCTAssertGreaterThanOrEqual(strip.frame.width, MapStrip.minimumWidth, "the strip did not come back")
        view.removeFromSuperview()
    }

    /// The engine says its picture changed before it draws, and the overlay
    /// is laid out for that picture before the call returns: on its side the
    /// strip is gone, upright again it is back. Nothing waits for a poll.
    @MainActor
    func testTheEnginesNewPictureLaysTheOverlayOutBeforeTheCallReturns() throws {
        let view = TouchOverlayView(gamepad: TouchGamepad(), scheme: .modern, tuning: .default,
                                    debugHUDEnabled: false, layouts: TouchOverlayLayoutSet())
        view.frame = CGRect(x: 0, y: 0, width: 440, height: 956)
        view.engineChangedGeometry(picture: CGRect(x: 0, y: 313, width: 440, height: 330))
        let strip = try XCTUnwrap(view.subviews.first { $0.accessibilityIdentifier == "mapStrip" })
        XCTAssertGreaterThanOrEqual(strip.frame.width, MapStrip.minimumWidth, "no strip above the picture")
        XCTAssertEqual(strip.frame.maxY, 313 - MapStrip.gap, accuracy: 0.001)

        // A picture that starts lower leaves the strip lower, at once.
        view.engineChangedGeometry(picture: CGRect(x: 0, y: 400, width: 440, height: 330))
        XCTAssertEqual(strip.frame.maxY, 400 - MapStrip.gap, accuracy: 0.001)

        view.frame = CGRect(x: 0, y: 0, width: 956, height: 440)
        view.engineChangedGeometry(picture: CGRect(x: 185, y: 0, width: 586, height: 440))
        XCTAssertEqual(strip.frame, .zero, "a strip in a window on its side")
        view.removeFromSuperview()
    }
}
