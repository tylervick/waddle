import CoreGraphics
import Foundation

/// Where the player put each overlay button (issue #115): an offset from
/// the control's default center, in *reference* points (`TouchOverlayLayout`
/// scale 1.0), so an arrangement made on a phone keeps its shape on an iPad
/// exactly as the defaults do. `TouchOverlayLayout` multiplies the offset by
/// its scale and clamps the result inside the window; a control with no
/// entry sits at its default.
///
/// It also holds the size the player gave each button (issue #647): a
/// diameter in reference points, scaled the same way, so a button made
/// bigger on a phone is as much bigger on an iPad. A control with no entry
/// is drawn at its `baseDiameter`.
///
/// And how strongly the player wants each button drawn (issue #702): an
/// opacity in `opacityRange`, in a table of its own under `opacity` for the
/// reason sizes have one. A control with no entry is drawn as it always
/// has been.
///
/// This is one layout. The player has three, one for each shape the
/// window can have (`TouchOverlayLayoutSet`, issue #677), and that is what
/// is stored and read.
///
/// One layout is plain JSON keyed by the controls'
/// accessibility identifiers (`{"fireButton":[-120,-80]}`), with the sizes
/// in a table of their own under `sizes`
/// (`{"fireButton":[-120,-80],"sizes":{"useButton":96}}`). A table of their
/// own and not a third number in the pair: a build from before sizes reads
/// `sizes` as a control it does not know and drops it, and still reads every
/// position, where a three-number pair would have lost the position too.
/// Tolerant on read, like
/// `TouchTuning.current`: garbage, an unknown control, a malformed pair or a
/// non-finite coordinate each drop that entry rather than taking the overlay
/// down with it.
struct TouchOverlayLayoutOverrides: Equatable {
    private(set) var offsets: [TouchOverlayControl: CGPoint]
    /// Diameters in reference points, each within `diameterRange` and none
    /// equal to its control's `baseDiameter`.
    private(set) var diameters: [TouchOverlayControl: CGFloat]
    /// Opacities, each within `opacityRange` and none 1.
    private(set) var opacities: [TouchOverlayControl: CGFloat]

    /// The faintest a button can be made, and the default, which is as
    /// buttons have always been drawn. At 40 percent the label is still
    /// read at a glance over the dimmed picture and over the bright status
    /// bar; at 30 a button over the sky is a smudge (issue #702).
    static let opacityRange: ClosedRange<CGFloat> = 0.4...1

    /// The smallest and largest a button can be made, in reference points.
    /// 44 is the smallest target Apple's guidelines call hittable;
    /// `TouchOverlayLayout.minimumDiameter(for:)` is the floor on screen,
    /// where the scale is under 1 on a phone. 160 is roughly
    /// twice FIRE, the largest default: past it one button covers most of a
    /// phone's thumb arc.
    static let diameterRange: ClosedRange<CGFloat> = 44...160

    init(offsets: [TouchOverlayControl: CGPoint] = [:],
         diameters: [TouchOverlayControl: CGFloat] = [:],
         opacities: [TouchOverlayControl: CGFloat] = [:]) {
        self.offsets = offsets.filter { $0.value.x.isFinite && $0.value.y.isFinite }
        self.diameters = [:]
        self.opacities = [:]
        for (control, diameter) in diameters { setDiameter(diameter, for: control) }
        for (control, opacity) in opacities { setOpacity(opacity, for: control) }
    }

    /// The shipped layout: nothing moved, nothing resized.
    static let none = TouchOverlayLayoutOverrides()

    var isEmpty: Bool { offsets.isEmpty && diameters.isEmpty && opacities.isEmpty }

    /// The diameter the player gave `control`, in reference points, or nil
    /// when it is its default size.
    func diameter(for control: TouchOverlayControl) -> CGFloat? {
        diameters[control]
    }

