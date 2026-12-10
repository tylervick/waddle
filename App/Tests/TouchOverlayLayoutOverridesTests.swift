import CoreGraphics
import XCTest
@testable import Waddle

/// Persistence of the user's button positions (issue #115): per-control
/// offsets from the default frame, in reference points, kept in UserDefaults
/// and read once at overlay-install time like the rest of the touch
/// settings. Each test gets its own defaults suite so nothing leaks into the
/// simulator's real defaults or between tests.
final class TouchOverlayLayoutOverridesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "TouchOverlayLayoutOverridesTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// The round trip: a moved button's offset survives a save and a fresh
    /// read, which is what an overlay reinstall (next session) does.
    func testSavedOffsetsReadBackEqual() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -120.5, y: -80)
        overrides[.menu] = CGPoint(x: 30, y: 12.25)
        overrides.save(to: defaults)

        let read = TouchOverlayLayoutOverrides.current(defaults: defaults)
        XCTAssertEqual(read, overrides)
        XCTAssertEqual(read[.fire], CGPoint(x: -120.5, y: -80))
        XCTAssertEqual(read[.menu], CGPoint(x: 30, y: 12.25))
        XCTAssertNil(read[.use], "an unmoved control must read back as unmoved, not as zero")
    }

    func testNothingSavedReadsAsNoOverrides() {
        let read = TouchOverlayLayoutOverrides.current(defaults: defaults)
        XCTAssertEqual(read, .none)
        XCTAssertTrue(read.isEmpty)
    }

    /// Reset restores the defaults: after it, the next session lays out
    /// exactly as if nothing had ever been moved.
    func testResetClearsEverything() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -50, y: -50)
        overrides.save(to: defaults)
        XCTAssertFalse(TouchOverlayLayoutOverrides.current(defaults: defaults).isEmpty)

        TouchOverlayLayoutOverrides.reset(in: defaults)
        XCTAssertTrue(TouchOverlayLayoutOverrides.current(defaults: defaults).isEmpty)
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutOverrides.userDefaultsKey),
                     "reset removes the key rather than storing an empty table")
    }

    /// Saving an empty table is the same as reset: no key left behind to
    /// decode on every launch.
    func testSavingEmptyRemovesTheKey() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.use] = CGPoint(x: 1, y: 1)
        overrides.save(to: defaults)
        TouchOverlayLayoutOverrides.none.save(to: defaults)
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutOverrides.userDefaultsKey))
    }

    /// Garbage under the key (a future format, a corrupted write) must not
    /// take the overlay down with it: it reads as no overrides, the same
    /// tolerant posture `TouchTuning.current` takes toward non-numeric values.
    func testGarbageReadsAsNoOverrides() {
        defaults.set("not json".data(using: .utf8), forKey: TouchOverlayLayoutOverrides.userDefaultsKey)
        XCTAssertEqual(TouchOverlayLayoutOverrides.current(defaults: defaults), .none)
        defaults.set(12345, forKey: TouchOverlayLayoutOverrides.userDefaultsKey)
        XCTAssertEqual(TouchOverlayLayoutOverrides.current(defaults: defaults), .none)
    }

    /// A control this build does not know (removed, renamed, or from a newer
    /// build) is dropped; a pair that is not two numbers is dropped; the ones
    /// it knows are kept.
    func testUnknownControlsAndMalformedPairsAreDropped() throws {
        let json = """
        {"fireButton":[-10,-20],"laserButton":[5,5],"useButton":[1,"x"],"menuButton":[3]}
        """
        defaults.set(Data(json.utf8), forKey: TouchOverlayLayoutOverrides.userDefaultsKey)
        let read = TouchOverlayLayoutOverrides.current(defaults: defaults)
        XCTAssertEqual(read[.fire], CGPoint(x: -10, y: -20))
        XCTAssertNil(read[.use], "a non-numeric coordinate must be dropped, not zeroed")
        XCTAssertNil(read[.menu], "a malformed pair must be dropped")
        XCTAssertEqual(read.offsets.count, 1)
    }

    /// A non-finite offset would put a button nowhere; it is refused at the
    /// setter, so nothing downstream has to defend against it.
    func testNonFiniteOffsetsAreRefused() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.use] = CGPoint(x: CGFloat.nan, y: 0)
        XCTAssertNil(overrides[.use])
        overrides[.use] = CGPoint(x: 0, y: CGFloat.infinity)
        XCTAssertNil(overrides[.use])
        XCTAssertTrue(overrides.isEmpty)
    }

    /// The stored shape is plain JSON keyed by the controls' accessibility
    /// identifiers, so a future reader (or a human with `defaults read`) can
    /// make sense of it without this type.
    func testStoredShapeIsJSONKeyedByControlIdentifier() throws {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.weaponNext] = CGPoint(x: 7, y: -3)
        overrides.save(to: defaults)
        let data = try XCTUnwrap(defaults.data(forKey: TouchOverlayLayoutOverrides.userDefaultsKey))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [Double]])
        XCTAssertEqual(object, ["weaponNextButton": [7, -3]])
    }

    // MARK: Sizes (issue #647)

    /// The round trip for a size: saved with the positions under the one
    /// key, and read back equal, for a control that was also moved and for
    /// one that was only resized.
    func testSavedSizesReadBackEqual() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -120, y: -80)
        overrides.setDiameter(120, for: .fire)
        overrides.setDiameter(44.5, for: .use)
        overrides.save(to: defaults)

        let read = TouchOverlayLayoutOverrides.current(defaults: defaults)
        XCTAssertEqual(read, overrides)
        XCTAssertEqual(read.diameter(for: .fire), 120)
        XCTAssertEqual(read.diameter(for: .use), 44.5)
        XCTAssertEqual(read[.fire], CGPoint(x: -120, y: -80))
        XCTAssertNil(read[.use], "a control that was only resized must not read back as moved")
        XCTAssertNil(read.diameter(for: .menu), "a control that was not resized must read back as its default")
    }

    /// A layout saved before sizes existed is positions only. It reads as
    /// exactly those positions with every control at its default size, and
    /// lays out frame for frame as it did.
    func testALayoutSavedBeforeSizesLoadsUnchanged() {
        let json = #"{"fireButton":[-120.5,-80],"menuButton":[30,12.25]}"#
        defaults.set(Data(json.utf8), forKey: TouchOverlayLayoutOverrides.userDefaultsKey)
        let read = TouchOverlayLayoutOverrides.current(defaults: defaults)

        XCTAssertEqual(read, TouchOverlayLayoutOverrides(offsets: [
            .fire: CGPoint(x: -120.5, y: -80), .menu: CGPoint(x: 30, y: 12.25),
        ]))
        XCTAssertTrue(read.diameters.isEmpty)

        let bounds = CGRect(x: 0, y: 0, width: 874, height: 402)
        let layout = TouchOverlayLayout(bounds: bounds, safeAreaInsets: .zero, hudReserve: 0, overrides: read)
        for control in TouchOverlayControl.allCases {
            XCTAssertEqual(layout.frame(for: control).size, layout.defaultFrame(for: control).size,
                           "\(control.rawValue) changed size in a layout that has no sizes")
        }
        // And saving it again writes what was there: no sizes table appears.
        read.save(to: defaults)
        let stored = try? JSONSerialization.jsonObject(
            with: defaults.data(forKey: TouchOverlayLayoutOverrides.userDefaultsKey) ?? Data()) as? [String: [Double]]
        XCTAssertEqual(stored, ["fireButton": [-120.5, -80], "menuButton": [30, 12.25]])
    }

    /// A size is held to the range at the setter, so nothing downstream can
    /// be handed a button too small to hit or bigger than the range allows.
    func testASizeIsClampedToTheRange() {
        let range = TouchOverlayLayoutOverrides.diameterRange
        XCTAssertGreaterThanOrEqual(range.lowerBound, 44, "below 44 pt is not a hittable target")
        var overrides = TouchOverlayLayoutOverrides.none
        overrides.setDiameter(1, for: .fire)
        XCTAssertEqual(overrides.diameter(for: .fire), range.lowerBound)
        overrides.setDiameter(100_000, for: .fire)
        XCTAssertEqual(overrides.diameter(for: .fire), range.upperBound)
        overrides.setDiameter(-50, for: .use)
        XCTAssertEqual(overrides.diameter(for: .use), range.lowerBound)
        // The initializer goes through the same clamp.
        let built = TouchOverlayLayoutOverrides(diameters: [.menu: 9999, .automap: 0])
        XCTAssertEqual(built.diameter(for: .menu), range.upperBound)
        XCTAssertEqual(built.diameter(for: .automap), range.lowerBound)
    }

    /// A stored size outside the range (another build's range, or a hand
    /// edit) is clamped on read, not dropped and not trusted.
    func testAStoredSizeOutsideTheRangeIsClampedOnRead() {
        let json = #"{"sizes":{"fireButton":5000,"useButton":3}}"#
        defaults.set(Data(json.utf8), forKey: TouchOverlayLayoutOverrides.userDefaultsKey)
        let read = TouchOverlayLayoutOverrides.current(defaults: defaults)
        XCTAssertEqual(read.diameter(for: .fire), TouchOverlayLayoutOverrides.diameterRange.upperBound)
        XCTAssertEqual(read.diameter(for: .use), TouchOverlayLayoutOverrides.diameterRange.lowerBound)
    }

    /// A size that is not a number, or is for a control this build does not
    /// know, is dropped without taking the positions or the other sizes
    /// with it. So is a sizes table that is not a table.
    func testMalformedSizesAreDropped() {
        let json = #"{"fireButton":[-10,-20],"sizes":{"fireButton":"big","useButton":true,"laserButton":90,"menuButton":60}}"#
        defaults.set(Data(json.utf8), forKey: TouchOverlayLayoutOverrides.userDefaultsKey)
        let read = TouchOverlayLayoutOverrides.current(defaults: defaults)
        XCTAssertEqual(read[.fire], CGPoint(x: -10, y: -20))
        XCTAssertNil(read.diameter(for: .fire))
        XCTAssertNil(read.diameter(for: .use), "true is not a size")
        XCTAssertEqual(read.diameter(for: .menu), 60)
        XCTAssertEqual(read.diameters.count, 1)

        defaults.set(Data(#"{"fireButton":[1,2],"sizes":[90]}"#.utf8),
                     forKey: TouchOverlayLayoutOverrides.userDefaultsKey)
        let other = TouchOverlayLayoutOverrides.current(defaults: defaults)
        XCTAssertEqual(other[.fire], CGPoint(x: 1, y: 2))
        XCTAssertTrue(other.diameters.isEmpty)
    }

    /// Nil, a non-finite size, or the control's own default removes the
    /// entry: "resized back" and "never resized" are the same stored state.
    func testTheDefaultSizeIsNoEntry() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides.setDiameter(TouchOverlayControl.fire.baseDiameter, for: .fire)
        XCTAssertTrue(overrides.isEmpty)
        overrides.setDiameter(100, for: .fire)
        XCTAssertFalse(overrides.isEmpty)
        overrides.setDiameter(TouchOverlayControl.fire.baseDiameter, for: .fire)
        XCTAssertTrue(overrides.isEmpty)
        overrides.setDiameter(100, for: .fire)
        overrides.setDiameter(.nan, for: .fire)
        XCTAssertTrue(overrides.isEmpty)
        overrides.setDiameter(100, for: .fire)
        overrides.setDiameter(nil, for: .fire)
        XCTAssertTrue(overrides.isEmpty)
        XCTAssertEqual(overrides, .none)
    }

    /// Reset returns the sizes to the defaults with the positions, and a
    /// table holding only a size is not "empty": saving it must write it.
    func testResetClearsSizes() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides.setDiameter(130, for: .weaponNext)
        XCTAssertFalse(overrides.isEmpty)
        overrides.save(to: defaults)
        XCTAssertEqual(TouchOverlayLayoutOverrides.current(defaults: defaults).diameter(for: .weaponNext), 130)

        TouchOverlayLayoutOverrides.reset(in: defaults)
        XCTAssertEqual(TouchOverlayLayoutOverrides.current(defaults: defaults), .none)
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutOverrides.userDefaultsKey))

        // The editor's Reset: the empty table, saved.
        overrides.save(to: defaults)
        TouchOverlayLayoutOverrides.none.save(to: defaults)
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutOverrides.userDefaultsKey))
    }

    /// The sizes are a table of their own beside the positions, keyed like
    /// them. What a build from before sizes does with it is in
    /// `testAnOlderReaderKeepsThePositions`.
    func testStoredShapeKeepsSizesInTheirOwnTable() throws {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.weaponNext] = CGPoint(x: 7, y: -3)
        overrides.setDiameter(96, for: .use)
        overrides.save(to: defaults)
        let data = try XCTUnwrap(defaults.data(forKey: TouchOverlayLayoutOverrides.userDefaultsKey))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["weaponNextButton", "sizes"])
        XCTAssertEqual(object["weaponNextButton"] as? [Double], [7, -3])
        XCTAssertEqual(object["sizes"] as? [String: Double], ["useButton": 96])
        XCTAssertNil(TouchOverlayControl(rawValue: TouchOverlayLayoutOverrides.sizesKey),
                     "the sizes key must never be a control's identifier")
    }

    /// The reader shipped before sizes took each top-level entry that is a
    /// known control with a pair of numbers, and dropped the rest. Applied
    /// to what this build writes, it still finds every position: going back
    /// a version loses the sizes and nothing else.
    func testAnOlderReaderKeepsThePositions() throws {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -120, y: -80)
        overrides.setDiameter(120, for: .fire)
        overrides.setDiameter(50, for: .menu)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: overrides.encoded()) as? [String: Any])
        var positions: [TouchOverlayControl: CGPoint] = [:]
        for (key, value) in object {
            guard let control = TouchOverlayControl(rawValue: key),
                  let pair = value as? [Double], pair.count == 2 else { continue }
            positions[control] = CGPoint(x: pair[0], y: pair[1])
        }
        XCTAssertEqual(positions, [.fire: CGPoint(x: -120, y: -80)])
    }
}
