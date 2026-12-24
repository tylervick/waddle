import Foundation

/// The text of a crash report: what the crash sheet shows and what Send
/// transmits, byte for byte (issue #750).
///
/// Built from one `crashDiagnostics` entry of a stored MetricKit payload by
/// an allowlist. A field that is not read here is not in the text, whatever
/// iOS adds to the payload later: nothing walks the payload's keys. What is
/// deliberately left out, and why, is in `PRIVACY.md` and the issue: the
/// other threads, the region format, the process id, an Objective-C
/// exception's message and arguments, and every other metadata field.
///
/// The text is derived each time it is shown and never written to disk.
enum CrashReportText {
    /// The report's first line, which the receiver checks (issue #753).
    static let firstLine = "Waddle crash report"
    /// Frames of the crashed thread kept, counted from the crash.
    static let maxFrames = 40
    /// The longest value of one field. The system's own strings are far
    /// shorter; the cap keeps a surprising one from growing the report.
    static let maxFieldLength = 200

    /// One report per `crashDiagnostics` entry of `payload`, in the payload's
    /// order. Empty when the payload cannot be parsed or holds no crash: a
    /// hang or a disk-write diagnostic makes no report.
    static func reports(fromPayload payload: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let crashes = root["crashDiagnostics"] as? [Any] else { return [] }
        let period = (field(root["timeStampBegin"]), field(root["timeStampEnd"]))
        return crashes.compactMap { crash in
            (crash as? [String: Any]).map { report(crash: $0, period: period) }
        }
    }

    private static func report(crash: [String: Any], period: (String?, String?)) -> String {
        let meta = crash["diagnosticMetaData"] as? [String: Any] ?? [:]
        var lines = [firstLine]
        let version = field(meta["appVersion"]) ?? "?"
        let build = field(meta["appBuildVersion"]) ?? "?"
        lines.append("App: \(version) (\(build))")
        lines.append("iOS: \(field(meta["osVersion"]) ?? "?")")
        lines.append("Device: \(field(meta["deviceType"]) ?? "?")")
        lines.append("Exception type: \(field(meta["exceptionType"]) ?? "?")")
        lines.append("Exception code: \(field(meta["exceptionCode"]) ?? "?")")
        lines.append("Signal: \(field(meta["signal"]) ?? "?")")
        lines.append("Termination reason: \(terminationReason(meta["terminationReason"]) ?? "?")")
        // The class name only. The composed message, format string and
        // arguments can hold arbitrary strings.
        if let exception = meta["objectiveCexceptionReason"] as? [String: Any],
           let className = field(exception["className"]) {
            lines.append("Objective-C exception class: \(className)")
        }
        lines.append("Period: \(period.0 ?? "?") to \(period.1 ?? "?")")
        let frames = crashedThreadFrames(crash["callStackTree"])
        lines.append("Crashed thread (\(frames.count) frame\(frames.count == 1 ? "" : "s")):")
        lines.append(contentsOf: frames)
        return lines.joined(separator: "\n")
    }

    /// A string or an integer as one line of at most `maxFieldLength`
    /// characters; nil for anything else, a JSON boolean included.
    private static func field(_ value: Any?) -> String? {
        let text: String
        switch value {
        case let string as String: text = string
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            text = number.stringValue
        default: return nil
        }
        let oneLine = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return oneLine.isEmpty ? nil : String(oneLine.prefix(maxFieldLength))
    }

    /// The termination reason up to its first `/`. The reasons a crash
    /// carries ("Namespace SIGNAL, Code 11 Segmentation fault: 11") have
    /// none; one that names a library dyld could not load carries its path,
    /// and the path of anything in the app carries the install's container
    /// id. The report holds no file path.
    private static func terminationReason(_ value: Any?) -> String? {
        guard let reason = field(value) else { return nil }
        guard let slash = reason.firstIndex(of: "/") else { return reason }
        return reason[..<slash].trimmingCharacters(in: .whitespaces) + " …"
    }

    /// The frames of the call stack marked `threadAttributed`, from the
    /// crash outward, at most `maxFrames`, each as `binary 0xoffset uuid`.
    /// Empty when no stack is marked: the first stack is not a stand-in.
    private static func crashedThreadFrames(_ tree: Any?) -> [String] {
        guard let stacks = (tree as? [String: Any])?["callStacks"] as? [Any],
              let attributed = stacks.lazy.compactMap({ $0 as? [String: Any] })
                .first(where: { $0["threadAttributed"] as? Bool == true }),
              let roots = attributed["callStackRootFrames"] as? [Any] else { return [] }
        // MetricKit nests each caller inside its callee's `subFrames`, so
        // the walk is depth first, the frame before what it holds. A stack
        // of its own, not recursion: the depth is the payload's to choose.
        var frames: [String] = []
        var pending = Array(roots.reversed())
        while let next = pending.popLast(), frames.count < maxFrames {
            guard let frame = next as? [String: Any] else { continue }
            frames.append(line(for: frame))
            if let callers = frame["subFrames"] as? [Any] { pending.append(contentsOf: callers.reversed()) }
        }
        return frames
    }

    /// Addresses at or above this are in a 64-bit process's address space
    /// and not inside one binary: iOS maps nothing below 4 GB.
    private static let lowestLoadAddress: UInt64 = 0x1_0000_0000

    /// `binary 0xoffset uuid`. The offset is the frame's distance from the
    /// start of its binary, which is what `atos -offset` takes.
    ///
    /// `offsetIntoBinaryTextSegment` is that distance in Apple's sample
    /// payloads and the binary's load address in payloads developers have
    /// posted from devices, where the distance is `address` less it
    /// (docs/learnings/what-a-metrickit-crash-report-can-say.md). A value
    /// of 4 GB or more can only be a load address, so each is read as what
    /// it is. `address` is used for that subtraction and nothing else.
    private static func line(for frame: [String: Any]) -> String {
        let name = (field(frame["binaryName"]) ?? "?")
            .split(whereSeparator: \.isWhitespace).joined(separator: "_")
        let uuid = field(frame["binaryUUID"]).flatMap { UUID(uuidString: $0)?.uuidString } ?? "?"
        var offset = "?"
        if let base = (frame["offsetIntoBinaryTextSegment"] as? NSNumber)?.uint64Value {
            if base < lowestLoadAddress {
                offset = String(base, radix: 16)
            } else if let address = (frame["address"] as? NSNumber)?.uint64Value, address >= base {
                offset = String(address - base, radix: 16)
            }
        }
        return "\(name) 0x\(offset) \(uuid)"
    }
}

/// A crash in the diagnostics store: which payload file and which of its
/// `crashDiagnostics` entries, and the report made from it.
struct StoredCrash: Equatable, Sendable {
    /// `<payload file name>#<index>`. Names a crash for as long as its
    /// payload is kept, on this device only; it is never sent.
    let key: String
    let report: String

    /// Every crash in `directory`'s diagnostic payloads, oldest first: the
    /// payloads' names carry their arrival time, and a payload's own entries
    /// are taken in its order. A file that cannot be read or parsed, or that
    /// holds no crash, contributes nothing.
    static func all(in directory: URL) -> [StoredCrash] {
        DiagnosticsStore.payloadFiles(in: directory).flatMap { file -> [StoredCrash] in
            guard let data = try? Data(contentsOf: file) else { return [] }
            return CrashReportText.reports(fromPayload: data).enumerated().map { index, report in
                StoredCrash(key: "\(file.lastPathComponent)#\(index)", report: report)
            }
        }
    }
}