    /// Stores `diameter` clamped into `diameterRange`. Nil, a non-finite
    /// value, or the control's own `baseDiameter` removes the entry, so
    /// "resized back" and "never resized" are the same stored state.
    mutating func setDiameter(_ diameter: CGFloat?, for control: TouchOverlayControl) {
        guard let diameter, diameter.isFinite else {
            diameters.removeValue(forKey: control)
            return
        }
        let clamped = min(max(diameter, Self.diameterRange.lowerBound), Self.diameterRange.upperBound)
        if clamped == control.baseDiameter {
            diameters.removeValue(forKey: control)
        } else {
            diameters[control] = clamped
        }
    }

    /// The opacity the player gave `control`, or nil when it is drawn as
    /// it always has been.
    func opacity(for control: TouchOverlayControl) -> CGFloat? {
        opacities[control]
    }

    /// Stores `opacity` clamped into `opacityRange`: a value under the
    /// limit, which a build with a lower one may have written, is read as
    /// the limit. Nil, a non-finite value or 1 removes the entry.
    mutating func setOpacity(_ opacity: CGFloat?, for control: TouchOverlayControl) {
        guard let opacity, opacity.isFinite else {
            opacities.removeValue(forKey: control)
            return
        }
        let clamped = min(max(opacity, Self.opacityRange.lowerBound), Self.opacityRange.upperBound)
        if clamped == Self.opacityRange.upperBound {
            opacities.removeValue(forKey: control)
        } else {
            opacities[control] = clamped
        }
    }

    /// The control's offset, or nil when it sits at its default. Setting nil
    /// (or a non-finite point, which could put a button nowhere) removes it.
    subscript(control: TouchOverlayControl) -> CGPoint? {
        get { offsets[control] }
        set {
            if let point = newValue, point.x.isFinite, point.y.isFinite {
                offsets[control] = point
            } else {
                offsets.removeValue(forKey: control)
            }
        }
    }

    /// The key of the sizes table inside the stored object. Not a control's
    /// identifier, and must never become one.
    static let sizesKey = "sizes"
    /// The key of the opacities table, beside `sizes` and for the same
    /// reason.
    static let opacityKey = "opacity"

    /// One layout as a JSON object, which is how it is stored: on its own
    /// before there were three (issue #677), and as one of
    /// `TouchOverlayLayoutSet`'s three values since.
    var jsonObject: [String: Any] {
        var object: [String: Any] = [:]
        for (control, point) in offsets {
            object[control.rawValue] = [Double(point.x), Double(point.y)]
        }
        if !diameters.isEmpty {
            var sizes: [String: Double] = [:]
            for (control, diameter) in diameters { sizes[control.rawValue] = Double(diameter) }
            object[Self.sizesKey] = sizes
        }
        if !opacities.isEmpty {
            var table: [String: Double] = [:]
            for (control, opacity) in opacities { table[control.rawValue] = Double(opacity) }
            object[Self.opacityKey] = table
        }
        return object
    }

    func encoded() -> Data {
        // Every value is a finite Double by construction, so this cannot throw.
        (try? JSONSerialization.data(withJSONObject: jsonObject, options: [.sortedKeys])) ?? Data()
    }

    static func decode(_ data: Data) -> TouchOverlayLayoutOverrides {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .none
        }
        return TouchOverlayLayoutOverrides(jsonObject: object)
    }

    /// The tolerant read: whatever in `object` is not a known control's
    /// pair of finite numbers, or a size for one, is dropped by itself.
    init(jsonObject object: [String: Any]) {
        var offsets: [TouchOverlayControl: CGPoint] = [:]
        for (key, value) in object {
            guard let control = TouchOverlayControl(rawValue: key),
                  let pair = value as? [Double], pair.count == 2,
                  pair[0].isFinite, pair[1].isFinite
            else { continue }
            offsets[control] = CGPoint(x: pair[0], y: pair[1])
        }
        // A size outside the range is clamped by the initializer rather than
        // dropped: a build with a wider range wrote it, and the nearest size
        // this one allows is closer to what the player chose than the default.
        self.init(offsets: offsets, diameters: Self.table(object[Self.sizesKey]),
                  opacities: Self.table(object[Self.opacityKey]))
    }

    /// A table of a number for each control, the numbers as stored: the
    /// initializer clamps them.
    private static func table(_ value: Any?) -> [TouchOverlayControl: CGFloat] {
        var table: [TouchOverlayControl: CGFloat] = [:]
        for (key, value) in value as? [String: Any] ?? [:] {
            // `as? Double` alone would take `true` for 1.
            guard let control = TouchOverlayControl(rawValue: key),
                  let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite
            else { continue }
            table[control] = CGFloat(number.doubleValue)
        }
        return table
    }
}

