import UIKit
import GameController
import WoofEngine

/// UserDefaults key for the "Show Debug Info" toggle (PlayerSettingsView's
/// @AppStorage("debugHUD")): gates both the launcher's build-info footer and
/// the in-session debug HUD this file reads at install time, below.
let debugHUDUserDefaultsKey = "debugHUD"

struct PhysicalInputPolicy: Equatable {
    var controllerConnected: Bool
    var hardwareKeyboardConnected: Bool
    var overlayShouldShow: Bool { !controllerConnected && !hardwareKeyboardConnected }
    /// Auto-use (issue #114) is a touch affordance: it presses USE for a
    /// player whose only USE is a button. Physical input has USE under a
    /// finger, so the decision that hides the overlay is the decision that
    /// turns auto-use off -- one policy, not two that can drift apart.
    var autoUseEnabled: Bool { overlayShouldShow }
}

/// Installs the touch overlay into SDL's UIWindow before the engine session
/// draws its first frame, and removes it when the session ends.
///
/// The engine asks where the map goes before it draws a frame in a window or
/// a picture it has not asked about (`WoofIOS_MapHost`), on the main thread,
/// which is its own. The first such question of a session is what installs
/// the overlay, and every one lays it out, so the controls and the map's
/// place are never a frame behind the picture. An earlier version installed
/// from a timer, which fires only when the engine next lets the run loop
/// turn: a session that started in a level drew its first frame, and held
/// it through the screen melt, with no overlay to say where the map went.
@MainActor
final class OverlayPresenter {
    static let shared = OverlayPresenter()

    private let gamepad = TouchGamepad()
    private var overlay: TouchOverlayView?
    private var observerTokens: [NSObjectProtocol] = []
    /// The scheme to install with, supplied by `begin(scheme:)` — replaces the
    /// old read-at-install of `TouchControlScheme.current()` so a per-item
    /// override can flow in from the launch site.
    private var installScheme: TouchControlScheme = TouchControlScheme.defaultScheme

    #if DEBUG
    var installSchemeForTesting: TouchControlScheme { installScheme }
    #endif

    func begin(scheme: TouchControlScheme) {
        end() // safety: never double-install
        installScheme = scheme
        var host = WoofIOS_MapHost(
            place_map: { geometry in
                guard let geometry else { return false }
                return MainActor.assumeIsolated {
                    OverlayPresenter.shared.engineAsksWhereTheMapGoes(geometry.pointee)
                }
            },
            map_shown: { held in
                MainActor.assumeIsolated { OverlayPresenter.shared.overlay?.engineShowedMap(heldOnScreen: held) }
            })
        WoofIOS_SetMapHost(&host)
        MapStripView.heldStale = 0

        registerNotificationObservers()
    }

    func end() {
        WoofIOS_SetMapHost(nil)
        #if DEBUG
        stopTestTyping()
        #endif
        overlay?.removeFromSuperview()
        overlay = nil
        gamepad.detach()

        unregisterNotificationObservers()
    }

    /// The layouts the installed overlay is drawing, or nil while no overlay
    /// is installed: before a session's window exists, and after it ends.
    var sessionLayouts: TouchOverlayLayoutSet? { overlay?.layouts }

    /// Gives the installed overlay `layouts` to draw and hit its buttons by,
    /// from its next layout pass, without a new overlay or a new session
    /// (issue #747). Whatever was held on a button is let go first; an equal
    /// set changes nothing. Stores nothing: what the next session starts
    /// with is still `TouchOverlayLayoutSet.current()`. Returns false, having
    /// done nothing, when no overlay is installed.
    @discardableResult
    func setSessionLayouts(_ layouts: TouchOverlayLayoutSet) -> Bool {
        guard let overlay else { return false }
        overlay.layouts = layouts
        return true
    }

    #if DEBUG
    /// Test seam: stands `view` in for the overlay `tryInstall()` would
    /// build, which needs SDL's window and so a running session.
    func installOverlayForTesting(_ view: TouchOverlayView) { overlay = view }
    #endif

