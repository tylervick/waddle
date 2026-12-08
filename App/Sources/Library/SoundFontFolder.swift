import Foundation

/// Where the player's SoundFonts live (issue #596): the one folder the
/// engine's FluidSynth device lists SoundFonts from. The engine reads nothing
/// else (`WoofIOS_SetSoundFontDirectory`, issue #608); importing into it,
/// and keeping it out of device backups, is issue #609's.
enum SoundFontFolder {
    /// `Library/Application Support/SoundFonts/`. Not `Documents/`: that is
    /// the Files app's view of the app and the WAD adoption scan's ground.
    static var url: URL {
        URL.applicationSupportDirectory.appendingPathComponent("SoundFonts", isDirectory: true)
    }

    /// What the player is told after a session whose chosen SoundFont could
    /// not be used (`WoofIOS_MusicFallback`): missing from the folder, or a
    /// file FluidSynth could not read. The engine played SONiVOX instead.
    static func fallbackNotice(soundFont name: String) -> String {
        "\(name) couldn't be loaded, so music played with SONiVOX."
    }

    /// The same for a game that carries its own SoundFont (a WAD's SNDFONT
    /// lump) that FluidSynth could not read. "SNDFONT" names no file the
    /// player has, so the notice says whose SoundFont it was.
    static let wadFallbackNotice = "This game's own SoundFont couldn't be loaded, so music played with SONiVOX."

    /// What a session could not play, as the engine reports it.
    enum Fallback: Equatable {
        /// One of the player's SoundFonts, by its full file name.
        case soundFont(String)
        /// The SNDFONT lump of the WAD being played.
        case wadSoundFont

        var notice: String {
            switch self {
            case .soundFont(let name): SoundFontFolder.fallbackNotice(soundFont: name)
            case .wadSoundFont: SoundFontFolder.wadFallbackNotice
            }
        }
    }
}