/// The shape of the window the game is drawn in, which is what a layout is
/// kept for (issue #677). A layout made upright used to be applied sideways
/// too, measured from defaults that stand somewhere else there, so it landed
/// where the player had never seen it.
enum TouchLayoutShape: String, CaseIterable, Hashable {
    /// The window is at least as tall as it is wide.
    case upright
    /// The window is wider than it is tall.
    case sideways
    /// An iPhone Duo standing half open with the fold across the window.
    case tabletop

    /// The shape of a window of `windowSize`. A half-open split decides it
    /// alone: the controls are then in the lower half, whatever the window
    /// measures. A square window is upright.
    ///
    /// The window's whole size, and not its size less the safe area as
    /// issue #677 first had it. The editor and the session do not have the
    /// same safe area in the same window: the editor keeps the status bar
    /// and the session hides it, about 32 pt on an iPad
    /// (docs/learnings/the-layout-editor-and-the-session-scale-differently-on-ipad.md).
    /// So an iPad window 1000 by 1040 was sideways in the editor (1000 by
    /// 980 safe) and upright in play (1000 by 1020), and the player edited
    /// one layout and was shown another (review of pull request 685). The
    /// window is the one thing the two share.
    init(windowSize: CGSize, split: HalfOpenSplit? = nil) {
        if split != nil {
            self = .tabletop
        } else {
            self = windowSize.height >= windowSize.width ? .upright : .sideways
        }
    }

    /// The shape of the window a full-window view with `bounds` is in.
    init(bounds: CGRect, split: HalfOpenSplit? = nil) {
        self.init(windowSize: bounds.size, split: split)
    }
}

/// The three layouts, one for each `TouchLayoutShape` (issue #677).
///
/// Persisted in UserDefaults under `userDefaultsKey` as one JSON object
/// keyed by the shape, each value a layout in the format
/// `TouchOverlayLayoutOverrides` has always had
/// (`{"upright":{"fireButton":[-120,-80]},"sideways":{"sizes":{"useButton":96}}}`).
/// A layout with nothing moved has no entry, and with all three empty the
/// key is removed, so "reset" and "never moved" are the same stored state.
///
/// Most players want one arrangement, so the three are kept the same until
/// the player says otherwise (`sameInEveryShape`): a write to one is then
/// a write to all. That is the default, and it is also what a player gets
/// who has never heard of it, with one exception: stored layouts that
/// already differ are read as kept apart, so nothing is overwritten. Kept
/// apart while still equal is the one state the layouts cannot say for
/// themselves, so it is stored, as `"separate": true`.
///
/// Read once at overlay-install time like `TouchTuning` and the scheme: a
/// layout saved mid-session applies to the next session. Tolerant on read:
/// garbage is no layouts, an unknown shape or a value that is not an object
/// is dropped by itself, and inside a layout the one layout's rules apply.
struct TouchOverlayLayoutSet: Equatable {
    /// Only the layouts with something moved or resized.
    private var layouts: [TouchLayoutShape: TouchOverlayLayoutOverrides] = [:]

    /// Whether a change to one layout is a change to all three. While it is
    /// true the three are equal. See `shareEverywhere(_:)` and `keepApart()`.
    private(set) var sameInEveryShape = true

    /// Whether the three hold the same arrangement, however they are kept.
    var areEqual: Bool {
        let first = self[.upright]
        return TouchLayoutShape.allCases.allSatisfy { self[$0] == first }
    }

    /// One arrangement from here on: the one for `shape`, which replaces
    /// the other two.
    mutating func shareEverywhere(_ shape: TouchLayoutShape) {
        let chosen = self[shape]
        sameInEveryShape = true
        self[shape] = chosen
    }

    /// An arrangement for each shape from here on, each starting as it is.
    mutating func keepApart() { sameInEveryShape = false }

