# Manual on-device test checklist

Run before each release build (simulator can't cover physical input).

Note: `WADDLE_FORCE_TOUCH_OVERLAY` is a test-only environment variable that bypasses
the automatic overlay hide policy on physical controllers and keyboards, forcing the
overlay to remain visible even when input devices are connected.

## Touch (iPhone + iPad)
- [ ] "Touch Controls" gear menu on the Play tab toggles Classic/Modern and
      persists across app relaunch (accessibilityIdentifier
      `touchSchemePicker`)
- [ ] FIRE actually fires (continuous fire with chaingun held down), **and
      releasing FIRE actually stops the fire** — this app previously shipped
      a bug where FIRE autofired forever after a single press (fixed: the
      virtual joystick's trigger axis is now driven digitally, MIN/MAX only;
      see `WoofIOS_SetTouchTrigger` in `Engine/woof/src/woof_ios.c`).
      Turning on the debug HUD (below) and watching `trigger` drop to `0.00`
      right after release is the fastest way to confirm this on a device.
- [ ] USE opens doors — verify it does something, not just that FIRE does
- [ ] Walking straight at a door opens it without tapping USE; walking at a
      switch flips it once, not repeatedly while you stand there; a door that
      closed again does not reopen until you step away and back (or tap USE)
- [ ] With a game controller connected (overlay hidden), walking at a door
      does nothing until you press the controller's USE
- [ ] With the automap up, a one-finger drag on the map pans it in the
      direction of the finger and stops when the finger stops; a two-finger
      spread zooms in and a pinch zooms out; lifting a finger mid-drag does
      not leave the map drifting
- [ ] With Show Minimap on in Settings: the minimap is in the picture's
      top-left corner, clear of the notch and the rounded corner, in every
      pose; there is no MAP button; a tap on the minimap opens the full map
      and does not move the player; a MAP button then stands where the
      minimap was and closes the map; with the engine's strict mode on, or
      a WAD whose status bar has no minimap, MAP is the ordinary button in
      its usual (or player-chosen) place. With the switch off, nothing
      differs from before
- [ ] With Show Minimap on, a Duo standing half open: the map is in the top
      of the lower display between MAP and the menu button, follows the
      player, and nothing appears or leaves with a fade or a slide; the
      picture's corner has no minimap; MAP opens the full map and the strip
      is gone while it is up; a finger on the strip steers as it would with
      no strip there. Upright (closed Duo, iPhone, iPad, Duo flat and tall):
      the same map in the band above the picture. Turned on its side
      mid-session: the corner minimap of the previous item, and back. A
      square room is square on the strip, as on the full map. Nothing is
      drawn in either place over the title screen's demo. Started with New
      Game from the menu, with Continue, and going on to the next level:
      the map appears once, in its place, as the melt begins, and no map
      is ever drawn in the picture's top left first
- [ ] Weapon prev/next cycles; MAP toggles automap (previously silently did
      nothing — was wired to an unbound button); ≡ opens the menu;
      tapping an item opens it, and the stick + FIRE/USE still navigate it
- [ ] Weapon-select ring (the default): pressing the bottom centre of the
      picture (the middle of the status bar) fans a half-ring of seven
      weapons above it. Check each of:
  - Slide to pick: press the hotspot, slide up onto an owned weapon (its
    wedge brightens under the finger) and lift: that weapon comes up and the
    ring closes, in one gesture. Lift over an unowned (dark) wedge or
    anywhere off the ring instead: the ring closes and nothing changes
  - Tap toggle: a quick tap on the hotspot opens the ring and leaves it
    open; tapping an owned wedge picks it and closes; tapping an unowned
    wedge does nothing and the ring stays open; tapping the hotspot again
    closes it without changing weapon
  - Tap outside: with the ring open, a tap anywhere off the drawn wedges
    (over the stick, over FIRE or USE just past the ring's outer edge, in
    the ring's hole) closes it without a pick, and does not move, turn or
    fire. A slide that starts on a wedge may still overshoot the edge and pick
  - Walk with the stick, then open the ring with the other hand while the
    stick thumb stays down: the player stops at once, and moving or lifting
    that thumb over a wedge neither picks nor highlights it. Hold FIRE
    (chaingun) and open the ring the same way: firing stops
  - Shared slots: with both fist and chainsaw (IDKFA), the left wedge shows
    the chainsaw; pick it, reopen, and the same wedge shows the fist and
    picks it; once more swaps back. Same with the shotgun and super shotgun
    in a DOOM II game (preferred: super shotgun). At a vanilla compatibility
    level the original game's rule may still turn a fist pick into the
    chainsaw or a shotgun pick into the super shotgun (expected). Reopening
    immediately after a shared-slot pick can still show the same partner
    until the engine builds its next command (a tic); that is expected
  - The wedge of the weapon in hand has a light outline. An owned weapon
    with no ammo shows red and is still pickable
  - The ring closes on its own when a menu or the automap opens, when the
    player dies, and when the soft keyboard comes up; a finger held at that
    moment picks nothing when it lifts
  - Rotate the device with the ring open: it follows the picture; on a
    landscape iPhone and an iPad every sprite sits upright inside its wedge
  - Switch Settings → Weapon Selector to Grid, start a new session: the
    hotspot opens the 3×3 grid below, and its checks hold. Switch back to
    Ring for the next session
- [ ] Control hints (Settings → Show Control Hints, on by default): in a
      level, take every finger off the screen for four seconds. Check each of:
  - A translucent "Weapons" shape fades in over the weapon zone: a disc in
    the middle of the status bar with the ring, the bottom-centre rectangle
    with Settings → Weapon Selector → Grid. Tapping it opens the selector
  - Touch Controls → Modern adds a "Move" circle on the left and an "Aim"
    circle on the right; Classic shows "Weapons" alone
  - Any touch (the stick, a button, the hint itself) takes the hints away at
    once, and they return four seconds after the last finger lifts. Holding
    the stick or FIRE for longer than that never shows them
  - They do not appear on the title screen or over a demo, a menu, a Y/N
    prompt, the automap, the open selector or the soft keyboard, and not
    while dead
  - Judge by eye, on a device: whether four seconds feels right, and whether
    the hints read clearly without getting in the way of the picture or the
    buttons, in portrait and in landscape (both were set without one)
  - Turn Show Control Hints off and start a new session: they never appear
  - With VoiceOver on, the hints are not announced; the "Weapons" zone is
    still found by exploring, as before
- [ ] Weapon-select grid (Settings → Weapon Selector → Grid): tapping the
      bottom centre of the picture (the middle of the status bar) opens a
      3×3 weapon grid over the picture. Check each of:
  - Walk with the stick, then tap the hotspot with the other hand while the
    stick thumb stays down: the player stops at once. Relax that thumb so it
    lifts over a bottom-row cell: nothing is picked and the grid stays open.
    Hold FIRE (chaingun) and open the grid the same way: firing stops
  - Tap each owned weapon in turn (reopening between taps): each switches to
    that weapon and closes the grid. An unowned cell (dark, black
    silhouette) does nothing
  - An owned weapon with no ammo shows a red cell and is still pickable
  - Tapping the hotspot again while the grid is open closes it and switches
    to the best weapon with ammo
  - The grid closes on its own when a menu or the automap opens and when the
    player dies. While it is open every overlay button, ≡ and MAP included,
    is disabled, so open them by another route (a hardware keyboard's Esc or
    Tab), or close the grid first and confirm ≡ and MAP work again
  - Rotate the device with the grid open: the cells follow the picture
  - On a landscape iPhone and on an iPad, every weapon sprite fits its cell:
    no barrel cut off at the top, none drawn under the name
  - A PWAD that replaces weapon sprites shows its own art in the cells
  - At a vanilla compatibility level, picking "shotgun" with the super
    shotgun owned may give the super shotgun (the original game's rule;
    expected)
- [ ] MAP is hidden/unresponsive whenever a menu is on screen (options,
      Load/Save, etc.), and reappears the instant the menu closes — MAP's
      correct gameplay button (NORTH) doubles as `input_menu_clear` in
      Woof's menu-navigation bindings, so an overlay tap on MAP followed by
      a tap on USE inside the Load/Save menu could otherwise arm and
      confirm a savegame delete with no prompt visible on the overlay.
      Specifically: open Load or Save with a populated slot, confirm MAP
      does nothing (no delete-confirmation state, slot list unchanged),
      then back out to gameplay and confirm MAP toggles the automap again
- [ ] Menus by touch: tap Load Game on the main menu and the Load menu
      opens on that one tap; in Options → General, drag the mouse
      sensitivity slider with a finger and the value follows; in Save Game
      tap an empty slot and the keyboard comes up for the name; delete a
      save and answer the confirmation with the on-screen No, then Yes;
      choose Quit and confirm that a tap anywhere on the prompt does nothing
      while Yes/No answer it
- [ ] Save slots under the buttons (issue #430): on a closed iPhone Duo in
      landscape, or opened, where USE and FIRE are drawn over the save list,
      open Save Game and touch the right-hand end of the two lowest slots,
      on USE and on FIRE: the keyboard comes up for that slot each time and
      the list stays up. ≡ still leaves the entry and then the menu
- [ ] Key bindings cannot be changed by the on-screen controls (issue
      #462): Options > Key Bindings, touch the Run row so it blinks, then
      touch the screen, USE, FIRE and ◀ ▶ in turn: no row's text changes.
      ≡ ends the wait. Back in the level FIRE still fires and USE still
      opens doors. With a hardware keyboard attached (overlay hidden), a row
      still takes the next key pressed
- [ ] Reset to defaults asks properly (issue #447): on Options > Enemies
      change a setting, touch the reset button in the bottom corner, then
      touch anywhere on the screen: nothing changes and Yes and No are
      showing. No keeps the setting; reset again and Yes puts it back
- [ ] Setup rows under the buttons (issue #440): on a closed iPhone Duo in
      landscape, Options > General: drag the Gamma Correction slider from
      its right-hand end, which is under USE, and the slider follows; touch
      the last tab, beside ≡, and it opens. On the second tab touch the long
      setting that runs under ◀ ▶ and the setting changes, the tab does not.
      Then steer the cursor with the stick and press USE where no row is
      drawn under it: USE still confirms the cursor's row
- [ ] Overlay hides/shows when a controller connects/disconnects mid-session
- [ ] Cheats do not carry into the next game: type iddqd (four-finger tap for
      the keyboard) in one game, quit to the shelf, start a different game;
      god mode is off (health drops when hit). Issue #304, from a tester
- [ ] "Control Feel…" in the gear menu opens the tuning sheet; the three
      sliders (accessibilityIdentifiers `turnSpeedSlider`,
      `stickDeadZoneSlider`, `moveSensitivitySlider`) persist across app
      relaunch, and Reset to Defaults restores 1.00 / 0.00 / 1.00
- [ ] "Control Feel…" → "Edit Layout…" opens the full-screen layout editor
      (`editLayoutButton`): dragging a button (`layoutEditor.fireButton` and
      friends) moves it and keeps the grab point under the finger; a drag
      past an edge parks the button at the edge; a tap never moves one. Done
      saves and the next session's overlay has the button there, after an
      app relaunch too. The X leaves at once with nothing changed, and asks
      before discarding otherwise. Undo and Redo take back and put back one
      gesture at a time
- [ ] In the layout editor, with nothing selected there are the six
      buttons over the dimmed still and nothing else: no ring round any of
      them, no dashed boxes and no captions. Tapping a button puts four
      white corners round it, one round white handle
      (`layoutEditorSizeHandle`) on the corner nearest the middle of the
      screen, and a chip beside it (`layoutEditorChip`): the size as a
      number (`layoutEditorChipSize`), an opacity slider
      (`layoutEditorOpacitySlider`) and a reset arrow
      (`layoutEditorChipReset`). Nothing is yellow. The chip is never over
      its button, and over another only where there is no other place:
      beside the button toward the middle on a screen held sideways, under
      or over it upright, and never within 22 pt of the handle's centre:
      a tap beside the handle on the chip's side does not reach Reset. With
      FIRE selected, a tap on the middle of the previous-weapon button
      selects that button; only a touch on the handle's disc or 4 pt round
      it is the handle's over another button. A button grown against an
      edge of the screen keeps all four corners on the screen. Pulling the
      handle resizes that button only, live,
      about its own centre, up to 160 pt at the reference scale and down to
      44 pt on screen; while it is pulled the handle has no arrow and the
      chip is the number alone; a dashed square shows the default size. On a
      phone MAP, MENU and the weapon buttons start under 44 pt: they read
      100% and only grow. A button the selected one overlaps has the same
      corners in red. While a button is dragged the handle and the chip are
      away, the corners travel with it, a dashed square marks where it
      began, and one thin yellow line shows only while it is pulled onto a
      line; nothing names the line. The reset arrow puts that one button
      back. Two fingers anywhere pinch the selected button. Done saves and
      the next session draws and presses the button at that size, after a
      relaunch too. With VoiceOver on, a double tap on a button selects it,
      the handle reads "Size" and adjusts with a swipe up or down, the chip
      offers "Next control" and "Previous control" as actions, and its hint
      says which button gets the touch where two overlap. At the largest
      accessibility text size the chip is still one capsule, whole, on a
      phone held either way
- [ ] In the layout editor, the layouts button (`layoutEditorLayoutsButton`)
      opens a picture of each shape the device has (Portrait and Landscape;
      Closed, Open and Tabletop on an iPhone Duo), the one on screen marked.
      With "Same in every shape" on, a change made upright is there sideways
      too. Off, each shape keeps its own: turn the device and the other is
      untouched, in the next session as well; Copy puts this one over
      another. Switching it on while they differ says which one wins, and
      Undo takes that back. Reset All returns every button in every shape
- [ ] Movement stick appears where the left thumb lands; releases to neutral
- [ ] Stick's horizontal deflection turns the player (no strafe); vertical
      deflection moves forward/back
- [ ] Right side of the screen has no drag-to-turn gesture and shows no
      stick visuals — only the buttons respond there

### Modern scheme
- [ ] Movement stick strafes + moves forward/back (twin-stick, no turn on
      the stick)
- [ ] Drag-to-turn on the right half shows the same base/knob visuals as
      the movement stick, knob follows the finger's x-drag, and recenters
      on release; turn sensitivity comfortable

## Debug HUD
Turn this on for every session below: "Show Debug Info" in the same gear
menu as the touch scheme picker (accessibilityIdentifier `debugHUDToggle`,
persisted across relaunch).
- [ ] Play tab shows a footer line once enabled: `Waddle <commit> (<branch>)
      · built <date time>` (accessibilityIdentifier `buildInfoLabel`) —
      commit matches `git rev-parse --short HEAD` (with a trailing `+` if
      the tree had uncommitted changes at build time), branch matches
      `git branch --show-current`
- [ ] During an engine session, a translucent line appears along the top
      edge (accessibilityIdentifier `sessionDebugHUD`), refreshing twice a
      second, reading `build <commit> (<branch>) · <scheme> · events <n> ·
      trigger <0.00-1.00> · turn <x.xx> · dz <x.xx> · move <x.xx>`:
      - `<scheme>`: the active touch control scheme (classic/modern)
      - `events`: the shim's cumulative touch-event counter (same one
        `touchEventCountLabel` shows post-session) — should climb as you
        use the stick/buttons/turn
      - `trigger`: RIGHT_TRIGGER as Woof's gamepad layer currently sees it,
        live — `0.00` at rest/released, rises toward `1.00` while FIRE is
        held, and must drop back to `0.00` within a fraction of a second of
        releasing FIRE (this is the same telemetry that caught the FIRE
        autofire regression above, just live instead of sampled once)
      - `turn`/`dz`/`move`: the effective Control Feel tuning values this
        session is using (turnSpeed, stickDeadZone, moveSensitivity — read
        once at overlay install, see the tuning procedure above)
      - the HUD never intercepts touches and doesn't overlap the button row

## Physical controller (Xbox/PS/Switch)
- [ ] Sticks move/turn, face buttons fire/use, shoulders cycle weapons
- [ ] Rumble (if enabled in Woof! setup)
- [ ] Overlay auto-hides when controller is connected and visible when disconnected
      (requires real hardware; simulator does not test this reliably due to phantom
      GCController in XCUITest sessions)

## Keyboard & mouse (iPad)
- [ ] WASD + mouse look; overlay hidden while keyboard is connected

## VoiceOver (physical device; issue #215)
- [ ] With VoiceOver on, exploring the overlay announces each button by its
      title (FIRE, USE, MAP, …); a finger HELD on FIRE fires continuously and
      releasing stops it (`trigger` on the debug HUD drops to `0.00`) — the
      buttons carry `.allowsDirectInteraction`, so VoiceOver passes the touch
      through rather than demanding a double-tap. If it still demands one,
      enable Direct Touch for Waddle in the VoiceOver rotor (or Settings →
      Accessibility → VoiceOver → Rotor → Direct Touch Apps) and note that
- [ ] Two fingers at once: one held on FIRE while another moves on the
      stick area moves and fires together
- [ ] The four-finger keyboard summon is expected to be claimed by VoiceOver's
      own multi-finger gestures; confirm, and confirm a hardware keyboard
      still types into the engine as the alternative. Record device, iOS
      build and date at the end of
      `docs/learnings/voiceover-direct-interaction-for-game-controls.md`

## Audio
Physical device only: the simulator's audio path is not the device's, and
interruptions (phone call, Siri) cannot be reproduced there. Nothing in CI or
the unit/UI suites covers any of this, and the app configures no
`AVAudioSession` of its own — sound effects come from OpenAL Soft and music
from OPL3 emulation inside the engine (`Engine/woof/src/i_oalsound.c`,
`i_oplmusic.c`), so what you hear is the system's default session behavior
rather than behavior the app asked for. Record what actually happens,
including the failures.
- [ ] Sound effects play during gameplay: firing, weapon switching, doors
      opening, monsters reacting, pain/death — checked with the silent
      switch (or Focus/ringer setting) both on and off, noting which one
      silences the game
- [ ] Title-screen music plays on the attract/demo loop, the level's own
      music starts on entering a level, and it differs between two levels
      (e.g. E1M1 vs E1M2)
- [ ] ≡ → Options → Sound Volume: the SFX and Music Volume thermometers
      change what you hear immediately, and both persist across app relaunch
- [ ] Opening and closing the ≡ menu mid-level leaves music intact — it
      neither restarts from the top nor ends up playing over a second copy
      of itself (record which of "keeps playing" or "stops and resumes
      cleanly" you observe)
- [ ] Backgrounding mid-level (home gesture / app switcher) leaves the ≡
      menu open when you return, and the level is where you left it; force
      quitting the app from the switcher instead and relaunching shows a
      Continue hero for that game, and Continue lands in that level
- [ ] Backgrounding mid-session (home gesture / app switcher) stops audio,
      and returning to the foreground resumes both music and sound effects
      with no stuck, looping, or dead channel; locking and unlocking the
      screen behaves the same way
- [ ] Audio interruption recovery: take a phone call (or trigger Siri)
      mid-session, then end it — music *and* sound effects both come back.
      The predecessor app handled this explicitly with an interruption
      listener and this app has no equivalent, so permanent silence here is
      a plausible outcome to record, not a surprise
- [ ] Connecting or removing wired/Bluetooth headphones mid-session moves
      the audio to the new route without killing it

## Orientation & iPad multitasking
- [ ] iPhone: launcher and a session render upright in portrait (game
      letterboxed); rotating mid-session both directions re-letterboxes,
      overlay buttons follow, session survives
- [ ] iPad windowed multitasking mode (default "Windowed Apps"): app opens
      upright and playable in a resizable window
- [ ] iPad: live-resizing the window mid-session re-letterboxes the game
      without crashing; overlay controls stay usable in the resized window

## Performance
- [ ] Cold launch with a 300MB WAD in Documents: first frame < 3s,
      adoption completes in the background without UI stalls
