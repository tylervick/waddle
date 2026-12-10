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
/// Persisted in UserDefaults as plain JSON keyed by the controls'
/// accessibility identifiers (`{"fireButton":[-120,-80]}`), with the sizes
/// in a table of their own under `sizes`
/// (`{"fireButton":[-120,-80],"sizes":{"useButton":96}}`). A table of their
/// own and not a third number in the pair: a build from before sizes reads
/// `sizes` as a control it does not know and drops it, and still reads every
/// position, where a three-number pair would have lost the position too.
/// Read once at
/// overlay-install time like `TouchTuning` and the scheme: a layout saved
/// mid-session applies to the next session. Tolerant on read, like
/// `TouchTuning.current`: garbage, an unknown control, a malformed pair or a
/// non-finite coordinate each drop that entry rather than taking the overlay
/// down with it.
struct TouchOverlayLayoutOverrides: Equatable {
    private(set) var offsets: [TouchOverlayControl: CGPoint]
    /// Diameters in reference points, each within `diameterRange` and none
    /// equal to its control's `baseDiameter`.
    private(set) var diameters: [TouchOverlayControl: CGFloat]

    /// The smallest and largest a button can be made, in reference points.
    /// 44 is the smallest target Apple's guidelines call hittable, and
    /// `TouchOverlayLayout` holds a resized button to it on screen as well,
    /// in a window small enough to scale the controls down. 160 is roughly
    /// twice FIRE, the largest default: past it one button covers most of a
    /// phone's thumb arc.
    static let diameterRange: ClosedRange<CGFloat> = 44...160

    init(offsets: [TouchOverlayControl: CGPoint] = [:],
         diameters: [TouchOverlayControl: CGFloat] = [:]) {
        self.offsets = offsets.filter { $0.value.x.isFinite && $0.value.y.isFinite }
        self.diameters = [:]
        for (control, diameter) in diameters { setDiameter(diameter, for: control) }
    }

    /// The shipped layout: nothing moved, nothing resized.
    static let none = TouchOverlayLayoutOverrides()

    var isEmpty: Bool { offsets.isEmpty && diameters.isEmpty }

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

    static let userDefaultsKey = "touchOverlayLayoutOffsets"
    /// The key of the sizes table inside the stored object. Not a control's
    /// identifier, and must never become one.
    static let sizesKey = "sizes"

    static func current(defaults: UserDefaults = .standard) -> TouchOverlayLayoutOverrides {
        guard let data = defaults.data(forKey: userDefaultsKey) else { return .none }
        return decode(data)
    }

    /// Writes the table, or removes the key when nothing is moved or resized so there
    /// is nothing to decode on every launch and "reset" and "never moved"
    /// are the same stored state.
    func save(to defaults: UserDefaults = .standard) {
        if isEmpty {
            defaults.removeObject(forKey: Self.userDefaultsKey)
        } else {
            defaults.set(encoded(), forKey: Self.userDefaultsKey)
        }
    }

    static func reset(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: userDefaultsKey)
    }

    func encoded() -> Data {
        var object: [String: Any] = [:]
        for (control, point) in offsets {
            object[control.rawValue] = [Double(point.x), Double(point.y)]
        }
        if !diameters.isEmpty {
            var sizes: [String: Double] = [:]
            for (control, diameter) in diameters { sizes[control.rawValue] = Double(diameter) }
            object[Self.sizesKey] = sizes
        }
        // Every value is a finite Double by construction, so this cannot throw.
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    static func decode(_ data: Data) -> TouchOverlayLayoutOverrides {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .none
        }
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
        var diameters: [TouchOverlayControl: CGFloat] = [:]
        if let sizes = object[sizesKey] as? [String: Any] {
            for (key, value) in sizes {
                // `as? Double` alone would take `true` for 1.
                guard let control = TouchOverlayControl(rawValue: key),
                      let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue.isFinite
                else { continue }
                diameters[control] = CGFloat(number.doubleValue)
            }
        }
        return TouchOverlayLayoutOverrides(offsets: offsets, diameters: diameters)
    }
}
