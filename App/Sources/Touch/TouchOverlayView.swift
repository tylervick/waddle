import UIKit
import WoofEngine
#if DEBUG
import notify
#endif

/// Transparent full-screen overlay: left region = movement stick,
/// right region = drag-to-turn, plus edge-anchored buttons. Pure UIKit —
/// SwiftUI can't live inside SDL's UIWindow without a hosting controller,
/// and we want zero interference with SDL's own event handling.
final class TouchOverlayView: UIView {
    private let gamepad: TouchGamepad
    private let scheme: TouchControlScheme
    private let tuning: TouchTuning
    private let debugHUDEnabled: Bool
    /// The player's button positions (issue #115); applied by `layout`. One
    /// layout for each shape the window can have (issue #677), so that a
    /// turn draws the other one.
    ///
    /// The one thing here that can change while a session runs (issue
    /// #747): the scheme, the tuning, the selector's style, the hints
    /// setting and the debug HUD flag are still what the overlay was built
    /// with. A different set lets go of every button first, since a button
    /// whose frame leaves the finger holding it would stay down, and then
    /// asks for a layout pass; the buttons are drawn and hit by the new set
    /// from that pass on, in this window's shape and in any it turns to. An
    /// equal set does neither. The stick and the turn are not let go: no
    /// layout places them, they are where the finger came down.
    var layouts: TouchOverlayLayoutSet {
        didSet {
            guard layouts != oldValue else { return }
            for button in buttons { button.forceRelease() }
            setNeedsLayout()
        }
    }

    private var stickTouch: UITouch?
    // Placeholders only: both are rebuilt at the touch point, with the
    // device-scaled `layout.stickRadius`, on every touch-begin.
    private var stickModel = TouchStickModel(center: .zero, radius: 60)
    private var turnTouch: UITouch?
    /// The finger driving the engine menu's pointer (`MenuTouchRouter`).
    private var menuTouch: UITouch?
    /// A finger that landed in the stick column while a menu was up, and
    /// where: the stick if it travels, a tap if it lifts in place.
    private var pendingMenuTouch: (touch: UITouch, start: CGPoint)?
    /// A free-area finger that landed in attract mode (title or demo, no
    /// menu). It is routed to the stick or turn as usual; if it lifts in
    /// place it also opens the menu.
    private var attractTapTouch: (touch: UITouch, start: CGPoint)?
    private let menuRouter = MenuTouchRouter()
    /// Answer an engine Y/N prompt; shown only while one is on screen.
    private let promptNoButton: OverlayButton
    private let promptYesButton: OverlayButton
    private var turnModel = TouchStickModel(center: .zero, radius: 60)
    private var lastTurnX: CGFloat = 0

    private let stickBase = CAShapeLayer()
    private let stickKnob = CAShapeLayer()
    private let turnBase = CAShapeLayer()
    private let turnKnob = CAShapeLayer()
    /// Holds the four stick layers, so that one mask can cut them off at the
    /// fold the way the window's edge already cuts them off (issue #373).
    private let stickLayers = CALayer()

    private var debugHUDLabel: UILabel?
    private var debugHUDTimer: Timer?
    private var menuPolicyTimer: Timer?
    private let keyboard: TouchKeyboard
    private var keyboardActive = false
    private var summonTouches = Set<UITouch>()
    private var summonArmed = true
    #if DEBUG
    /// Test markers, read only by UI tests, which run a Debug build. Kept
    /// out of Release so VoiceOver never meets an unlabelled 2 pt element
    /// on the play screen (review of pull request 523, issue #525).
    /// `keyboardActiveMarker` mirrors `keyboardActive`; the other two latch.
    private let keyboardActiveMarker = UIView()
    private let stickEngagedMarker = UIView()
    private let turnEngagedMarker = UIView()
    #endif

    // Half-open play layout (issue #373). `halfOpenSplit` is what the layout
    // and the touch routing read; `refreshHalfOpenSplit()` derives it from
    // the hinge reading below and the fold's division region.
    private var hingePartiallyOpen = false
    private var halfOpenSplit: HalfOpenSplit?
    #if DEBUG
    /// Test seam: `WADDLE_TEST_HALF_OPEN` stands in for the hinge and the
    /// division region, which no simulator in CI has. Non-nil while the seam
    /// is in use; see `installHalfOpenTestSeam()`.
    private var testHalfOpen: Bool?
    /// `WADDLE_TEST_HALF_OPEN=stick`: while flat, fold as soon as a movement
    /// stick has begun, which is the one moment a UI test cannot pick for
    /// itself.
    private var testFoldsUnderSticks = false
    /// How many held tracks a fold has let go of, for the marker. A count
    /// and not a live flag for the reason `stickEngagedMarker` latches.
    private var tracksReleasedByFold = 0
    private var testHalfOpenToggleToken: Int32?
    /// The engine's picture rect and the fold's band, for a UI test to read:
    /// the corner-marker pattern again, shown only while the split is on.
    private let halfOpenMarker = UIView()
    #endif

    // Automap gestures (issue #113). While the engine's automap is up, free-
    // area touches pan (one finger) and zoom (two) it instead of starting
    // stick or turn tracks. The translator is pure; this owns the touches,
    // their previous points, the keys currently held, and the idle timer
    // that releases them when the fingers stop moving (the engine keeps
    // panning while a key is down, so "stopped" must release).
    private var automapTouches: [UITouch] = []
    private var automapLastPoints: [CGPoint] = []
    private var automapHeldKeys: AutomapKeys = []
    private var automapIdleTimer: Timer?
    private let automapTranslator = AutomapGestureTranslator()

    // Weapon selector: the half-ring (the default; see
    // docs/superpowers/specs/2026-11-19-weapon-select-ring-design.md) or the
    // 3x3 grid (the predecessor's switcher;
    // docs/superpowers/specs/2026-11-17-weapon-select-grid-design.md), as
    // `weaponSelectorStyle` chose at install. Each style's model owns its
    // open/pick rules and its geometry follows the picture; this view only
    // routes touches and performs the model's effects. The hotspot view, the
    // sprites and the open-side effects are shared; the hotspot's shape and
    // the view's frame depend on the style (the grid's rectangle, or the
    // ring's disc and its bounding box).
    private let weaponSelectorStyle: WeaponSelectorStyle
    private var weaponModel = WeaponSelectModel()
    private var weaponGeometry = WeaponSelectGeometry(pictureRect: .zero)
    /// The grid's view; nil when the ring was installed.
    private let weaponView: WeaponSelectView?
    private var ringModel = WeaponRingModel()
    private var ringGeometry = WeaponRingGeometry(pictureRect: .zero)
    /// The ring's view; nil when the grid was installed.
    private let ringView: WeaponRingView?
    /// The invisible bottom-centre patch that opens the selector. It takes no
    /// touches itself (the overlay hit-tests it by frame, so a touch there
    /// reaches `touchesBegan` like any other); it exists so VoiceOver and
    /// UI tests can find the spot.
    private let weaponHotspot = UIView()
    /// Fetched lazily on open, once per session once any sprite decodes
    /// (an all-nil fetch is retried on the next open), then reused as-is so
    /// the view's per-cell comparison never sees a "new" sprite.
    private var weaponSprites: [DoomGraphics.Bitmap?]?
    /// What the overlay last applied for the model's `isOpen`, so opening and
    /// closing each run their side effects exactly once.
    private var weaponSelectorShown = false

    // Control hints (issue #392): the weapon zone above is invisible, so
    // after a few idle seconds the overlay names it, and in the Modern
    // scheme the stick and drag-turn sides with it. `ControlHintModel` owns
    // the idle rule and `ControlHintGeometry` the frames; this view feeds
    // the model touch-downs and the policy poll, and shows what it says.
    private var hintModel: ControlHintModel
    private let hintView = ControlHintView()
    #if DEBUG
    /// What the hints are showing, for a UI test to read: the corner-marker
    /// pattern again, because the hint itself is never an accessibility
    /// element. In the tree only while a hint is up.
    private let controlHintsMarker = UIView()
    #endif
    /// Carries `WoofIOS_DebugSetupState` for UI tests (issue #440): where
    /// each row of the engine's setup screen takes a press and what it
    /// draws. Its own element because it runs to a thousand characters, and
    /// the HUD strip is drawn over the game. Present only with the debug HUD.
    private let setupProbeMarker = UIView()
    #if DEBUG
    /// WoofIOS_DebugSurfaceState on its own element: SaveSurfaceNumberTests
    /// reads what a loaded save left on the level's floors and walls. Debug
    /// builds only: the HUD is the player's Show Debug Info toggle in Release,
    /// and this walks every sector and side twice a second for nobody.
    private let surfaceProbeMarker = UIView()
    #endif

