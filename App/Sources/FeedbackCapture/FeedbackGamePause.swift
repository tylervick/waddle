#if DEBUG
import WoofEngine

/// Pauses a level while the feedback sheet is up, and lets it go again when
/// the sheet closes (issue #691).
///
/// The engine has no pause of its own for a sheet: it pauses only on
/// resign-active (`G_BackgroundPause`), by opening its menu. This presses the
/// game's pause key instead, which takes effect at the next tic and puts
/// PAUSE on the screen, and presses it again to resume. Only a pause this
/// made is undone: a game the player had already paused, a menu, a demo, an
/// intermission and the launcher are all left as they are.
@MainActor
final class FeedbackGamePause {
    /// What the engine is doing, as far as the decision needs it.
    struct EngineState: Equatable {
        /// The player's own level: not the title, a demo, an intermission
        /// or a finale.
        var inLevel: Bool
        var menuActive: Bool
        var paused: Bool
    }

    /// Nil when no session is running.
    private let read: @MainActor () -> EngineState?
    private let pressPause: @MainActor () -> Void
    /// Whether the pause in force is one this pressed.
    private(set) var pausedForTheSheet = false

    init(read: @escaping @MainActor () -> EngineState? = FeedbackGamePause.engineState,
         pressPause: @escaping @MainActor () -> Void = FeedbackGamePause.pressPauseKey) {
        self.read = read
        self.pressPause = pressPause
    }

    /// Whether opening the sheet should press pause.
    nonisolated static func shouldPause(_ state: EngineState?) -> Bool {
        guard let state else { return false }
        return state.inLevel && !state.menuActive && !state.paused
    }

    /// Whether closing it should press pause again: only to undo a pause
    /// this made, and only while that pause is still what is on screen. A
    /// session that ended, or a pause that never took, is left alone, since
    /// a press then would pause the game instead of resuming it.
    nonisolated static func shouldResume(pausedForTheSheet: Bool, _ state: EngineState?) -> Bool {
        guard pausedForTheSheet, let state else { return false }
        return state.inLevel && !state.menuActive && state.paused
    }

    func sheetOpened() {
        guard !pausedForTheSheet else { return }
        if Self.shouldPause(read()) {
            pressPause()
            pausedForTheSheet = true
        }
    }

    func sheetClosed() {
        if Self.shouldResume(pausedForTheSheet: pausedForTheSheet, read()) {
            pressPause()
        }
        pausedForTheSheet = false
    }

    // MARK: The engine

    /// `KEY_PAUSE` in doomkeys.h, the default binding of "Pause the game".
    nonisolated static let pauseKey: Int32 = 0xff

    private static func engineState() -> EngineState? {
        guard EngineSession.isRunning else { return nil }
        // "gs=level" is the player's level; a demo's reads "gs=demo".
        let inLevel = String(cString: WoofIOS_DebugGameState()).hasPrefix("gs=level ")
        let menuActive = WoofIOS_IsMenuActive()
        // The text context is "gameplay" only in a level with no menu and
        // no pause, so in a level with no menu anything else is a pause.
        let paused = inLevel && !menuActive && WoofIOS_GetTextInputContext() != WOOF_TEXT_CTX_GAMEPLAY
        return EngineState(inLevel: inLevel, menuActive: menuActive, paused: paused)
    }

    private static func pressPauseKey() {
        WoofIOS_InjectKey(pauseKey, true)
        WoofIOS_InjectKey(pauseKey, false)
    }
}
#endif
