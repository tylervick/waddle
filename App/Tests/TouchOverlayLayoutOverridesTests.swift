import CoreGraphics
import UIKit
import XCTest
@testable import Waddle

/// Persistence of the user's button positions (issue #115): per-control
/// offsets from the default frame, in reference points, kept in UserDefaults
/// and read once at overlay-install time like the rest of the touch
/// settings. Each test gets its own defaults suite so nothing leaks into the
/// simulator's real defaults or between tests.
///
/// Since issue #677 there are three layouts under one key, one for each
/// shape of window, and the one layout these tests were written for is
/// each of the three's value. So a test of one layout's format stores it as
/// all three (`store`) and reads the upright one back (`readUpright`); the rules
/// of the three, and of moving the old single layout into them, are under
/// their own mark at the end.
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

    /// Saves `layout` as all three layouts.
    private func store(_ layout: TouchOverlayLayoutOverrides) {
        TouchOverlayLayoutSet(all: layout).save(to: defaults)
    }

    /// The upright layout as a session or the editor would read it.
    private func readUpright() -> TouchOverlayLayoutOverrides {
        TouchOverlayLayoutSet.current(defaults: defaults)[.upright]
    }

    /// Puts `json` under the key as the upright layout's value, as written
    /// by hand or by another build.
    private func storeUpright(_ json: String) {
        defaults.set(Data(#"{"upright":\#(json)}"#.utf8), forKey: TouchOverlayLayoutSet.userDefaultsKey)
    }

    /// What is under the key, as JSON: the three layouts by shape.
    private func stored() throws -> [String: Any] {
        let data = try XCTUnwrap(defaults.data(forKey: TouchOverlayLayoutSet.userDefaultsKey))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// The round trip: a moved button's offset survives a save and a fresh
    /// read, which is what an overlay reinstall (next session) does.
    func testSavedOffsetsReadBackEqual() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -120.5, y: -80)
        overrides[.menu] = CGPoint(x: 30, y: 12.25)
        store(overrides)

        let read = readUpright()
        XCTAssertEqual(read, overrides)
        XCTAssertEqual(read[.fire], CGPoint(x: -120.5, y: -80))
        XCTAssertEqual(read[.menu], CGPoint(x: 30, y: 12.25))
        XCTAssertNil(read[.use], "an unmoved control must read back as unmoved, not as zero")
    }

    func testNothingSavedReadsAsNoOverrides() {
        let read = readUpright()
        XCTAssertEqual(read, .none)
        XCTAssertTrue(read.isEmpty)
    }

    /// Reset restores the defaults: after it, the next session lays out
    /// exactly as if nothing had ever been moved.
    func testResetClearsEverything() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.fire] = CGPoint(x: -50, y: -50)
        store(overrides)
        XCTAssertFalse(readUpright().isEmpty)

        TouchOverlayLayoutSet.reset(in: defaults)
        XCTAssertTrue(readUpright().isEmpty)
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutSet.userDefaultsKey),
                     "reset removes the key rather than storing an empty table")
    }

    /// Saving an empty table is the same as reset: no key left behind to
    /// decode on every launch.
    func testSavingEmptyRemovesTheKey() {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.use] = CGPoint(x: 1, y: 1)
        store(overrides)
        store(.none)
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutSet.userDefaultsKey))
    }

    /// Garbage under the key (a future format, a corrupted write) must not
    /// take the overlay down with it: it reads as no overrides, the same
    /// tolerant posture `TouchTuning.current` takes toward non-numeric values.
    func testGarbageReadsAsNoOverrides() {
        defaults.set("not json".data(using: .utf8), forKey: TouchOverlayLayoutSet.userDefaultsKey)
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), .none)
        defaults.set(12345, forKey: TouchOverlayLayoutSet.userDefaultsKey)
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), .none)
    }

    /// A control this build does not know (removed, renamed, or from a newer
    /// build) is dropped; a pair that is not two numbers is dropped; the ones
    /// it knows are kept.
    func testUnknownControlsAndMalformedPairsAreDropped() throws {
        let json = """
        {"fireButton":[-10,-20],"laserButton":[5,5],"useButton":[1,"x"],"menuButton":[3]}
        """
        storeUpright(json)
        let read = readUpright()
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
    /// make sense of it without this type. One such object for each layout,
    /// keyed by the window's shape (issue #677).
    func testStoredShapeIsJSONKeyedByControlIdentifier() throws {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.weaponNext] = CGPoint(x: 7, y: -3)
        store(overrides)
        let object = try stored()
        XCTAssertEqual(Set(object.keys), ["upright", "sideways", "tabletop"])
        for shape in object.keys {
            XCTAssertEqual(object[shape] as? [String: [Double]], ["weaponNextButton": [7, -3]], shape)
        }
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutSet.legacyUserDefaultsKey),
                     "a save wrote the key from before there were three layouts")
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
        store(overrides)

        let read = readUpright()
        XCTAssertEqual(read, overrides)
        XCTAssertEqual(read.diameter(for: .fire), 120)
        XCTAssertEqual(read.diameter(for: .use), 44.5)
        XCTAssertEqual(read[.fire], CGPoint(x: -120, y: -80))
        XCTAssertNil(read[.use], "a control that was only resized must not read back as moved")
        XCTAssertNil(read.diameter(for: .menu), "a control that was not resized must read back as its default")
    }

    /// A layout saved before sizes existed is positions only, and it is
    /// under the key from before there were three layouts. It is migrated,
    /// and reads as exactly those positions with every control at its
    /// default size, and lays out frame for frame as it did.
    func testALayoutSavedBeforeSizesLoadsUnchanged() {
        let json = #"{"fireButton":[-120.5,-80],"menuButton":[30,12.25]}"#
        defaults.set(Data(json.utf8), forKey: TouchOverlayLayoutSet.legacyUserDefaultsKey)
        let all = TouchOverlayLayoutSet.current(defaults: defaults)
        let read = all[.upright]
        XCTAssertEqual(all, TouchOverlayLayoutSet(all: read), "the three layouts are not the one that was saved")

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
        all.save(to: defaults)
        let stored = try? JSONSerialization.jsonObject(
            with: defaults.data(forKey: TouchOverlayLayoutSet.userDefaultsKey) ?? Data()) as? [String: [String: [Double]]]
        XCTAssertEqual(stored?.count, 3)
        for shape in TouchLayoutShape.allCases {
            XCTAssertEqual(stored?[shape.rawValue], ["fireButton": [-120.5, -80], "menuButton": [30, 12.25]],
                           shape.rawValue)
        }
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
        storeUpright(json)
        let read = readUpright()
        XCTAssertEqual(read.diameter(for: .fire), TouchOverlayLayoutOverrides.diameterRange.upperBound)
        XCTAssertEqual(read.diameter(for: .use), TouchOverlayLayoutOverrides.diameterRange.lowerBound)
    }

    /// A size that is not a number, or is for a control this build does not
    /// know, is dropped without taking the positions or the other sizes
    /// with it. So is a sizes table that is not a table.
    func testMalformedSizesAreDropped() {
        let json = #"{"fireButton":[-10,-20],"sizes":{"fireButton":"big","useButton":true,"laserButton":90,"menuButton":60}}"#
        storeUpright(json)
        let read = readUpright()
        XCTAssertEqual(read[.fire], CGPoint(x: -10, y: -20))
        XCTAssertNil(read.diameter(for: .fire))
        XCTAssertNil(read.diameter(for: .use), "true is not a size")
        XCTAssertEqual(read.diameter(for: .menu), 60)
        XCTAssertEqual(read.diameters.count, 1)

        storeUpright(#"{"fireButton":[1,2],"sizes":[90]}"#)
        let other = readUpright()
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
        store(overrides)
        XCTAssertEqual(readUpright().diameter(for: .weaponNext), 130)

        TouchOverlayLayoutSet.reset(in: defaults)
        XCTAssertEqual(readUpright(), .none)
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutSet.userDefaultsKey))

        // The editor's Reset: the empty table, saved.
        store(overrides)
        store(.none)
        XCTAssertNil(defaults.object(forKey: TouchOverlayLayoutSet.userDefaultsKey))
    }

    /// The sizes are a table of their own beside the positions, keyed like
    /// them. What a build from before sizes does with it is in
    /// `testAnOlderReaderKeepsThePositions`.
    func testStoredShapeKeepsSizesInTheirOwnTable() throws {
        var overrides = TouchOverlayLayoutOverrides.none
        overrides[.weaponNext] = CGPoint(x: 7, y: -3)
        overrides.setDiameter(96, for: .use)
        store(overrides)
        let object = try XCTUnwrap(try stored()["upright"] as? [String: Any])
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

        // And what the build before three layouts wrote, positions and
        // sizes under its one key, is migrated whole: every layout has
        // both (issue #677).
        defaults.set(overrides.encoded(), forKey: TouchOverlayLayoutSet.legacyUserDefaultsKey)
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), TouchOverlayLayoutSet(all: overrides))
    }

    // MARK: Three layouts (issue #677)

    private var legacyKey: String { TouchOverlayLayoutSet.legacyUserDefaultsKey }
    private var key: String { TouchOverlayLayoutSet.userDefaultsKey }

    private func layout(fire: CGPoint, useDiameter: CGFloat? = nil) -> TouchOverlayLayoutOverrides {
        var layout = TouchOverlayLayoutOverrides.none
        layout[.fire] = fire
        layout.setDiameter(useDiameter, for: .use)
        return layout
    }

    /// Rule 1, as changed in review of pull request 685. Tabletop when
    /// there is a half-open split, whatever the window measures; otherwise
    /// upright when the window is at least as tall as it is wide, and a
    /// square is upright. The window, not its safe area as the issue first
    /// had it: the editor and the session have different safe areas in one
    /// window (`TouchOverlayLayoutShapeSessionTests`).
    func testTheShapeOfAWindow() throws {
        XCTAssertEqual(TouchLayoutShape(windowSize: CGSize(width: 402, height: 874)), .upright)
        XCTAssertEqual(TouchLayoutShape(windowSize: CGSize(width: 874, height: 402)), .sideways)
        XCTAssertEqual(TouchLayoutShape(windowSize: CGSize(width: 600, height: 600)), .upright)
        XCTAssertEqual(TouchLayoutShape(windowSize: CGSize(width: 600.5, height: 600)), .sideways)
        XCTAssertEqual(TouchLayoutShape(windowSize: .zero), .upright)
        XCTAssertEqual(TouchLayoutShape(bounds: CGRect(x: 30, y: 40, width: 700, height: 690)), .sideways)
        XCTAssertEqual(TouchLayoutShape(bounds: CGRect(x: 30, y: 40, width: 690, height: 700)), .upright)

        // An open iPhone Duo held with the fold across, standing half open.
        let duo = CGRect(x: 0, y: 0, width: 669, height: 951)
        let split = try XCTUnwrap(HalfOpenSplit(bounds: duo, hingePartiallyOpen: true, divisions: [
            FoldDivision(frame: CGRect(x: 0, y: 455, width: 669, height: 40), isActive: true),
        ]))
        XCTAssertEqual(TouchLayoutShape(windowSize: duo.size, split: split), .tabletop)
        XCTAssertEqual(TouchLayoutShape(windowSize: CGSize(width: 951, height: 669), split: split), .tabletop)
        XCTAssertEqual(TouchLayoutShape(bounds: duo, split: split), .tabletop)
        XCTAssertEqual(TouchLayoutShape(windowSize: duo.size, split: nil), .upright)
    }

    /// The windows the app is really shown in map as they did when the
    /// safe area decided: taking the whole window changed nothing for a
    /// phone, a closed or open iPhone Duo, or an iPad held either way. Each
    /// is the window with insets of the order the editor has in it.
    func testTheDevicesWindowsKeepTheirShapes() {
        let windows: [(name: String, size: CGSize, insets: UIEdgeInsets, shape: TouchLayoutShape)] = [
            ("iPhone 18 Pro upright", CGSize(width: 402, height: 874),
             UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0), .upright),
            ("iPhone 18 Pro sideways", CGSize(width: 874, height: 402),
             UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62), .sideways),
            ("iPhone 13 mini upright", CGSize(width: 360, height: 780),
             UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0), .upright),
            ("iPhone 13 mini sideways", CGSize(width: 780, height: 360),
             UIEdgeInsets(top: 0, left: 50, bottom: 21, right: 50), .sideways),
            ("closed Duo upright", CGSize(width: 466, height: 678),
             UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84), .upright),
            ("closed Duo sideways", CGSize(width: 678, height: 466),
             UIEdgeInsets(top: 84, left: 0, bottom: 0, right: 0), .sideways),
            ("open Duo wide", CGSize(width: 951, height: 669),
             UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84), .sideways),
            ("open Duo tall", CGSize(width: 669, height: 951),
             UIEdgeInsets(top: 84, left: 0, bottom: 0, right: 0), .upright),
            ("iPad Pro 13 upright", CGSize(width: 1032, height: 1376),
             UIEdgeInsets(top: 32, left: 0, bottom: 28, right: 0), .upright),
            ("iPad Pro 13 sideways", CGSize(width: 1376, height: 1032),
             UIEdgeInsets(top: 32, left: 0, bottom: 28, right: 0), .sideways),
        ]
        for window in windows {
            XCTAssertEqual(TouchLayoutShape(windowSize: window.size), window.shape, window.name)
            // What the first rule gave, with the editor's insets and with
            // none, which is the most a session's can differ.
            let safe = CGRect(origin: .zero, size: window.size).inset(by: window.insets).size
            XCTAssertEqual(safe.height >= safe.width ? TouchLayoutShape.upright : .sideways, window.shape,
                           "\(window.name): the safe-area rule gave another shape")
        }
        // Half open, the open Duo is Tabletop held either way.
        for size in [CGSize(width: 669, height: 951), CGSize(width: 951, height: 669)] {
            let bounds = CGRect(origin: .zero, size: size)
            let split = HalfOpenSplit(bounds: bounds, hingePartiallyOpen: true, divisions: [
                FoldDivision(frame: CGRect(x: 0, y: bounds.midY - 20, width: bounds.width, height: 40),
                             isActive: true),
            ])
            XCTAssertNotNil(split, "\(size)")
            XCTAssertEqual(TouchLayoutShape(bounds: bounds, split: split), .tabletop, "\(size)")
        }
    }

    /// Rule 2. Three different layouts survive a save and a read, each
    /// under its own shape and each in the one layout's format.
    func testThreeLayoutsReadBackEachUnderItsShape() throws {
        var set = TouchOverlayLayoutSet.apart
        set[.upright] = layout(fire: CGPoint(x: -10, y: -20))
        set[.sideways] = layout(fire: CGPoint(x: -30, y: -40), useDiameter: 96)
        set[.tabletop] = layout(fire: CGPoint(x: -50, y: -60))
        set.save(to: defaults)

        let read = TouchOverlayLayoutSet.current(defaults: defaults)
        XCTAssertEqual(read, set)
        XCTAssertEqual(read[.upright][.fire], CGPoint(x: -10, y: -20))
        XCTAssertEqual(read[.sideways][.fire], CGPoint(x: -30, y: -40))
        XCTAssertEqual(read[.sideways].diameter(for: .use), 96)
        XCTAssertNil(read[.upright].diameter(for: .use))
        XCTAssertEqual(read[.tabletop][.fire], CGPoint(x: -50, y: -60))

        let object = try stored()
        XCTAssertEqual(object["upright"] as? [String: [Double]], ["fireButton": [-10, -20]])
        XCTAssertEqual(object["tabletop"] as? [String: [Double]], ["fireButton": [-50, -60]])
        // One layout's value is what the one layout's decoder reads.
        let sideways = try JSONSerialization.data(withJSONObject: try XCTUnwrap(object["sideways"]))
        XCTAssertEqual(TouchOverlayLayoutOverrides.decode(sideways), set[.sideways])
    }

    /// Rule 2. A layout with nothing moved has no entry, and with all
    /// three empty the key is removed.
    func testAnUntouchedLayoutHasNoEntryAndThreeOfThemNoKey() throws {
        XCTAssertTrue(TouchOverlayLayoutSet.none.isEmpty)
        var set = TouchOverlayLayoutSet.apart
        set[.sideways] = layout(fire: CGPoint(x: 5, y: 5))
        XCTAssertFalse(set.isEmpty)
        set.save(to: defaults)
        XCTAssertEqual(Set(try stored().keys), ["sideways", "separate"])
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults)[.upright], .none)

        set[.sideways] = .none
        set.shareEverywhere(.sideways)
        XCTAssertTrue(set.isEmpty)
        XCTAssertEqual(set, .none)
        set.save(to: defaults)
        XCTAssertNil(defaults.object(forKey: key))
    }

    /// Rule 2. What is wrong with one layout, or with one entry of one,
    /// costs that and nothing else.
    func testTheThreeAreReadTolerantly() {
        let json = """
        {"upright":{"fireButton":[-10,-20],"laserButton":[5,5],"useButton":[1,"x"],"sizes":{"menuButton":60,"useButton":true}},
         "sideways":"not a layout","diagonal":{"fireButton":[1,2]},"tabletop":{"menuButton":[3,4]}}
        """
        defaults.set(Data(json.utf8), forKey: key)
        let read = TouchOverlayLayoutSet.current(defaults: defaults)
        XCTAssertEqual(read[.upright], TouchOverlayLayoutOverrides(offsets: [.fire: CGPoint(x: -10, y: -20)],
                                                                    diameters: [.menu: 60]))
        XCTAssertEqual(read[.sideways], .none)
        XCTAssertEqual(read[.tabletop], TouchOverlayLayoutOverrides(offsets: [.menu: CGPoint(x: 3, y: 4)]))

        defaults.set(Data(#"[{"fireButton":[1,2]}]"#.utf8), forKey: key)
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), .none)
    }

    /// Rule 3. The one layout from before becomes all three, the old key
    /// goes, and a second run changes nothing.
    func testTheOldLayoutIsMigratedIntoAllThreeOnce() throws {
        let old = layout(fire: CGPoint(x: -120, y: -80), useDiameter: 96)
        defaults.set(old.encoded(), forKey: legacyKey)

        TouchOverlayLayoutSet.migrate(in: defaults)

        XCTAssertNil(defaults.object(forKey: legacyKey), "the old key was left in place")
        let migrated = try XCTUnwrap(defaults.data(forKey: key), "nothing was written under the new key")
        let read = TouchOverlayLayoutSet.current(defaults: defaults)
        for shape in TouchLayoutShape.allCases {
            XCTAssertEqual(read[shape], old, "\(shape) is not the layout the player had")
        }

        TouchOverlayLayoutSet.migrate(in: defaults)
        XCTAssertEqual(defaults.data(forKey: key), migrated, "a second migration changed what is stored")
        XCTAssertNil(defaults.object(forKey: legacyKey))
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), read)
    }

    /// Rule 3. Reading is what migrates: a session or the editor that asks
    /// for the layouts finds the old one, with no step before it.
    func testReadingMigrates() {
        let old = layout(fire: CGPoint(x: -40, y: -60))
        defaults.set(old.encoded(), forKey: legacyKey)
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), TouchOverlayLayoutSet(all: old))
        XCTAssertNil(defaults.object(forKey: legacyKey))
        XCTAssertNotNil(defaults.object(forKey: key))
    }

    /// Rule 4. A reset after migration stays reset: migrate, clear all
    /// three, and at the next launch every layout is the default. With the
    /// old key left in place the cleared set removes the new key, and the
    /// next launch migrates the old layout back.
    func testAResetAfterMigrationStaysReset() {
        defaults.set(layout(fire: CGPoint(x: -120, y: -80)).encoded(), forKey: legacyKey)
        var set = TouchOverlayLayoutSet.current(defaults: defaults)
        XCTAssertFalse(set.isEmpty, "the premise: there was a layout to migrate")

        for shape in TouchLayoutShape.allCases { set[shape] = .none }
        set.save(to: defaults)

        // The next launch.
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), .none)
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertNil(defaults.object(forKey: legacyKey))
    }

    /// The same for one layout changed after migration: the next launch
    /// reads the change, not the old layout again.
    func testAChangeAfterMigrationIsNotMigratedOver() {
        let old = layout(fire: CGPoint(x: -120, y: -80))
        defaults.set(old.encoded(), forKey: legacyKey)
        var set = TouchOverlayLayoutSet.current(defaults: defaults)
        XCTAssertTrue(set.sameInEveryShape, "one layout migrated into three is one arrangement")
        set.keepApart()
        set[.sideways] = layout(fire: CGPoint(x: 10, y: 10))
        set.save(to: defaults)

        let read = TouchOverlayLayoutSet.current(defaults: defaults)
        XCTAssertEqual(read[.sideways][.fire], CGPoint(x: 10, y: 10))
        XCTAssertEqual(read[.upright], old)
    }

    /// Where both keys are present, an older build was run again after
    /// this one and its editor saved: the old key is the later of the two.
    /// It is dropped unread all the same, and the three layouts are kept.
    /// What is traded away is whatever was saved in the older build;
    /// taking it would put one layout over three, and it must go so that
    /// it cannot come back after a later reset.
    func testAnOldKeyWrittenBesideTheNewOneIsDroppedAndTheThreeKept() {
        var set = TouchOverlayLayoutSet.apart
        set[.upright] = layout(fire: CGPoint(x: 1, y: 2))
        set.save(to: defaults)
        defaults.set(layout(fire: CGPoint(x: -120, y: -80)).encoded(), forKey: legacyKey)

        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), set)
        XCTAssertNil(defaults.object(forKey: legacyKey))
    }

    /// An old key holding nothing a layout can be read from is removed and
    /// nothing is written for it.
    func testAnOldKeyWithNoLayoutInItIsRemoved() {
        for garbage in [Data("not json".utf8) as Any, 12345, Data("{}".utf8)] {
            defaults.set(garbage, forKey: legacyKey)
            XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), .none)
            XCTAssertNil(defaults.object(forKey: legacyKey))
            XCTAssertNil(defaults.object(forKey: key))
        }
    }

    /// Rule 5. A new install has neither key, reads three default
    /// layouts, and writes nothing.
    func testANewInstallReadsThreeDefaultsAndWritesNothing() {
        let read = TouchOverlayLayoutSet.current(defaults: defaults)
        XCTAssertEqual(read, .none)
        for shape in TouchLayoutShape.allCases { XCTAssertEqual(read[shape], .none) }
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertNil(defaults.object(forKey: legacyKey))
        XCTAssertTrue(defaults.persistentDomain(forName: suite)?.isEmpty ?? true,
                      "reading a new install's layouts wrote \(defaults.persistentDomain(forName: suite) ?? [:])")
    }

    /// Reset leaves nothing of either key.
    func testResetRemovesBothKeys() {
        store(layout(fire: CGPoint(x: 1, y: 1)))
        defaults.set(layout(fire: CGPoint(x: 2, y: 2)).encoded(), forKey: legacyKey)
        TouchOverlayLayoutSet.reset(in: defaults)
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertNil(defaults.object(forKey: legacyKey))
    }

    // MARK: Same in every shape

    /// The default, and what a set is until the player says otherwise: a
    /// write to one layout is a write to all three, and nothing but the
    /// layouts is stored.
    func testALayoutIsTheSameInEveryShapeUntilKeptApart() throws {
        var set = TouchOverlayLayoutSet.current(defaults: defaults)
        XCTAssertTrue(set.sameInEveryShape)
        let first = layout(fire: CGPoint(x: -10, y: -20), useDiameter: 96)
        set[.sideways] = first
        for shape in TouchLayoutShape.allCases { XCTAssertEqual(set[shape], first, shape.rawValue) }
        set.save(to: defaults)
        XCTAssertEqual(Set(try stored().keys), ["upright", "sideways", "tabletop"])
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), set)

        set.keepApart()
        set[.upright] = .none
        XCTAssertEqual(set[.upright], .none)
        XCTAssertEqual(set[.sideways], first, "a change kept apart reached another layout")
        XCTAssertEqual(set[.tabletop], first)
    }

    /// A player whose stored layouts already differ has them kept apart,
    /// though nothing stored says so: switched on for them, the first
    /// change would overwrite the other two.
    func testStoredLayoutsThatDifferAreKeptApart() {
        defaults.set(Data(#"{"upright":{"fireButton":[-10,-20]},"sideways":{"fireButton":[-30,-40]}}"#.utf8),
                     forKey: key)
        var read = TouchOverlayLayoutSet.current(defaults: defaults)
        XCTAssertFalse(read.sameInEveryShape)
        read[.upright][.use] = CGPoint(x: 1, y: 1)
        XCTAssertEqual(read[.sideways][.fire], CGPoint(x: -30, y: -40))
        XCTAssertNil(read[.sideways][.use])
        XCTAssertEqual(read[.tabletop], .none)

        // Only one of the three moved is a difference too.
        defaults.set(Data(#"{"tabletop":{"fireButton":[-10,-20]}}"#.utf8), forKey: key)
        XCTAssertFalse(TouchOverlayLayoutSet.current(defaults: defaults).sameInEveryShape)
        // And three that are equal are one arrangement.
        let one = #"{"fireButton":[-10,-20]}"#
        defaults.set(Data(#"{"upright":\#(one),"sideways":\#(one),"tabletop":\#(one)}"#.utf8), forKey: key)
        XCTAssertTrue(TouchOverlayLayoutSet.current(defaults: defaults).sameInEveryShape)
    }

    /// Kept apart while still equal, or with nothing moved, is remembered.
    func testKeptApartIsRememberedWhileTheLayoutsAreEqual() {
        for moved in [TouchOverlayLayoutOverrides.none, layout(fire: CGPoint(x: -10, y: -20))] {
            var set = TouchOverlayLayoutSet(all: moved)
            set.keepApart()
            XCTAssertFalse(set.isEmpty)
            set.save(to: defaults)
            let read = TouchOverlayLayoutSet.current(defaults: defaults)
            XCTAssertFalse(read.sameInEveryShape)
            XCTAssertEqual(read, set)
        }
    }

    /// One arrangement again: the layout named replaces the other two.
    func testSharingMakesTheNamedLayoutAllThree() {
        var set = TouchOverlayLayoutSet.apart
        set[.upright] = layout(fire: CGPoint(x: -10, y: -20))
        set[.sideways] = layout(fire: CGPoint(x: -30, y: -40))
        XCTAssertFalse(set.areEqual)
        set.shareEverywhere(.sideways)
        XCTAssertTrue(set.sameInEveryShape)
        for shape in TouchLayoutShape.allCases {
            XCTAssertEqual(set[shape][.fire], CGPoint(x: -30, y: -40), shape.rawValue)
        }
    }
}

extension TouchOverlayLayoutSet {
    /// Three shipped layouts, each to be changed by itself.
    static var apart: TouchOverlayLayoutSet {
        var set = TouchOverlayLayoutSet.none
        set.keepApart()
        return set
    }
}
