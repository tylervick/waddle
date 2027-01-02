import CoreGraphics
import Foundation
import WoofEngine

/// SDL gamepad button/axis ordinals, verified against the pinned SDL3
/// (Vendor/src/SDL/include/SDL3/SDL_gamepad.h, `SDL_GamepadButton` /
/// `SDL_GamepadAxis` enums) in Task 3 Step 1. SOUTH and LEFTX are the first
/// non-negative members of their respective plain C enums (INVALID = -1
/// precedes both), so ordinals start at 0 as assumed.
///
/// Fixed against user feedback (on-device: FIRE/USE did nothing): Woof!'s
/// *default* gamepad bindings are `input_fire = GAMEPAD_RIGHT_TRIGGER`,
/// `input_use = GAMEPAD_SOUTH` (Engine/woof/src/m_input.c:654-658). We were
/// sending SOUTH for our FIRE button (which Woof reads as USE) and EAST for
/// USE (unbound by default, so it did nothing). SOUTH now drives USE; EAST
/// is unused, and no longer has a case below -- its ordinal lives in the
/// wiring audit table instead. FIRE is handled separately below --
/// GAMEPAD_RIGHT_TRIGGER in Woof's bindings is not a real SDL button at
/// all, it's a *virtual* button Woof synthesizes from the RIGHT_TRIGGER
/// axis crossing a threshold (TriggerToButton/TriggerToButtons,
/// Engine/woof/src/i_input.c:106-138), so it must be driven via the axis,
/// not SetTouchButton.
///
/// Fixed again (second device-testing round: MAP did nothing): automap was
/// wired to BACK, which -- like the original FIRE/USE mixup -- was guessed,
/// not verified. `GAMEPAD_BACK` has no entry anywhere in m_input.c's
/// `default_inputs` table (it's only ever a display-label string, never an
/// action binding), so it silently did nothing. Woof's default is
/// `input_map = GAMEPAD_NORTH` (m_input.c:689-690). NORTH now drives MAP;
/// BACK is unused (same "guessed wrong" story as EAST). See the wiring
/// audit table in TouchOverlayView (where every button is actually wired)
/// for the full per-control citation list -- check it before adding a new
/// button instead of guessing.
enum TouchButton: Int32 {
    case south = 0           // SDL_GAMEPAD_BUTTON_SOUTH  -> use (Woof default)
    case north = 3           // SDL_GAMEPAD_BUTTON_NORTH  -> automap (Woof default)
    case back = 4            // SDL_GAMEPAD_BUTTON_BACK   -> unused (no Woof default binding)
    case start = 6           // SDL_GAMEPAD_BUTTON_START  -> menu
    case leftShoulder = 9    // SDL_GAMEPAD_BUTTON_LEFT_SHOULDER  -> prev weapon
    case rightShoulder = 10  // SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER -> next weapon
}

private let sdlAxisLeftX: Int32 = 0        // SDL_GAMEPAD_AXIS_LEFTX
private let sdlAxisLeftY: Int32 = 1        // SDL_GAMEPAD_AXIS_LEFTY
private let sdlAxisRightX: Int32 = 2       // SDL_GAMEPAD_AXIS_RIGHTX (Vendor/src/SDL/include/SDL3/SDL_gamepad.h:227) -- Woof's turn axis in "classic" scheme
private let sdlAxisRightTrigger: Int32 = 5 // SDL_GAMEPAD_AXIS_RIGHT_TRIGGER (Vendor/src/SDL/include/SDL3/SDL_gamepad.h:230) -- drives Woof's synthesized fire button

@MainActor
final class TouchGamepad {
    private(set) var isAttached = false

    /// Debug/test telemetry only (WADDLE_DEBUG_INPUT_COUNTS): the
    /// gamepad-layer RIGHT_TRIGGER value sampled ~0.3s after the most
    /// recent FIRE release. WoofIOS_DebugTriggerValue() reads live engine
    /// state that's torn down (and returns -1) the instant the session
    /// ends, so a UITest can't read it fresh post-session -- ContentView
    /// shows this cached static instead. nil until FIRE has been released
    /// at least once in this process.
    static var lastFireReleaseTriggerResidue: Float?

    /// Points-to-mouse-counts calibration for `turn(byPoints:)`. The value
    /// this produces is further scaled by Woof's own mouse-sensitivity
    /// pipeline (default mouse_sens_angle ~= 16) once it reaches the engine,
    /// so this is only the app-side knob, not the whole feel. 4.0 is the
    /// play-tested value from woof-ios (TouchControlsView.lookSensitivity),
    /// which feeds the same drag-delta -> mouse-motion path into the same
    /// engine mouse pipeline.
    var turnSensitivity: Float = 4.0

    /// User tuning (turnSpeed/moveSensitivity multipliers), set by
    /// OverlayPresenter from persisted UserDefaults at overlay-install time.
    var tuning: TouchTuning = .default

    @discardableResult
    func attachIfPossible() -> Bool {
        isAttached = WoofIOS_AttachTouchGamepad()
        return isAttached
    }

