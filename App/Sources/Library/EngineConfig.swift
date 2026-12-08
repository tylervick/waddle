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

    /// The value saved after the player deletes the SoundFont the music
    /// played (#610, review of PR #634): FluidSynth, with no SoundFont of the
    /// player's. A game that carries its own SoundFont (a SNDFONT lump) still
    /// plays it, as it did while the deleted one was chosen; every other game
    /// plays SONiVOX, and the engine posts no missing-SoundFont notice for it
    /// (#608, #620). Saving SONiVOX instead would have taken those games'
    /// own music away.
    static let wadSoundFontsOnly = fluidSynthPrefix + "SNDFONT"

    enum ConfigError: Error, Equatable {
        /// The file is there but is not UTF-8: it is never rewritten, since
        /// lines the app cannot read could not be kept as they were.
        case unreadable
    }

    /// The file's lines, split on "\n" only, so a CRLF line keeps its "\r"
    /// and is written back as it was; nil when there is no file.
    private func lines() throws -> [String]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else { throw ConfigError.unreadable }
        return text.components(separatedBy: "\n")
    }

    private static func withoutCR(_ line: String) -> Substring {
        line.hasSuffix("\r") ? line.dropLast() : Substring(line)
    }

    private static func isKeyLine(_ line: String) -> Bool {
        let body = withoutCR(line)
        return body.hasPrefix(key + " ") || body.hasPrefix(key + "\t")
    }

    /// The saved device, or nil when the file or the line is missing (a
    /// config the engine has not written yet, which plays SONiVOX) or the
    /// file cannot be read. With the key on several lines the last one is
    /// the one the engine applies (`M_ParseOption` takes them in order), so
    /// it is the one read here.
    func midiPlayer() -> String? {
        guard let all = try? lines(), let line = all.last(where: Self.isKeyLine) else { return nil }
        let value = Self.withoutCR(line).dropFirst(Self.key.count).trimmingCharacters(in: .whitespaces)
        guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return nil }
        return String(value.dropFirst().dropLast())
    }

    /// The SoundFont file the saved device names, or nil if it names another
    /// device, including `wadSoundFontsOnly`. The engine names a SoundFont by
    /// its full file name (#608).
    func chosenSoundFont() -> String? {
        guard let device = midiPlayer(), device.hasPrefix(Self.fluidSynthPrefix),
              device != Self.wadSoundFontsOnly else { return nil }
        return String(device.dropFirst(Self.fluidSynthPrefix.count))
    }

    /// Saves `device` as the engine's MIDI device. Every line holding the key
    /// is replaced in place, keeping a CRLF ending; every other line is kept
    /// byte for byte; the line is added when missing, and the file created
    /// when there is none (the engine fills in the rest at its next session).
    /// Throws `ConfigError.unreadable`, writing nothing, for a file that is
    /// there but cannot be read.
    func setMidiPlayer(_ device: String) throws {
        let line = "\(Self.key) \"\(device)\""
        var all = try lines() ?? []
        var replaced = false
        for index in all.indices where Self.isKeyLine(all[index]) {
            all[index] = all[index].hasSuffix("\r") ? line + "\r" : line
            replaced = true
        }
        if !replaced {
            if all.isEmpty {
                all = [line, ""]
            } else if all.last == "" {
                all.insert(line, at: all.count - 1)
            } else {
                all.append(line)
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try all.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
