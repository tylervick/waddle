import Foundation
import WoofEngine
#if DEBUG
import notify
#endif

/// Runs Woof! engine sessions. The engine takes over the screen with its own
/// SDL window; this call blocks the main thread until the user quits (SDL
/// pumps UIKit events internally, so the app stays responsive to the system).
@MainActor
enum EngineSession {
    /// Shared capture over the app's diagnostics directory. One session log per
    /// engine run; the exporter bundles whatever this leaves behind.
    static let sessionLogCapture = SessionLogCapture(directory: DiagnosticsPaths.directory)

    /// Swift-side-only sentinel exit codes for app-layer failures that never
    /// reach the engine at all, so they can still flow through the same
    /// `EngineErrorAlert.from(exitCode:engineMessage:)` path as a real
    /// engine exit. WoofIOS_Run itself only ever returns 0 (clean) or -1
    /// (its own generic failure exit) — these values are never returned by
    /// the engine.
    enum ExitCode {
        /// LaunchArguments.build threw before the engine could even start
        /// (e.g. a game references a WAD that's gone missing from the
        /// library). Reported by ShelfView.play(_:) in place of a
        /// real engine exit code.
        static let argumentFailure: Int32 = -101

        /// play(arguments:)'s reentrancy guard fired: a session was already
        /// running when a second play() call came in.
        static let reentrant: Int32 = -102
    }

    private(set) static var isRunning = false {
        didSet {
            #if DEBUG
            publishSessionRunning()
            #endif
        }
    }