    /// Every layout as shipped, kept as they were kept.
    mutating func clear() { layouts = [:] }

    /// Three shipped layouts.
    static let none = TouchOverlayLayoutSet()

    init() {}

    /// `layout` as all three, which is what the one layout from before
    /// there were three becomes.
    init(all layout: TouchOverlayLayoutOverrides) {
        for shape in TouchLayoutShape.allCases { self[shape] = layout }
    }

    /// Nothing moved or resized, and nothing to remember about it.
    var isEmpty: Bool { layouts.isEmpty && sameInEveryShape }

    subscript(shape: TouchLayoutShape) -> TouchOverlayLayoutOverrides {
        get { layouts[shape] ?? .none }
        set {
            let stored = newValue.isEmpty ? nil : newValue
            for target in sameInEveryShape ? TouchLayoutShape.allCases : [shape] { layouts[target] = stored }
        }
    }

    /// Beside the shapes in the stored object. Not a shape's name, and must
    /// never become one; a reader that does not know it drops it.
    static let separateKey = "separate"

    static let userDefaultsKey = "touchOverlayLayouts"
    /// Where the one layout was kept before there were three. Read by
    /// `migrate(in:)` and by nothing else.
    static let legacyUserDefaultsKey = "touchOverlayLayoutOffsets"

    /// The stored layouts, after `migrate(in:)`.
    static func current(defaults: UserDefaults = .standard) -> TouchOverlayLayoutSet {
        migrate(in: defaults)
        guard let data = defaults.data(forKey: userDefaultsKey) else { return .none }
        return decode(data)
    }

    /// Moves the one layout from before there were three into all three,
    /// once: the player's buttons stay where they are in every window.
    ///
    /// The old key is removed whenever it is found, not only when it is
    /// copied. Left in place it would come back: a player who then reset
    /// all three removes the new key (`save(to:)`), and the next launch
    /// would find the old layout with no new one and migrate it again.
    ///
    /// Where both keys are present the new one is kept and the old one is
    /// dropped unread. That is a trade, not the later word winning: an old
    /// key beside a new one was written after it, by an older build run
    /// again (which reads no layout after the migration, so it wrote from
    /// the defaults). Taking it would replace three layouts with that one,
    /// and only a TestFlight tester can go back a build; so what the older
    /// build's editor saved is what is lost.
    static func migrate(in defaults: UserDefaults = .standard) {
        guard let legacy = defaults.object(forKey: legacyUserDefaultsKey) else { return }
        if defaults.object(forKey: userDefaultsKey) == nil, let data = legacy as? Data {
            TouchOverlayLayoutSet(all: .decode(data)).save(to: defaults)
        }
        defaults.removeObject(forKey: legacyUserDefaultsKey)
    }

    /// Writes the three, or removes the key when none has anything moved or
    /// resized so there is nothing to decode on every launch.
    func save(to defaults: UserDefaults = .standard) {
        if isEmpty {
            defaults.removeObject(forKey: Self.userDefaultsKey)
        } else {
            defaults.set(encoded(), forKey: Self.userDefaultsKey)
        }
    }

    /// Three shipped layouts, and nothing left of an older build's one.
    static func reset(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: userDefaultsKey)
        defaults.removeObject(forKey: legacyUserDefaultsKey)
    }

    func encoded() -> Data {
        var object: [String: Any] = [:]
        for (shape, layout) in layouts { object[shape.rawValue] = layout.jsonObject }
        if !sameInEveryShape { object[Self.separateKey] = true }
        // Every value is a finite Double by construction, so this cannot throw.
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    static func decode(_ data: Data) -> TouchOverlayLayoutSet {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .none
        }
        var set = TouchOverlayLayoutSet()
        set.keepApart()
        for (key, value) in object {
            guard let shape = TouchLayoutShape(rawValue: key), let layout = value as? [String: Any]
            else { continue }
            set[shape] = TouchOverlayLayoutOverrides(jsonObject: layout)
        }
        // Layouts that differ are kept apart whatever else is stored.
        if set.areEqual, object[separateKey] as? Bool != true { set.shareEverywhere(.upright) }
        return set
    }
}