    /// The engine is about to draw a frame whose window or picture it has
    /// not asked about. Installs the overlay if this session has none yet
    /// and lays it out for that frame; the layout pass tells the engine
    /// where the map goes (`TouchOverlayView.placeMap`). False when there is
    /// still no overlay: the engine draws its minimap in the picture for
    /// that frame and asks again before the next.
    private func engineAsksWhereTheMapGoes(_ geometry: WoofIOS_FrameGeometry) -> Bool {
        tryInstall()
        guard let overlay else { return false }
        overlay.engineChangedGeometry(picture: CGRect(
            x: CGFloat(geometry.picture_x), y: CGFloat(geometry.picture_y),
            width: CGFloat(geometry.picture_w), height: CGFloat(geometry.picture_h)))
        return true
    }

    private func tryInstall() {
        guard overlay == nil,
              let pointer = WoofIOS_GetUIWindowPointer()
        else { return }

        // Attach the virtual gamepad first. SDL's joystick subsystem is up
        // before the engine draws, so this holds at the first question; if
        // it ever did not, the next frame's question tries again. Don't
        // install the overlay before input works.
        guard gamepad.attachIfPossible() else { return }

        let window = Unmanaged<UIWindow>.fromOpaque(pointer)
            .takeUnretainedValue()
        // Scheme was fixed at begin(scheme:) time -- supplied by the launch
        // site via EngineSession.play and stored in installScheme -- not
        // read from UserDefaults here. Same read-once-at-install policy
        // applies to the tuning and the debug HUD toggle read below:
        // mid-session changes apply to the next session, not this one.
        let scheme = installScheme
        let tuning = TouchTuning.current()
        gamepad.tuning = tuning
        let debugHUDEnabled = UserDefaults.standard.bool(forKey: debugHUDUserDefaultsKey)
        // The player's button positions from the layout editor (issue #115):
        // all three layouts, since which one is drawn follows the window's
        // shape and that changes on a turn (issue #677). Not under the
        // read-once rule (issue #747): this is what the session starts
        // with, and `setSessionLayouts(_:)` can give the installed overlay
        // another set while it runs. Nothing in the app does yet, so a
        // layout saved during a session still waits for the next one.
        let layouts = TouchOverlayLayoutSet.current()
        // Ring or grid, under the same read-once rule.
        let weaponSelectorStyle = WeaponSelectorStyle.current()
        let view = TouchOverlayView(gamepad: gamepad, scheme: scheme,
                                    tuning: tuning, debugHUDEnabled: debugHUDEnabled,
                                    layouts: layouts,
                                    weaponSelectorStyle: weaponSelectorStyle,
                                    controlHintsEnabled: ControlHintsSetting.current())
        view.frame = window.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(view)
        overlay = view

        // Before the layout pass the caller is about to make: the policy
        // hides the overlay when a controller or a keyboard is connected,
        // and a hidden overlay has no place for the map outside the picture.
        applyPolicy()
        #if DEBUG
        startTestTypingIfRequested()
        #endif
    }

    #if DEBUG
    private var testTypingTimer: Timer?