    init(gamepad: TouchGamepad, scheme: TouchControlScheme,
         tuning: TouchTuning, debugHUDEnabled: Bool,
         layouts: TouchOverlayLayoutSet = .none,
         weaponSelectorStyle: WeaponSelectorStyle = .defaultStyle,
         controlHintsEnabled: Bool = ControlHintsSetting.defaultValue) {
        self.weaponSelectorStyle = weaponSelectorStyle
        hintModel = ControlHintModel(enabled: controlHintsEnabled, scheme: scheme)
        weaponView = weaponSelectorStyle == .grid ? WeaponSelectView() : nil
        ringView = weaponSelectorStyle == .ring ? WeaponRingView() : nil
        self.gamepad = gamepad
        self.scheme = scheme
        self.tuning = tuning
        self.debugHUDEnabled = debugHUDEnabled
        self.layouts = layouts
        self.keyboard = TouchKeyboard(injector: gamepad)
        // Created here and never added to `buttons`: they are not a
        // `TouchOverlayControl` (the layout editor must not offer them), and
        // they answer on the press, not the release, because a prompt needs
        // one keystroke and OverlayPressTiming's held release is for the pad.
        let answer = { (yes: Bool) -> (Bool) -> Void in
            { down in if down { gamepad.answerPrompt(yes: yes) } }
        }
        promptNoButton = OverlayButton(title: "No", size: TouchOverlayLayout.promptButtonBaseDiameter,
                                       onPress: answer(false))
        promptNoButton.accessibilityIdentifier = "promptNoButton"
        promptYesButton = OverlayButton(title: "Yes", size: TouchOverlayLayout.promptButtonBaseDiameter,
                                        onPress: answer(true))
        promptYesButton.accessibilityIdentifier = "promptYesButton"
        super.init(frame: .zero)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "touchOverlay"
        // First, so it is drawn under everything else on the overlay: a
        // button that shares a patch of screen with a hint stays readable.
        addSubview(hintView)
        for button in [promptNoButton, promptYesButton] {
            button.isHidden = true
            addSubview(button)
        }

        for layer in [stickBase, stickKnob, turnBase, turnKnob] {
            layer.fillColor = UIColor.white.withAlphaComponent(0.12).cgColor
            layer.strokeColor = UIColor.white.withAlphaComponent(0.35).cgColor
            layer.lineWidth = 2
            layer.isHidden = true
            stickLayers.addSublayer(layer)
        }
        layer.addSublayer(stickLayers)

        // --- Button wiring audit ---
        // Every control below is wired against Woof!'s *default* gamepad
        // binding, verified directly in Engine/woof/src/m_input.c (not
        // guessed -- two rounds of device testing (FIRE/USE, then MAP) each
        // found a control that had been guessed wrong and silently did
        // nothing). Check this table before wiring a new button:
        //
        //   Control       Wired to (TouchButton)   Woof default (m_input.c)
        //   -----------   ----------------------   --------------------------------
        //   FIRE          RIGHT_TRIGGER axis        input_fire: GAMEPAD_RIGHT_TRIGGER
        //                 (not a button at all --   (:656,658) -- synthesized from the
        //                 see setFireTrigger)        trigger axis, see TouchButton's
        //                                            doc comment in TouchGamepad.swift
        //   USE           .south                     input_use: GAMEPAD_SOUTH (:654-655).
        //                                             Previously wired to
        //                                             SDL_GAMEPAD_BUTTON_EAST (ordinal 1),
        //                                             which -- like BACK below -- has no
        //                                             default_inputs entry, so it silently
        //                                             did nothing. TouchButton no longer
        //                                             declares a case for that ordinal;
        //                                             nothing in the app drives it.
        //   weapon prev   .leftShoulder              input_prevweapon: GAMEPAD_LEFT_SHOULDER
        //                                             (:659-660)
        //   weapon next   .rightShoulder             input_nextweapon: GAMEPAD_RIGHT_SHOULDER
        //                                             (:661-662)
        //   MAP           .north                     input_map: GAMEPAD_NORTH (:689-690).
        //                                             Previously wired to .back
        //                                             (SDL_GAMEPAD_BUTTON_BACK), which has
        //                                             no entry anywhere in default_inputs --
        //                                             guessed, unbound, silently did nothing.
        //   MENU (≡)      .start                     input_menu_escape: GAMEPAD_START
        //                                             (:618-622) -- *not* input_escape
        //                                             (m_input.c:633, key-only, no gamepad
        //                                             binding). MN_Responder's !menuactive
        //                                             branch (mn_menu.c:3193-3204) treats a
        //                                             MENU_ESCAPE action (derived from
        //                                             input_menu_escape) as "open the menu"
        //                                             when none is active, "back/cancel"
        //                                             once one already is -- confirmed correct,
        //                                             not changed by either fix round.
        //
        // Second thing to check before wiring a new button: m_input.c's
        // *menu-navigation* input table (input_menu_up/down/escape/clear/
        // etc., m_input.c:560-630, `M_InputPredefined`/`M_UpdateConfirmCancel`)
        // reuses the same physical gamepad buttons as the gameplay table
        // above for a *different* purpose while a menu is on screen --
        // it's a separate binding set Woof switches to contextually, not
        // an override of the gameplay one. NORTH is exactly this case:
        // correct as MAP's gameplay default, but m_input.c:624-628 also
        // binds it to input_menu_clear, and SOUTH (USE) doubles as
        // gamepad_confirm (m_input.c:564,576) in that same table. Combined,
        // MAP+USE in the Load/Save menu arms and confirms a savegame
        // delete (mn_menu.c:3368-3378, :2806-2814) -- see
        // updateAutomapAvailability() below, which hides MAP whenever
        // WoofIOS_IsMenuActive() reports a menu on screen so the overlay
        // can't trigger this. A future button add must check *both*
        // tables, not just the gameplay one.
        addButton("FIRE", control: .fire) { [weak self] down in
            self?.gamepad.setFireTrigger(down: down)
        }
        addButton("USE", control: .use) { [weak self] down in
            self?.gamepad.setButton(.south, down: down)
        }
        addButton("◀", control: .weaponPrev) { [weak self] down in
            self?.gamepad.setButton(.leftShoulder, down: down)
        }
        addButton("▶", control: .weaponNext) { [weak self] down in
            self?.gamepad.setButton(.rightShoulder, down: down)
        }
        addButton("MAP", control: .automap) { [weak self] down in
            self?.gamepad.setButton(.north, down: down)
        }
        addButton("≡", control: .menu) { [weak self] down in
            self?.gamepad.setButton(.start, down: down)
        }
        assert(buttons.map(\.accessibilityIdentifier) == TouchOverlayControl.drawOrder.map(\.rawValue),
               "TouchOverlayControl.drawOrder must list the buttons in the order they are added")
        installWeaponSelector()
        installAdjustControls()

        // Always on -- independent of debugHUDEnabled below, which is
        // opt-in and off by default. This one is a correctness fix (see
        // the wiring audit above), not a debug aid.
        startMenuPolicyTimer()

        // Soft keyboard: four-finger tap summons the iOS keyboard over the
        // live game for cheat/text entry (see the design spec). The field is
        // an invisible funnel; Return commits a save-name (only in that
        // context) then dismisses.
        addSubview(keyboard.field)
        keyboard.onReturn = { [weak self] in
            guard let self else { return }
            if self.gamepad.currentTextInputContext() == .saveName {
                self.gamepad.injectMenuConfirm()
            }
            self.dismissKeyboard()
        }
        keyboard.onExternalDismiss = { [weak self] in
            // Keyboard went away on its own (system dismiss / focus steal);
            // resync overlay control-lock state. dismissKeyboard() is
            // idempotent, so a redundant call is harmless.
            self?.dismissKeyboard()
        }

        #if DEBUG
        // Small but non-zero frame in a corner: a zero-frame accessibility
        // element can be treated as off-screen and go missing from the
        // XCUITest tree. Non-interactive and effectively invisible.
        keyboardActiveMarker.frame = CGRect(x: 2, y: 2, width: 2, height: 2)
        keyboardActiveMarker.accessibilityIdentifier = "softKeyboardActive"
        keyboardActiveMarker.isAccessibilityElement = true
        keyboardActiveMarker.isUserInteractionEnabled = false
        keyboardActiveMarker.isHidden = true
        addSubview(keyboardActiveMarker)

        // Same corner-marker pattern, carrying one latching bit: "a
        // movement-stick track engaged at some point this session". It
        // latches instead of mirroring `stickTouch` live because a tap's
        // stick track is created and torn down in milliseconds -- far
        // faster than XCUITest can query the tree -- so a live mirror would
        // read "off" whether or not a track had engaged, and prove nothing.
        stickEngagedMarker.frame = CGRect(x: 6, y: 2, width: 2, height: 2)
        stickEngagedMarker.accessibilityIdentifier = "stickEngaged"
        stickEngagedMarker.isAccessibilityElement = true
        stickEngagedMarker.isUserInteractionEnabled = false
        stickEngagedMarker.isHidden = true
        addSubview(stickEngagedMarker)

        // The same latch for a drag-to-turn track (modern scheme). A press
        // that misses a right-hand button can only go wrong by starting one
        // of these, so a near-miss test reads this marker (issue #519).
        turnEngagedMarker.frame = CGRect(x: 22, y: 2, width: 2, height: 2)
        turnEngagedMarker.accessibilityIdentifier = "turnEngaged"
        turnEngagedMarker.isAccessibilityElement = true
        turnEngagedMarker.isUserInteractionEnabled = false
        turnEngagedMarker.isHidden = true
        addSubview(turnEngagedMarker)

        halfOpenMarker.frame = CGRect(x: 10, y: 2, width: 2, height: 2)
        halfOpenMarker.accessibilityIdentifier = "halfOpenSplit"
        halfOpenMarker.isAccessibilityElement = true
        halfOpenMarker.isUserInteractionEnabled = false
        halfOpenMarker.isHidden = true
        addSubview(halfOpenMarker)
        installHalfOpenTestSeam()
        controlHintsMarker.frame = CGRect(x: 14, y: 2, width: 2, height: 2)
        controlHintsMarker.accessibilityIdentifier = "controlHintsVisible"
        controlHintsMarker.isAccessibilityElement = true
        controlHintsMarker.isUserInteractionEnabled = false
        controlHintsMarker.isHidden = true
        addSubview(controlHintsMarker)
        #endif
        observeHinge()

        if debugHUDEnabled {
            let label = UILabel()
            label.accessibilityIdentifier = "sessionDebugHUD"
            label.font = Self.debugHUDFont
            label.textColor = UIColor.white.withAlphaComponent(0.6)
            label.backgroundColor = UIColor.black.withAlphaComponent(0.3)
            label.textAlignment = .left
            // Wrap rather than truncate: on a phone the strip is longer than
            // one line, and a Revyl device run reads its tail (the pad= ...
            // menu= segment) off a screenshot. An ellipsis there is the one
            // thing the strip must never show.
            label.numberOfLines = 0
            label.lineBreakMode = .byWordWrapping
            label.isUserInteractionEnabled = false // never intercepts touches
            addSubview(label)
            debugHUDLabel = label
            setupProbeMarker.frame = CGRect(x: 18, y: 2, width: 2, height: 2)
            setupProbeMarker.accessibilityIdentifier = "setupMenuProbe"
            setupProbeMarker.isAccessibilityElement = true
            setupProbeMarker.isUserInteractionEnabled = false
            addSubview(setupProbeMarker)
            #if DEBUG
            surfaceProbeMarker.frame = CGRect(x: 22, y: 2, width: 2, height: 2)
            surfaceProbeMarker.accessibilityIdentifier = "surfaceProbe"
            surfaceProbeMarker.isAccessibilityElement = true
            surfaceProbeMarker.isUserInteractionEnabled = false
            addSubview(surfaceProbeMarker)
            #endif
            startDebugHUDTimer()
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // Torn down here rather than `deinit`: Timer is non-Sendable, and
    // `deinit` runs in a nonisolated context that Swift 6 won't let touch
    // it. OverlayPresenter.end() already calls removeFromSuperview() on
    // this view the instant a session ends (on the main actor), so that's
    // the reliable, correctly-isolated place to invalidate both timers.
    override func removeFromSuperview() {
        mapStripLink?.invalidate()
        mapStripLink = nil
        WoofIOS_SetMapOutside(0, 0)
        automapIdleTimer?.invalidate()
        automapIdleTimer = nil
        debugHUDTimer?.invalidate()
        debugHUDTimer = nil
        menuPolicyTimer?.invalidate()
        menuPolicyTimer = nil
        #if DEBUG
        if let token = testHalfOpenToggleToken {
            notify_cancel(token)
            testHalfOpenToggleToken = nil
        }
        if let token = testAdjustToken {
            notify_cancel(token)
            testAdjustToken = nil
        }
        #endif
        if keyboard.isVisible { keyboard.dismiss() }
        super.removeFromSuperview()
    }

    // MARK: Half-open play layout (issue #373)

    /// Follows the hinge. The system delivers the current reading when the
    /// interaction joins a window, and again on every change.
    ///
    /// The API is iOS 27.1's. On anything older there is no hinge, the flag
    /// stays false and the overlay never splits.
    private func observeHinge() {
        guard #available(iOS 27.1, *) else { return }
        addInteraction(UIHingeInteraction { [weak self] _, update in
            guard let self else { return }
            hingePartiallyOpen = update.hinge?.status == .partiallyOpen
            followFold()
        })
    }

    /// The fold's band as the system reports it for this view, active or
    /// not. `HalfOpenSplit` decides what counts.
    private var foldDivisions: [FoldDivision] {
        #if DEBUG
        if testHalfOpen != nil {
            // A band the Duo's size across the middle of the window.
            return [FoldDivision(frame: CGRect(x: bounds.minX, y: bounds.midY - 20,
                                               width: bounds.width, height: 40),
                                 isActive: true)]
        }
        #endif
        guard #available(iOS 27.1, *) else { return [] }
        return reservedRegions(kind: .division, options: [.includeInactive])
            .map { FoldDivision(frame: $0.frame, isActive: $0.isActive) }
    }

    /// Picks up a change in the fold and relays the controls out for it.
    /// From the hinge's handler and from the menu-policy poll. The poll is
    /// not there for show: the band turns active about a third of a second
    /// after the hinge reads partly open, and nothing announces that.
    private func followFold() {
        if refreshHalfOpenSplit() { setNeedsLayout() }
    }

    /// Recomputes the split and, when it changed, tells the engine where the
    /// picture may go. Returns whether it changed. `layoutSubviews` calls it
    /// directly, since the band's frame follows the bounds; everything else
    /// goes through `followFold()`.
    @discardableResult
    private func refreshHalfOpenSplit() -> Bool {
        var partiallyOpen = hingePartiallyOpen
        #if DEBUG
        if let testHalfOpen { partiallyOpen = testHalfOpen }
        #endif
        let split = HalfOpenSplit(bounds: bounds, hingePartiallyOpen: partiallyOpen,
                                  divisions: foldDivisions)
        guard split != halfOpenSplit else { return false }
        halfOpenSplit = split
        releaseTracksOutsideControls()
        if let split {
            // The engine works in SDL-window points; the overlay is a
            // subview of that window, so `to: nil` is the same space.
            let area = convert(split.pictureArea, to: nil)
            WoofIOS_SetPictureArea(Float(area.minX), Float(area.minY),
                                   Float(area.width), Float(area.height))
        } else {
            WoofIOS_ClearPictureArea()
        }
        // The engine answers with the new rect at once; take it now so the
        // controls and the picture move in the same pass.
        updatePictureRect()
        return true
    }

    /// The device was folded under a finger that was already steering. A
    /// stick or a turn that began above where the controls now end would go
    /// on working from on top of the picture, so it is let go, as a
    /// cancelled touch is: movement stops and the finger has to come down
    /// again, below the fold. A track that began inside the new area stays.
    /// Unfolding lets go of nothing: the whole window is the area again.
    private func releaseTracksOutsideControls() {
        guard let area = halfOpenSplit?.controlsArea else { return }
        var released = 0
        if stickTouch != nil, !area.contains(stickModel.center) {
            releaseStick()
            released += 1
        }
        if turnTouch != nil, !area.contains(turnModel.center) {
            releaseTurn()
            released += 1
        }
        // A touch still waiting to become a menu tap or a stick was aimed at
        // a picture that has since moved. Either would now be a guess.
        if let pending = pendingMenuTouch, !area.contains(pending.start) {
            pendingMenuTouch = nil
        }
        #if DEBUG
        tracksReleasedByFold += released
        #endif
    }

    private func releaseStick() {
        stickTouch = nil
        gamepad.setMovement(x: 0, y: 0, scheme: scheme)
        stickBase.isHidden = true
        stickKnob.isHidden = true
    }

    private func releaseTurn() {
        turnTouch = nil
        turnBase.isHidden = true
        turnKnob.isHidden = true
    }

    #if DEBUG
    /// `WADDLE_TEST_HALF_OPEN=1` starts the session as if the device were
    /// standing half open with the fold across the middle of the window;
    /// `=0` starts it flat with the seam armed. Either way the Darwin
    /// notification below flips it, so a UI test can fold and unfold
    /// mid-session from its own process, as `releaseAutoquit()` does.
    /// `=stick` starts flat and folds under any movement stick begun flat.
    private func installHalfOpenTestSeam() {
        guard let value = ProcessInfo.processInfo.environment["WADDLE_TEST_HALF_OPEN"] else { return }
        testFoldsUnderSticks = value == "stick"
        testHalfOpen = value != "0" && value != "stick"
        var token: Int32 = 0
        let status = notify_register_dispatch(Self.testHalfOpenToggleNotification, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let current = self.testHalfOpen else { return }
                self.testHalfOpen = !current
                self.followFold()
            }
        }
        if status == 0 { testHalfOpenToggleToken = token }
    }

    static let testHalfOpenToggleNotification = "com.tylervick.waddle.test.half-open-toggle"

    /// "picture=x,y,w,h crease=top,bottom released=n" in window points, for
    /// `HalfOpenLayoutTests`.
    private func updateHalfOpenMarker() {
        guard let split = halfOpenSplit, let picture = enginePictureRect else {
            halfOpenMarker.isHidden = true
            return
        }
        halfOpenMarker.accessibilityValue = String(
            format: "picture=%.1f,%.1f,%.1f,%.1f crease=%.1f,%.1f released=%d",
            picture.minX, picture.minY, picture.width, picture.height,
            split.crease.minY, split.crease.maxY, tracksReleasedByFold)
        halfOpenMarker.isHidden = false
    }
    #endif

    // MARK: Menu-context automap suppression (always on, see wiring audit)

    /// MAP (NORTH) doubles as input_menu_clear in Woof's menu-navigation
    /// input table -- see the wiring audit's second table. Lightweight
    /// always-on poll (not gated on the debug HUD toggle) so the overlay
    /// never lets a menu-context tap on MAP through. Restores the button
    /// the instant WoofIOS_IsMenuActive() reports the menu closed.
    private func startMenuPolicyTimer() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.updatePictureRect()
            self?.followFold()
            self?.updateAutomapAvailability()
            self?.placeMapStrip()
            self?.placeAutomapButton()
            self?.updateKeyboardForContext()
            self?.dropAutomapGestureIfMapClosed()
            self?.updatePromptButtons()
            self?.dropMenuTouchesIfMenuClosed()
            self?.pollWeaponSelector()
            self?.pollControlHints()
            self?.pollAdjustControls()
        }
        RunLoop.main.add(timer, forMode: .common)
        menuPolicyTimer = timer
        updatePictureRect()
        updateAutomapAvailability()
    }

    /// The map can close under a finger (MAP tapped with the other hand, or
    /// the level ending); nothing must stay held for a map that is gone.
    private func dropAutomapGestureIfMapClosed() {
        if !automapTouches.isEmpty, !WoofIOS_IsAutomapActive() {
            automapTouches.removeAll()
            automapLastPoints.removeAll()
            holdAutomapKeys([])
        }
    }

    private func updateAutomapAvailability() {
        let hideForMenu = WoofIOS_IsMenuActive()
        // While the controls are adjusted over the paused game the editor's
        // canvas draws all six, MAP included, and none of these is there to
        // be pressed (issue #748).
        for button in buttons {
            let hidden = isAdjusting || (hideForMenu && button.accessibilityIdentifier == "automapButton")
            if button.isHidden != hidden { button.isHidden = hidden }
        }
    }

    // MARK: The map outside the picture (issue #765)

    private let mapStrip = MapStripView()
    private var mapStripLink: CADisplayLink?

    /// Where `MapStrip` puts the map for this layout, if anywhere. A hidden
    /// overlay (a controller is connected) has no strip, and the engine
    /// draws its minimap in the picture as it does without one.
    private var mapStripRect: CGRect? {
        guard !isHidden else { return nil }
        let layout = self.layout
        return MapStrip.rect(band: layout.mapStripBand,
                             controls: TouchOverlayControl.allCases.map { layout.frame(for: $0) })
    }

    /// Puts the strip where the layout has room for it and tells the engine
    /// its size, or that there is none. The engine then records its minimap
    /// for the strip instead of drawing it in the picture, from its next
    /// frame. Run on every poll and after every layout.
    ///
    /// The strip follows the player, so it is redrawn on the display's own
    /// tick, not on the poll's quarter second. The tick starts with the first
    /// map the engine hands over, so a session with Show Minimap off never
    /// has one, and then runs for as long as there is a place for the strip:
    /// when the full map closes, the strip is back with the engine's next
    /// frame and not up to a quarter second later.
    private func placeMapStrip() {
        if mapStrip.superview == nil {
            addSubview(mapStrip)
            sendSubviewToBack(mapStrip)
        }
        guard let rect = mapStripRect else {
            WoofIOS_SetMapOutside(0, 0)
            if mapStrip.frame != .zero { mapStrip.frame = .zero }
            if !mapStrip.isHidden { mapStrip.isHidden = true }
            mapStripLink?.invalidate()
            mapStripLink = nil
            return
        }
        if mapStrip.frame != rect { mapStrip.frame = rect }
        WoofIOS_SetMapOutside(Float(rect.width), Float(rect.height))
        if mapStripLink == nil, mapStrip.takeFrame() {
            let link = CADisplayLink(target: MapStripTick(self), selector: #selector(MapStripTick.tick(_:)))
            link.add(to: .main, forMode: .common)
            mapStripLink = link
        }
    }

    fileprivate func mapStripTick() {
        mapStrip.takeFrame()
    }

    // MARK: The corner minimap is the MAP button (issue #754)

    private var minimapStandIn = MinimapStandIn()

    /// Puts MAP where `MinimapStandIn` says: over the engine's minimap while
    /// one is drawn, a disc in the same place while the full map hides it,
    /// and where the layout has it otherwise. Run on every poll and after
    /// every layout, since the layout pass has just put MAP in its ordinary
    /// place. Also tells the engine how far in from the window's corner the
    /// minimap has to start; the engine keeps that between frames.
    private func placeAutomapButton() {
        guard let map = buttons.first(where: { $0.accessibilityIdentifier == "automapButton" }) else { return }
        let inset = safeAreaInsets
        let origin = convert(MinimapStandIn.origin(bounds: bounds, safeAreaLeft: inset.left,
                                                   safeAreaTop: inset.top), to: nil)
        WoofIOS_SetMinimapOrigin(Float(origin.x), Float(origin.y))

        var x: Float = 0, y: Float = 0, w: Float = 0, h: Float = 0
        var minimap: CGRect?
        if WoofIOS_GetMinimapRect(&x, &y, &w, &h) {
            minimap = convert(CGRect(x: CGFloat(x), y: CGFloat(y),
                                     width: CGFloat(w), height: CGFloat(h)), from: nil)
        }
        let layout = self.layout
        var frame = layout.frame(for: .automap)
        var alpha = layout.opacity(for: .automap)
        var drawsNothing = false
        switch minimapStandIn.placement(minimap: minimap, fullMapUp: WoofIOS_IsAutomapActive(),
                                        bounds: bounds) {
        case .ordinary:
            break
        case .overMinimap(let target):
            frame = target
            alpha = 1
            drawsNothing = true
        case .closeDisc(let center):
            frame.origin = CGPoint(x: center.x - frame.width / 2, y: center.y - frame.height / 2)
        }
        if map.frame != frame { map.frame = frame }
        if map.alpha != alpha { map.alpha = alpha }
        if map.drawsNothing != drawsNothing { map.drawsNothing = drawsNothing }
        // MAP is drawn above FIRE, USE and the weapon buttons. One of those
        // the player has put in the minimap's corner keeps its own touches.
        map.yieldsTo = drawsNothing
            ? buttons.filter { $0 !== map && !$0.isHidden }.map(\.frame)
            : []
    }

    /// The Yes/No pair appears with an engine prompt and leaves with it.
    /// The engine side also gates the answer itself, so a press that lands
    /// in the poll's 0.25 s window after the prompt closed is dropped there.
    private func updatePromptButtons() {
        let showing = gamepad.isMenuMessageShowing && !isAdjusting
        promptNoButton.isHidden = !showing
        promptYesButton.isHidden = !showing
    }

    /// A menu can close under a finger (the tapped item closed it, or the
    /// app was backgrounded). Forget the finger; the engine side posts the
    /// release for a press that was posted, so nothing stays held.
    private func dropMenuTouchesIfMenuClosed() {
        if !gamepad.isAttractMode { attractTapTouch = nil }
        guard !WoofIOS_IsMenuActive() else { return }
        if menuTouch != nil {
            menuTouch = nil
            gamepad.menuTap(down: false)
        }
        pendingMenuTouch = nil
    }

    // MARK: Soft keyboard (four-finger tap; see design spec)

    /// Four fingers (not three): normal play uses at most ~2-3 touches, so
    /// four is unambiguous, and it matches id's classic iOS DOOM gesture.
    ///
    /// Detected directly from touchesBegan/endTouches (below) rather than a
    /// UITapGestureRecognizer. Diagnosed by instrumentation (KVO on `state`,
    /// a UIGestureRecognizerDelegate, and a file-write inside the action) in
    /// the simulator: a UITapGestureRecognizer attached to this same view --
    /// even with completely default settings (single touch,
    /// cancelsTouchesInView left true) -- reliably reaches `.recognized`,
    /// yet its target-action is never invoked. SDL owns this UIWindow
    /// directly (no UIViewController-hosted scene backs it -- see the class
    /// doc comment), which is the most likely reason UIKit's gesture
    /// environment doesn't complete the normal recognize-then-send-actions
    /// step here, even though plain responder-chain touch delivery
    /// (touchesBegan/Moved/Ended, which OverlayButton and this class both
    /// rely on elsewhere) works reliably. Tracking touches directly
    /// sidesteps the broken step entirely.
    private func updateSummonTracking(began: Set<UITouch>) {
        summonTouches.formUnion(began)
        if summonArmed && summonTouches.count >= 4 {
            summonArmed = false
            handleSummonTap()
        }
    }

    private func handleSummonTap() {
        let ctx = gamepad.currentTextInputContext()
        if keyboard.isVisible {
            dismissKeyboard()
        } else if KeyboardGate.shouldPresentOnTap(context: ctx) {
            presentKeyboard()
        }
    }

    /// Auto-present for save-name entry / auto-dismiss on leaving a text
    /// context. Called from the same 0.25s poll as automap suppression.
    private func updateKeyboardForContext() {
        switch KeyboardGate.pollCommand(context: gamepad.currentTextInputContext(),
                                        isVisible: keyboard.isVisible) {
        case .present: presentKeyboard()
        case .dismiss: dismissKeyboard()
        case .none: break
        }
    }

    private func presentKeyboard() {
        // Only lock the gameplay controls if the keyboard actually came up;
        // a failed becomeFirstResponder would otherwise leave controls inert
        // with no keyboard on screen (review Minor #2).
        guard keyboard.present() else { return }
        // The keyboard is one of the things that closes the weapon selector.
        // Closed here, before the button lock below, because closing gives
        // the buttons back and the lock must have the last word.
        closeWeaponSelector()
        // Interaction guard: stop movement and make the gameplay controls
        // inert while typing, so touches near or under the keyboard cannot
        // steer or fire.
        gamepad.setMovement(x: 0, y: 0, scheme: scheme)
        stickTouch = nil
        turnTouch = nil
        stickBase.isHidden = true
        stickKnob.isHidden = true
        turnBase.isHidden = true
        turnKnob.isHidden = true
        keyboardActive = true
        for button in buttons where button.accessibilityIdentifier != "menuButton" {
            button.isUserInteractionEnabled = false
        }
        #if DEBUG
        keyboardActiveMarker.isHidden = false
        #endif
    }

    private func dismissKeyboard() {
        keyboard.dismiss()
        keyboardActive = false
        for button in buttons { button.isUserInteractionEnabled = true }
        #if DEBUG
        keyboardActiveMarker.isHidden = true
        #endif
    }

    // MARK: Debug HUD (opt-in, "Show Debug Info" toggle on the Play tab)

    /// Live telemetry refreshed on a main-runloop timer (not just once at
    /// install): commit/branch identify exactly which build is running on
    /// a test device, active scheme confirms which control mapping is live,
    /// and the touch-event count + trigger value are the same debug
    /// counters TouchControlsTests reads post-session, but updating in
    /// real time here -- e.g. this is what would have shown the FIRE
    /// autofire bug's stuck ~0.5 trigger value live, during the session,
    /// rather than only after the fact.
    private func startDebugHUDTimer() {
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.updateDebugHUD()
        }
        RunLoop.main.add(timer, forMode: .common)
        debugHUDTimer = timer
        updateDebugHUD()
    }

    private func updateDebugHUD() {
        let trigger = WoofIOS_DebugTriggerValue()
        // The second line is the engine's own state: first its window size
        // (WoofIOS_DebugWindowState; the landscape test in TouchControlsTests
        // reads it), then where the game is (WoofIOS_DebugGameState: level or
        // title, the -loadgame argument, leveltime; BackgroundSuspendTests
        // reads it), then what the engine
        // sees of this overlay's input (WoofIOS_DebugInputState): which
        // gamepad it has open and whether that is our virtual pad, button
        // events it has processed, and the menu cursor.
        // DebugHUDInputTelemetryTests parses that segment; a Revyl
        // device run reads it off a screenshot. Last, the touch-menu state
        // (WoofIOS_DebugMenuState: current menu, prompt flag, pointer
        // counters, item centres), which TouchMenuTests reads.
        debugHUDLabel?.text = String(
            format: "build %@ (%@) · %@ · events %d · trigger %.2f · turn %.2f · dz %.2f · move %.2f\n%@ · %@ · %@ · %@",
            BuildInfo.commit, BuildInfo.branch, scheme == .classic ? "classic" : "modern",
            WoofIOS_DebugTouchEventCount(), trigger,
            tuning.turnSpeed, tuning.stickDeadZone, tuning.moveSensitivity,
            String(cString: WoofIOS_DebugWindowState()),
            String(cString: WoofIOS_DebugGameState()),
            String(cString: WoofIOS_DebugInputState()),
            String(cString: WoofIOS_DebugMenuState()))
        setupProbeMarker.accessibilityLabel = String(cString: WoofIOS_DebugSetupState())
        #if DEBUG
        surfaceProbeMarker.accessibilityLabel = String(cString: WoofIOS_DebugSurfaceState())
        #endif
        // The line count can change with the text (a longer pad name, a
        // menu item), and the frame and the buttons below it follow it.
        if let debugHUDLabel, debugHUDLabel.frame.height != debugHUDStripHeight {
            setNeedsLayout()
        }
    }

    // MARK: Buttons

    private var buttons: [OverlayButton] = []

    private func addButton(_ title: String, control: TouchOverlayControl,
                           onPress: @escaping (Bool) -> Void) {
        // baseDiameter is the starting size only; layoutSubviews resizes it
        // per device via TouchOverlayLayout.
        let button = OverlayButton(title: title, size: control.baseDiameter, onPress: onPress)
        // A finger on a button is a touch on the overlay as far as the
        // control hints go; the button, not this view, gets its touches.
        button.onTouchDown = { [weak self] in self?.noteTouchDownForControlHints() }
        button.accessibilityIdentifier = control.rawValue
        buttons.append(button)
        addSubview(button)
    }

    static let debugHUDFont: UIFont = .monospacedSystemFont(ofSize: 11, weight: .regular)

    /// The least the strip claims along the top edge (only when the "Show
    /// Debug Info" toggle is on): four lines of the font, what the wrapped
    /// strip needed at phone width before the second line grew.
    static let debugHUDMinimumStripHeight: CGFloat = 60

    /// The height the strip needs for `text` at `width`: what the wrapped
    /// label measures, never less than the minimum. Measured, not fixed: a
    /// fixed frame clipped the strip's tail (`… ab= mv= menu=`) on an iPhone
    /// 17 Pro Max in portrait once the `gs=` segment joined the second line
    /// (issue #111), and the tail is the part a Revyl device run reads off
    /// a screenshot. `DebugHUDStripHeightTests` pins it.
    static func debugHUDStripHeight(for text: String, width: CGFloat) -> CGFloat {
        let label = UILabel()
        label.font = debugHUDFont
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.text = text
        let fitted = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return max(debugHUDMinimumStripHeight, ceil(fitted))
    }

    /// The strip's current height, from its current text and the width the
    /// safe area leaves it.
    private var debugHUDStripHeight: CGFloat {
        guard let debugHUDLabel else { return 0 }
        let inset = safeAreaInsets
        return Self.debugHUDStripHeight(for: debugHUDLabel.text ?? "",
                                        width: bounds.width - inset.left - inset.right)
    }

    /// Live geometry for the current bounds. Recomputed rather than cached:
    /// it is a handful of arithmetic ops, and iPadOS windowed multitasking
    /// resizes the window continuously during a drag, so a cached copy would
    /// be stale exactly when it matters.
    private var layout: TouchOverlayLayout {
        liveGeometry.layout(layouts[layoutShape])
    }

    /// What the layout is computed from, for the editor that runs over the
    /// paused game (issue #748): given this, its canvas draws each control
    /// where this view does.
    var liveGeometry: TouchLayoutLiveGeometry {
        TouchLayoutLiveGeometry(bounds: bounds, safeAreaInsets: safeAreaInsets,
                                hudReserve: debugHUDEnabled ? debugHUDStripHeight : 0,
                                pictureRect: pictureRect, split: halfOpenSplit)
    }

    /// Which of the player's three layouts this window draws (issue #677).
    /// Asked each time the layout is computed, so a session that is turned,
    /// or stood half open, changes layout without restarting. From the
    /// bounds alone, as the editor's canvas takes it, so the two agree.
    var layoutShape: TouchLayoutShape {
        TouchLayoutShape(bounds: bounds, split: halfOpenSplit)
    }

    /// The engine's picture rect or, until it answers, the same prediction
    /// the layout editor uses. Shared by the controls and the weapon grid so the
    /// two never disagree about where the picture is.
    private var pictureRect: CGRect {
        enginePictureRect
            ?? TouchOverlayLayout.predictedPictureRect(in: halfOpenSplit?.pictureArea ?? bounds)
    }

    /// Where the engine says it is drawing the game, in this view's
    /// coordinates; `nil` until it has a window and renderer. The layout
    /// finds Doom's status bar inside it (issue #351). Until the engine
    /// answers, the layout uses the same prediction the layout editor does,
    /// so the cluster does not jump a quarter of a second into a session.
    private var enginePictureRect: CGRect?

    /// The picture moves when the window does (rotation, an iPhone Duo
    /// folding, an iPadOS window drag) and nothing notifies the overlay, so
    /// this rides the menu-policy poll. A change relays the controls out.
    private func updatePictureRect() {
        var x: Float = 0, y: Float = 0, w: Float = 0, h: Float = 0
        var reported: CGRect?
        if WoofIOS_GetPictureRect(&x, &y, &w, &h) {
            // The engine reports SDL-window points; the overlay is a subview
            // of that window, so `from: nil` is the same space.
            reported = convert(CGRect(x: CGFloat(x), y: CGFloat(y),
                                      width: CGFloat(w), height: CGFloat(h)), from: nil)
        }
        if !Self.sameRect(reported, enginePictureRect) {
            enginePictureRect = reported
            setNeedsLayout()
        }
        #if DEBUG
        updateHalfOpenMarker()
        #endif
    }

    /// Equal to within half a point: the engine's rect comes through a
    /// float division, and a sub-pixel wobble must not relayout every poll.
    private static func sameRect(_ a: CGRect?, _ b: CGRect?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?):
            return abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5
                && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
        default: return false
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // First: the fold's band is in this view's coordinates, so new
        // bounds (a rotation) can make or unmake the split.
        refreshHalfOpenSplit()
        let inset = safeAreaInsets
        let b = bounds
        // A stick is drawn round the finger, so one that starts just below
        // the fold would reach up over the band and onto the picture. Cut it
        // off there. The axes are untouched: the stick still reads from
        // where the finger came down, as it does at the window's edge.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stickLayers.frame = b
        if let area = halfOpenSplit?.controlsArea {
            let mask = stickLayers.mask ?? CALayer()
            mask.backgroundColor = UIColor.black.cgColor
            mask.frame = area
            stickLayers.mask = mask
        } else {
            stickLayers.mask = nil
        }
        CATransaction.commit()
        if let debugHUDLabel {
            debugHUDLabel.frame = CGRect(x: b.minX + inset.left, y: b.minY + inset.top,
                                         width: b.width - inset.left - inset.right,
                                         height: debugHUDStripHeight)
        }
        // Position *and* size come from TouchOverlayLayout -- see its doc
        // comment for the arrangement and why the offsets scale. Buttons the
        // layout does not know about are left alone rather than stacked at
        // the origin.
        let layout = self.layout
        for button in buttons {
            guard let id = button.accessibilityIdentifier,
                  let control = TouchOverlayControl(rawValue: id) else { continue }
            button.pixelSize = layout.pixelSize
            button.iconDiameter = layout.iconDiameter(for: control)
            button.frame = layout.frame(for: control)
            button.alpha = layout.opacity(for: control)
        }
        placeMapStrip()
        placeAutomapButton()
        let prompt = layout.promptButtonFrames()
        for button in [promptNoButton, promptYesButton] { button.pixelSize = layout.pixelSize }
        promptNoButton.frame = prompt.no
        promptYesButton.frame = prompt.yes
        layoutWeaponSelector()
        placeAdjustControls()
        if isAdjusting { onAdjustingGeometry?(liveGeometry) }
    }

    /// Live routing decision for the current geometry. Recomputed per
    /// touch-begin for the same reason `layout` is: button frames follow the
    /// bounds, and iPadOS windowed multitasking resizes those continuously.
    /// The margin and the column split live on `TouchTrackRouter`, where they
    /// are covered by `WaddleTests`.
    private var trackRouter: TouchTrackRouter {
        TouchTrackRouter(
            overlayWidth: bounds.width,
            scheme: scheme,
            buttons: buttons.map {
                TouchOverlayButtonState(frame: $0.frame, isHidden: $0.isHidden)
            },
            controlsArea: halfOpenSplit?.controlsArea)
    }

    // MARK: Touches (stick + turn; buttons handle their own)

    /// A button drawn over something the engine's menu draws and takes a
    /// press on gives the touch up to it: the touch comes to this view
    /// instead, and `touchesBegan` makes it the menu's pointer. That is a
    /// slot of the Load or Save list (issue #430) or a tab or row of a setup
    /// screen (issue #440). Without this, on a closed iPhone Duo in
    /// landscape, a touch on the right of the two lowest save slots pressed
    /// USE (which closed the list), a touch on a slider under USE began
    /// changing whichever row the cursor was on, and a touch on a setting
    /// under a weapon button turned the tab.
    /// `MenuTouchRouter.buttonYieldsToDrawnItem` says which buttons stand
    /// down; ≡ never does.
    ///
    /// The same route keeps the buttons from pressing while a key-binding
    /// row is waiting for its input (issue #462): the engine would bind the
    /// button to the row. Asked here, at the touch, and not from the 0.25 s
    /// poll, because the press that must not happen can come sooner than
    /// that after the tap that started the wait.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        // Adjust Controls is drawn over everything, and ≡ is the way out of
        // the menu: where the player has put ≡ under the capsule, a touch on
        // ≡'s circle is still ≡'s.
        if hit === adjustButton,
           let menu = buttons.first(where: { $0.accessibilityIdentifier == TouchOverlayControl.menu.rawValue }),
           !menu.isHidden, menu.point(inside: convert(point, to: menu), with: event) {
            return menu
        }
        guard let button = hit as? OverlayButton,
              let id = button.accessibilityIdentifier,
              let control = TouchOverlayControl(rawValue: id),
              menuRouter.buttonYieldsToDrawnItem(control, onDrawnItem: gamepad.isDrawnMenuItem(at: point))
                || menuRouter.buttonStandsDownWhileBinding(control, bindingPending: gamepad.isBindingPending)
        else { return hit }
        return self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Snapshot BEFORE updateSummonTracking: a four-finger dismiss tap
        // flips keyboardActive false mid-call (updateSummonTracking ->
        // handleSummonTap -> dismissKeyboard), and without this snapshot the
        // guard below would then see false and let those same four dismiss
        // touches fall through into stick/turn assignment, steering the
        // player. The tracking call must still run first so a tap can dismiss
        // while the keyboard is active, not only summon it.
        // Nothing reaches the game while the controls are adjusted (issue
        // #748). The editor's window is over this one and takes every touch;
        // this is for one that finds its way here all the same.
        if isAdjusting { return }
        let wasKeyboardActive = keyboardActive
        noteTouchDownForControlHints()
        updateSummonTracking(began: touches)
        if wasKeyboardActive || keyboardActive { return }
        // Built once for the whole batch: the button frames it reads cannot
        // change mid-loop, and which tracks are already owned is passed per
        // touch instead.
        let router = trackRouter
        let automapUp = WoofIOS_IsAutomapActive()
        let menuUp = WoofIOS_IsMenuActive()
        let attract = gamepad.isAttractMode
        let weaponSelectorOpenAtBatchStart = weaponSelectorOpen
        for touch in touches {
            let point = touch.location(in: self)
            // Before menu routing: the hotspot wins over stick, turn and menu
            // for a touch that begins in it, and an open selector takes every
            // touch. Checked per touch, since one in this batch may open it.
            if weaponSelectorTookBegan(touch, at: point, openAtBatchStart: weaponSelectorOpenAtBatchStart) {
                continue
            }
            let route = router.route(point, stickTracking: stickTouch != nil,
                                     turnTracking: turnTouch != nil)
            let nearButton = router.isNearButton(point)
            switch menuRouter.began(menuActive: menuUp, trackRoute: route,
                                    nearButton: nearButton,
                                    onDrawnItem: menuUp && gamepad.isDrawnMenuItem(at: point),
                                    bindingPending: menuUp && gamepad.isBindingPending,
                                    pointerOwned: menuTouch != nil) {
            case .pointer:
                // Position first, then the press: the engine checks a press
                // against the item the latest position highlighted.
                menuTouch = touch
                gamepad.menuPointer(at: point)
                gamepad.menuTap(down: true)
                continue
            case .pending:
                pendingMenuTouch = (touch, point)
                continue
            case .ignore:
                continue
            case .passThrough:
                break
            }
            if menuRouter.isAttractTapCandidate(menuActive: menuUp, attractMode: attract,
                                                nearButton: nearButton) {
                attractTapTouch = (touch, point)
            }
            if automapUp {
                // Buttons keep their near-miss cushion; everything else is
                // the map's. Up to two fingers: a third is ignored.
                if router.isNearButton(point) || automapTouches.count >= 2 { continue }
                automapTouches.append(touch)
                automapLastPoints.append(point)
                continue
            }
            switch route {
            case .stick:
                beginStick(touch, at: point)
            case .turn:
                turnTouch = touch
                lastTurnX = point.x
                turnModel = TouchStickModel(center: point, radius: layout.stickRadius)
                drawTurnStick(at: point)
                #if DEBUG
                turnEngagedMarker.isHidden = false
                #endif
            case .ignore:
                // A near-miss on a button, or a region already owned by
                // another finger. Doing nothing is what a miss should do.
                break
            }
        }
    }

    /// Start the movement stick under `touch` at `point`: on touch-down in
    /// the stick column, or when a pending menu touch travels far enough.
    private func beginStick(_ touch: UITouch, at point: CGPoint) {
        stickTouch = touch
        stickModel = TouchStickModel(center: point, radius: layout.stickRadius,
                                     deadZone: CGFloat(tuning.stickDeadZone))
        drawStick(at: point)
        #if DEBUG
        stickEngagedMarker.isHidden = false
        if testFoldsUnderSticks, testHalfOpen == false {
            // On the next turn of the run loop, which is how the hinge's own
            // callback arrives: between two touch events, never inside one.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.testHalfOpen = true
                    self?.followFold()
                }
            }
        }
        #endif
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if keyboardActive || isAdjusting { return }
        // A stick that was already held when a key-binding row began to
        // wait: moving it now would be bound to the row as a pad direction
        // (issue #462). It stays where it is until the finger lifts.
        if gamepad.isBindingPending { return }
        if weaponSelectorOpen {
            // Opening released every track, and no new one starts while the
            // selector is up, so there is nothing below for these touches to move.
            // The ring redraws only when the highlight changes; moves cannot
            // open or close it.
            let highlightBefore = ringModel.highlightedSlot
            for touch in touches {
                let point = touch.location(in: self)
                switch weaponSelectorStyle {
                case .grid: weaponModel.touchMoved(AnyHashable(touch), cell: weaponGeometry.cell(at: point))
                case .ring: ringModel.touchMoved(AnyHashable(touch), at: ringGeometry.locate(point))
                }
            }
            if weaponSelectorStyle == .grid || ringModel.highlightedSlot != highlightBefore {
                syncWeaponSelector()
            }
            return
        }
        if !automapTouches.isEmpty, touches.contains(where: { automapTouches.contains($0) }) {
            moveAutomap()
            return
        }
        for touch in touches {
            let point = touch.location(in: self)
            if touch == menuTouch {
                gamepad.menuPointer(at: point)
            } else if let pending = pendingMenuTouch, touch == pending.touch {
                if menuRouter.pendingBecameStick(from: pending.start, to: point) {
                    pendingMenuTouch = nil
                    beginStick(touch, at: pending.start)
                    let axes = stickModel.axes(for: point)
                    gamepad.setMovement(x: axes.x, y: axes.y, scheme: scheme)
                    moveKnob(stickKnob, to: stickModel.knobPosition(for: point))
                }
            } else if touch == stickTouch {
                let axes = stickModel.axes(for: point)
                gamepad.setMovement(x: axes.x, y: axes.y, scheme: scheme)
                moveKnob(stickKnob, to: stickModel.knobPosition(for: point))
            } else if touch == turnTouch {
                gamepad.turn(byPoints: point.x - lastTurnX)
                lastTurnX = point.x
                moveKnob(turnKnob, to: turnModel.knobPosition(for: point))
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        endTouches(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        endTouches(touches, cancelled: true)
    }

    /// `cancelled` matters only to the weapon selector: a cancelled touch must
    /// never pick. Every other track ends the same way either way.
    private func endTouches(_ touches: Set<UITouch>, cancelled: Bool) {
        summonTouches.subtract(touches)
        if summonTouches.isEmpty { summonArmed = true }
        // Not a `return`: the tracks below were all let go at open, so these
        // touches fall through them harmlessly, exactly as before.
        if weaponSelectorOpen { endWeaponSelectorTouches(touches, cancelled: cancelled) }
        if !automapTouches.isEmpty {
            for touch in touches {
                if let i = automapTouches.firstIndex(of: touch) {
                    automapTouches.remove(at: i)
                    automapLastPoints.remove(at: i)
                }
            }
            if automapTouches.count < 2 { holdAutomapKeys([]) } // a lifted finger ends the gesture
        }
        for touch in touches {
            if let candidate = attractTapTouch, touch == candidate.touch {
                // Not an `else`: the same finger may also be the stick or
                // the turn, and those release below as usual.
                attractTapTouch = nil
                if menuRouter.ended(pendingFrom: candidate.start, at: touch.location(in: self)) == .tap,
                   gamepad.isAttractMode {
                    gamepad.openMenu()
                }
            }
            if touch == menuTouch {
                menuTouch = nil
                gamepad.menuTap(down: false)
            } else if let pending = pendingMenuTouch, touch == pending.touch {
                pendingMenuTouch = nil
                let point = touch.location(in: self)
                if menuRouter.ended(pendingFrom: pending.start, at: point) == .tap {
                    gamepad.menuPointer(at: point)
                    gamepad.menuTap(down: true)
                    gamepad.menuTap(down: false)
                }
            } else if touch == stickTouch {
                releaseStick()
            } else if touch == turnTouch {
                releaseTurn()
            }
        }
    }

    // MARK: Weapon selector (ring or grid)

    /// Called once from `init`, after the buttons, so the selector draws
    /// above them and above the stick layers. Neither the selector's view nor
    /// the hotspot takes touches: both fall through to this view, which
    /// hit-tests them against the style's geometry (the grid's cells and the
    /// ring's wedges are drawing only). The hotspot is not a
    /// `TouchOverlayControl`, so the layout editor and every
    /// `allCases`-driven behaviour never see it.
    private func installWeaponSelector() {
        if let weaponView {
            weaponView.isHidden = true
            addSubview(weaponView)
        }
        if let ringView {
            // Hidden before it joins the tree: its wedges are accessibility
            // elements only while it is shown.
            ringView.isHidden = true
            addSubview(ringView)
        }
        weaponHotspot.backgroundColor = .clear
        weaponHotspot.isUserInteractionEnabled = false
        weaponHotspot.accessibilityIdentifier = "weaponSelectHotspot"
        weaponHotspot.accessibilityLabel = "Weapons"
        weaponHotspot.accessibilityTraits = .button
        addSubview(weaponHotspot)
        updateWeaponHotspotExposure()
        for name in [UIAccessibility.voiceOverStatusDidChangeNotification,
                     UIAccessibility.switchControlStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateWeaponHotspotExposure),
                                                   name: name, object: nil)
        }
    }

    /// The hotspot is an accessibility element only while VoiceOver or
    /// Switch Control is running. The accessibility hit test ignores
    /// `isUserInteractionEnabled`, so as an element it is what a hit test at
    /// any point inside it returns, and XCUITest's app-level multi-touch tap
    /// treats that as occlusion: its four points run down the screen's
    /// centre line, one lands in the hotspot, the occluder resolves to the
    /// full-screen `touchOverlay`, and the gesture fails with "unable to
    /// compute coordinates" (SoftKeyboardTests). As a plain view it is still
    /// in the UI-test tree by its identifier, like the overlay itself, and
    /// the hit test passes over it. See
    /// docs/learnings/accessibility-element-blocks-app-multi-touch-tap.md.
    @objc private func updateWeaponHotspotExposure() {
        weaponHotspot.isAccessibilityElement = UIAccessibility.isVoiceOverRunning
            || UIAccessibility.isSwitchControlRunning
    }

    /// From `layoutSubviews`: the selector follows the picture, through
    /// rotation, letterboxing and the half-open fold, via the same rect the
    /// controls use. The hotspot view takes the installed style's frame: the
    /// grid's rectangle, or the bounding box of the ring's disc.
    private func layoutWeaponSelector() {
        weaponGeometry = WeaponSelectGeometry(pictureRect: pictureRect)
        ringGeometry = WeaponRingGeometry(pictureRect: pictureRect)
        switch weaponSelectorStyle {
        case .grid: weaponHotspot.frame = weaponGeometry.hotspot
        case .ring: weaponHotspot.frame = ringGeometry.hotspot
        }
        weaponView?.frame = bounds
        ringView?.frame = bounds
        hintView.frame = bounds
        hintView.update(geometry: ControlHintGeometry(
            style: weaponSelectorStyle, pictureRect: pictureRect, bounds: bounds,
            controlsArea: halfOpenSplit?.controlsArea, stickRadius: layout.stickRadius))
        if weaponSelectorOpen { updateWeaponSelectorView() }
    }

    private var weaponSelectorOpen: Bool {
        switch weaponSelectorStyle {
        case .grid: return weaponModel.isOpen
        case .ring: return ringModel.isOpen
        }
    }

    /// The engine's nine slots when the selector may be open, nil when it
    /// may not: a menu or prompt is up, the automap is, it is the title or a
    /// demo, the soft keyboard is up, or the engine itself says no (no level,
    /// dead, demo playback). The cheap overlay-side checks go first.
    private func weaponGridSlots() -> [WeaponSlotState]? {
        guard !keyboardActive, !gamepad.isAttractMode, !WoofIOS_IsMenuActive(),
              !gamepad.isMenuMessageShowing, !WoofIOS_IsAutomapActive() else { return nil }
        return gamepad.weaponSlots()
    }

    /// The selector's share of `touchesBegan`; true when it consumed the touch.
    private func weaponSelectorTookBegan(_ touch: UITouch, at point: CGPoint,
                                         openAtBatchStart: Bool) -> Bool {
        switch weaponSelectorStyle {
        case .grid: return weaponGridTookBegan(touch, at: point, openAtBatchStart: openAtBatchStart)
        case .ring: return weaponRingTookBegan(touch, at: point, openAtBatchStart: openAtBatchStart)
        }
    }

    /// The grid's share of `touchesBegan`; true when it consumed the touch.
    /// While closed, a touch in the hotspot goes to the model when the grid
    /// can open; otherwise the hotspot is inert and the touch is routed
    /// exactly as it would be without it. While open, every touch is the
    /// grid's, wherever it lands, and cells are tested before the hotspot:
    /// the bottom of the middle column's last cell overlaps the hotspot, and
    /// a touch there is a pick of that cell. Only a touch in the hotspot and
    /// in no cell is a re-tap, which closes the grid.
    ///
    /// A finger landing in the same `touchesBegan` call as the touch that
    /// opened (or re-tap closed) the grid is consumed and nothing more: it
    /// can neither pick, close, nor steer, whatever order the set iterates
    /// in. Iterated after the opening touch, it is caught by the
    /// `openAtBatchStart` check below. Iterated before, it was routed as
    /// usual and then let go by the opening's `releaseHeldInputs`.
    private func weaponGridTookBegan(_ touch: UITouch, at point: CGPoint,
                                     openAtBatchStart: Bool) -> Bool {
        if weaponModel.isOpen != openAtBatchStart { return true }
        let cell = weaponGeometry.cell(at: point)
        if weaponModel.isOpen, let cell {
            weaponModel.touchBegan(AnyHashable(touch), cell: cell)
            syncWeaponSelector()
            return true
        }
        if weaponGeometry.hotspot.contains(point) {
            let slots = weaponModel.isOpen ? nil : weaponGridSlots()
            guard weaponModel.isOpen || slots != nil else { return false }
            if let slots { weaponModel.slots = slots }
            performWeaponGrid(weaponModel.hotspotTouchBegan(canOpen: slots != nil))
            syncWeaponSelector()
            return true
        }
        guard weaponModel.isOpen else { return false }
        weaponModel.touchBegan(AnyHashable(touch), cell: cell)
        syncWeaponSelector()
        return true
    }

    /// The ring's share of `touchesBegan`; true when it consumed the touch.
    /// The routing rules, the batch rule included, are `WeaponRingModel`'s:
    /// this asks the engine whether the ring may open only for a touch that
    /// could open it (closed, in the hotspot, not in a batch that already
    /// opened or closed it), and otherwise passes `canOpen: false`, which the
    /// model reads only in that case. A touch the model does not take is
    /// routed exactly as it would be without the hotspot. As with the grid,
    /// a same-batch finger iterated before the opening touch was routed as
    /// usual and is then let go by the opening's `releaseHeldInputs`.
    private func weaponRingTookBegan(_ touch: UITouch, at point: CGPoint,
                                     openAtBatchStart: Bool) -> Bool {
        let located = ringGeometry.locate(point)
        var canOpen = false
        if !ringModel.isOpen, !openAtBatchStart, located.inHotspot, let slots = weaponGridSlots() {
            ringModel.slots = slots
            ringModel.selectedWeapon = gamepad.selectedWeapon()
            canOpen = true
        }
        guard let effects = ringModel.touchBegan(AnyHashable(touch), at: located, canOpen: canOpen,
                                                 openAtBatchStart: openAtBatchStart) else { return false }
        performWeaponRing(effects)
        syncWeaponSelector()
        return true
    }

    /// Lifts may pick; cancellations never do. A ring lift resolves its
    /// shared slot against the engine's state as it is now, not as the last
    /// 0.25 s poll saw it (the weapon may have changed since), and a "may
    /// not be open" answer here is the forced close the poll would have made.
    private func endWeaponSelectorTouches(_ touches: Set<UITouch>, cancelled: Bool) {
        if weaponSelectorStyle == .ring, !cancelled, ringModel.isOpen { refreshRingFromEngine() }
        for touch in touches {
            let id = AnyHashable(touch)
            let point = touch.location(in: self)
            switch (weaponSelectorStyle, cancelled) {
            case (.grid, true): weaponModel.touchCancelled(id)
            case (.grid, false): performWeaponGrid(weaponModel.touchEnded(id, cell: weaponGeometry.cell(at: point)))
            case (.ring, true): ringModel.touchCancelled(id)
            case (.ring, false): performWeaponRing(ringModel.touchEnded(id, at: ringGeometry.locate(point)))
            }
        }
        syncWeaponSelector()
    }

    private func performWeaponGrid(_ effects: [WeaponSelectModel.Effect]) {
        for effect in effects {
            switch effect {
            case .releaseHeldInputs: releaseHeldInputs()
            case .select(let index): gamepad.selectWeapon(index)
            case .selectBest: gamepad.selectBestWeapon()
            }
        }
    }

    /// The ring has no select-best: its hotspot re-tap only closes.
    private func performWeaponRing(_ effects: [WeaponRingModel.Effect]) {
        for effect in effects {
            switch effect {
            case .releaseHeldInputs: releaseHeldInputs()
            case .select(let weapon): gamepad.selectWeapon(weapon)
            }
        }
    }

    /// Opening the selector, or the editor over the paused game (issue
    /// #748), lets go of everything a finger was holding, each with its
    /// paired up or zero write (see
    /// docs/learnings/soft-keyboard-keydown-keyup-pairing.md), so nothing
    /// stays latched under the selector. Every track is forgotten as well as
    /// released, so when those fingers later move or lift they match no
    /// track and fall through `touchesMoved` / `endTouches` doing nothing:
    /// the stick and the turn as a cancelled touch is; the automap and menu
    /// fingers as their "closed under a finger" paths do; and the attract-tap
    /// candidate, whose lift would otherwise still open the menu. The
    /// four-finger summon count is not gameplay input and is left alone.
    private func releaseHeldInputs() {
        releaseStick()
        releaseTurn()
        gamepad.setFireTrigger(down: false)
        if !automapTouches.isEmpty {
            automapTouches.removeAll()
            automapLastPoints.removeAll()
        }
        holdAutomapKeys([])
        if menuTouch != nil {
            menuTouch = nil
            gamepad.menuTap(down: false)
        }
        pendingMenuTouch = nil
        attractTapTouch = nil
        for button in buttons { button.forceRelease() }
    }

    /// From the policy timer. While open: refresh the slots (ammo runs out,
    /// a weapon is picked up; for the ring, also which weapon is up) and
    /// close if the selector may no longer be open (a menu, the automap,
    /// death, the level ending). While closed there is nothing for the model
    /// to do, so the engine is not asked.
    private func pollWeaponSelector() {
        guard weaponSelectorOpen else { return }
        let slots = weaponGridSlots()
        switch weaponSelectorStyle {
        case .grid:
            if let slots { weaponModel.slots = slots }
            weaponModel.availabilityChanged(canOpen: slots != nil)
        case .ring:
            refreshRingFromEngine()
        }
        syncWeaponSelector()
    }

    /// The ring's slots and selected weapon, read now; nil from the engine
    /// (or the overlay's own "may open" checks) closes it without a pick.
    /// Opening reads both itself, in `weaponRingTookBegan`.
    private func refreshRingFromEngine() {
        let slots = weaponGridSlots()
        if let slots {
            ringModel.slots = slots
            ringModel.selectedWeapon = gamepad.selectedWeapon()
        }
        ringModel.availabilityChanged(canOpen: slots != nil)
    }

    /// Closes without picking anything, as a forced close does.
    private func closeWeaponSelector() {
        guard weaponSelectorOpen else { return }
        switch weaponSelectorStyle {
        case .grid: weaponModel.availabilityChanged(canOpen: false)
        case .ring: ringModel.availabilityChanged(canOpen: false)
        }
        syncWeaponSelector()
    }

    /// Brings the view and the buttons in line with the model. Opening hides
    /// nothing but takes the buttons' touches away, so a cell or wedge drawn
    /// over a button gets the touch and no button can be pressed under the
    /// selector; closing gives them back, minus what the soft keyboard's
    /// lock holds.
    private func syncWeaponSelector() {
        let open = weaponSelectorOpen
        if open != weaponSelectorShown {
            weaponSelectorShown = open
            // Fetched on open until at least one sprite decodes (a fetch
            // before the engine is ready can come back empty), then kept.
            if open, !(weaponSprites?.contains { $0 != nil } ?? false) {
                weaponSprites = gamepad.weaponSprites()
            }
            for button in buttons {
                button.isUserInteractionEnabled = !open
                    && (!keyboardActive || button.accessibilityIdentifier == "menuButton")
            }
            weaponView?.isHidden = !open
            ringView?.isHidden = !open
            // Says what activating it does: open the selector, or close it
            // (the grid also switches to the best weapon). The identifier
            // never changes.
            switch weaponSelectorStyle {
            case .grid: weaponHotspot.accessibilityLabel = open ? "Close weapons, switch to best weapon" : "Weapons"
            case .ring: weaponHotspot.accessibilityLabel = open ? "Close weapons" : "Weapons"
            }
        }
        if open { updateWeaponSelectorView() }
    }

    private func updateWeaponSelectorView() {
        weaponView?.update(geometry: weaponGeometry, model: weaponModel, sprites: weaponSprites ?? [])
        ringView?.update(geometry: ringGeometry, model: ringModel, sprites: weaponSprites ?? [])
    }

    // MARK: Control hints (issue #392)

    /// Any finger coming down, here or on a button: the hints go at once.
    private func noteTouchDownForControlHints() {
        hintModel.touchDown()
        showControlHints()
    }

    /// From the policy timer. The hints may show while the selector could
    /// open and is not open already, which is the hotspot's own condition,
    /// and while no finger is down: `summonTouches` is every touch this view
    /// is tracking, and a button knows whether a finger is on it (which is
    /// not whether it is pressed: opening the selector releases a held FIRE
    /// while the finger stays where it was). With the setting off the engine
    /// is not asked.
    private func pollControlHints() {
        let canOpen = hintModel.enabled && !isAdjusting && !weaponSelectorOpen && weaponGridSlots() != nil
        let touching = !summonTouches.isEmpty || buttons.contains { $0.isTouched }
        hintModel.tick(at: ProcessInfo.processInfo.systemUptime, canOpen: canOpen, touching: touching)
        showControlHints()
    }

    private func showControlHints() {
        let hints = hintModel.hints
        hintView.show(hints)
        #if DEBUG
        controlHintsMarker.accessibilityValue = hints.moveAndAim ? "weapons move aim" : "weapons"
        controlHintsMarker.isHidden = !hints.weapons
        #endif
    }

    // MARK: Adjusting the controls over the paused game (issue #748)

    private let adjustButton = AdjustControlsButton()
    /// The player tapped Adjust Controls, and it may still be offered.
    var onAdjustControls: (() -> Void)?
    /// While adjusting: the geometry after a layout pass or a poll, changed
    /// or not.
    var onAdjustingGeometry: ((TouchLayoutLiveGeometry) -> Void)?
    /// While adjusting: Doom's menu is no longer open in the player's level,
    /// so nothing holds the game still under the editor and it must go.
    var onAdjustingEnded: (() -> Void)?
    /// The editor is up over this view: the six buttons are its to draw,
    /// and no touch here reaches the game.
    private(set) var isAdjusting = false
    #if DEBUG
    /// In the tree only while adjusting, for a UI test: whether the engine
    /// is drawing its menu, and how many tracks (a stick, a turn) entering
    /// let go of: "menu=undrawn released=1".
    private let adjustingMarker = UIView()
    private var tracksReleasedByAdjusting = 0
    private var testAdjustToken: Int32?
    /// Posted by a UI test to tap Adjust Controls from its own process,
    /// which is the only way it can while its one finger holds the stick.
    static let testAdjustNotification = "com.tylervick.waddle.test.adjust-controls"
    #endif

    /// Called once from `init`, last, so the capsule is drawn over the
    /// buttons and the selector.
    private func installAdjustControls() {
        adjustButton.isHidden = true
        adjustButton.onTap = { [weak self] in
            // Asked again here and not left to the poll's last answer: a
            // prompt can come up inside its quarter second.
            guard let self, self.canOfferAdjusting else { return }
            self.onAdjustControls?()
        }
        addSubview(adjustButton)
        #if DEBUG
        adjustingMarker.frame = CGRect(x: 26, y: 2, width: 2, height: 2)
        adjustingMarker.accessibilityIdentifier = "controlsAdjusting"
        adjustingMarker.isAccessibilityElement = true
        adjustingMarker.isUserInteractionEnabled = false
        adjustingMarker.isHidden = true
        addSubview(adjustingMarker)
        var token: Int32 = 0
        let status = notify_register_dispatch(Self.testAdjustNotification, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.adjustButton.onTap?() }
        }
        if status == 0 { testAdjustToken = token }
        #endif
    }

    /// Whether the button is offered (issue #748, rule 2): Doom's menu is
    /// open over the player's own level, with no prompt up, no key binding
    /// waiting and no save name being typed, and the menu draws nothing
    /// under where the button stands. Never on the title screen, in a demo,
    /// at an intermission or in a finale, and never while this view is
    /// hidden for a controller.
    private var canOfferAdjusting: Bool {
        guard !isHidden, !isAdjusting, !keyboardActive, menuIsOpenOverPlayersLevel,
              !gamepad.isMenuMessageShowing, !gamepad.isBindingPending,
              gamepad.currentTextInputContext() != .saveName else { return false }
        return !menuDrawsUnder(adjustButtonFrame)
    }

    /// Doom's menu is open over a level the player is playing: what holds
    /// the game still under the editor.
    private var menuIsOpenOverPlayersLevel: Bool {
        #if DEBUG
        if let menuIsOpenOverPlayersLevelForTesting { return menuIsOpenOverPlayersLevelForTesting }
        #endif
        return WoofIOS_IsMenuActive() && gamepad.isPlayersLevel
    }

    #if DEBUG
    /// Test seam: a unit test has no engine to open a menu in.
    var menuIsOpenOverPlayersLevelForTesting: Bool?
    /// Test seam: what the policy timer does about the button and the
    /// editor, now.
    func pollAdjustControlsForTesting() { pollAdjustControls() }
    var adjustControlsButtonForTesting: AdjustControlsButton { adjustButton }
    #endif

    private var adjustButtonFrame: CGRect {
        let geometry = liveGeometry
        return AdjustControlsPlacement.buttonFrame(in: geometry.chromeArea, layout: geometry.layout())
    }

    /// How far apart the points are that `menuDrawsUnder` asks about: closer
    /// than the smallest thing a menu draws and takes a press on.
    private static let menuSampleStep: CGFloat = 8

    /// Whether the menu page on screen draws an item a press would act on
    /// anywhere in `frame` (rule 3): there the button is not shown, and the
    /// row keeps its tap. The main menu's rows report nothing here and are
    /// not under the button in any window (`AdjustControlsPlacementTests`).
    private func menuDrawsUnder(_ frame: CGRect) -> Bool {
        let step = Self.menuSampleStep
        var y = frame.minY
        while y <= frame.maxY {
            var x = frame.minX
            while x <= frame.maxX {
                if gamepad.isDrawnMenuItem(at: CGPoint(x: x, y: y)) { return true }
                x = x < frame.maxX ? min(x + step, frame.maxX) : .infinity
            }
            y = y < frame.maxY ? min(y + step, frame.maxY) : .infinity
        }
        return false
    }

    private func placeAdjustControls() {
        let frame = adjustButtonFrame
        if adjustButton.frame != frame { adjustButton.frame = frame }
    }

    /// From the policy timer: shows or hides the button, and while
    /// adjusting watches that the menu that pauses the game is still open.
    private func pollAdjustControls() {
        if isAdjusting {
            if isHidden || !menuIsOpenOverPlayersLevel {
                onAdjustingEnded?()
            } else {
                onAdjustingGeometry?(liveGeometry)
            }
        }
        placeAdjustControls()
        let offered = canOfferAdjusting
        if adjustButton.isHidden == offered { adjustButton.isHidden = !offered }
        #if DEBUG
        adjustingMarker.isHidden = !isAdjusting
        adjustingMarker.accessibilityValue =
            "menu=\(gamepad.isMenuUndrawn ? "undrawn" : "drawn") released=\(tracksReleasedByAdjusting)"
        #endif
    }

    /// The editor is going up over this view. Everything held is let go,
    /// each with its paired release, the soft keyboard and the weapon
    /// selector close, and the buttons, the prompt pair and the hints are
    /// put away until `endAdjusting()`. Returns false, having done nothing,
    /// where the button may not be offered.
    @discardableResult
    func beginAdjusting() -> Bool {
        guard canOfferAdjusting else { return false }
        if keyboard.isVisible { dismissKeyboard() }
        closeWeaponSelector()
        #if DEBUG
        let held = [stickTouch, turnTouch].compactMap { $0 }.count
        #endif
        releaseHeldInputs()
        #if DEBUG
        tracksReleasedByAdjusting = held - [stickTouch, turnTouch].compactMap { $0 }.count
        #endif
        hintModel.touchDown()
        showControlHints()
        isAdjusting = true
        adjustButton.isHidden = true
        updateAutomapAvailability()
        updatePromptButtons()
        #if DEBUG
        adjustingMarker.isHidden = false
        #endif
        return true
    }

    /// The editor is gone: the buttons are this view's again, where the
    /// layouts now have them.
    func endAdjusting() {
        guard isAdjusting else { return }
        isAdjusting = false
        updateAutomapAvailability()
        updatePromptButtons()
        #if DEBUG
        adjustingMarker.isHidden = true
        #endif
        setNeedsLayout()
    }

    // MARK: Automap gestures (issue #113)

    /// One event's worth of drag or pinch, from the tracked touches' current
    /// positions against their previous ones. O(1): two points, one byte of
    /// keys, no allocation that follows the map.
    private func moveAutomap() {
        let points = automapTouches.map { $0.location(in: self) }
        var keys: AutomapKeys = []
        if points.count == 1 {
            let delta = CGPoint(x: points[0].x - automapLastPoints[0].x,
                                y: points[0].y - automapLastPoints[0].y)
            keys = automapTranslator.keys(forDrag: delta)
        } else if points.count == 2 {
            let before = hypot(automapLastPoints[0].x - automapLastPoints[1].x,
                               automapLastPoints[0].y - automapLastPoints[1].y)
            let now = hypot(points[0].x - points[1].x, points[0].y - points[1].y)
            if before > 0 { keys = automapTranslator.keys(forPinchRatio: now / before) }
        }
        automapLastPoints = points
        holdAutomapKeys(keys)
        // The engine pans for as long as the key is down; a finger that stops
        // moving sends no more events, so release shortly after the last one.
        automapIdleTimer?.invalidate()
        let timer = Timer(timeInterval: 0.12, repeats: false) { [weak self] _ in
            self?.holdAutomapKeys([])
        }
        RunLoop.main.add(timer, forMode: .common)
        automapIdleTimer = timer
    }

    /// Diffs `keys` against what is held and injects only the edges, so
    /// every keydown gets exactly one keyup (a latched key would pan forever;
    /// see docs/learnings/soft-keyboard-keydown-keyup-pairing.md).
    private func holdAutomapKeys(_ keys: AutomapKeys) {
        if keys == automapHeldKeys { return }
        let released = automapHeldKeys.subtracting(keys)
        let pressed = keys.subtracting(automapHeldKeys)
        for code in released.engineKeyCodes { WoofIOS_InjectKey(code, false) }
        for code in pressed.engineKeyCodes { WoofIOS_InjectKey(code, true) }
        automapHeldKeys = keys
        if keys.isEmpty {
            automapIdleTimer?.invalidate()
            automapIdleTimer = nil
        }
    }

    // MARK: Stick drawing

    private func drawStick(at center: CGPoint) {
        stickBase.path = UIBezierPath(
            arcCenter: center, radius: layout.stickRadius, startAngle: 0,
            endAngle: .pi * 2, clockwise: true).cgPath
        moveKnob(stickKnob, to: center)
        stickBase.isHidden = false
        stickKnob.isHidden = false
    }

    /// Turn-region visuals (modern scheme only, gated by usesDragTurn in
    /// touchesBegan): same base/knob circle look as the movement stick, so
    /// the previously-invisible right turn region now shows where the
    /// finger landed and how far it has dragged. The knob still only feeds
    /// the x-drag delta into gamepad.turn(byPoints:) -- this model just
    /// gives it a place to visually clamp to, matching the movement stick.
    private func drawTurnStick(at center: CGPoint) {
        turnBase.path = UIBezierPath(
            arcCenter: center, radius: layout.stickRadius, startAngle: 0,
            endAngle: .pi * 2, clockwise: true).cgPath
        moveKnob(turnKnob, to: center)
        turnBase.isHidden = false
        turnKnob.isHidden = false
    }

    private func moveKnob(_ knob: CAShapeLayer, to point: CGPoint) {
        knob.path = UIBezierPath(
            arcCenter: point, radius: layout.knobRadius, startAngle: 0,
            endAngle: .pi * 2, clockwise: true).cgPath
    }
}