    #if DEBUG
    /// Test-only: makes the SoundFont folder hold exactly the files in
    /// `source` (WADDLE_TEST_SOUNDFONT_DIR, issue #608).
    static func mirrorTestSoundFonts(from source: URL) {
        let fm = FileManager.default
        let folder = SoundFontFolder.url
        try? fm.removeItem(at: folder)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
        }
    }
    #endif
    private(set) static var sessionGeneration = 0

    /// Engine error text from the most recent session; nil on clean exit.
    /// Captured from the engine's errmsg buffer right after WoofIOS_Run
    /// returns (the buffer itself is reset at the next session start).
    private(set) static var lastErrorMessage: String?

    /// The SoundFont the most recent session was set to play but could not
    /// (issue #608): missing, or unreadable. The music played with SONiVOX
    /// instead, and the shelf tells the player. Nil when nothing fell back.
    private(set) static var lastMusicFallback: SoundFontFolder.Fallback?

    #if DEBUG
    /// Sessions started in this launch; WADDLE_TEST_DEH_SESSIONS counts them.
    static private(set) var testSessionCount = 0
    #endif

    #if DEBUG
    /// The running session's autoquit, when the launch armed one
    /// (`WADDLE_AUTOQUIT_SECONDS`); nil between sessions.
    private static var autoquitGate: AutoquitGate?

    /// The Darwin notification a UI test posts once its steps inside a
    /// session are done, which lets a held autoquit (`WADDLE_AUTOQUIT_HOLD`,
    /// see `AutoquitGate`) end that session. A Darwin notification because
    /// the test runner is another process and has no other way to reach in
    /// without touching the screen. The UI test target cannot import the
    /// app, so `XCTestCase.releaseAutoquit()` spells the same name out.
    nonisolated static let autoquitReleaseNotification = "com.tylervick.waddle.test.autoquit-release"

    /// Listens for `autoquitReleaseNotification`, from the first held
    /// session to the end of the launch. Delivered on the main queue, which
    /// SDL keeps pumping while a session blocks the main thread; the plain
    /// autoquit's own hop below relies on the same thing.
    private static let autoquitReleaseObserver: Void = {
        var token: Int32 = 0
        notify_register_dispatch(autoquitReleaseNotification, &token, .main) { _ in
            MainActor.assumeIsolated { testDidReleaseAutoquit() }
        }
    }()

    /// A release that arrives with no session running is dropped: it was
    /// meant for a session that has already ended some other way.
    private static func testDidReleaseAutoquit() {
        guard isRunning, autoquitGate?.testDidRelease() == true else { return }
        WoofIOS_RequestQuit()
    }
    #endif

    #if DEBUG
    /// The Darwin notification a UI test posts to end whatever session is
    /// running, now, whether or not the launch armed an autoquit (issue
    /// #646). A session ignores `SIGTERM`
    /// (docs/learnings/sdl-main-ready-and-sigterm.md), so a test that
    /// terminates or relaunches the app with one up waits on Xcode's
    /// `SIGKILL`, which on CI sometimes never comes
    /// (docs/learnings/terminate-during-an-engine-session.md). This is how a
    /// test's teardown ends the session first. `XCTestCase
    /// .endEngineSessionIfRunning()` spells the same name out.
    nonisolated static let endSessionNotification = "com.tylervick.waddle.test.end-session"

    /// The notify(3) name whose state is 1 while a session runs and 0
    /// otherwise, so the test runner can tell without reading the screen:
    /// nothing in the accessibility tree is there for every session and
    /// only for a session (the overlay follows the touch scheme, the debug
    /// HUD a launch argument, and the engine's error box has neither).
    nonisolated static let sessionRunningStateName = "com.tylervick.waddle.test.session-running"

    private static let sessionRunningToken: Int32? = {
        var token: Int32 = 0
        return notify_register_check(sessionRunningStateName, &token) == NOTIFY_STATUS_OK ? token : nil
    }()

    private static func publishSessionRunning() {
        guard let token = sessionRunningToken else { return }
        notify_set_state(token, isRunning ? 1 : 0)
    }

    /// Call once at launch. Publishes "no session": the state belongs to the
    /// name, not the process, so a launch killed in the middle of a session
    /// would otherwise leave 1 behind for the next one. And listens for
    /// `endSessionNotification` for the rest of the launch, on the main
    /// queue, which SDL keeps pumping while a session blocks the main thread.
    static func installTestSessionControl() {
        publishSessionRunning()
        var token: Int32 = 0
        notify_register_dispatch(endSessionNotification, &token, .main) { _ in
            MainActor.assumeIsolated {
                // Dropped with no session running, like a late release.
                if isRunning { WoofIOS_RequestQuit() }
            }
        }
    }
    #endif

    #if DEBUG
    /// Test-only bookkeeping hook: bumps the generation counter the same way
    /// play() does, without booting a real engine.
    static func beginSessionForTesting() { sessionGeneration += 1 }

    /// Test-only: forces the isRunning flag so play()'s reentrancy guard
    /// path is reachable without booting a real engine (the guard returns
    /// before any engine/overlay work, so calling play() under this flag
    /// is side-effect-free).
    static func setRunningForTesting(_ running: Bool) { isRunning = running }
    #endif

    /// True if `generation` (captured at the start of some session) still
    /// matches the current session. False once a later session has begun.
    static func isCurrentGeneration(_ generation: Int) -> Bool {
        generation == sessionGeneration
    }

    /// Boots the engine with a full argv (starting with "woof") and returns
    /// the engine exit code. Build argv with LaunchArguments.
    ///
    /// Blocks the main thread until the session ends, using `scheme` for the
    /// touch controls. In DEBUG or WADDLE_PROFILE_HARNESS builds, a valid
    /// `ProfileHarness` request appends demo playback arguments to argv.
    /// Returns `ExitCode.reentrant` if a session is already running;
    /// otherwise, 0 indicates a clean exit and a negative code an engine error.
    /// Sets `lastErrorMessage` on failure and clears it on a clean exit.
    /// Starting a session with an argv that does not begin with "woof"
    /// triggers a precondition failure.
    @discardableResult
    static func play(arguments: [String],
                     scheme: TouchControlScheme = TouchControlScheme.current()) -> Int32 {
        // Defense-in-depth: never crash (ledger item). Overwrite
        // lastErrorMessage too — leaving it untouched here would pair the
        // reentrant alert with a previous session's stale error text.
        guard !isRunning else {
            lastErrorMessage = "Another session is already running."
            return ExitCode.reentrant
        }
        precondition(arguments.first == "woof", "argv[0] must be the program name")

        sessionGeneration += 1

        #if DEBUG
        let generation = sessionGeneration

        // Autoquit (UI testing): only quit the session it was armed for, so
        // a stale timer left over from a prior session can't reach into the
        // next one and quit it early. Debug builds only — release carries
        // no test seams.
        //
        // With WADDLE_AUTOQUIT_HOLD the timer running out is not enough: the
        // test must also have said its steps are done (AutoquitGate).
        autoquitGate = nil
        if let secondsString = ProcessInfo.processInfo
            .environment["WADDLE_AUTOQUIT_SECONDS"],
            let seconds = Double(secondsString)
        {
            let held = ProcessInfo.processInfo.environment["WADDLE_AUTOQUIT_HOLD"] != nil
            autoquitGate = AutoquitGate(held: held)
            if held { _ = autoquitReleaseObserver }
            Thread.detachNewThread {
                Thread.sleep(forTimeInterval: seconds)
                DispatchQueue.main.async {
                    if isCurrentGeneration(generation) && isRunning,
                       autoquitGate?.deadlineDidPass() == true {
                        WoofIOS_RequestQuit()
                    }
                }
            }
        }
        defer { autoquitGate = nil }

        // Test-only (review of PR #620): WADDLE_TEST_MIDI_REAPPLY_AFTER=<s>
        // re-initialises the playing MIDI device that many seconds into
        // every session, as the engine menu does when FluidSynth Reverb or
        // Chorus is toggled; a test then reads what woof.cfg would save.
        if let secondsString = ProcessInfo.processInfo
            .environment["WADDLE_TEST_MIDI_REAPPLY_AFTER"],
            let seconds = Double(secondsString)
        {
            Thread.detachNewThread {
                Thread.sleep(forTimeInterval: seconds)
                DispatchQueue.main.async {
                    if isCurrentGeneration(generation) && isRunning {
                        WoofIOS_DebugRequestMidiReapply()
                    }
                }
            }
        }
        #endif

        isRunning = true
        // Session log names are wall-clock timestamps, not the generation counter:
        // the counter restarts at 1 every launch, so generation-named files would
        // overwrite the previous launch's logs -- exactly the ones a crash report
        // needs. The random suffix keeps two sessions within the same second from
        // colliding. Failure to start capture never blocks gameplay (spec).
        let logStamp = ISO8601DateFormatter().string(from: .now)
            .replacingOccurrences(of: ":", with: "-")
            + "-" + String(UUID().uuidString.prefix(4))
        try? sessionLogCapture.begin(name: logStamp)
        OverlayPresenter.shared.begin(scheme: scheme)
        defer {
            OverlayPresenter.shared.end()
            sessionLogCapture.end()
            isRunning = false
        }

        var effectiveArguments = arguments
        #if DEBUG
        // Test-only (same seam family as WADDLE_AUTOQUIT_SECONDS above):
        // Woof never auto-warps into a level without an explicit -warp flag
        // (see README), so a UITest that needs in-game state -- not just
        // the title screen -- has no menu-free path there otherwise. Not
        // for a Continue: -loadgame wins over -warp in D_DoomMain, but a
        // load that fails falls back to the title and the warp would then
        // put the session in a level anyway, hiding the failure
        // (BackgroundSuspendTests passed with its loader compiled out).
        if ProcessInfo.processInfo.environment["WADDLE_TEST_WARP"] != nil,
           !effectiveArguments.contains("-loadgame") {
            effectiveArguments += ["-warp", "1", "-skill", "1"]
        }
        // Test-only: turns off I_Error's own SDL message box (I_ErrorMsg), so a
        // test that makes the engine fail on purpose has one alert to dismiss,
        // the launcher's own "Couldn't run this game", which carries the same
        // message. The box does dismiss: it once could not, for users too,
        // until sessions stopped running inside the tap that started them
        // (issue #95, EngineErrorAlertDismissalTests).
        if ProcessInfo.processInfo.environment["WADDLE_TEST_NOGUI"] != nil {
            effectiveArguments += ["-nogui"]
        }
        // Test-only (issue #270): WADDLE_TEST_DEH_TEXT is a DEHACKED patch,
        // loaded with -deh into the sessions WADDLE_TEST_DEH_SESSIONS lists
        // ("1,3": the first and third of this launch), so a test can play a
        // modded session and then check that the next one starts unmodded
        // without shipping a PWAD fixture.
        testSessionCount += 1
        let env = ProcessInfo.processInfo.environment
        if let text = env["WADDLE_TEST_DEH_TEXT"],
           (env["WADDLE_TEST_DEH_SESSIONS"] ?? "1").split(separator: ",")
               .compactMap({ Int($0.trimmingCharacters(in: .whitespaces)) })
               .contains(testSessionCount) {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("waddle-test.deh")
            if (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil {
                effectiveArguments += ["-deh", url.path]
            }
        }
        // Test-only (issue #38): WADDLE_TEST_ZIP_<n> is a base64 zip loaded
        // with -file into the n-th session of this launch, so a test can hand
        // w_zip.c a WAD inside a zip, valid or broken, without a fixture file.
        if let base64 = env["WADDLE_TEST_ZIP_\(testSessionCount)"],
           let data = Data(base64Encoded: base64) {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("waddle-test-\(testSessionCount).zip")
            if (try? data.write(to: url)) != nil {
                effectiveArguments += ["-file", url.path]
            }
        }
        // Test-only (issue #608): SoundFonts and the engine's music choice.
        // WADDLE_TEST_SOUNDFONT_DIR is a folder in the UI-test runner (the
        // simulator lets the app read it, see
        // docs/learnings/ui-tests-hand-the-app-files-by-path.md) whose files
        // replace the SoundFont folder's before EVERY session, so a test can
        // add or delete one between two sessions of a launch.
        // WADDLE_TEST_ENGINE_PREF_SOUNDFONT is a file copied into the folder
        // upstream Woof scans and this port must not.
        // WADDLE_TEST_ENGINE_CONFIG names a config file the engine uses
        // instead of woof.cfg (-config), so a test's music choice never
        // reaches a later test class's sessions. Before the launch's first
        // session only, WADDLE_TEST_FRESH_ENGINE_CONFIG deletes it and
        // WADDLE_TEST_MIDI_PLAYER writes the engine's saved device into it;
        // later sessions read what the engine itself saved.
        // WADDLE_TEST_PWAD_<n> is a WAD path loaded with -file into the n-th
        // session.
        if let source = env["WADDLE_TEST_SOUNDFONT_DIR"] {
            Self.mirrorTestSoundFonts(from: URL(fileURLWithPath: source))
        }
        let enginePrefDir = URL.applicationSupportDirectory.appendingPathComponent("woof")
        if let file = env["WADDLE_TEST_ENGINE_PREF_SOUNDFONT"] {
            let source = URL(fileURLWithPath: file)
            let folder = enginePrefDir.appendingPathComponent("soundfonts")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent(source.lastPathComponent)
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: source, to: target)
        }
        if let name = env["WADDLE_TEST_ENGINE_CONFIG"] {
            let config = enginePrefDir.appendingPathComponent(name)
            effectiveArguments += ["-config", config.path]
            if testSessionCount == 1 {
                if env["WADDLE_TEST_FRESH_ENGINE_CONFIG"] != nil {
                    try? FileManager.default.removeItem(at: config)
                }
                if let device = env["WADDLE_TEST_MIDI_PLAYER"] {
                    try? FileManager.default.createDirectory(
                        at: enginePrefDir, withIntermediateDirectories: true)
                    let line = "midi_player_string \"\(device)\""
                    let kept = ((try? String(contentsOf: config, encoding: .utf8)) ?? "")
                        .split(separator: "\n", omittingEmptySubsequences: false)
                        .filter { !$0.hasPrefix("midi_player_string ") }
                        .map(String.init)
                    try? ([line] + kept).joined(separator: "\n")
                        .write(to: config, atomically: true, encoding: .utf8)
                }
            }
        }
        if let path = env["WADDLE_TEST_PWAD_\(testSessionCount)"] {
            effectiveArguments += ["-file", path]
        }
        #endif
        #if DEBUG || WADDLE_PROFILE_HARNESS
        // Profiling only (issue #246; see ProfileHarness for why this one
        // seam is not DEBUG-only): the demo Scripts/profile-session.sh asked
        // for. The app exits when that session ends, so there is no later
        // session in the launch for this to leak into.
        effectiveArguments += ProfileHarness
            .request(environment: ProcessInfo.processInfo.environment)?
            .engineArguments ?? []
        #endif

        // The only folder the engine lists SoundFonts from (issue #608).
        WoofIOS_SetSoundFontDirectory(SoundFontFolder.url.path)
        #if DEBUG
        // Test-only (review of PR #620): a re-apply request left over from
        // the previous session, which the engine must drop at session start.
        if ProcessInfo.processInfo.environment["WADDLE_TEST_MIDI_REAPPLY_LEFT_OVER"] != nil {
            WoofIOS_DebugRequestMidiReapply()
        }
        #endif

        #if DEBUG || WADDLE_PROFILE_HARNESS
        // Issue #612: a profiled session reports its cost counters and memory.
        let profileStart = ProfileHarness.request(environment: ProcessInfo.processInfo.environment)
            .map { _ in ProfileHarness.SessionStart.now() }
        #endif

        var argv: [UnsafeMutablePointer<CChar>?] = effectiveArguments.map { strdup($0) }
        defer { argv.forEach { free($0) } }
        let code = WoofIOS_Run(Int32(effectiveArguments.count), &argv)
        #if DEBUG || WADDLE_PROFILE_HARNESS
        if let profileStart { ProfileHarness.writeReport(start: profileStart, exitCode: code) }
        #endif
        lastErrorMessage = code == 0 ? nil
            : String(cString: WoofIOS_LastErrorMessage())
        let fallback = String(cString: WoofIOS_MusicFallback())
        lastMusicFallback = fallback.isEmpty ? nil
            : WoofIOS_MusicFallbackIsWADSoundFont() ? .wadSoundFont : .soundFont(fallback)
        return code
    }
}
