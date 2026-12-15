#if DEBUG
import Foundation
import WoofEngine

/// Pauses a level while the feedback sheet is up, and lets it go again when
/// the sheet closes (issue #691).
///
/// The engine has no pause of its own for a sheet: it pauses only on
/// resign-active (`G_BackgroundPause`), by opening its menu. This presses the
/// game's pause key instead, which takes effect at the next tic and puts
/// PAUSE on the screen, and presses it again to resume. Only a pause this
/// made is undone: a game the player had already paused, a menu, a demo, an
/// intermission and the launcher are all left as they are. A menu that
/// opens over the sheet's pause postpones the resume until it closes.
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
    /// How often a resume waiting on a menu looks again; nil never looks by
    /// itself, and `poll()` is then the only way it moves (the tests).
    private let pollInterval: TimeInterval?
    /// Whether the pause in force is one this pressed. It outlives the
    /// sheet while a menu is up, since the pause is still there under it.
    private(set) var pausedForTheSheet = false
    private(set) var sheetIsUp = false
    private var poller: Timer?

    init(read: @escaping @MainActor () -> EngineState? = FeedbackGamePause.engineState,
         pressPause: @escaping @MainActor () -> Void = FeedbackGamePause.pressPauseKey,
         pollInterval: TimeInterval? = 0.25) {
        self.read = read
        self.pressPause = pressPause
        self.pollInterval = pollInterval
    }

    /// Whether opening the sheet should press pause.
    nonisolated static func shouldPause(_ state: EngineState?) -> Bool {
        guard let state else { return false }
        return state.inLevel && !state.menuActive && !state.paused
    }

    /// What to do about a pause the sheet made.
    enum Resume: Equatable {
        /// Press pause again: the sheet and any menu are gone, and the
        /// pause is still on screen.
        case press
        /// Not yet: the sheet or a menu is still up. A menu over the pause
        /// is the one the engine opens when the app resigns active
        /// (`G_BackgroundPause`) or a gamepad opens; closing it leaves
        /// `paused` as it was, and the touch overlay has no pause key, so
        /// giving up here left the level frozen under PAUSE.
        case wait
        /// Nothing to undo any more: no session, the player left the level,
        /// the pause never took or something else lifted it. A press then
        /// would pause the game instead of resuming it.
        case forget
    }

    nonisolated static func resume(pausedForTheSheet: Bool, sheetIsUp: Bool,
                                   _ state: EngineState?) -> Resume {
        guard pausedForTheSheet, let state, state.inLevel else { return .forget }
        if sheetIsUp || state.menuActive { return .wait }
        return state.paused ? .press : .forget
    }

    func sheetOpened() {
        sheetIsUp = true
        guard !pausedForTheSheet else { return }
        if Self.shouldPause(read()) {
            pressPause()
            pausedForTheSheet = true
        }
    }

    func sheetClosed() {
        sheetIsUp = false
        poll()
    }

    /// Settles a pause the sheet made, or keeps looking while it must wait.
    func poll() {
        switch Self.resume(pausedForTheSheet: pausedForTheSheet, sheetIsUp: sheetIsUp, read()) {
        case .press:
            pressPause()
            settle()
        case .forget:
            settle()
        case .wait:
            // While the sheet is up its closing asks again; after, a menu
            // closes with no word to the app, so look until it has.
            if !sheetIsUp { startPolling() }
        }
    }

    private func settle() {
        pausedForTheSheet = false
        poller?.invalidate()
        poller = nil
    }

    private func startPolling() {
        guard poller == nil, let pollInterval else { return }
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        poller = timer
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
