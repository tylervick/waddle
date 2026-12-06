import Foundation

/// The engine's own settings file, `woof.cfg`, for the one value the app
/// reads and writes in it: the saved MIDI device, `midi_player_string`
/// (issues #610, #611). The engine reads it at each session start and writes
/// it at each session end; the app touches it only between sessions. Every
/// other line is left exactly as the engine wrote it.
struct EngineConfig: Sendable {
    let url: URL

    /// `Library/Application Support/woof/woof.cfg`, SDL's pref path for the
    /// engine (`D_DoomPrefDir`).
    static var defaultURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("woof/woof.cfg")
    }

    init(url: URL = EngineConfig.defaultURL) {
        self.url = url
    }

    static let key = "midi_player_string"
    /// What the engine saves for SONiVOX EAS, the default device.
    static let sonivox = "SONiVOX EAS Wavetable"
    static let fluidSynthPrefix = "FluidSynth: "

    /// The saved device, or nil when the file or the line is missing (a
    /// config the engine has not written yet, which plays SONiVOX).
    func midiPlayer() -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix(Self.key + " ") || line.hasPrefix(Self.key + "\t") else { continue }
            let value = line.dropFirst(Self.key.count).trimmingCharacters(in: .whitespaces)
            guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return nil }
            return String(value.dropFirst().dropLast())
        }
        return nil
    }

    /// The SoundFont file the saved device names, or nil if it names another
    /// device. The engine names a SoundFont by its full file name (#608).
    func chosenSoundFont() -> String? {
        guard let device = midiPlayer(), device.hasPrefix(Self.fluidSynthPrefix) else { return nil }
        return String(device.dropFirst(Self.fluidSynthPrefix.count))
    }

    /// Saves `device` as the engine's MIDI device: the one line replaced in
    /// place, every other line kept; the line added if missing, and the file
    /// created if there is none (the engine fills in the rest at its next
    /// session).
    func setMidiPlayer(_ device: String) throws {
        let line = "\(Self.key) \"\(device)\""
        var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let index = lines.firstIndex(where: { $0.hasPrefix(Self.key + " ") || $0.hasPrefix(Self.key + "\t") }) {
            lines[index] = line
        } else if lines.last == "" {
            lines.insert(line, at: lines.count - 1)
        } else {
            lines.append(line)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
