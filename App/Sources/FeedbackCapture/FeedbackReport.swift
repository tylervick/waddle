#if DEBUG
import CoreGraphics
import Foundation

// Everything under App/Sources/FeedbackCapture/ is the Debug-only feedback
// capture (issues 687 to 693). Each file there is one `#if DEBUG` block from
// its first line to its last, and nothing outside the folder is part of the
// feature, so "none of it is in a Release build" can be checked by looking
// at the folder alone (issue 689).

/// What `report.json` holds: the note and the state of the app when the
/// report was taken (issue 688).
///
/// Every field is a plain value handed in by whoever takes the report, so
/// the model needs no engine, no window and no `UserDefaults`, and the
/// tests build one from literals. The convenience initialisers further down
/// are where the app's own types are turned into these.
///
/// The file is read on a Mac after being copied off the phone, by people and
/// by scripts, so it is plain JSON with names instead of raw numbers: an
/// orientation is `"landscapeLeft"`, not `4`.
struct FeedbackReport: Codable, Equatable, Sendable {
    /// The `schema` this build writes, and the highest one it reads: a
    /// report with a higher number is refused, so an older build lists it as
    /// unreadable instead of giving its fields meanings they no longer have.
    ///
    /// - Raise it when something already written changes meaning or goes
    ///   away: a field, its unit, or the raw value of an enum.
    /// - A new optional field does not need it: an older build ignores it.
    /// - A new enum value (a new `Screen` kind, orientation or hinge pose)
    ///   does not need it either, but it is not free: an older build cannot
    ///   decode the value, so every report that uses it is unreadable there.
    ///   That is safe, since the report is still listed and can be deleted,
    ///   and raising the number would only make the new build's other reports
    ///   unreadable too. If older builds must go on reading such reports,
    ///   write the nearest existing value and put the detail in a new
    ///   optional field.
    static let currentSchema = 1

    var schema: Int
    /// What the tester typed. May be empty: the picture is often enough.
    var note: String
    /// Kept to the millisecond, which is what `report.json` holds, so a
    /// report read back equals the one saved.
    var createdAt: Date
    var screen: Screen
    var window: Window
    var touch: TouchSetup
    var build: Build

    init(schema: Int = FeedbackReport.currentSchema, note: String, createdAt: Date,
         screen: Screen, window: Window, touch: TouchSetup, build: Build) {
        self.schema = schema
        self.note = note
        self.createdAt = FeedbackReportDate.toMillisecond(createdAt)
        self.screen = screen
        self.window = window
        self.touch = touch
        self.build = build
    }

    /// Which screen the report was taken on.
    enum Screen: Equatable, Sendable {
        /// In a session. `name` is the session's name as the session log and
        /// the breadcrumbs have it; `gameState` is `WoofIOS_DebugGameState()`.
        case session(name: String, gameState: String)
        case layoutEditor
        case launcher
    }

    struct Window: Codable, Equatable, Sendable {
        /// In points.
        var size: Size
        var orientation: Orientation
        var safeArea: Insets
        /// Nil on a device with no hinge.
        var hinge: Hinge?
        /// `WoofIOS_DebugWindowState()`; nil when no engine is running.
        var engineState: String?

        init(size: Size, orientation: Orientation, safeArea: Insets,
             hinge: Hinge? = nil, engineState: String? = nil) {
            self.size = size
            self.orientation = orientation
            self.safeArea = safeArea
            self.hinge = hinge
            self.engineState = engineState
        }
    }

    struct Size: Codable, Equatable, Sendable {
        var width: Double
        var height: Double
    }

    struct Insets: Codable, Equatable, Sendable {
        var top: Double
        var left: Double
        var bottom: Double
        var right: Double
    }

    /// `UIInterfaceOrientation`, by name.
    enum Orientation: String, Codable, Sendable {
        case unknown, portrait, portraitUpsideDown, landscapeLeft, landscapeRight
    }

    struct Hinge: Codable, Equatable, Sendable {
        var pose: HingePose
        /// The fold's band in the window, when the system reports one.
        var foldBand: FoldBand?

        init(pose: HingePose, foldBand: FoldBand? = nil) {
            self.pose = pose
            self.foldBand = foldBand
        }
    }

    /// `UIHinge.Status` (iOS 27.1), by name.
    enum HingePose: String, Codable, Sendable {
        case unknown, closed, partiallyOpen, fullyOpen
    }

