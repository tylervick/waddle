import Foundation

/// The engine's own settings file, `woof.cfg`, for the one value the app
/// reads and writes in it: the saved MIDI device, `midi_player_string`
/// (issues #610, #611). The engine reads it at each session start and writes
/// it at each session end; the app touches it only between sessions. Every
/// other line is left exactly as the engine wrote it. (One exception, once
/// per install: `switchOffParkedMinimapOnce`.)
struct EngineConfig: Sendable {
    let url: URL

    /// `Library/Application Support/woof/woof.cfg`, SDL's pref path for the
    /// engine (`D_DoomPrefDir`).
    static var defaultURL: URL {
        #if DEBUG
        // Test-only (#611): the config a UI test gives the engine with
        // `-config` (EngineSession's WADDLE_TEST_ENGINE_CONFIG seam) is the
        // one Settings and Files read and write too, so a test's choice
        // reaches its own sessions and never woof.cfg.
        if let name = ProcessInfo.processInfo.environment["WADDLE_TEST_ENGINE_CONFIG"] {
            return URL.applicationSupportDirectory.appendingPathComponent("woof/\(name)")
        }
        #endif
        return URL.applicationSupportDirectory.appendingPathComponent("woof/woof.cfg")
    }

    init(url: URL = EngineConfig.defaultURL) {
        self.url = url
    }

    static let key = "midi_player_string"
    /// The engine's #116 marker (`waddle_midi_migrated`): until it is 1, a
    /// session start moves a saved OPL3 device onto SONiVOX once. A choice
    /// of OPL3 made in Settings sets it, so that move never undoes it (#611).
    static let migratedKey = "waddle_midi_migrated"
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

    private static func isKeyLine(_ line: String) -> Bool { isLine(line, for: key) }

    private static func isLine(_ line: String, for key: String) -> Bool {
        let body = withoutCR(line)
        return body.hasPrefix(key + " ") || body.hasPrefix(key + "\t")
    }

    /// Whether the #116 migration has run (`waddle_midi_migrated 1`); false
    /// when the file, the line or the file's text is missing.
    func isMigrated() -> Bool {
        guard let all = try? lines(), let line = all.last(where: { Self.isLine($0, for: Self.migratedKey) })
        else { return false }
        return Self.withoutCR(line).dropFirst(Self.migratedKey.count).trimmingCharacters(in: .whitespaces) == "1"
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
    /// has its value replaced in place, keeping the key's padding and a CRLF
    /// ending; every other line is kept
    /// byte for byte; the line is added when missing, and the file created
    /// when there is none (the engine fills in the rest at its next session).
    /// With `markingMigrated`, `waddle_midi_migrated 1` is saved the same way
    /// in the same write. Throws `ConfigError.unreadable`, writing nothing,
    /// for a file that is there but cannot be read.
    func setMidiPlayer(_ device: String, markingMigrated: Bool = false) throws {
        var all = try lines() ?? []
        Self.set(Self.key, to: "\"\(device)\"", in: &all)
        if markingMigrated { Self.set(Self.migratedKey, to: "1", in: &all) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try all.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// The engine's own "Show Minimap" setting (`st_stuff.c` binds it,
    /// default 0), which its menu still offers.
    static let minimapKey = "minimap"
    /// Set once `switchOffParkedMinimapOnce` has had its look.
    static let parkedMinimapSwitchedOffKey = "parkedMinimapSwitchedOff"

    /// Builds 755 to 776 had a Show Minimap switch in Settings that saved
    /// `minimap 1` here, and moved the engine's minimap off the MAP button.
    /// Both are parked (issue #777), so a config that switch wrote would
    /// leave the minimap on, drawn where upstream puts it, with no switch
    /// in Settings to take it away. Once per install, a `minimap 1` is set
    /// back to the engine's default, every other line kept byte for byte.
    /// A config that cannot be read or written is left alone and looked at
    /// again at the next launch. After that the engine's own menu row is
    /// the player's, as it was before the switch existed.
    func switchOffParkedMinimapOnce(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: Self.parkedMinimapSwitchedOffKey) else { return }
        do {
            if var all = try lines(), all.contains(where: Self.isMinimapOn) {
                Self.set(Self.minimapKey, to: "0", in: &all)
                try all.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            }
            defaults.set(true, forKey: Self.parkedMinimapSwitchedOffKey)
        } catch {
            // Not marked done: the next launch tries again.
        }
    }

    private static func isMinimapOn(_ line: String) -> Bool {
        isLine(line, for: minimapKey)
            && withoutCR(line).dropFirst(minimapKey.count).trimmingCharacters(in: .whitespaces) != "0"
    }

    /// Sets `key`'s value on every line holding it, keeping the line's key
    /// and the run of spaces after it (the engine pads its keys into a
    /// column) and its CRLF; adds `key value` when no line holds it.
    private static func set(_ key: String, to value: String, in all: inout [String]) {
        let line = "\(key) \(value)"
        var replaced = false
        for index in all.indices where isLine(all[index], for: key) {
            let body = withoutCR(all[index])
            let gap = body.dropFirst(key.count).prefix { $0 == " " || $0 == "\t" }
            let kept = key + gap + value
            all[index] = all[index].hasSuffix("\r") ? kept + "\r" : kept
            replaced = true
        }
        guard !replaced else { return }
        if all.isEmpty {
            all = [line, ""]
        } else if all.last == "" {
            all.insert(line, at: all.count - 1)
        } else {
            all.append(line)
        }
    }
}