    func detach() {
        WoofIOS_DetachTouchGamepad()
        isAttached = false
    }

    /// Routes a stick's raw (x, y) deflection to SDL axes per the active
    /// control scheme (see TouchControlScheme.axisMapping) and pushes all
    /// three movement-relevant axes every call, so switching schemes never
    /// leaves a stale nonzero value on an axis the new scheme doesn't drive.
    func setMovement(x: Float, y: Float, scheme: TouchControlScheme) {
        let mapping = tuning.apply(to: scheme.axisMapping(stickX: x, stickY: y))
        WoofIOS_SetTouchAxis(sdlAxisLeftX, mapping.leftX)
        WoofIOS_SetTouchAxis(sdlAxisLeftY, mapping.leftY)
        WoofIOS_SetTouchAxis(sdlAxisRightX, mapping.rightX)
    }

    #if DEBUG
    /// A button or trigger write, as a unit test sees it.
    enum PressWrite: Equatable {
        case button(TouchButton, down: Bool)
        case fireTrigger(down: Bool)
    }

    /// Test seam: told of every button and trigger write. The engine drops
    /// them all while no session has attached the pad, so a unit test has
    /// nothing else to read what a press or a release sent.
    var onPressWriteForTesting: ((PressWrite) -> Void)?
    #endif

    func setButton(_ button: TouchButton, down: Bool) {
        #if DEBUG
        onPressWriteForTesting?(.button(button, down: down))
        #endif
        WoofIOS_SetTouchButton(button.rawValue, down)
    }

    /// Drives Woof!'s fire input, which reads the RIGHT_TRIGGER axis rather
    /// than a real SDL button (see the TouchButton doc comment above).
    func setFireTrigger(down: Bool) {
        #if DEBUG
        onPressWriteForTesting?(.fireTrigger(down: down))
        #endif
        WoofIOS_SetTouchTrigger(sdlAxisRightTrigger, down)
        if !down {
            sampleTriggerResidueAfterRelease()
        }
    }

    /// Debug/test telemetry only -- see `lastFireReleaseTriggerResidue`.
    /// Sampled asynchronously rather than immediately: SDL processes the
    /// virtual-axis write and re-derives the gamepad-layer value on its own
    /// schedule, so reading back synchronously could observe a stale value.
    /// asyncAfter still lands mid-session (SDL pumps the main run loop
    /// while WoofIOS_Run blocks, same reasoning as OverlayPresenter's poll
    /// timer), well within the autoquit window any UITest exercising this
    /// arms for.
    private func sampleTriggerResidueAfterRelease() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            Self.lastFireReleaseTriggerResidue = WoofIOS_DebugTriggerValue()
        }
    }

    func turn(byPoints dx: CGFloat) {
        WoofIOS_InjectRelativeTurn(Float(dx) * tuning.scaledTurnSensitivity(base: turnSensitivity))
    }
}

extension TouchGamepad: TextInjecting {
    func injectCharacter(_ scalar: UnicodeScalar) {
        guard scalar.isASCII else { return }
        WoofIOS_InjectChar(CChar(bitPattern: UInt8(scalar.value)))
    }

    func injectBackspace() { WoofIOS_InjectBackspace() }

    func injectMenuConfirm() { WoofIOS_InjectMenuConfirm() }

    /// Makes the engine read gamepad input from this virtual pad even if a
    /// controller was opened before it (the simulator and Revyl's farm both
    /// present one). Called whenever the overlay is the intended input.
    func selectAsEngineInput() { WoofIOS_SelectTouchGamepad() }

    /// The converse: a physical controller connected and the overlay is
    /// hiding for it, so the engine should read that controller instead.
    func yieldToPhysicalController() { WoofIOS_SelectPhysicalGamepad() }

    /// Current engine text-input context, mirrored from the C bridge.
    func currentTextInputContext() -> TextInputContext {
        let ctx = WoofIOS_GetTextInputContext()
        if ctx == WOOF_TEXT_CTX_GAMEPLAY { return .gameplay }
        if ctx == WOOF_TEXT_CTX_SAVENAME { return .saveName }
        return .none
    }

    // MARK: Engine menus by touch

    /// Move the engine menu's pointer to `point` in overlay coordinates
    /// (the overlay fills SDL's window, so these are window points).
    func menuPointer(at point: CGPoint) {
        WoofIOS_InjectMenuPointer(Float(point.x), Float(point.y))
    }

    /// Press or release the pointer as menu-enter. Post the position first.
    /// A press during a Y/N prompt is dropped by the engine side (it would
    /// answer "yes"); `answerPrompt(yes:)` is how prompts are answered.
    @discardableResult
    func menuTap(down: Bool) -> Bool {
        WoofIOS_InjectMenuTap(down)
    }

    /// True when `point` (overlay coordinates) is on something the engine's
    /// menu draws and a press there would act on: a slot of the Load or
    /// Save list, or on a setup screen a tab or the touchable part of a row
    /// (its label and setting; for a slider, the slider). False for the
    /// main menu, during a prompt or while a setting is being changed, and
    /// beside the picture.
    func isDrawnMenuItem(at point: CGPoint) -> Bool {
        WoofIOS_IsDrawnMenuItemAtPoint(Float(point.x), Float(point.y))
    }

