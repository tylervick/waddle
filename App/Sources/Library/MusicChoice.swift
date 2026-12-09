import Foundation

/// One music synth Settings offers (#611), by the exact name the engine
/// lists it under and saves in `woof.cfg`'s `midi_player_string`.
enum MusicDevice: Hashable, Sendable {
    case sonivox
    case oplGENMIDI
    case oplDMXOPL
    /// FluidSynth playing one of the player's SoundFonts, by full file name.
    case soundFont(String)

    /// The built-in synths, in the order the engine lists them (#608 keeps
    /// FluidSynth last).
    static let builtIn: [MusicDevice] = [.sonivox, .oplGENMIDI, .oplDMXOPL]

    static let oplGENMIDIName = "OPL3 Emulation: GENMIDI"
    static let oplDMXOPLName = "OPL3 Emulation: DMXOPL"

    /// The name the engine lists and saves.
    var engineName: String {
        switch self {
        case .sonivox: EngineConfig.sonivox
        case .oplGENMIDI: Self.oplGENMIDIName
        case .oplDMXOPL: Self.oplDMXOPLName
        case .soundFont(let name): EngineConfig.fluidSynthPrefix + name
        }
    }

    /// What the picker and the Settings row call it.
    var title: String {
        switch self {
        case .sonivox: "SONiVOX"
        // What they sound like, not the engine's patch names (the owner's
        // choice on PR #636); `engineName` is what woof.cfg keeps.
        case .oplGENMIDI: "OPL3 (Doom's original)"
        case .oplDMXOPL: "OPL3 (DMXOPL patches)"
        case .soundFont(let name): name
        }
    }

    var isOPL: Bool { self == .oplGENMIDI || self == .oplDMXOPL }
}

/// What the picker shows as chosen, worked out from the saved device the way
/// the engine will apply it at the next session (#608): by name, ignoring
/// case, SONiVOX when the name is missing or names nothing there.
struct MusicSelection: Equatable, Sendable {
    let device: MusicDevice
    /// Said under the choices when the saved device is not what plays.
    let note: String?

    /// Said when the saved device is `EngineConfig.wadSoundFontsOnly`, what
    /// Files saves after the chosen SoundFont is deleted (#610).
    static let wadSoundFontsNote = "Games that bring their own SoundFont still play it."

    /// `migrated` is the engine's #116 marker (`EngineConfig.isMigrated()`).
    /// Until it is set, a session start moves a saved OPL3 onto SONiVOX
    /// before choosing a device, and saves that (review of PR #636), so
    /// SONiVOX is what plays and what is shown.
    static func resolve(saved: String?, migrated: Bool, soundFonts: [String]) -> MusicSelection {
        guard let saved else { return MusicSelection(device: .sonivox, note: nil) }
        for device in MusicDevice.builtIn where device.engineName.caseInsensitiveCompare(saved) == .orderedSame {
            if device.isOPL && !migrated { return MusicSelection(device: .sonivox, note: nil) }
            return MusicSelection(device: device, note: nil)
        }
        let prefix = EngineConfig.fluidSynthPrefix
        guard saved.lowercased().hasPrefix(prefix.lowercased()) else {
            // A name the engine does not list: it plays its first device.
            return MusicSelection(device: .sonivox, note: nil)
        }
        if saved.caseInsensitiveCompare(EngineConfig.wadSoundFontsOnly) == .orderedSame {
            return MusicSelection(device: .sonivox, note: wadSoundFontsNote)
        }
        let name = String(saved.dropFirst(prefix.count))
        if let match = soundFonts.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return MusicSelection(device: .soundFont(match), note: nil)
        }
        // A name saved cut before #620 restores when exactly one SoundFont
        // begins with it, as the engine does. The cut, and the engine's test
        // for it (`strlen` and `strncasecmp`, i_sound.c), are in bytes, not
        // characters, and fold ASCII case only (review of PR #636).
        let cut = Array(name.utf8)
        if cut.count == legacyCutBytes {
            let matches = soundFonts.filter { Self.asciiCaseFolded(Array($0.utf8).prefix(cut.count)) == Self.asciiCaseFolded(cut[...]) }
            if matches.count == 1 { return MusicSelection(device: .soundFont(matches[0]), note: nil) }
        }
        // Deleted outside Files or lost to a restore: the engine plays
        // SONiVOX (#608). Said in the present tense, about what will play;
        // the notice after a session keeps its own past-tense wording.
        return MusicSelection(device: .sonivox, note: missingNote(soundFont: name))
    }

    /// Said in the picker when the chosen SoundFont is not in the folder (the
    /// owner's wording on PR #636). Not `SoundFontFolder.fallbackNotice`,
    /// which reports a session that has already played.
    static func missingNote(soundFont name: String) -> String {
        "\(name) is missing, so music plays with SONiVOX."
    }

    /// The length, in bytes after "FluidSynth: ", of a name cut before #620.
    static let legacyCutBytes = 25

    private static func asciiCaseFolded(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        bytes.map { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 }
    }
}

/// Saving a choice made in Settings (#611). `woof.cfg` is the only record:
/// nothing is kept in `UserDefaults`.
enum MusicSettings {
    enum SaveResult: Equatable {
        case saved
        /// A session is running: the engine writes `woof.cfg` when it ends
        /// and would overwrite the choice, so nothing is written.
        case refusedWhileRunning
        /// The config is there but cannot be read; it is left untouched.
        case unreadable
        /// The write failed (a full disk); the file is as it was.
        case failed
    }

    static let unreadableMessage =
        "Waddle couldn't read the engine's settings file, so it was left as it is and the music didn't change."
    static let failedMessage = "Waddle couldn't save the music choice. The music didn't change."

    /// Saves `device` unless a session is running. A choice of OPL3 also
    /// records the engine's #116 migration as done, which otherwise moves a
    /// saved OPL3 onto SONiVOX at the next session start.
    static func save(_ device: MusicDevice, config: EngineConfig, sessionRunning: Bool) -> SaveResult {
        guard !sessionRunning else { return .refusedWhileRunning }
        do {
            try config.setMidiPlayer(device.engineName, markingMigrated: device.isOPL)
            return .saved
        } catch EngineConfig.ConfigError.unreadable {
            return .unreadable
        } catch {
            return .failed
        }
    }
}