    /// One `FoldDivision`: the band in the window's coordinates, margins
    /// included, and whether the system calls it active.
    struct FoldBand: Codable, Equatable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var isActive: Bool
    }

    struct TouchSetup: Codable, Equatable, Sendable {
        /// `TouchControlScheme`'s raw value.
        var scheme: String
        /// `TouchOverlayLayoutOverrides`: each moved control's offset and
        /// each resized control's diameter, keyed by `TouchOverlayControl`'s
        /// raw value. Empty when the layout is the default one.
        var layoutOffsets: [String: Offset]
        var layoutDiameters: [String: Double]
        /// Each control drawn fainter than full, 0.4 to 1 (issue #702).
        /// Nil when every control is at full opacity, and in a report
        /// written before controls had one.
        var layoutOpacities: [String: Double]?
        var tuning: Tuning
        /// `WeaponSelectorStyle`'s raw value.
        var weaponSelector: String
        /// `ControlHintsSetting.current()`.
        var controlHints: Bool
    }

    struct Offset: Codable, Equatable, Sendable {
        var x: Double
        var y: Double
    }

    /// `TouchTuning`.
    struct Tuning: Codable, Equatable, Sendable {
        var turnSpeed: Double
        var stickDeadZone: Double
        var moveSensitivity: Double
    }

    /// `DeviceFacts` and `BuildInfo`.
    struct Build: Codable, Equatable, Sendable {
        var appVersion: String
        var iosVersion: String
        var device: String
        var commit: String
        var branch: String
        var builtAt: String
    }
}

// MARK: - report.json

extension FeedbackReport {
    /// The bytes of `report.json`. Keys are sorted and the output indented
    /// because the file is read by eye and diffed.
    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(FeedbackReportDate.string(from: date))
        }
        // A size that is not a number must not cost the tester the report.
        encoder.nonConformingFloatEncodingStrategy = Self.nonConformingFloats.encoding
        return try encoder.encode(self)
    }

    /// Reads `report.json`. Keys this build does not know are ignored, so a
    /// report written by a later build with more in it still reads, as long
    /// as that build kept the schema. A higher schema throws before any other
    /// field is looked at.
    init(jsonData: Data) throws {
        let decoder = JSONDecoder()
        let schema = try decoder.decode(SchemaOnly.self, from: jsonData).schema
        guard schema <= Self.currentSchema else { throw NewerSchema(schema: schema) }
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = FeedbackReportDate.date(from: text) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "not a UTC timestamp: \(text)")
            }
            return date
        }
        decoder.nonConformingFloatDecodingStrategy = Self.nonConformingFloats.decoding
        self = try decoder.decode(FeedbackReport.self, from: jsonData)
    }

    /// `report.json` was written by a build with a higher `currentSchema`.
    struct NewerSchema: Error, Equatable {
        let schema: Int
    }

    private struct SchemaOnly: Decodable {
        let schema: Int
    }

    private static let nonConformingFloats = (
        encoding: JSONEncoder.NonConformingFloatEncodingStrategy.convertToString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"),
        decoding: JSONDecoder.NonConformingFloatDecodingStrategy.convertFromString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"))
}

extension FeedbackReport.Screen: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, session, gameState
    }

    private enum Kind: String, Codable {
        case session, layoutEditor, launcher
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .session:
            self = .session(name: try container.decode(String.self, forKey: .session),
                            gameState: try container.decode(String.self, forKey: .gameState))
        case .layoutEditor:
            self = .layoutEditor
        case .launcher:
            self = .launcher
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .session(let name, let gameState):
            try container.encode(Kind.session, forKey: .kind)
            try container.encode(name, forKey: .session)
            try container.encode(gameState, forKey: .gameState)
        case .layoutEditor:
            try container.encode(Kind.layoutEditor, forKey: .kind)
        case .launcher:
            try container.encode(Kind.launcher, forKey: .kind)
        }
    }
}

/// The one timestamp format of a report: UTC to the millisecond, as
/// `2026-12-14T19:03:07.250Z` in `report.json`.
///
/// The milliseconds are computed here instead of asking a formatter for
/// fractional seconds: a `Date` is a binary fraction, and a formatter that
/// truncates where this rounds would hand back a report one millisecond
/// away from the one saved.
enum FeedbackReportDate {
    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func date(milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    static func toMillisecond(_ date: Date) -> Date {
        self.date(milliseconds: milliseconds(date))
    }

    static func string(from date: Date) -> String {
        let parts = fields(of: date)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
                      parts.year, parts.month, parts.day,
                      parts.hour, parts.minute, parts.second, parts.millisecond)
    }

    /// `20261214T190307Z`: the same instant to the second with nothing a
    /// file name cannot hold. A report's folder starts with it.
    static func folderStamp(from date: Date) -> String {
        let parts = fields(of: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ",
                      parts.year, parts.month, parts.day,
                      parts.hour, parts.minute, parts.second)
    }

    static func date(from string: String) -> Date? {
        numbers(in: string, pattern: [4, "-", 2, "-", 2, "T", 2, ":", 2, ":", 2, ".", 3, "Z"])
            .flatMap(date(fromNumbers:))
    }

    static func date(fromFolderStamp stamp: String) -> Date? {
        numbers(in: stamp, pattern: [4, 2, 2, "T", 2, 2, 2, "Z"])
            .flatMap { date(fromNumbers: $0 + [0]) }
    }

    // MARK: Private

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private struct Fields {
        var year, month, day, hour, minute, second, millisecond: Int
    }