    /// Answer the Y/N prompt or delete confirmation on screen.
    func answerPrompt(yes: Bool) {
        WoofIOS_InjectMenuAnswer(yes)
    }

    /// True while a row of the engine's Key Bindings screen is waiting for
    /// the input to bind. Nothing of the overlay's may reach the engine
    /// then except ≡ (issue #462).
    var isBindingPending: Bool { WoofIOS_IsBindingPending() }

    /// True while the engine shows a Y/N prompt or a delete confirmation.
    var isMenuMessageShowing: Bool { WoofIOS_IsMenuMessageShowing() }

    /// Title screen or demo with no menu up.
    var isAttractMode: Bool { WoofIOS_IsAttractMode() }

    // MARK: Adjusting the controls over the paused game (issue #748)

    /// A level the player is playing: not the title screen, a demo, an
    /// intermission or a finale.
    var isPlayersLevel: Bool { WoofIOS_IsPlayersLevel() }

    /// Whether the engine is leaving its open menu undrawn.
    var isMenuUndrawn: Bool { WoofIOS_IsMenuUndrawn() }

    /// Stops the engine drawing its open menu, or lets it draw it again.
    /// The menu stays open either way, and so the level stays paused.
    func setMenuUndrawn(_ undrawn: Bool) { WoofIOS_SetMenuUndrawn(undrawn) }

    /// Closes the engine's menu from whatever page it is on, back to the
    /// game, with nothing left held.
    func closeMenu() { WoofIOS_CloseMenu() }

    /// Open the engine menu from the title or a demo: KEY_ESCAPE, paired.
    func openMenu() {
        WoofIOS_InjectKey(27, true)  // KEY_ESCAPE (doomkeys.h)
        WoofIOS_InjectKey(27, false)
    }
}

// MARK: Weapon-select grid

extension TouchGamepad {
    /// One Doom picture lump per weapon fits easily: the stock weapon sprites
    /// are a few KB, and a lump that does not fit makes the engine return 0
    /// (no sprite) rather than truncate.
    private static let weaponSpriteCapacity = 64 * 1024
    private static let playpalBytes = 768

    /// The nine slots in engine weapon order, or nil when the engine says the
    /// grid may not open (no level, dead, demo playback).
    func weaponSlots() -> [WeaponSlotState]? {
        var raw = [WoofIOS_WeaponSlot](repeating: WoofIOS_WeaponSlot(owned: false, can_fire: false),
                                       count: Int(WOOF_IOS_NUM_WEAPONS))
        let ok = raw.withUnsafeMutableBufferPointer { WoofIOS_GetWeaponSelectState($0.baseAddress) }
        guard ok else { return nil }
        return raw.map { WeaponSlotState(owned: $0.owned, canFire: $0.can_fire) }
    }

    /// The weapon up, or pending if a switch is under way, as an engine
    /// weapon number (0..<9); nil when the selector may not open. The ring's
    /// shared slots read it to know which partner is up.
    func selectedWeapon() -> Int? {
        let weapon = Int(WoofIOS_GetSelectedWeapon())
        return (0..<Int(WOOF_IOS_NUM_WEAPONS)).contains(weapon) ? weapon : nil
    }

    /// Switch to weapon `index` (0..<9) on the next built command.
    func selectWeapon(_ index: Int) {
        guard let weapon = Int32(exactly: index) else { return }
        WoofIOS_SelectWeapon(weapon)
    }

    /// Switch to the engine's best weapon for the ammo held.
    func selectBestWeapon() {
        WoofIOS_SelectBestWeapon()
    }

    /// Nine entries in engine weapon order; nil where the engine has no
    /// sprite or it does not decode. All nil outside a level or without a
    /// PLAYPAL.
    func weaponSprites() -> [DoomGraphics.Bitmap?] {
        let count = Int(WOOF_IOS_NUM_WEAPONS)
        let none = [DoomGraphics.Bitmap?](repeating: nil, count: count)

        var playpal = [UInt8](repeating: 0, count: Self.playpalBytes)
        let palBytes = playpal.withUnsafeMutableBufferPointer {
            Int(WoofIOS_CopyPlaypal($0.baseAddress, Int32($0.count)))
        }
        guard palBytes == Self.playpalBytes,
              let palette = DoomGraphics.palette(from: Data(playpal)) else { return none }

        var buf = [UInt8](repeating: 0, count: Self.weaponSpriteCapacity)
        return (0..<count).map { weapon in
            let written = buf.withUnsafeMutableBufferPointer {
                Int(WoofIOS_CopyWeaponSprite(Int32(weapon), $0.baseAddress, Int32($0.count)))
            }
            guard written > 0, written <= buf.count else { return nil }
            return DoomGraphics.decodePicture(Data(buf[0..<written]), palette: palette)
        }
    }
}