/// A press-and-hold control (UIButton's tap gesture adds latency; Doom fire
/// must be press=down / release=up).
final class OverlayButton: UIView {
    private let onPress: (Bool) -> Void
    /// Everything the button draws. Its title is only VoiceOver's.
    let art: PixelControlLayers
    private let accommodationsNow: @MainActor () -> PixelControlLayers.Accommodations

    /// Debug/test telemetry only (WADDLE_DEBUG_INPUT_COUNTS): how many
    /// press-downs have been delivered to any overlay button in this
    /// process. ContentView shows it post-session for the same reason it
    /// shows TouchGamepad.lastFireReleaseTriggerResidue -- the overlay is
    /// torn down the instant the session ends, so a UITest cannot read
    /// anything off it live. See
    /// TouchControlsTests.testCornerTapMissesCircularButton.
    static var debugPressCount = 0

    init(title: String, size: CGFloat,
         accommodations: @escaping @MainActor () -> PixelControlLayers.Accommodations
            = PixelControlLayers.Accommodations.current,
         onPress: @escaping (Bool) -> Void) {
        self.onPress = onPress
        accommodationsNow = accommodations
        art = PixelControlLayers(icon: PixelControlArt.Icon(title: title), accommodations: accommodations())
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        isMultipleTouchEnabled = false
        isAccessibilityElement = true
        // Direct interaction, not .button (issue #215): a .button element is
        // activated by VoiceOver with focus-then-double-tap, one control at a
        // time, and Doom needs simultaneous, sustained input -- strafe while
        // firing, hold forward while turning. .allowsDirectInteraction is the
        // trait Apple gives a control that must receive the user's touches
        // as touches (an on-screen piano, a drawing canvas), so VoiceOver
        // passes a touch on this circle straight to touchesBegan/Ended and
        // the press-and-hold machinery below works as it does without
        // VoiceOver. The label still lets a VoiceOver user find each control
        // by exploring. .button stays alongside it: it is what makes the
        // control announce as a button, and it is how XCUITest and Revyl
        // find the overlay (`app.buttons["fireButton"]`): measured with it
        // removed, every in-game UI test lost the overlay. Direct interaction
        // governs what a held finger does; .button only says what it is.
        // OverlayButtonAccessibilityTraitTests pins both.
        accessibilityTraits = [.button, .allowsDirectInteraction]
        accessibilityLabel = title

        layer.addSublayer(art.root)
        NotificationCenter.default.addObserver(
            self, selector: #selector(readAccommodations),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        // The glyph is drawn at the screen's scale, which a button has only
        // once it is in a window.
        registerForTraitChanges([UITraitDisplayScale.self]) { (button: OverlayButton, _) in button.placeArt() }
        placeArt()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The size of the disc's pixel on this device, from the layout that
    /// sized the button (`TouchOverlayLayout.pixelSize`).
    var pixelSize: CGFloat = 2 {
        didSet { if pixelSize != oldValue { placeArt() } }
    }

    /// The diameter the glyph is sized for, from the same layout
    /// (`TouchOverlayLayout.iconDiameter(for:)`). Nil is the button's own.
    var iconDiameter: CGFloat? {
        didSet { if iconDiameter != oldValue { placeArt() } }
    }

    /// The button draws nothing at all and takes touches over its whole
    /// frame: MAP while it lies over the engine's minimap (issue #754), which
    /// is the thing the player sees and taps. Still the same accessibility
    /// element, so VoiceOver and the UI tests find MAP where the minimap is.
    /// Its art is hidden and shown at once, as everything of it is.
    var drawsNothing = false {
        didSet {
            guard drawsNothing != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            art.root.isHidden = drawsNothing
            CATransaction.commit()
        }
    }

    /// Frames, in the superview's coordinates, of the controls a button that
    /// draws nothing gives way to where they overlap it.
    var yieldsTo: [CGRect] = []

    override var frame: CGRect {
        didSet { placeArt() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeArt()
    }

    /// The art follows the frame, not the constructor's `size`:
    /// TouchOverlayLayout resizes every button per device. Centred on the
    /// hit circle, to the nearest pixel of the screen, so that the disc's
    /// pixels all cover the same number of the screen's and the glyph's
    /// fall on them.
    private func placeArt() {
        // min(): the same inscribed-circle rule `point(inside:)` uses, so the
        // drawn shape and the hit area cannot disagree on a non-square frame.
        let diameter = min(bounds.width, bounds.height)
        let scale = max(traitCollection.displayScale, 1)
        art.update(diameter: diameter, iconDiameter: iconDiameter ?? diameter, pixel: pixelSize, scale: scale)
        func snapped(_ origin: CGFloat, _ middle: CGFloat) -> CGFloat {
            ((origin + middle) * scale).rounded() / scale - origin
        }
        art.place(at: CGPoint(x: snapped(frame.minX, bounds.midX), y: snapped(frame.minY, bounds.midY)))
    }

    @objc private func readAccommodations() {
        art.accommodations = accommodationsNow()
    }

    /// The control is drawn as a circle (`art`'s disc) but is a square
    /// `UIView`, and UIKit's default hit-testing accepts the whole frame --
    /// so the four corners, which are visually off the button, used to fire
    /// it anyway. Restricting delivery to the drawn circle makes a corner
    /// touch miss entirely (`hitTest` returns nil, so touchesBegan and
    /// touchesEnded never fire for it) and fall through to the overlay
    /// underneath, exactly as it would for a genuinely circular control.
    ///
    /// `min(width, height)` rather than `width`: it is the same value the
    /// disc is drawn from for a square frame, and it degrades to
    /// the inscribed circle rather than an overshooting one if the button is
    /// ever laid out non-square.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if drawsNothing {
            guard bounds.contains(point) else { return false }
            let inSuperview = CGPoint(x: point.x + frame.minX, y: point.y + frame.minY)
            return !MinimapStandIn.isOnAnotherControl(inSuperview, controls: yieldsTo)
        }
        let radius = min(bounds.width, bounds.height) / 2
        let dx = point.x - bounds.midX
        let dy = point.y - bounds.midY
        return dx * dx + dy * dy <= radius * radius
    }

    // The engine samples the virtual pad only when it pumps events, so a
    // release is held back until the press has lasted long enough to be
    // seen (OverlayPressTiming). A new press arriving while a release is
    // still pending flushes that release first, so the engine sees two
    // distinct presses rather than one long one.
    private var timing = OverlayPressTiming.engineSafe
    // Tagged, so a delayed release fires only if it is still the current
    // one: a second tap flushes and replaces it, and the closure of the
    // replaced item must not release the new press.
    private var pendingRelease: (id: UUID, work: DispatchWorkItem)?
    /// A finger is on the button and its release has not been sent or
    /// scheduled. `forceRelease()` reads it, and the art follows it.
    private var isPressed = false {
        didSet {
            guard isPressed != oldValue else { return }
            art.isHeld = isPressed
        }
    }
    /// A finger is physically on the button, from its touch-down to its lift
    /// or cancellation, whatever became of the press: swallowed under the
    /// weapon selector, or let go early by `forceRelease()`. The overlay's
    /// control hints read it; they stay away while anything is held.
    private(set) var isTouched = false
    /// Called for every finger that comes down on the button, a swallowed
    /// one included, before anything else happens.
    var onTouchDown: (() -> Void)?
    /// `forceRelease()` already sent the up for the finger still on the
    /// button, so that finger's lift must send nothing.
    private var releaseAlreadySent = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Hit-testing happens before delivery, so a finger that landed on
        // this button in the same event as the touch that opened the weapon
        // grid is still delivered here after the grid disabled interaction.
        // Pressing it would leave FIRE (or any button) held under the grid,
        // so it is swallowed whole: nothing is sent now, the pressed and
        // pending bookkeeping is untouched (nothing is down, nothing owed),
        // and its lift is marked to send nothing either.
        isTouched = true
        onTouchDown?()
        guard isUserInteractionEnabled else {
            releaseAlreadySent = true
            return
        }
        Self.debugPressCount += 1
        flushPendingRelease()
        releaseAlreadySent = false
        isPressed = true
        timing.pressed(at: ProcessInfo.processInfo.systemUptime)
        onPress(true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        isTouched = false
        endPress()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        isTouched = false
        endPress()
    }

    /// Let go now, for the weapon grid opening over the controls or a new
    /// layout about to move them (issue #747): exactly one
    /// `onPress(false)` if the button is down or still owes a delayed release
    /// (which is cancelled and sent at once), nothing otherwise. The finger
    /// may still be on the button; its eventual lift then sends nothing, so
    /// the press cannot be released twice or, worse, re-pressed.
    func forceRelease() {
        if isPressed {
            isPressed = false
            releaseAlreadySent = true
            _ = timing.released(at: ProcessInfo.processInfo.systemUptime) // forget the press
            onPress(false)
        } else {
            flushPendingRelease()
        }
    }

    private func endPress() {
        if releaseAlreadySent {
            releaseAlreadySent = false
            return
        }
        release()
    }

    private func release() {
        isPressed = false
        let delay = timing.released(at: ProcessInfo.processInfo.systemUptime)
        guard delay > 0 else {
            onPress(false)
            return
        }
        let id = UUID()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pendingRelease?.id == id else { return }
            self.pendingRelease = nil
            self.onPress(false)
        }
        pendingRelease = (id, work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func flushPendingRelease() {
        guard let pending = pendingRelease else { return }
        pending.work.cancel()
        pendingRelease = nil
        onPress(false)
    }
}

/// A display link keeps its target alive; this one keeps only a weak hold on
/// the overlay, so a link that outlived its session could not keep it.
private final class MapStripTick: NSObject {
    private weak var overlay: TouchOverlayView?

    init(_ overlay: TouchOverlayView) {
        self.overlay = overlay
    }

    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let overlay else {
            link.invalidate()
            return
        }
        overlay.mapStripTick()
    }
}