    /// Test-only seam (issue #304; same WADDLE_TEST_* family as the warp):
    /// WADDLE_TEST_TYPE_<n> is text typed into the n-th session of this
    /// launch through WoofIOS_InjectChar, the soft keyboard's own path, once
    /// the engine reports a gameplay text context. A UI test can type a
    /// cheat without a four-finger tap (XCUITest has no multi-finger tap)
    /// and the engine's own M_FindCheats is what acts on it.
    private func startTestTypingIfRequested() {
        let key = "WADDLE_TEST_TYPE_\(EngineSession.testSessionCount)"
        guard let text = ProcessInfo.processInfo.environment[key], !text.isEmpty else { return }
        testTypingTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.testTypingTick(text) }
        }
        RunLoop.main.add(timer, forMode: .common)
        testTypingTimer = timer
    }

    private func testTypingTick(_ text: String) {
        guard overlay != nil else { stopTestTyping(); return }
        guard WoofIOS_GetTextInputContext() == WOOF_TEXT_CTX_GAMEPLAY else { return }
        for byte in text.utf8 { WoofIOS_InjectChar(CChar(bitPattern: byte)) }
        stopTestTyping()
    }

    private func stopTestTyping() {
        testTypingTimer?.invalidate()
        testTypingTimer = nil
    }
    #endif

    private func registerNotificationObservers() {
        // Guard against double-registration: if already registered, return early
        guard observerTokens.isEmpty else { return }

        let center = NotificationCenter.default
        observerTokens.append(
            center.addObserver(
                forName: NSNotification.Name.GCControllerDidConnect,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.applyPolicy()
            }
        )
        observerTokens.append(
            center.addObserver(
                forName: NSNotification.Name.GCControllerDidDisconnect,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.applyPolicy()
            }
        )
        observerTokens.append(
            center.addObserver(
                forName: NSNotification.Name.GCKeyboardDidConnect,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.applyPolicy()
            }
        )
        observerTokens.append(
            center.addObserver(
                forName: NSNotification.Name.GCKeyboardDidDisconnect,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.applyPolicy()
            }
        )
    }

    private func unregisterNotificationObservers() {
        let center = NotificationCenter.default
        observerTokens.forEach { center.removeObserver($0) }
        observerTokens.removeAll()
    }

    /// True when a harness flag asks for the overlay to stay visible whatever
    /// physical input is attached. Two hatches, because the two harnesses
    /// inject differently:
    ///
    /// - `WADDLE_FORCE_TOUCH_OVERLAY` is a launch environment variable, set by
    ///   XCUITest through `app.launchEnvironment` (see `applyPolicy()` below
    ///   for why the simulator needs it at all).
    /// - `WADDLE_PROOF_HARNESS` is a compilation condition, for Revyl's
    ///   proof-of-changes runs. Those drive an already-installed app and have
    ///   no launch environment to set, and `.revyl/config.yaml` accepts no
    ///   launch-variable field at any level -- probed across every name and
    ///   nesting the contract has, see
    ///   docs/learnings/revyl-proof-cannot-set-launch-env.md. The build is
    ///   therefore the only injection point we control, so
    ///   `build_commands` there passes this via
    ///   SWIFT_ACTIVE_COMPILATION_CONDITIONS. It is never defined for a
    ///   developer Debug build and cannot be reached in Release.
    ///
    /// `Scripts/check-proof-harness-flag.sh` keeps this symbol and the
    /// `.revyl/config.yaml` setter from drifting apart.
    private var overlayForcedVisibleByHarness: Bool {
        #if WADDLE_PROOF_HARNESS
        return true
        #elseif DEBUG
        return ProcessInfo.processInfo.environment["WADDLE_FORCE_TOUCH_OVERLAY"] != nil
        #else
        return false
        #endif
    }

    private func applyPolicy() {
        // Test-only escape hatch (Plan 3 Task 6): under the iOS Simulator's
        // XCUITest automation session, GameController reports a phantom
        // GCController *and* GCKeyboard.coalesced as connected (the host
        // Mac's own keyboard, plus something about the automation session
        // itself) for the whole session -- confirmed via diagnostic
        // logging, not the simulator-keyboard flakiness Task 5 anticipated.
        // That's correct, unit-tested production behavior
        // (PhysicalInputPolicyTests) firing on a false positive in this one
        // harness, which made the touch overlay permanently inaccessible to
        // XCUITest -- TouchControlsTests couldn't verify install, input, or
        // teardown at all. Only ever set by the UI test; never present in a
        // real session.
        let shown: Bool
        var controllerConnected = false
        var autoUse: Bool
        if overlayForcedVisibleByHarness {
            shown = true
            autoUse = true
        } else {
            let policy = PhysicalInputPolicy(
                controllerConnected: !GCController.controllers().isEmpty,
                hardwareKeyboardConnected: GCKeyboard.coalesced != nil
            )
            shown = policy.overlayShouldShow
            controllerConnected = policy.controllerConnected
            autoUse = policy.autoUseEnabled
        }
        overlay?.isHidden = !shown
        // Auto-use (issue #114) is the overlay's affordance: on with it, off
        // when physical input hides it. Same decision as the visibility.
        WoofIOS_SetAutoUse(autoUse)
        // A visible overlay is the input the player has, forced or not; make
        // the engine read its stick from our pad rather than from whatever
        // MFi controller it opened first -- the same phantom controller the
        // comment above describes is what the engine picks up, and Revyl's
        // farm devices present one too. The engine keeps whichever gamepad
        // it opened first, so the converse needs saying too: when a physical
        // controller is what hid the overlay, hand the engine that
        // controller, or a pad that connected after ours would never be
        // read. A keyboard-only hide changes nothing; our pad stays
        // attached either way so it can take input back when the
        // controller goes.
        if shown {
            gamepad.selectAsEngineInput()
        } else if controllerConnected {
            gamepad.yieldToPhysicalController()
        }
    }
}