    private static func fields(of date: Date) -> Fields {
        let total = milliseconds(date)
        // Floor division, so an instant before 1970 keeps a millisecond
        // field between 0 and 999.
        let seconds = total.quotientAndRemainder(dividingBy: 1000)
        let whole = seconds.remainder < 0 ? seconds.quotient - 1 : seconds.quotient
        let millisecond = Int(total - whole * 1000)
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                       from: Date(timeIntervalSince1970: Double(whole)))
        return Fields(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0,
                      hour: parts.hour ?? 0, minute: parts.minute ?? 0,
                      second: parts.second ?? 0, millisecond: millisecond)
    }

    private enum Piece: ExpressibleByIntegerLiteral, ExpressibleByUnicodeScalarLiteral {
        case digits(Int)
        case literal(Character)

        init(integerLiteral value: Int) { self = .digits(value) }
        init(unicodeScalarLiteral value: Character) { self = .literal(value) }
    }

    /// The digit groups of `string` when it matches `pattern` exactly.
    private static func numbers(in string: String, pattern: [Piece]) -> [Int]? {
        var rest = Substring(string)
        var found: [Int] = []
        for piece in pattern {
            switch piece {
            case .digits(let count):
                let digits = rest.prefix(count)
                guard digits.count == count, digits.allSatisfy(\.isASCII),
                      digits.allSatisfy(\.isNumber), let number = Int(digits)
                else { return nil }
                found.append(number)
                rest = rest.dropFirst(count)
            case .literal(let character):
                guard rest.first == character else { return nil }
                rest = rest.dropFirst()
            }
        }
        return rest.isEmpty ? found : nil
    }

    /// Year, month, day, hour, minute, second, millisecond. Nil for a date
    /// the calendar does not have, such as a month 13.
    private static func date(fromNumbers numbers: [Int]) -> Date? {
        guard numbers.count == 7 else { return nil }
        let components = DateComponents(calendar: utc, timeZone: utc.timeZone,
                                        year: numbers[0], month: numbers[1], day: numbers[2],
                                        hour: numbers[3], minute: numbers[4], second: numbers[5])
        guard components.isValidDate, let seconds = components.date else { return nil }
        return date(milliseconds: milliseconds(seconds) + Int64(numbers[6]))
    }
}

// MARK: - From the app's own types

extension FeedbackReport.Size {
    init(_ size: CGSize) {
        self.init(width: Double(size.width), height: Double(size.height))
    }
}

extension FeedbackReport.FoldBand {
    init(_ division: FoldDivision) {
        self.init(x: Double(division.frame.minX), y: Double(division.frame.minY),
                  width: Double(division.frame.width), height: Double(division.frame.height),
                  isActive: division.isActive)
    }
}

extension FeedbackReport.TouchSetup {
    init(scheme: TouchControlScheme, overrides: TouchOverlayLayoutOverrides,
         tuning: TouchTuning, weaponSelector: WeaponSelectorStyle, controlHints: Bool) {
        var offsets: [String: FeedbackReport.Offset] = [:]
        var diameters: [String: Double] = [:]
        var opacities: [String: Double] = [:]
        for control in TouchOverlayControl.allCases {
            if let opacity = overrides.opacity(for: control) {
                opacities[control.rawValue] = Double(opacity)
            }
            if let offset = overrides[control] {
                offsets[control.rawValue] = FeedbackReport.Offset(x: Double(offset.x),
                                                                  y: Double(offset.y))
            }
            if let diameter = overrides.diameter(for: control) {
                diameters[control.rawValue] = Double(diameter)
            }
        }
        self.init(scheme: scheme.rawValue, layoutOffsets: offsets, layoutDiameters: diameters,
                  layoutOpacities: opacities.isEmpty ? nil : opacities,
                  tuning: FeedbackReport.Tuning(turnSpeed: tuning.turnSpeed,
                                                stickDeadZone: tuning.stickDeadZone,
                                                moveSensitivity: tuning.moveSensitivity),
                  weaponSelector: weaponSelector.rawValue, controlHints: controlHints)
    }

    /// The touch setup as the settings have it now, with the layout of the
    /// three (`TouchOverlayLayoutSet`) that a window of `shape` draws.
    static func current(shape: TouchLayoutShape,
                        defaults: UserDefaults = .standard) -> FeedbackReport.TouchSetup {
        FeedbackReport.TouchSetup(
            scheme: TouchControlScheme.current(defaults: defaults),
            overrides: TouchOverlayLayoutSet.current(defaults: defaults)[shape],
            tuning: TouchTuning.current(defaults: defaults),
            weaponSelector: WeaponSelectorStyle.current(defaults: defaults),
            controlHints: ControlHintsSetting.current(defaults: defaults))
    }
}

extension FeedbackReport.Build {
    init(facts: DeviceFacts, commit: String, branch: String, builtAt: String) {
        self.init(appVersion: facts.appVersion, iosVersion: facts.iosVersion,
                  device: facts.device, commit: commit, branch: branch, builtAt: builtAt)
    }

    /// This build on this device.
    static var current: FeedbackReport.Build {
        FeedbackReport.Build(facts: DeviceFacts.current, commit: BuildInfo.commit,
                             branch: BuildInfo.branch, builtAt: BuildInfo.builtAt)
    }
}
#endif
