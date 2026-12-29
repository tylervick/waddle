import Foundation

/// Settings > Show Minimap: the engine's own corner minimap, a small map in
/// the game picture that follows the player while they play.
///
/// The engine owns the setting. `woof.cfg` is the one record of it
/// (`EngineConfig.minimapKey`), read each time Settings shows and written on
/// a change, so the switch and the "Show Minimap" row in the engine's own
/// menu are the same setting and never disagree. Off unless the player
/// turns it on, which is the engine's default too.
enum MinimapSetting {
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

    static let title = "Show Minimap"
    static let footer = "A small map that follows you. Where there is room outside the game picture it is drawn there. Otherwise it is in the picture's corner and takes the place of the MAP button: tap it to open the full map."
    static let notSavedTitle = "Minimap not changed"
    static let unreadableMessage =
        "Waddle couldn't read the engine's settings file, so it was left as it is and the minimap didn't change."
    static let failedMessage = "Waddle couldn't save the minimap setting. The minimap didn't change."

    /// Saves `shown` unless a session is running.
    static func save(_ shown: Bool, config: EngineConfig, sessionRunning: Bool) -> SaveResult {
        guard !sessionRunning else { return .refusedWhileRunning }
        do {
            try config.setShowsMinimap(shown)
            return .saved
        } catch EngineConfig.ConfigError.unreadable {
            return .unreadable
        } catch {
            return .failed
        }
    }

    /// What to tell the player when a save did not happen, or nil.
    static func message(for result: SaveResult) -> String? {
        switch result {
        case .saved, .refusedWhileRunning: nil   // Settings is not reachable during a session.
        case .unreadable: unreadableMessage
        case .failed: failedMessage
        }
    }
}
