# Vendored Woof! provenance

- Upstream: https://github.com/fabiangreffrath/woof
- Pin: master commit `1462fadc90a4589c9cfc246d9e014ed5f02a2e54` (2026-10-01,
  SDL3 ≥ 3.4 tree; reports version 16.0.0). The pristine tree is the commit
  `engine: vendor Woof! master 1462fadc (16.0.0 tree)`; the iOS patch set is
  exactly what `git diff <that commit> -- Engine/woof` shows (59 files).
- Previous pin: master `798acebd` (2026-07-12, 15.2.0; pristine commit
  `9bea4bb`), carried from Plan 1 until the 2026-10-03 re-vendor (issue #79).
- Vendored by: `Scripts/vendor-woof.sh` -- only as step 3 of the procedure at
  the end of this file; run on its own it wipes the patch set.

Previously pinned to tag `woof_15.3.0`, which turned out to be the
SDL2-era tree — incompatible with the SDL3-only iOS dependency set
built in Task 4. Re-pinned to the SDL3 master commit above (plan
corrected in ae876c9).

## iOS patch set

All iOS changes are committed directly to `Engine/woof/` with commit
subjects prefixed `engine:`. Keep the patch set minimal.

Current patches:
- `src/CMakeLists.txt` — on iOS, build `woof` as a STATIC library (replace
  `add_executable(woof ...)` under `if(IOS)`), remove `i_main.c` from its
  sources and add `woof_ios.c`/`woof_ios.h`, define `WOOF_IOS` publicly;
  wrap the `woof-setup` tool target and the `install(TARGETS woof
  woof-setup ...)` rules in `if(NOT IOS)` (no companion setup executable
  on iOS; Task 6 stages the static library into the xcframework directly,
  and `install(TARGETS)` on the missing `woof-setup` is a configure error).
- `src/i_exit.c` — on iOS, `I_SafeExit()` unwinds to the host app via
  `WoofIOS_ExitUnwind()` instead of calling `exit()`, and resets its
  priority counter so a second engine session can run exit handlers again.
  Also (Plan 4): `I_AtSignal()` skips a `func` already in `atsignal_funcs`
  (identity check) under `WOOF_IOS` — every session's `D_DoomMain`
  re-registers the same handlers, and unlike the exit lists (drained by
  `I_SafeExit` each session) nothing ever drains the signal list short of
  an actual fatal signal, so it grew by one entry set per session.
- `src/woof_ios.h` / `src/woof_ios.c` — iOS entry point (`WoofIOS_Run`)
  replacing `i_main.c`, plus `WoofIOS_RequestQuit`. `WoofIOS_Run` calls
  `SDL_SetMainReady()` before anything else: the host app's `main()` is
  SwiftUI's synthesized entry point rather than SDL_main, so SDL never
  saw the readiness registration its SDL_main shim normally performs,
  and `SDL_Init` refuses without it. `SDL_MAIN_HANDLED` is defined
  before including `SDL3/SDL_main.h` so the header doesn't also try to
  inject its own `main()`/`UIApplicationMain` trampoline into this
  translation unit. `WoofIOS_ExitUnwind` refuses to `longjmp` from any
  thread other than the one that entered `WoofIOS_Run` (aborts instead):
  `I_Error` is occasionally reachable from helper threads, and unwinding
  a foreign stack is undefined behavior. Each session also clears the
  previous session's accumulated error text via `I_ResetErrorMessages()`.
  Plan 4 Task 7b added `SDL_SetHint(SDL_HINT_ORIENTATIONS, ...)` (all four
  orientations) before `D_DoomMain`: without the hint, SDL's
  `UIKit_GetSupportedOrientations` falls back to the window's aspect ratio
  for a non-resizable window, and Woof's wider-than-tall window locked the
  interface to landscape for the whole session — device rotation was
  ignored. SDL intersects the hint with the app's Info.plist orientation
  mask, so the plist stays authoritative.
  Plan 3 Task 1 added a touch-control shim: `WoofIOS_AttachTouchGamepad`/
  `WoofIOS_DetachTouchGamepad`/`WoofIOS_SetTouchAxis`/`WoofIOS_SetTouchButton`
  drive a virtual `SDL_JOYSTICK_TYPE_GAMEPAD` joystick that the native
  overlay owns, and `WoofIOS_GetUIWindowPointer` exposes the SDL window's
  `UIWindow*` for the overlay to attach into. No fallback attach hook was
  needed: verified that Woof! auto-opens a gamepad attached mid-session
  through its existing `SDL_EVENT_GAMEPAD_ADDED` handling —
  `src/i_video.c:517-519` (`ProcessEvent`) calls `I_OpenGamepad(ev->gdevice.which)`
  unconditionally on that event (not gated on `joy_device`/`I_GamepadEnabled`),
  and `I_OpenGamepad` (`src/i_input.c:566-604`) opens it via
  `SDL_OpenGamepad` when no gamepad is already active. SDL fires
  `SDL_EVENT_GAMEPAD_ADDED` for the virtual joystick because
  `SDL_IsGamepad()` resolves true for it: the virtual-joystick driver
  tags the synthesized GUID's type byte with `SDL_JOYSTICK_TYPE_GAMEPAD`
  (`Vendor/src/SDL/src/joystick/virtual/SDL_virtualjoystick.c:234`) and,
  since the shim leaves `button_mask`/`axis_mask` zeroed, auto-fills both
  from `naxes`/`nbuttons` (same file, ~198-231) with a 1:1 index mapping
  covering every `SDL_GAMEPAD_BUTTON_*`/`SDL_GAMEPAD_AXIS_*`. Turn does
  *not* go through an SDL event: `WoofIOS_InjectRelativeTurn` adds to a
  shim-owned accumulator (`touch_turn_accum`) drained once per tic by a
  small hook in `src/i_input.c` (see that bullet below) — see fix round 1
  for why the originally-planned `SDL_PushEvent(SDL_EVENT_MOUSE_MOTION)`
  design was a no-op.

  Fix round (device testing, post-Plan-3): FIRE autofired forever in-game
  after a single press. `WoofIOS_SetTouchAxis` drove `input_fire`'s
  `GAMEPAD_RIGHT_TRIGGER` as a scaled float, but the virtual joystick's
  auto-generated mapping exposes both trigger inputs as FULL-RANGE axes —
  plain `a4`/`a5`, no `+`/`-` half-axis prefix, because
  `VIRTUAL_JoystickGetGamepadMapping` sets each trigger's mapping `.kind`
  to `EMappingKind_Axis` without a `half_axis_positive`/`negative` flag
  (`Vendor/src/SDL/src/joystick/virtual/SDL_virtualjoystick.c:953-961`) and
  the mapping-string serializer only emits a prefix when one of those
  flags is set
  (`Vendor/src/SDL/src/joystick/SDL_gamepad.c:2285-2290`). SDL linearly
  remaps that full raw range onto the trigger's `0..SDL_JOYSTICK_AXIS_MAX`
  gamepad-axis output, so a released trigger written as raw `0` (a scaled
  float `0.0`) read back as gamepad-axis ~50% — permanently above
  `trigger_threshold` (`src/i_gamepad.c`). Added `WoofIOS_SetTouchTrigger`,
  which instead writes the raw axis to `SDL_JOYSTICK_AXIS_MAX`/`_MIN`
  digitally (press/release only, no partial pull), and initializes both
  trigger axes to `SDL_JOYSTICK_AXIS_MIN` right after attach (a virtual
  joystick's axes default to `0`, which under this mapping is the same
  ~50%-pulled latent bug at session start, before any touch). Also added
  `WoofIOS_DebugTriggerValue` (test/debug telemetry only): opens a
  gamepad-layer view of `touch_joystick` — eagerly, right after attach, not
  lazily on first call, because empirically a just-opened `SDL_Gamepad`'s
  very first `SDL_GetGamepadAxis` read after an axis change can observe a
  stale value — and returns `SDL_GetGamepadAxis(..., SDL_GAMEPAD_AXIS_RIGHT_TRIGGER)`
  normalized to `0..1`, i.e. the value Woof's `TriggerToButton`
  (`src/i_input.c`) actually reads, not just the raw value the overlay
  wrote. This is what the app's debug HUD and the regression test
  (`TouchControlsTests.testFireReleaseClearsTriggerResidue`) both sample.

  Second fix round (device testing): MAP did nothing (wired to
  `SDL_GAMEPAD_BUTTON_BACK`, which has no entry anywhere in `m_input.c`'s
  `default_inputs` table — guessed, not verified, same mistake class as
  the FIRE/USE mixup above). Rewired to `GAMEPAD_NORTH`
  (`input_map`, `m_input.c:689-690`), which is correct for gameplay but
  collides with a *menu-context* binding on the same physical button:
  `m_input.c:624-628` also binds NORTH to `input_menu_clear`, and
  `m_input.c:564,576` binds SOUTH (USE) to `gamepad_confirm`. In the
  Load/Save menu, a `MENU_CLEAR` action on a populated slot arms a delete
  confirmation (`delete_verify`, `mn_menu.c:3368-3378`, gated on
  `AnyLoadSaveMenu()` + `AllowDeleteSaveGame()`), and a following
  `MENU_ENTER` confirms `M_DeleteGame` (`mn_menu.c:2806-2814`) — two
  overlay taps (MAP then USE) could silently delete a save with no visible
  prompt on the touch overlay. Rather than move MAP off its correct
  gameplay default, added `WoofIOS_IsMenuActive`, a thin wrapper reading
  the engine's own `menuactive` global (`doomstat.h:251`, defined
  `mn_menu.c:104`) — true only while an actual menu screen is overlaying
  the game (title/demo state does not set it). The touch overlay
  (`TouchOverlayView`) polls this on a lightweight always-on timer
  (independent of the debug HUD, which is opt-in) and hides the automap
  button whenever a menu is up, restoring it the instant the menu closes.
- `src/i_input.c` — `I_ReadMouse()` gets a `WOOF_IOS`-only hook, added in
  Plan 3 Task 1 fix round 1: right after the existing
  `SDL_GetRelativeMouseState(&ev.data1.f, &ev.data2.f)` call, add
  `ev.data1.f += WoofIOS_ConsumeTouchTurn();`. Rationale: the touch
  overlay's relative-turn drag has no real mouse to move, so it can't
  reach `I_ReadMouse` through SDL's normal path —
  `SDL_GetRelativeMouseState()` reads an internal accumulator that only
  `SDL_SendMouseMotion()` (not public API) updates, and
  `src/i_video.c`'s `ProcessEvent` has no `SDL_EVENT_MOUSE_MOTION` case
  to relay a pushed event into it either. `WoofIOS_ConsumeTouchTurn()`
  (declared in `woof_ios.h`, engine-internal) drains and zeroes the
  shim's own accumulator every call, so the touch contribution folds
  straight into the same float `I_ReadMouse` already posts as `ev_mouse`
  — no separate event type, no truncation (both are `float`).
- `src/i_system.c` — added a `WOOF_IOS`-only `I_ResetErrorMessages()`:
  `I_ErrorInternal()` deliberately appends to its static `errmsg` buffer
  so nested errors within one exit sequence share a dialog, but across
  engine sessions in the same process that text is stale and would be
  prepended to the next session's first error dialog. Same block also
  adds a read-only `I_GetErrorMessage()` accessor (returns `errmsg`;
  empty string after a clean exit) so the host app can surface the
  engine's actual error text in its own alert after a session unwinds —
  SDL's `I_ErrorMsg` message box never fires in the iOS embedding. Both
  are declared via local `extern` in `woof_ios.c`, not in `i_system.h`.
- `CMakeLists.txt` (top-level) — added `find_package(Threads REQUIRED)`
  before `find_package(OpenAL REQUIRED)`: our Vendor-built OpenAL Soft's
  exported `OpenALTargets.cmake` links `Threads::Threads` in its interface
  without finding it itself, which is a generate-time error for any
  consumer that hasn't already resolved it (Homebrew's OpenAL config
  masks this on macOS). Confirmed still required on this tree. Harmless
  everywhere, so not gated by `if(IOS)`.
- `CMakeLists.txt` (top-level), `src/i_oalmusic.c` — FluidSynth (issue
  #607, for #596). `find_package(FluidSynth)` is `REQUIRED`, as SONiVOX's is:
  upstream's quiet find would drop the module from a build that asked for it.
  In `midi_modules`, `stream_fl_module` moves from first to **last**, after
  OPL3. `I_InitMusic` on a fresh config selects device 0, and
  `I_SetMidiPlayer` falls back to the first module that initialises, so in
  first place FluidSynth became the default whenever it had anything to play:
  measured for #596, a fresh config with a SoundFont in its folder, or with a
  WAD carrying a `SNDFONT` lump, played FluidSynth unasked. Last, it plays only
  when a player chooses one of its devices, and EAS stays device 0 and the
  fallback. `all_modules` keeps upstream's order: `I_OAL_RegisterSong` asks
  each module to open the song, and FluidSynth's refuses unless its synth is
  the one initialised.
- `src/i_flmusic.c`, `src/i_oalmusic.c`, `src/i_sound.c`, `src/woof_ios.c` /
  `src/woof_ios.h` — the FluidSynth device for player-supplied SoundFonts
  (issue #608, for #596). Each part is `WOOF_IOS`:
  - **One folder.** `GetSoundFonts` lists only the folder the app hands over
    with `WoofIOS_SetSoundFontDirectory` before each session
    (`Library/Application Support/SoundFonts/`), and nothing if none.
    Upstream also scans `D_DoomPrefDir()/soundfonts` (creating it),
    `/usr/share/...` and `$HOME/.local/share/...` (the Mac's own folders on
    the simulator) and `soundfont_dirs`, which is ignored here. Hidden files are
    skipped: the app copies a SoundFont into a `.partial-` file and renames it
    into place, so an interrupted copy must not become a device (review of
    PR #630).
  - **Lists per session.** Upstream builds `I_DeviceList`, `I_OAL_DeviceList`,
    `I_FL_DeviceList` and the SoundFont list once per process. Here SoundFonts
    come and go between sessions, and a `SNDFONT` WAD changes the list, so
    `I_InitMusic` frees and rebuilds them each session. That is safe because
    `M_LoadDefaults` has just given `midi_player_string` its own block, and
    the menu reads the list later, in `MN_InitMenuStrings`.
  - **No index fallback.** A saved device missing from the list no longer
    leaves the saved `midi_player_menu` index to choose. That index played
    whatever sat there now (another SoundFont: shown by
    `SoundFontSessionTests` with the fallback put back), and the engine then
    saved it over the player's choice. A missing FluidSynth choice
    plays the WAD's own `SNDFONT` lump if it has one; otherwise it plays
    SONiVOX EAS, by name. Any other unknown name plays EAS too.
  - **EAS by name.** `I_SetMidiPlayer` falls back to `SONiVOX EAS Wavetable`
    by name when the chosen device does not initialise (an unreadable
    SoundFont), before upstream's first-module-that-initialises loop.
  - **Choice kept.** A FluidSynth choice the session could not honour stays
    `midi_player_string` (`kept_choice`), so re-importing the SoundFont brings
    it back. The menu index shows what actually played. Only the player
    picking another device changes what is saved: `I_SetMidiPlayer`
    re-initialising the device already playing (the menu does this when
    FluidSynth Reverb or Chorus, or an OPL3 setting, changes) and any
    selection of a WAD's `FluidSynth: SNDFONT` leave it as it was. Saved,
    the SNDFONT name played SONiVOX in every later game without a notice
    (review of PR #620).
  - **Full names.** FluidSynth devices are named by the whole file name, not
    upstream's first 25 characters, so two SoundFonts sharing a prefix are
    two devices and `woof.cfg` and the app's notice name the right file. The
    engine menu shows a shortened copy (`I_DeviceDisplayList`, read by
    `mn_setup.c`'s `GetMidiPlayerStrings`). A name saved in the old 25-character
    form restores to the one SoundFont it begins, and is then saved in full.
    `src/m_config.c`: `M_LoadDefaults` reads `woof.cfg` lines into a
    1,152-byte buffer (upstream: 256) so a full name up to the 255-byte file
    limit (about 85 CJK characters) round-trips; upstream's read split such a
    line and the choice reloaded cut, every session (review of PR #620).
  - **No box.** `I_FL_InitStream` logs a SoundFont it cannot load instead of
    `I_MessageBox`, which held the session before it started.
  - **Dynamic sample loading.** `synth.dynamic-sample-loading` is on: only the
    samples presets use are loaded (FluidR3_GM's 148 MB: +54 MB over EAS
    instead of +159 MB, measured for #596).
  - **Reporting.** `WoofIOS_MusicFallback()` names the SoundFont a session
    could not use, for the app's notice, and
    `WoofIOS_MusicFallbackIsWADSoundFont()` says when it was a WAD's own SNDFONT
    lump. Both are reset at every session start in `WoofIOS_Run`, so a session
    that ends before its music starts reports nothing.
    `WoofIOS_DebugMusicState()` reports the device, format, fallback and saved
    name for `SoundFontSessionTests`, and `WoofIOS_DebugRequestMidiReapply()`
    re-initialises the device as the menu does, at a tic boundary: it installs
    `WoofIOS_TicHook`, which `d_loop.c` calls when set. Only the app's
    `#if DEBUG` seam calls the request, so a Release link dead-strips it and
    the hook stays NULL.

  The device order these rely on (EAS first, FluidSynth last) is checked by
  `Scripts/check-midi-module-order.sh`.
- `src/i_oalmusic.c`, `src/i_flmusic.c`, `src/d_main.c`, `src/woof_ios.c` /
  `src/woof_ios.h` — session cost counters (issue #612, for #596's device
  budgets). Each part is `WOOF_IOS`, always on, and read by the app through
  `WoofIOS_GetSessionCounters` after `WoofIOS_Run` returns, which resets them
  at its entry:
  - **Synth time.** Every `I_FillStream` call of the playing music device is
    timed with `SDL_GetTicksNS` (two clock reads per 4096-frame buffer, one
    buffer every 92.9 ms at FluidSynth's 44,100 Hz, 185.8 ms at EAS's 22,050):
    total time, frames, how long they play at the stream's own rate, buffers
    and the worst call, kept in two: `UpdatePlayer`'s refills while the song
    plays (the steady state, which can run the queue dry) and `StartPlayer`'s
    four fills at each song's start, made before the source plays, where
    dynamic sample loading reads the song's first samples.
  - **Underruns.** `UpdatePlayer` restarting a source in `AL_STOPPED` (its
    queue ran dry) counts one. `AL_INITIAL`, after `StartPlayer` rewinds the
    source, is a song's start and does not, and neither is the stop
    `I_OAL_StopSong` makes: it sets `player_stopping` before `alSourceStop`,
    since the music thread can see that stop before it is told to exit.
  - **Thread name.** The music thread is created as `WoofMusic` (upstream:
    unnamed), so `Scripts/profile-summary.py` can give its CPU from a trace.
  - **SoundFont load.** `I_FL_InitStream` times its load (reading a SNDFONT
    lump, or listing the folder, and `fluid_synth_sfload`) and counts it when
    it succeeds.
  - **First level frame.** The game loop stamps the first `D_Display` with
    `gamestate == GS_LEVEL`, measured from `WoofIOS_Run`'s entry.
- `textscreen/txt_fileselect.c` — `system()`/`fork()`-based external
  file-select dialogs (zenity/osascript) don't exist on iOS and `system()`
  is marked unavailable in the iOS SDK (hard compile error). On
  `TARGET_OS_IPHONE`, use the same "can't select files" stub as `_WIN32`
  and compile out the fork/exec helper.
- `src/m_misc.c` — licensing, not portability (PR #619, issue #614).
  Upstream's `M_strcasestr` is a Stack Overflow answer under CC BY-SA 3.0
  (its comment says so), a licence with no declared compatibility with
  this app's GPL-3.0. Under `WOOF_IOS` it is replaced by the C library's
  `strcasestr_l(haystack, needle, LC_C_LOCALE)`, and upstream's body stays
  in the `#else` branch so a re-vendor still merges cleanly. Same results
  for every input the callers pass (`M_StringReplace`/`M_StringReplaceWord`:
  obituary, menu and key-message strings with non-empty needles): both
  fold ASCII letters only, the C library pinned to the C locale and
  upstream's `tolower()` because nothing in the app changes `LC_CTYPE`
  (Woof sets only `LC_TIME`); both return the haystack for an empty needle
  and NULL when there is no match. `Scripts/test-m-strcasestr.sh` compiles
  this file with `WOOF_IOS` and pins those cases;
  `Scripts/check-bundled-notices.sh` reads Engine/woof/src with `WOOF_IOS`
  branches resolved, so the snippet coming back into the build fails it.
- `textscreen/txt_window.c` — `TXT_OpenURL()` uses `system()` (hard
  compile error on iOS). Added a `TARGET_OS_IPHONE` stub branch that
  logs instead; opening URLs is up to the host app.
- `src/midiout.c` — the `__APPLE__` CoreMIDI/DLS-synth backend includes
  `CoreAudio/HostTime.h`, which doesn't exist in the iOS SDK. Restricted
  that backend to `__APPLE__ && !TARGET_OS_IPHONE` so iOS falls through
  to upstream's existing DUMMY MIDI backend (music via the OpenAL/opl
  paths is unaffected).

- `src/kf_legacy.c` (new), `src/p_keyframe.h`, `src/p_saveg.h`,
  `src/g_game.c`, `src/CMakeLists.txt` — issue #339: Waddle 1.0-1.3 shipped
  the 798acebd snapshot, whose saves were BINARY keyframes stamped
  `"Woof 16.0.0"`; 16.0.0 final writes JSON under the same stamp and its
  legacy table stops at 15.0.0, so every pre-1.4 save was unloadable.
  `saveg_waddle13` names that format in `saveg_compat_t`, `g_game.c` lists
  the stamp, reads the snapshot's five custom-skill bytes and calls
  `P_UnArchiveKeyframeBinary()` (kf_legacy.c: the snapshot's kf_file.c read
  half, static, with the removed `player_t` weapon-switch enums consumed
  and `mobj_t.tint` defaulted to `NO_INDEX`). `DoLoadGameBinary` also
  refuses an unknown stamp outright instead of offering the forced-load
  prompt, since a forced parse of `saveg_indetermined` skips the
  `demo_version` byte and I_Errors in `G_ReadOptions`. Saving is unchanged
  (JSON). When re-vendoring: kf_legacy.c has no upstream counterpart and
  must survive the merge untouched; re-check the `saveg_compat_t` enum
  order and the `saveg_versions[]` entry.

- `src/i_video.c` — issue #527, a backport of upstream `ae2e5b3e` ("fix
  crash with non-standard-size STDISC", fabiangreffrath/woof#3023,
  2026-11-12), which postdates the pin. `I_InitDiskFlash` allocates a
  16x16 (scaled) buffer and drew the WAD's `STDISK` patch into it with
  `V_DrawPatch`, uncropped, so a PWAD with a larger `STDISK` wrote past the
  heap buffer at every video init. It now draws with
  `V_DrawPatchCropped(..., (crop_t){.width = 16, .height = 16})`, upstream's
  two lines verbatim and not under `WOOF_IOS`. One visible change comes
  with it, as upstream: `V_DrawPatchCropped` ignores the patch's offsets,
  and Freedoom's `STDISK` is 16x15 with topoffset -1, so the stock disk icon
  now draws one unscaled row higher than before. `OversizedDiskIconTests`
  loads a 64x64 `STDISK` over Freedoom. **Drop this entry when a Woof pin
  contains `ae2e5b3e`**: the merge then takes upstream's identical lines.

- `src/m_array.c` — issue #597, a backport of upstream `beceb3c6` ("fix
  array_delete", fabiangreffrath/woof#3077, 2026-12-01, for
  fabiangreffrath/woof#3075 "Wrong key bindings being cleared"), which
  postdates the pin. `M_ArrayDelete` moved the tail down from element `n`
  instead of element `i + n`, so `array_delete(v, i)` removed the right
  element only for `i == 0` (and for the last of two): deleting index 2 of
  `[0, 1, 2, 3, 4]` left `[0, 1, 1, 2]`. Nothing was read or written outside
  the array; the wrong elements survived. Its callers are `InputRemove`
  (m_input.c: unbinding the second of three inputs on an action unbound the
  third), `P_UnArchiveDirtyArrays` (p_dirty.c) and `JS_CloseOptions`
  (m_json.c). The `memmove` is now upstream's three lines verbatim and not
  under `WOOF_IOS`. `EngineArrayDeleteTests` runs the engine's function
  through `WoofIOS_DebugArrayDelete` (woof_ios.c, iOS-only; the app reaches
  it through `EngineArrayProbe`) for a first, middle and last index.
  **Drop this entry when a Woof pin contains `beceb3c6`**: the merge then
  takes upstream's identical lines. The seam and its test can stay.

- `src/deh_text.c`, `src/i_system.h` — issue #741, a backport of upstream
  `2e06c7fa` ("Fix crash with negative Dehacked Text parameters",
  fabiangreffrath/woof#3126, 2026-12-18, from
  chocolate-doom/chocolate-doom#1835), which postdates the pin.
  `DEH_TextStart` trusted the two lengths on a DeHackEd `Text` line:
  `Text -1 4` allocated `malloc(0)` and wrote the terminator one byte before
  it, `Text -5 4` asked for `(size_t)-4` bytes, got `NULL` and wrote through
  it, and neither result was checked. A negative length is now a parse error
  ("Parse error on section start", as for a malformed line) and both buffers
  come from `I_Malloc`, a new one-line macro over `I_Realloc` in
  `i_system.h`, which ends in `I_Error` instead of returning `NULL`. The
  whole upstream commit is taken, verbatim and not under `WOOF_IOS`.
  `PatchTextLengthTests` loads such patches with `-deh` and checks the
  warning and that the `Misc` section after the bad line still applies
  (`WoofIOS_DebugDehNow`'s `inithealth=`). It counts warnings through one
  iOS-only addition, kept under `WOOF_IOS`: `DEH_PrintMessage`
  (`src/deh_io.c`) counts its `VB_WARNING` calls, `DEH_ResetSession`
  restarts the count, and `WoofIOS_DebugDehNow` reports it as `dehwarn=`.
  **Drop this entry when a Woof pin contains `2e06c7fa`**:
  the merge then takes upstream's identical lines. The warning count and the
  test can stay.

- `src/v_patch.c` — issue #704, a backport of upstream `28e36f51` ("fix
  various PNG handling issues", fabiangreffrath/woof#3089, 2026-12-09),
  which postdates the pin. `DecodePNG` decoded a paletted PNG in its native
  bit depth, so one with 1, 2 or 4 bits per pixel filled
  `width * height * depth / 8` bytes (rows padded) and was then read as one
  byte per pixel, past the end of that heap buffer; `translate` had one
  entry per PNG palette entry and was indexed by pixel values, which may be
  larger; `V_CachePatchNum` ignored `spng_get_unknown_chunks`'s result and
  read a `grAb` chunk's data without checking it; and the RGB and RGBA sizes
  were `image_size / 3` and `/ 4`, never compared with the dimensions.
  **Taken: upstream's whole `src/v_patch.c` diff**, verbatim and not under
  `WOOF_IOS` (the diff applies to the pinned file unchanged): paletted
  images under 8 bits decoded as RGBA through libspng; a decoded size that
  is not `width * height * bytes_per_pixel` refused; dimensions of 0 or over
  16384 and unknown colour types refused; `translate` sized `PLAYPAL_SIZE`
  and identity-filled, the palette capped at 256 entries; the unknown-chunk
  call and chunk data checked, and the `grAb` offsets read with `memcpy`;
  `InitPNG` freeing its context on every failure; and the `PUT*` macros
  wrapped in `do { } while (0)`.
  **Three places differ from upstream on purpose (the third is below), each under `WOOF_IOS` with
  upstream's lines kept in the `#else`** (the flaws are still on upstream
  master, 2026-12-23, where `28e36f51` is the last commit to the file):
  1. *The tall-patch conversion in `V_LinearToTransPatch` stays the pinned
     one.* Upstream's rewrite sets `row_off = 255` at row 254 and lets the
     post of an opaque pixel there take it as its topdelta; 255 is the byte
     that ends a column, so every reader stops and a PNG 255 or more pixels
     tall with an opaque pixel at row 254 loses every row from 254 down
     (2x256 loses two rows, 2x512 loses 258). Where row 254 is transparent
     the counter wraps a row late, so a post that starts further down lands
     one row early for each 254 rows above it. The pinned loop converts
     these correctly, and it is not a crash fix either way.
  2. *A paletted PNG under 8 bits keeps its `tRNS` transparency.* Upstream
     asks libspng for RGBA without `SPNG_DECODE_TRNS`, so every pixel
     arrives opaque, while `V_CachePatchNum` has already taken the
     transparent PNG palette index as the colour key and the pixels that map
     to that number in the game's palette are the ones left out. Before
     `28e36f51` such a picture was garbage, with one exception that made
     this a regression: a 1-pixel-wide picture whose pixels are all index 0,
     transparent (a blank 1x1 placeholder), packs to zero bytes and was read
     correctly. Waddle passes `SPNG_DECODE_TRNS` for these and clears the
     colour key, so the RGBA branch finds the transparent pixels (alpha
     under 128, as for a true-colour PNG) and picks a key among the game's
     colours.
  **Also taken: `tnt1a0` going back from `.png` to `.lmp`**, upstream's
  13-byte file as it is, at the pinned tree's path
  (`base/all-all/sprites/`, with its `base/CMakeLists.txt` line). It is a
  crash-class fix, though upstream's message does not say so: `DummyPatch`,
  which stands a copy of `TNT1A0` in for every PNG `V_CachePatchNum`
  refuses, copies `W_LumpLength(TNT1A0)` bytes, the length of the lump as
  stored, out of the patch made of it. With the pinned 1136-byte PNG that
  read 1123 bytes past a 13-byte block for every refused PNG (cut short,
  no width, over 16384), and this backport sends more files that way. With
  the `.lmp` the two lengths are equal.
  3. *`DummyPatch` differs from upstream too* (under `WOOF_IOS`, upstream's
     lines in the `#else`), because the `.lmp` covers woof.pk3's `TNT1A0`
     only and a WAD may bring its own as a PNG. It copies `V_LumpSize()`
     bytes, the size of the patch, and records that as the refused lump's
     size; and when the lump being refused is `TNT1A0` itself it builds
     the blank 1x1 patch instead of asking for `TNT1A0` again, which
     upstream does without end until the stack runs out. Both are still so
     on upstream master, 2026-12-23.
  **Left, as neither is a crash fix:** the MinGW `PRINTF_ATTR` in
  `src/doomtype.h` and two log lines in `src/i_oalsound.c`.
  `PNGPatchBitDepthTests` loads PWADs holding a 4-bit paletted PNG, one
  whose pixels run past its palette, a 2x300 PNG, a 2-bit one with `tRNS`,
  a blank 1x1 1-bit one, refused PNGs beside a PNG `TNT1A0`, and a refused
  `TNT1A0`, and compares the patch the engine made of each through
  `WoofIOS_DebugPatchProbe` (woof_ios.c, iOS-only, read only when
  `WADDLE_TEST_PATCH_PROBE` is set; `Z_DebugBlockSize` in z_zone.c lets it
  say when a patch's block is longer than the patch). Its second case
  fails on each of upstream's behaviours 1 and 2, its third and fourth on
  3. **When a Woof pin contains `28e36f51`**, take upstream's files
  (`tnt1a0.lmp` then arrives at upstream's own path) and re-apply the three
  `WOOF_IOS` blocks, unless upstream has by then fixed them (run the
  test's last three cases against upstream's lines to find out); the two
  files left out come with the merge. Drop this entry only once the
  blocks are gone. The probe and its test can stay.

- `src/r_data.c`, `src/r_data.h`, `src/p_switch.c`, `src/p_spec.h`,
  `src/kf_file.c`, `src/kf_legacy.c`, `src/p_saveg.c` — issue #594: a save
  names every floor, ceiling and wall picture by its number in the flat and
  texture tables of the WADs it was made with, and the only check before a
  load is `G_Signature`, a sum over the saved map's own lumps, which a PWAD's
  map passes under any IWAD. Loaded under WADs with smaller tables (a game
  moved from Freedoom to a commercial IWAD), a number past the end of them
  reached the renderer: a wall's crashed in `R_GetColumn`
  (`texturewidth[tex]`), a flat's crashed in `V_CacheFlatNum` or ended the
  session in `I_Error` (`<n> >= numlumps`), by what `flattranslation[]` read
  past its end happened to hold. New
  `R_SavedFlatNum(num, fallback)` and `R_SavedTextureNum(num, fallback)`
  (r_data.c) return `num` when it indexes this game's tables and `fallback`
  when it does not, and every flat or texture number a loader reads goes
  through one. `R_SavedFlatNum` also refuses an in-range number whose lump
  has no picture (`R_FlatIsDrawable`: `numflats` counts the inner markers
  `F1_START`, `F2_END`, ..., zero-length lumps that `V_CacheFlatNum` returns
  as NULL and `R_DrawSpan` crashed on; a PNG flat shorter than `FLATSIZE`
  is allowed, recognised by `fmt_size` once `V_CacheFlatNum` has decoded it
  and by its signature read with `W_ReadLumpSize` before that, never through
  `lumpcache[]`, which holds the decoded pixels or would hand raw PNG bytes
  to the renderer) and keeps `NO_TEXTURE` (-1), a flat the WADs lack, as the
  loaders did before. The numbers: `floorpic`, `ceilingpic`, `toptexture`, `bottomtexture`,
  `midtexture` (fallback: the level's own, from `P_SetupLevel`, which is what
  upstream's `[crispy]` flat guard in p_saveg.c already kept), a dirty side's
  clean textures (the level's own; `UnArchiveDirty` runs before
  `UnArchiveWorld`), a floor or ceiling mover's `texture` (the sector's
  current flat, or `NO_TEXTURE` with no sector) and a button's `btexture` (`P_SavedButtonTexture`,
  p_switch.c: the texture now on that part of the line, so the switch stays
  as it is). kf_file.c passes the JSON integer, not the `short` it is stored
  in, so `65536 + n` is refused rather than narrowed to `n`. p_saveg.c keeps
  upstream's flat guard as it is (it also checks the lump's length) and gains
  the rest. Not under `WOOF_IOS`: nothing here is about iOS, upstream master
  (checked 2026-11-30) reads the same numbers unchecked, and the fix belongs
  there. `SaveSurfaceNumberTests` covers kf_file.c and kf_legacy.c, walls,
  flats past the end and marker flats each, and `NO_TEXTURE` kept, PNG flats
  on an unmodified save, reading the result through
  `WoofIOS_DebugSurfaceState` (woof_ios.c, iOS-only) and the count
  `R_SavedSurfaceFallbacks` keeps; p_saveg.c's lines have no test, because nothing in the repo can
  write a Woof 15 or older save. When re-vendoring: if upstream has guarded
  these reads itself, take upstream's and drop this entry; otherwise re-apply
  at each read (`grep -n 'R_Saved\|P_SavedButtonTexture' src/`), and check
  any flat or texture number a new upstream thinker saves.

### Task 10: quit/relaunch stale-global fixes

`WoofIOS_Run` may run more than once in the same process (Task 9's
autoquit → `I_SafeExit` → `longjmp` unwind returns to the host app, which
can call it again). Everything below `WoofIOS_Run`/`D_DoomMain` was
written assuming a real process exit ends its lifetime, so several
module-level statics that outlive one `WoofIOS_Run` call and get
re-populated by the next needed WOOF_IOS-only resets or re-registration
guards. Found via the Task 10 XCUITest (cycle 2 first failed with
`Engine exited: -1`; diagnosed from the app's captured stdout/stderr in
the `.xcresult` diagnostics bundle — `xcrun xcresulttool export
diagnostics --path <result>.xcresult --output-path <dir>
--test-plan-run-id 0`, since fprintf output doesn't reach `log stream`).
Two independent bugs, fixed minimally and `#ifdef WOOF_IOS`-guarded
throughout (zero behavior change on other platforms, where `D_DoomMain`
only ever runs once):

- `src/w_wad.c`, `src/w_zip.c`, `src/w_file.c` — first observed failure:
  `mz_zip_reader_extract_to_mem failed` a couple seconds into cycle 2.
  `lumpinfo`/`wadfiles`/`numlumps` (w_wad.c) and each WAD-source module's
  own directory (`archives` in w_zip.c, `descriptors` in w_file.c) are
  realloc-backed arrays (m_array.h) or module-private tables that
  `W_InitMultipleFiles()` appends to on every session but nothing ever
  cleared. A second session's fresh entries landed *after* the first
  session's stale ones instead of replacing them: `wadfiles[0]` (read
  all over `d_main.c`/`g_game.c` as "the IWAD name") stayed pinned to the
  first session's entry, and a lump lookup landing on a stale
  `lumpinfo` entry dereferenced a `w_zip.c` archive already torn down by
  `mz_zip_reader_end()` — hence the extract failure. Fixed by having each
  module's existing `Close()` (already registered via `I_AtExitPrio(...,
  true /* run_on_error */, ..., exit_priority_last)`, so it always runs
  before the next session, even after an `I_Error`) fully free and reset
  its own arrays, and having `W_Close()` do the same for `lumpinfo`/
  `wadfiles`/`numlumps`.
- `src/m_config.c`, `src/mn_setup.c` — second failure, after the above:
  `I_Error("Could not find config variable ...")` reading garbage bytes
  as a key name. `M_InitConfig()` rebuilds the `defaults` array (also
  m_array.h) from scratch every session by design of the fix above's
  first draft, but `MN_InitDefaults()` (mn_setup.c) performs a
  *destructive, one-time* conversion: it overwrites each menu item's
  `var.name` (a string) with `var.def` (a `default_t*` into `defaults`)
  through a union. Rebuilding `defaults` a second time orphaned those
  pointers, and re-running `MN_InitDefaults()` (which also runs every
  `D_DoomMain()`) tried to read the already-overwritten union back out as
  a string. Since the bound variable addresses and the menu/config
  metadata describing them never change across sessions in the same
  process, the correct fix is not to reset and rebuild — it's to guard
  both `M_InitConfig()` and `MN_InitDefaults()` to run their
  (idempotent-only-once) registration exactly once per process; the
  per-session `M_LoadDefaults()` call (unguarded, naturally idempotent)
  still re-applies the saved config every session.
- `src/woof_ios.c` — third failure (fix round 1), exposed only after the
  above two were fixed and the gate was hardened to require each session
  to survive its full autoquit window: session 2 exited cleanly (code 0)
  ~2 s in, *before* entering the title/demo loop, so the relaunch cycle
  "passed" while the second session was actually dead. Diagnosed with a
  temporary `SA_SIGINFO` probe: the XCUITest harness (`xcodebuild`;
  `si_pid` = its pid, `si_code` = `SI_USER`) delivers a stray SIGTERM to
  the app-under-test moments after the second session's SDL window
  appears. SDL3's default signal handling (`SDL_quit.c`) converts SIGTERM
  into `SDL_EVENT_QUIT` — a desktop graceful-quit convention with no
  counterpart on iOS (apps get lifecycle callbacks and SIGKILL, never a
  polite SIGTERM) — and the engine obligingly quit. Fix: `WoofIOS_Run`
  sets `SIG_IGN` for SIGTERM for the duration of each session (installed
  *before* `SDL_Init`, which also stops SDL claiming the signal:
  `SDL_EventSignal_Init` only overrides a `SIG_DFL` disposition) and
  restores the previous disposition on unwind, so process teardown
  outside a session behaves normally. In-app quits are unaffected (they
  push `SDL_EVENT_QUIT` directly). Residual risk: a harness SIGTERM
  landing in the sub-second gap *between* sessions would kill the process
  (default action); not observed — it has only ever arrived while a
  session was running. This file is iOS-only, so no `WOOF_IOS` guard is
  needed.
- `src/woof_ios.c` — fourth instance of the same hazard, caught in review
  during Plan 3 Task 1 (fix round 1) rather than by the XCUITest: the
  touch-control shim's own statics (`touch_joystick`, `touch_joystick_id`,
  `touch_turn_accum`) outlive a session the same way everything above
  does. `SDL_Quit`'s exit handlers free every open joystick — including
  the virtual gamepad `touch_joystick` points at — before
  `WoofIOS_ExitUnwind` ever runs, so by the time the next
  `WoofIOS_Run` starts, `touch_joystick` is dangling, not just detached.
  `WoofIOS_DetachTouchGamepad()` now checks `SDL_WasInit(SDL_INIT_JOYSTICK)`
  first and only nulls its statics (skipping `SDL_CloseJoystick`/
  `SDL_DetachVirtualJoystick`) when the subsystem is already torn down,
  and `WoofIOS_Run`'s unwind branch (`code != 0`, right after restoring
  the SIGTERM disposition) explicitly resets `touch_joystick`,
  `touch_joystick_id`, and `touch_turn_accum` so the next session's
  `WoofIOS_AttachTouchGamepad` attaches fresh. This file is iOS-only, so
  no `WOOF_IOS` guard is needed here either.
- `src/d_demoloop.c` — fifth instance, and the one behind a confirmed
  TestFlight crash (build 2, `EXC_CRASH (SIGABRT)` /
  `POINTER_BEING_FREED_WAS_NOT_ALLOCATED` in `D_SetupDemoLoop` → `D_DoomMain`
  → `WoofIOS_Run`, on a user's 2nd+ play in one launch). The file-scope
  `demoloop` (`m_array`, `m_array.h`) / `demoloop_count` globals outlive a
  session. On the common path `D_GetDefaultDemoLoop` assigns `demoloop` to a
  *static* C array (`demoloop_registered/retail/commercial`); that array is
  never reset. Session 1 never runs `D_CheckPrimaryLumps` — `demoloop` is
  still NULL when it's tested (no `DEMOLOOP` lump to parse), so the default is
  installed *after* the lump check. Session 2 re-enters with `demoloop` still
  pointing at that static array, so `if (demoloop)` is now true and
  `D_CheckPrimaryLumps` runs on it; if the current IWAD is missing one of the
  default demoloop's primary lumps it calls `array_free(demoloop)` — an
  `m_array` free of memory located *before* the static array (the `m_array`
  header sits ahead of the data pointer) → the abort. (An `array_push` onto
  the stale static would corrupt the same way when a `DEMOLOOP` lump is
  present.) Reproduced by playing a retail/commercial IWAD that *has* DEMO4
  (e.g. bundled Freedoom, leaving `demoloop_count == 7`) then Doom II (no
  DEMO4): `D_CheckPrimaryLumps` walks all 7 entries, finds DEMO4 missing at
  index 6, and frees the static array. Fixed with a `WOOF_IOS`-guarded
  per-session reset at the top of `D_SetupDemoLoop` (free `demoloop` only when
  it's a heap array, then NULL `demoloop`/`demoloop_count`), tracked by a new
  `demoloop_dynamic` flag set right after the parser's `array_push` and
  cleared at every `array_free(demoloop)` — so a static default never inherits
  it and only a heap `m_array` is ever freed. Regression:
  `WaddleUITests/DemoLoopReplayTests` (skips when Doom II isn't provisioned;
  copyrighted, not in CI).
- `src/i_rumble.c` — sixth instance, uncovered while verifying the
  `d_demoloop.c` fix above: with demoloop no longer aborting first, session 2
  reached `I_InitSound` → `I_OAL_CacheSound` → `I_CacheRumble` and
  segfaulted (`EXC_BAD_ACCESS`, NULL deref) inside the FFT peak analysis.
  `InitFFT` caches its allocated `fft.*` buffers keyed by a function-local
  `static int last_rate`. Each session's exit runs `I_ShutdownRumble` →
  `FreeFFT`, which frees and NULLs `fft.setup/in/out/window` but cannot reach
  that guard; on the next session the first cached sound usually has the same
  sample rate, so `last_rate == rate` still held and `InitFFT` skipped
  re-allocating, leaving `CalcPeakFFT` to dereference the freed (NULL)
  `fft.in`/`fft.out`/`fft.window`. Rumble caching runs whenever
  `I_GamepadEnabled()` (i.e. `joy_enable`, on by default) is set, so this
  would have become real users' *new* 2nd-play crash the moment the demoloop
  abort was removed. Fixed by `WOOF_IOS`-guarding the early-return to also
  require `fft.setup` non-NULL (`if (last_rate == rate && fft.setup)`), so a
  session whose buffers were freed re-initialises regardless of the cached
  rate. Zero behaviour change off iOS: `last_rate == rate` only ever holds
  with `fft.setup` already allocated there (FreeFFT runs only at process
  shutdown, after which nothing calls `InitFFT` again).

- `src/mn_menu.c`, `src/woof_ios.c` -- seventh instance (issue #253), the
  first one visible without a crash: `M_Init()` edits its file-scope menu
  tables in place per gamemode -- `MainMenu[readthis] = MainMenu[quitdoom]`,
  `MainDef.numitems--`, `MainDef.y += 8`, `EpiDef.numitems--` (for any
  `gameversion < exe_ultimate`, which Freedoom Phase 2 is), the `ReadDef1`/
  `ReadDef2` rebinding -- and never restores them. Measured on the simulator
  and on a Revyl device: every commercial session took one entry off the main
  menu and shifted it 8 px down, for itself and every later session; a retail
  game played after two commercial sessions showed four main-menu entries (no
  Read This!, no Quit Game) and two of its four episodes. `EngineSmokeTests`
  never saw it because it replays Freedoom Phase 1, and the retail branch is
  the one branch of `M_Init()` with no cumulative edit. Fixed with a
  `WOOF_IOS`-only `MN_ResetMenuTables()` that snapshots `MainMenu`, `MainDef`,
  `EpisodeMenu`, `EpiDef`, `EpiMenuMap`/`EpiMenuEpi`, `EpiCustom`, `NewDef`,
  `ReadMenu1`, `ReadMenu2` (rebound to `M_ExtHelp` by `M_InitExtendedHelp()`
  when a session has `HELP01`), `ReadDef1`, `ReadDef2` and `bigfont_priority`
  on its first call and restores them on every later one (freeing a previous
  UMAPINFO's `strdup`'d episode names first, and the previous session's FON2
  glyphs through `MN_ResetFon2()` in `mn_font.c`, which upstream loads once
  per process and never frees), called from `WoofIOS_Run` before
  `D_DoomMain()`. `w_wad.c`'s lump priority counter, a function-local static
  that kept climbing across sessions, is now file-scope and restarts in
  `W_Close()`, so a remembered priority compares against the list it came
  from. Not inside
  `M_Init()`: `G_ParseMapInfo()` populates the episode tables from the current
  session's UMAPINFO before `M_Init()` runs. A `DEBUG`-gated
  `WoofIOS_DebugMenuGeometry()` exposes the four table values so
  `WaddleUITests/MenuStateAcrossSessionsTests` can assert on them after each
  session; the string ends with `bigfont=<priority>`, which the same test
  requires to be equal across two sessions of one game.

- `src/d_main.c`, `src/woof_ios.c`, `src/woof_ios.h` -- the enumerator for
  this whole section. `WoofIOS_DebugGlobalsCheckpoint()` (no-op unless
  `WADDLE_DEBUG_GLOBALS_DIFF` is in the environment) is called from a
  `WOOF_IOS`-guarded block right after `D_StartGameLoop()`, once per session,
  after every init step and before the first tic. It snapshots the writable
  data sections (`__DATA`/`__DATA_DIRTY` `__data`, `__bss`, `__common`) of the
  image the engine is linked into and, from the second session on, prints a
  `GLOBALDIFF` line per byte range that changed since the previous session.
  `Scripts/globals-diff.py` maps those to variable names through the image's
  DWARF (which is why `Scripts/build-engine.sh` now builds with `-g`) and
  `WaddleUITests/GlobalsDiffProbeTests` drives the sessions. Two sessions of
  one game list state that leaks between sessions; game A then game B lists
  what depends on the previous game -- the list is candidates to read, not a
  verdict: tic counters, RNG state and heap pointers differ legitimately.

- `src/d_main.c`, `src/dsdh_*.c`, `src/deh_strings.c`, `src/st_stuff.c`,
  `src/s_sound.c`, `src/woof_ios.c`/`.h` -- the eighth through fourteenth
  instances (issue #266), found by classifying the list above rather than
  from a crash; `docs/engine-session-globals.md` has every variable and why.
  `D_ResetSessionState()` (d_main.c, called from `WoofIOS_Run`) clears
  `fast_exit`, the wipe state (`wipegamestate`, `screen_wipe_internal`),
  `D_Display`'s memory of the previous frame (its function-local statics are
  hoisted to file scope under `WOOF_IOS` for this), the demo-loop cursor
  including `demoloop_prev` (a pointer into the previous session's loop, read
  by the first `D_DoAdvanceDemo`), and the `autoload_paths` array that
  `PrepareAutoloadPaths` appended to every session. Each `DSDH_*Init` frees its
  `translate` hashmap, which otherwise handed back the previous session's
  indices without growing the freshly reset array (`num_sfx` 811 in session
  1, 700 after: indices past the end of `S_sfx`). `DEH_ResetColorStrings()`
  clears the colorized-message table `ST_InitWidgets` appends to;
  `LoadFacePatches` frees its arrays before appending; `S_ResetSessionMusic()`
  (s_sound.c) restores the pristine `S_music` table and clears `mus_playing`,
  which otherwise made a session that opened on the previous session's last
  track skip starting it. `WoofIOS_DebugSessionStartState()` reports all of it
  as captured at the diff's checkpoint, and
  `WaddleUITests/SessionStartStateTests` requires it to match across sessions.
  What the Freedoom sequence cannot make fail is tracked, not fixed: #268
  (automap, HUD and SDL-object state), #269 (per-session memory growth), #270
  (DEHACKED tables, including `deh_strings.c`'s substitution hash table).
  The same checkpoint reads what the process does with the six signals that
  are a crash (`WoofIOS_DebugSignalDispositions()`, issue #750): upstream's
  `I_Signal()` is called only from the `i_main.c` this build leaves out, it
  must stay uncalled so that iOS writes the crash report, and
  `WaddleUITests/CrashSignalDispositionTests` requires every one to be the
  default. A re-vendor that brings a new caller of `I_Signal()`, or a signal
  handler of another kind, fails it.

- `src/p_setup.c`, `src/g_compatibility.c`, `src/m_arena.c` -- memory that
  grew with every session (issue #269). `P_Init` reserved five fresh playsim
  arenas each session (352 MB of address space) and never released the last
  five; under `WOOF_IOS` it now clears and reuses them, since nothing is loaded
  at that point and releasing the regions would leave any stale pointer into
  them aimed at unmapped memory. It also frees the previous `seenstate_tab`
  before allocating the next. `G_ParseCompDatabase` frees the previous
  session's records before appending this session's. `M_DebugArenaReservedMB()`
  and `G_DebugCompDatabaseSize()` feed the `arenas=` and `compdb=` fields of
  `WoofIOS_DebugSessionStartState()`. Not fixed: the zone's PU_STATIC blocks,
  about 1.6 MB per session, which need every holder audited first (#269).

- `src/r_data.c`, `src/r_main.c`, `src/r_things.c`, `src/r_tranmap.c`,
  `src/r_voxel.c`, `src/z_zone.c` -- the renderer half of that zone growth
  (#269). Tracing every block's allocation site showed which session-1 zone
  blocks were still alive at session 2's checkpoint: 3021 KB, most of it
  tables the renderer re-allocates every session. Under `WOOF_IOS` each init
  now frees its own previous block before allocating the next:
  `R_InitTextures` (every per-texture table, composites first, since each
  composite names `&texturecomposite[i]` as its zone owner), `R_InitFlats`,
  `R_InitSpriteLumps`, `R_InitColormaps` (the array; the lumps stay cached),
  `R_InitLightTables`, `R_InitTranMap` (the generated maps, never a TRANMAP
  lump), `R_InitSpriteDefs` and `VX_Init` (both remember the sprite count they
  allocated for, because `num_sprites` is already the next session's).  A session can end in `I_Error` part-way through any of these (a malformed
  texture directory, say), so each free is bounded by what was actually
  allocated and zeroed, and every freed global is NULLed before the next
  allocation: `R_InitTextures` zeroes its pointer tables as soon as they
  exist and counts them in `texture_slots`, and `VX_Init` does the same for
  `all_voxels`. `WADDLE_DEBUG_FAIL_TEXTURES` (test-only, `r_data.c`) injects
  that failure; without the bounds, the session after it crashed. What
  survives is 1004 KB, mostly the lump cache. Freeing that in `W_Close` was
  tried and reverted: stale lump pointers from the previous session (the
  automap's `marknums` through the stale `stopped` flag, for one) are passed
  back to `Z_ChangeTag` in session 2, and session 2 died with "an owner is
  required for purgable blocks" and "freed a pointer without ZONEID". The
  leaked blocks were what kept those pointers harmless, so the lump cache waits
  for the holders to be audited (#268, #269). `Z_DebugUnownedKB()` feeds
  `WoofIOS_DebugSessionStartZoneKB()`, which `SessionStartStateTests` bounds
  across two title-only sessions. Checked under AddressSanitizer as well (engine
  and app instrumented; ten sessions across the smoke, menu-table and
  session-start tests, no report); `GlobalsDiffProbeTests` cannot run under it,
  because the probe's whole-section `memcpy` crosses ASan's global redzones.
- `src/am_map.c`, `src/st_widgets.c`, `src/st_stuff.c`, `src/r_data.c`,
  `src/i_input.c`, `src/i_rumble.c`, `src/i_video.c`, `src/woof_ios.c`/`.h`
  -- automap, HUD, rewind and SDL-object state the next session read before
  rewriting it (issue #268). `AM_ResetSessionState()` resets `AM_Start`'s
  `lastlevel`/`lastepisode` (hoisted to file scope under `WOOF_IOS`; while
  they matched, a later game's map of the same number kept the previous map's
  automap bounds and zoom), `stopped` (a session that quit with the automap
  started made the next `AM_Start` run `AM_Stop` on the previous session's
  `marknums`), `AM_ApplyColors`' `first_time` (hoisted likewise), and frees
  `amdef`. `ST_ResetSessionMessages()` clears the previous session's last
  message (and `st_msg_elem`, until Woof 16 removed it); `ST_ResetSessionStatusbar()` NULLs `statusbar`,
  which `I_InitGraphics` read before it was rewritten; `G_ResetRewind(true)`
  drops the previous session's keyframes; `R_ResetSessionColormaps()` frees
  the array `R_InvulMode` wrote through before `R_Init`; `skipblstart` goes
  back to false. `I_ShutdownGamepad`, `I_ShutdownRumble` and
  `I_ShutdownGraphics` now clear the gamepad, rumble state and texture SDL has
  just destroyed; `I_ShutdownRumble` does so on its early return too, when
  gamepad support was switched off after its channels were allocated. `WoofIOS_DebugSessionEntryState()`, captured just before
  `D_DoomMain()`, reports all of it, and `SessionStartStateTests` requires the
  fresh-process string for every session; `WoofIOS_DebugAutomapBounds()`
  backs `testAutomapBoundsAreEachMapsOwn`. Still open in #268: `negonearray`,
  `p_dirty`'s `levels` and `G_ApplyLevelCompatibility`'s saved options.

- `src/deh_main.c`, `src/deh_strings.c`, `src/deh_bex_partimes.c`,
  `src/m_cheat.c`, `src/d_demoloop.c`, `src/woof_ios.c`/`.h` -- DEHACKED
  patches that outlived the session that applied them (issue #270). DEHACKED
  (a PWAD's lump, `-deh`, or the IWAD's own: Freedoom's patches weapons, cheats
  and par times) runs once per session and patches tables in place.
  `DSDH_*Init` already rebuilds states, mobjinfo, sounds and sprites, and
  `S_ResetSessionMusic` restores `S_music`. `DEH_ResetSession()`, called
  from `WoofIOS_Run`, restores the rest from snapshots taken before the
  first session: `weaponinfo`, `clipammo`/`maxammo`, the `deh_*` misc values
  and flags, the cheat sequences (freeing the heap copies a Cheat section
  made), the BEX par times, the default demo loops (`DEH_MUSIC_LUMP`, `HELP2`,
  `DMENUPIC`), the string-replacement table, and the `-deh` file list, whose
  counter `AddDEHFileName` kept in a function-local static. It also clears
  `deh_initialized`, so each session's `DEH_Init` re-reads `-nocheats`.
  `WoofIOS_DebugSessionEntryState()` gains `dehtab dehstr dehfiles cheats pars
  dloop`, and `WoofIOS_DebugDehNow()` reads them live. The app's
  `WADDLE_TEST_DEH_TEXT`/`WADDLE_TEST_DEH_SESSIONS` (debug builds) load a patch
  with `-deh` into chosen sessions, so `SessionStartStateTests` checks a modded
  session followed by a plain one without a PWAD fixture.

- `src/w_wad.c`, `src/st_sbardef.c`, `src/st_widgets.c`, `src/st_stuff.c`,
  `src/hu_crosshair.c`, `src/i_pcsound.c`, `src/z_zone.c` -- the lump cache
  (issue #269). `W_Close` now `Z_Free`s every cached lump and patch, then the
  `lumpcache` array; each session used to orphan the previous session's
  (measured: 14 MB per title-only session with Freedoom). That needed every
  lump-pointer holder that outlives a session reset first. #277 had done the
  automap, `colormaps` and `statusbar`. Under ASan the next one crashed every
  multi-session test: `st_sbardef.c`'s `numberfonts`/`hudfonts` grow per
  session and are searched first-match by name, so `ST_Init` gave session 2
  the first session's fonts and `MN_SetHUFontKerning` read their freed
  glyphs. `ST_ResetSbarDefFonts()` empties both. A static audit added three
  holders no test reaches: `st_time_elem`/`st_cmd_elem` with `UpdateStatusBar`'s
  `oldbarindex` (hoisted under `WOOF_IOS`), the crosshair patch
  (`HU_ResetSessionCrosshair`), and the PC-speaker's current sound (cleared in
  `I_PCS_ShutdownModule`). `Z_DebugOwnedKB()` feeds
  `WoofIOS_DebugSessionStartLumpsKB()`, which `SessionStartStateTests` bounds
  across two title-only sessions.

- `src/p_dirty.c`, `src/g_compatibility.c`, `src/p_setup.c` -- the last of
  issue #268. `P_ResetSessionDirtyLevels()` empties `p_dirty`'s archive of
  completed levels, which grew per session and which
  `P_UnArchiveDirtyArrays` searches first-match by episode and map: a later
  session's rewind on a map of the same number applied an earlier session's
  line and side changes through pointers into a reused world arena.
  `G_ResetSessionCompatibility()` clears `G_ApplyLevelCompatibility`'s
  `restore_comp` (its statics hoisted under `WOOF_IOS`), which otherwise put an
  earlier session's `comp[]` and `demo_version` back on the next session's
  first level. Neither is reachable from a Freedoom session, so two test-only
  hooks reach them: `WADDLE_DEBUG_ARCHIVE_LEVEL` archives the level at the end
  of `P_SetupLevel`, and `WADDLE_DEBUG_COMPDB_MATCH` makes COMPDB's first
  record match. The entry readout gains `dirtylv=` and `compres=`, and
  `WoofIOS_DebugLevelStateNow()` reads them live. `negonearray` needed nothing:
  `R_InitSprites`' stale write lands in its own still-allocated block, at the
  width that block was sized for.

- `src/i_input.c`, `src/mn_menu.c`, `src/woof_ios.c`/`.h` -- input telemetry
  for the in-game debug HUD, added to explain why a Revyl farm device could
  open the menu from the overlay's menu button but neither USE nor the
  virtual stick did anything in it. `WoofIOS_DebugInputState()` composes
  `pad=<name> <virtual|foreign|none> pads=<count>[names] btn=<events> ly=<left
  stick Y> lypk=<its peak since the pad was opened> vly=<value the overlay
  wrote> ab=<axis-derived presses> mv=<menu moves> menu=<item|off>`
  from `WOOF_IOS`-only accessors: `I_DebugGamepadName/ID/Count()` (which
  gamepad `I_OpenGamepad` has open -- the engine reads stick axes only from
  that one, while button events arrive from any gamepad SDL has open),
  `I_DebugGamepadButtonEvents()` (incremented in `UpdateGamepadButtonState`,
  i.e. counted where a gamepad button becomes an engine event; reset per
  session from `WoofIOS_Run`), and `MN_DebugMenuCursor()` (`itemOn` while
  `menuactive`). `WaddleUITests/DebugHUDInputTelemetryTests` parses the
  segment in the simulator; `.revyl/tests/menu-input-telemetry` reads it off
  the device. What the strip showed was `pad=Gamepad foreign pads=2`: the
  phantom MFi controller that GameController reports under automation (and
  on Revyl's farm) is opened by `I_InitGamepad` before the overlay's virtual
  pad exists, and `I_OpenGamepad` keeps its first choice, so the overlay's
  buttons arrived but its axes never did. `I_SelectGamepad()` (`WOOF_IOS`)
  closes the active gamepad and opens a given one; `WoofIOS_SelectTouchGamepad()`
  applies it to the virtual pad, and `OverlayPresenter` calls that whenever
  the overlay is the intended input. See
  `docs/learnings/engine-reads-axes-from-the-first-gamepad.md`.

- `src/m_config.c`, `src/mn_internal.h` -- `M_LoadDefaults` strdup'd a fresh
  block for every string default and never freed the last session's, so all
  12 leaked each session (issue #39). Upstream runs it once per process; the
  guarded `M_InitConfig` above is why it runs every session here. The block
  `M_LoadDefaults`/`M_ParseOption` last allocated is recorded in a `WOOF_IOS`
  field, `default_t.loaded_string`, and freed before the next `strdup`, in
  both functions (`M_ParseOption`'s upstream `free(*dp->location.s)` is
  replaced too). It is NOT `*location.s` that gets freed: `I_SetMidiPlayer` leaves
  `midi_player_string` on a music module's device-list entry and the #116
  migration in `I_InitMusic` sets it to a string literal, so freeing the
  variable would free memory the config code never owned. The field is NULL
  on the first call, which is the first-session guard. A WAD-modified
  default's `orig_default.string` stays allocated because `M_SaveDefaults`
  may still write it out. `M_DebugStringDefaultsLive()` counts at the
  allocation and free sites and feeds `cfgstr=` in
  `WoofIOS_DebugSessionStartState()`, which `SessionStartStateTests` pins
  at 13 (12 until FluidSynth was compiled in and bound `soundfont_dirs`, #607).

- `src/w_zip.c` -- a `.wad` at the root of a zip or pk3 is decompressed by
  `AddWadInMem` into a `malloc`'d buffer that its lumps point into
  (`lumpinfo_t.data`). Upstream never frees it, and three of the function's
  `I_Error`s (extract failure, short header, bad IWAD/PWAD id) abandon it before
  any lump does. Both leaked once per session here, where `I_Error` ends the
  session rather than the process (issue #38). The three error paths now free
  the buffer first. Once the header checks pass, the buffer goes on a
  `WOOF_IOS` list that `W_ZIP_Close` frees. That also covers the lump-range
  `I_Error` inside the loop, because `W_Close` runs on error and `D_DoomMain`
  registers it before loading any file. Only `W_ReadLump` reads
  `lumpinfo_t.data` (a `memcpy`), so no pointer into the buffer outlives
  `W_Close`. `W_ZIP_DebugWadBuffers()` counts at the malloc and free sites and
  feeds `WoofIOS_DebugZipWadBuffers()` (`zipwads=<live>/<total>`), which
  `SessionStartStateTests.testWadsInsideZipsAreFreedAfterEverySession` reads
  after a valid zip, each of the four error paths and a valid zip again. It
  read 1/1 to 6/6 before the fix. See
  `docs/learnings/i-error-ends-the-session-not-the-process.md`.

- `src/woof_ios.c` / `src/woof_ios.h` (issue #48) -- the touch shim counts
  its writes per control beside the aggregate `touch_event_count`: one slot
  per SDL gamepad button and axis plus the turn injections, incremented at
  the same write sites, reset with the aggregate at session start.
  `WoofIOS_DebugTouchButtonWrites`/`AxisWrites`/`TurnWrites` read them, and
  `WoofIOS_DebugTouchWrites()` renders the non-zero ones as one line
  (`touchWrites: b0:2 turn:0`), shown after a session under
  `WADDLE_DEBUG_INPUT_COUNTS`. `TouchControlsTests` uses it to assert that a
  USE tap wrote SOUTH twice and nothing else, and that a stick drag wrote
  axes and no button -- which the aggregate could never say.

- `src/p_map.c`, `src/p_map.h`, `src/g_game.c`, `src/woof_ios.c` /
  `src/woof_ios.h` (issue #114) -- auto-use. `P_AutoUseLineAhead(player)`
  in p_map.c is `P_UseLines`' traverse without its side effects: it returns
  the first special line within USERANGE that is not behind a blocked
  opening, or NULL, and activates nothing. `G_BuildTiccmd` (WOOF_IOS) probes
  every tic the player is alive in a level and pulses BT_USE when auto-use
  is enabled, the command moves forward, that line differs from the last one
  auto-used, and neither this command nor the previous one carried BT_USE
  (P_PlayerThink uses only on the down edge, so a line remembered under a
  held USE would never be used). The memory clears when nothing is ahead
  (whether or not the player is moving, so turning away re-arms it) and on
  every level load (P_SetupLevel rebuilds lines at reusable addresses), so a
  door is used once per approach rather than toggled every tic, and a switch
  is flipped once. The probe does not classify specials -- P_UseSpecialLine's 151 cases stay the
  one authority -- so a walk-over special ahead costs one silent no-op press.
  `WoofIOS_SetAutoUse(bool)` is the switch (default off; OverlayPresenter
  turns it on with the overlay and off when physical input hides it), and
  `WoofIOS_DebugAutoUseState()` reads `autoUse: enabled=<0|1> presses=<n>`.

- `src/g_game.c`, `src/woof_ios.c` / `src/woof_ios.h` (issue #304) --
  `G_ResetSessionPlayers()` zeroes `players[]` in WoofIOS_Run's per-session
  reset block. Upstream never needs it: G_PlayerReborn preserves `cheats`
  (and the `visitedlevels` pointer) through its memset so cheats last the
  life of the process, and a desktop new game is a new process. Here a new
  game is a new in-process session, so a tester's iddqd was still on at the
  start of a different game and `visitedlevels` pointed into freed memory.
  `G_DebugPlayerCheats()` feeds `pcheats=` in the session-entry readout and
  `WoofIOS_DebugPlayerCheatsNow()`; the `WADDLE_TEST_TYPE_<n>` seam
  (OverlayPresenter) types text through `WoofIOS_InjectChar` so a UI test can
  enter a cheat without a four-finger tap.

- `src/woof_ios.c` / `src/woof_ios.h` (issue #113) -- `WoofIOS_InjectKey(key,
  down)` posts one edge of a held key by Doom key code, and
  `WoofIOS_IsAutomapActive()` exposes `automapactive`. The overlay uses them
  to pan and zoom the automap by touch: the engine's pan and zoom are held
  keys (`AM_Responder` on the arrows, '=' and '-'), so a drag or pinch holds
  the matching keys while the fingers move and releases them when they stop.
  Injected keys are counted per code in `touchWrites` (`k<code>:<n>`), which
  `TouchControlsTests.testAutomapDragPansAndPinchZooms` reads.

- `src/i_video.c`, `src/mn_menu.c`, `src/woof_ios.c` / `src/woof_ios.h` --
  touch-driven menus. Upstream's menus already take an absolute pointer
  (`ev_mouse_state` + `ev_mouseb_down/up`; `MouseResponder`,
  `CursorPosition`), fed on desktop from `SDL_GetMouseState` in
  `UpdateMouseMenu`. The overlay consumes every touch, so nothing fed one on
  iOS. `I_MenuPointFromWindow` maps a window point onto menu space with
  `UpdateMouseMenu`'s own math; `WoofIOS_InjectMenuPointer` and
  `WoofIOS_InjectMenuTap` post the position and the left-button press/release
  through `D_PostEvent`, position first (a press is checked against the item
  the most recent position highlighted). `MN_MenuMessageShowing` exposes
  `messageToPrint || delete_verify`: a press there is answered "yes" by
  `M_Responder`, so the shim drops it and `WoofIOS_InjectMenuAnswer` types
  'y' or 'n' from the overlay's Yes/No buttons instead
  (`docs/learnings/menu-click-answers-prompt-yes.md`).
  `WoofIOS_DebugMenuState` (current menu name, prompt flag, counters, item
  centres as window points via `I_WindowPointFromMenu`) is the HUD segment
  `TouchMenuTests` reads. `WoofIOS_IsAttractMode` (title or demo, no menu)
  lets the overlay open the menu on a tap by injecting a paired
  `KEY_ESCAPE`.
  Issue 430 added `MN_PointOnSaveLoadSlot` / `WoofIOS_IsSaveSlotAtPoint` (since
  renamed, below): is
  this window point on a slot of the Load or Save list (the rects
  `CursorPosition` tests, refused during a prompt, on the setup screens and
  beside the picture). The overlay asks it before giving a touch to one of
  its buttons, because where the picture fills the window the buttons are
  drawn over the slots' right-hand end. Only those two menus: a main-menu
  item's rect is the full screen width, most of it empty. The HUD segment
  gained `iw=`, an item's rect width in window points
  (`MN_DebugMenuItemWidth`), which the test for it aims by.
  Issue 440 did the same for the setup screens and renamed the shim's call
  `WoofIOS_IsDrawnMenuItemAtPoint` (a slot, or `MN_PointOnSetupItem`). A
  setup item's `rect` is the whole width of the screen, so it cannot say
  what is under a button; `src/mn_setup.c` now records what each item draws
  (`setup_menu_t.drawn` in `src/mn_internal.h`, filled by
  `IOS_DrawnBegin/Add/End` round `DrawItem` and `DrawSetting`, from the
  string, slider and reset-patch draws), and the seam is true on a tab or on
  `drawn` within `rect` of an item the cursor can land on, and false while
  an item is being changed, a key bound or the reset confirmation is up.
  `WoofIOS_DebugSetupState` (`MN_DebugSetupCursor/Tab/Item`) reports every
  tab and item of the screen that is up, press rect, drawn rect and value,
  in window points; the overlay publishes it on its `setupMenuProbe`
  element for `SetupScreenOverlapTests` and the Duo sweep.
  `MN_ResetSessionSetup` (called from `WoofIOS_Run` beside
  `MN_ResetMenuTables`) puts the setup screens' state back at every session
  start: `setup_active` and its companions, which upstream clears only on
  the way out of a screen, and the `drawn` rects. A session that ended inside
  a setup screen otherwise left the next one's main menu steered as one
  (`docs/engine-session-globals.md`).
  Issue 447: `MN_MenuMessageShowing` also answers for a setup screen's
  "reset to defaults?" (`setup_active && default_verify`), which upstream
  lets a click confirm like the other two. One expression; nothing in
  `mn_setup.c` changes. The shim then drops a press and the overlay shows
  Yes and No, whose letters `MN_SetupResponder` already reads.
  Issue 462: `MN_BindingPending` / `WoofIOS_IsBindingPending` say that a
  key-binding row is waiting for its input (`set_keybnd_active &&
  setup_select` on an `S_INPUT` row, not the reset confirmation).
  `BindInput` binds whatever arrives next, and the overlay arrives as a mouse
  button and as pad buttons, so `WoofIOS_InjectMenuTap` drops a press then
  and the overlay holds its buttons and stick back. Read-only; `BindInput`
  itself is untouched, so real keys, pads and mice bind as upstream.

- `src/i_video.c`, `src/woof_ios.c` / `src/woof_ios.h` -- the picture's rect
  for the overlay's layout (issue 351). `I_PictureRectInWindow` returns
  `SDL_GetRenderLogicalPresentationRect` divided by the window's pixel
  density, which is the letterboxed picture in the window's own points: the
  same rect `I_MenuPointFromWindow` maps through, read rather than
  re-derived, because the session's aspect is settled at start and does not
  follow a later window shape (a session started on an open iPhone Duo keeps
  1.42:1 after the fold). `WoofIOS_GetPictureRect` hands it to
  `TouchOverlayView`, which finds Doom's status bar as the bottom 32/200 of
  it. Read-only; nothing in the engine's behaviour changes.

- `src/i_video.c`, `src/woof_ios.c` / `src/woof_ios.h` -- the picture confined
  to part of the window (issue 373: an iPhone Duo standing half open shows the
  game above the fold). `WoofIOS_SetPictureArea` / `WoofIOS_ClearPictureArea`
  reach `I_SetPictureArea`. SDL's letterbox can only centre the picture in the
  whole output, so while an area is set `ResetLogicalSize` turns logical
  presentation off and `UpdateRender` draws the texture into the largest rect
  of the picture's own shape that fits the area, centred in it. `PictureRect`
  is that rect, or SDL's logical presentation rect when no area is set, and
  the four places that map between window and picture read it instead of
  calling SDL: `I_MenuPointFromWindow`, `I_WindowPointFromMenu`,
  `I_PictureRectInWindow`, and upstream's `UpdateMouseMenu` (one `#ifdef`).
  `I_InitGraphics` forgets the area, since a static outlives its session.
  With no area set nothing about placement changes.
  Same patch: `UpdateRender` clears the window every frame under `WOOF_IOS`
  instead of once per `clearneeded`. iOS presents from a pool of drawables
  whose contents persist, so one clear reaches one of them; without this the
  picture's previous position stays on screen after it moves. See
  `docs/learnings/iphone-duo-half-open-pose.md`.

- `src/i_video.c`, `src/g_game.c`, `src/g_game.h`, `src/d_main.c` -- the app's
  lifecycle reaches the engine (issue #111). SDL's iOS layer observes UIKit's
  resign-active and did-enter-background notifications itself and turns them
  into `SDL_EVENT_WILL_ENTER_BACKGROUND` (preceded by a `WINDOW_MINIMIZED`,
  which upstream already answers with `screenvisible = false`) and
  `SDL_EVENT_DID_ENTER_BACKGROUND`. Upstream ignores both, so the world kept
  running until iOS froze the process and nothing was written. SDL never
  queues these two (they reach only an event watch, in the notification's
  own call stack -- see
  `docs/learnings/sdl-app-lifecycle-events-are-never-queued.md`), so
  `I_InitGraphics` adds `AppLifecycleWatch` and `I_ShutdownGraphics` removes
  it; the watch hands them to `G_BackgroundPause` (opens the menu in a live level, the
  pause a single-player world actually obeys and the touch overlay can undo)
  and `G_BackgroundSave` (writes `suspend.dsg`, its own file, so neither a
  manual slot nor the level-start autosave is overwritten; skipped at the
  title, in demos, in netgames, with a game action pending or the player
  dead). UIKit posts the notifications while the engine pumps the run loop
  (`I_StartTic`, `I_StartDisplay`), so both run between tics, the same
  boundary `ga_savegame` saves at. `-loadgame 254` loads that file beside upstream's
  255 for `autosave.dsg`; `App/Sources/Library/EngineSaveSlot.swift` maps the
  name. `G_DebugBackgroundCounts` counts at the two sites, never reset, and
  feeds `WoofIOS_DebugBackgroundState()` (`bgsave=<n> bgpause=<n>`), which
  `BackgroundSuspendTests` reads after backgrounding a warped session (1/1)
  and a title-screen one (0/0).

- Re-vendor to 16.0.0 (`1462fadc`, issue #79, 2026-10-03). The patch set
  moved onto a tree with the brightmap refactor (#2924), the colormap and
  lighting rewrites (#2789, #2864), the minimap (#2836), the centered-message
  removal (#2844), the wipe cleanup (#2868) and the savegame overhaul (#2737,
  #2861, #2918). Five files conflicted textually; these are the patches that
  changed, and why:
  - `src/am_map.c` -- `lastlevel`/`lastepisode` are now upstream's per-view
    arrays in `StartView()` (the full automap and the minimap each keep one),
    hoisted as arrays and reset per view in `AM_ResetSessionState()`; the
    `amlvl=` field reports the full view's pair.
  - `src/r_data.c` -- `texturebrightmap` is now an alias of
    `actualtexturebrightmap` or `notexturebrightmap`; the per-session free
    covers the two real tables and NULLs the alias. `colormaps[i]` are no
    longer cached lumps (which `W_Close` frees) but rows of one `Z_Malloc`'d
    block whose start is `colormaps[0]`, so `R_ResetSessionColormaps()` frees
    that block before the array, and `R_InitColormaps()` calls it too.
  - `src/r_main.c` -- `zlightindex`/`scalelightindex` are gone;
    `zlightoffset` and `scalelightoffset` are each a row-pointer array over one
    block whose start is row 0, and are freed as such.
  - `src/st_stuff.c` -- upstream made `UpdateStatusBar` public as
    `ST_UpdateStatusBar(void)`; the hoisted `oldbarindex` stays.
  - `src/st_widgets.c`, `src/woof_ios.c`/`.h` -- `st_msg_elem` no longer
    exists (#2844), so `ST_ResetSessionMessages()` only clears the message, the
    `ST_DebugMessageElemSet()` seam is gone and the entry readout's field is
    `msg=<left>` rather than `msg=<left>/<elem>`; `SessionStartStateTests`'
    fresh-process literal changed with it.
  - `src/d_main.c` -- `wipe_Invalid` is `wipe_Default` now.
  - `src/v_palette.c` (new upstream file, new patch) -- `InitPlaypal()`
    allocates one palette table per gamma level for each of two palettes every
    session and nothing frees them; under `WOOF_IOS` the previous session's are
    freed first. The lump behind `playpal->data` is the lump cache's, which
    `W_Close` already frees.
  - `src/g_game.h` -- `G_SaveGameName`/`G_MBFSaveGameName` take `(slot, page)`
    now. The suspend save keeps its own name through `SaveGameName("suspend.dsg")`,
    and `-loadgame 254`/`255` in `d_main.c` are unchanged. Saves are compressed
    JSON since #2737; the app reads only a save's file name, never its contents
    (`App/Sources/Library/EngineSaveSlot.swift`).

- `third-party/miniz/miniz.c`, `third-party/miniz/miniz.h` -- miniz 3.1.2
  dropped over the 3.1.1 upstream Woof still vendors (issue #79, step 4).
  Woof's copy was byte-identical to the 3.1.1 release, so this is the
  upstream 3.1.2 release unmodified: a guard against a `code_len == 0`
  infinite loop in `tinfl_decompress`, an overflow check on the zip central
  directory offset, and parameter validation in the PNG writer. miniz parses
  every zip and pk3 the user imports and inflates every compressed-nodes map,
  so it is the untrusted-input surface; `Scripts/check-deps-current.sh` reads
  `MZ_VERSION` from the header and reports it current. Drop this patch when a
  Woof pin carries 3.1.2 or later (the file will then be identical and the
  re-vendor merge resolves it on its own).

- `third-party/yyjson/yyjson.c`, `third-party/yyjson/yyjson.h` -- yyjson
  0.13.0 dropped over the 0.12.0 upstream Woof still vendors (issue #528,
  owner's decision on #526). Woof's copy was byte-identical to the 0.12.0
  release, so this is the upstream 0.13.0 release unmodified, and its
  `LICENSE` is unchanged between the two tags. 0.13.0 fixes an uninitialized
  read when parsing numbers (OSS-Fuzz #498706935) and integer truncation on
  extremely large numbers. Woof parses JSON lumps from WADs with it
  (`src/m_json.c`, `yyjson_read_opts`: SBARDEF and the other JSON lumps), so
  an imported WAD feeds it untrusted input. 0.13.0's API changes (`set_int()`
  takes `int64_t`, `const` on read-only parameters) needed no edits to Woof's
  callers. `Scripts/check-deps-current.sh` reads `YYJSON_VERSION_STRING`
  from the header and reports it current. Drop this patch when a Woof pin
  carries 0.13.0 or later (the files will then be identical and the
  re-vendor merge resolves it on its own).

- `src/p_setup.c`, `src/woof_ios.c` (issue #79) -- `P_SetupLevel` records the
  node and blockmap format of the level it just set up (`last_bsp_format`,
  `last_bmap_format`, reset per session by `P_ResetSessionLevelFormats()`),
  and `WoofIOS_DebugLevelStateNow()` reports them as `nodes=<DoomBSP|ZNOD|...>
  bmap=<lump|BoomBlockmap|XBM1>` after the existing fields. This is how
  `WaddleUITests/CompressedNodesTests` proves that `Fixtures/freedoom-e1m1-znod.wad`
  (Freedoom's E1M1 with ZDBSP-compressed nodes) actually went through
  `P_LoadNodes_ZDBSP`'s inflate path (upstream `cc1d13e9`) and, with its
  BLOCKMAP lump emptied, through the blockmap-presence check (`42470994`),
  rather than merely not crashing: the IWAD's own E1M1 would read `DoomBSP`.

- `src/g_game.c`, `src/woof_ios.c` / `src/woof_ios.h` -- the touch
  overlay's weapon-select grid. In g_game.c (WOOF_IOS), beside
  `G_ResetAutoUseSession`: `G_TouchSelectWeapon(weapon)` and
  `G_TouchSelectBestWeapon()` latch a pending weapon or a pending
  select-best, and `G_ResetTouchWeaponSession()` clears both. In
  `G_BuildTiccmd` a branch ahead of the auto-switch `if` consumes the latch
  (select-best resolved with `P_SwitchWeapon`) and falls into the existing
  `newweapon != wp_nochange` block, so BT_CHANGE and `G_NextWeaponReset`
  happen as for any direct selection. At `demo_compatibility` a super
  shotgun -- a pending direct pick, or select-best's resolution, since
  `P_SwitchWeapon` can return it there -- goes through `WeaponSSG()`
  (shotgun, or nothing if the SSG is already up or pending), as the `9` key
  does: `P_PlayerThink` reads only
  `BT_WEAPONMASK_OLD` there, so a raw `wp_supershotgun` (8) would arrive as
  the fist. Key injection was not enough: the
  number keys go through `AdjustWeaponSelection`, which toggles fist to
  chainsaw and shotgun to SSG, so a tapped weapon could arrive as its
  partner, and select-best on the `0` key breaks if it is rebound. At a
  vanilla compatibility level `P_PlayerThink` still makes the same swaps
  when it applies the command; that is the original rule and is left alone.
  woof_ios.c adds `WoofIOS_GetWeaponSelectState()` (owned and can-fire per
  weapon, can-fire by `P_CheckAmmo`'s test without its switch; false outside
  a live local player in a level), `WoofIOS_GetSelectedWeapon()` (for the
  weapon-select ring's shared fist/chainsaw and shotgun/SSG slots: the
  console player's `pendingweapon` if not `wp_nochange`, else
  `readyweapon`; -1 under the same gate), `WoofIOS_SelectWeapon()` /
  `WoofIOS_SelectBestWeapon()` over the latch (ignored and not counted
  under the same condition, so no latch is left for a later session or
  level to consume), `WoofIOS_CopyWeaponSprite()` (frame 0 of the weapon's
  ready-state sprite as `V_CachePatchNum` caches it, so PNGs arrive
  converted; its length is found by walking the column table, bounded by
  `V_LumpSize`) and `WoofIOS_CopyPlaypal()`, both returning 0 outside
  GS_LEVEL, where the sprite tables may still be a finished session's.
  The gate is weaker than it reads before a session's first level load
  (`gamestate` is not reset at session start); `woof_ios.h` states the gap.
  Neither changes a zone tag: the palette is copied from
  `playpal_global->data` (re-caching PLAYPAL as PU_CACHE would demote the
  PU_STATIC block `V_InitPalette` keeps, and the next level load's
  `Z_FreeTag(PU_CACHE)` would free it under the engine), and a sprite
  already in `lumpcache` is read in place rather than through
  `V_CachePatchNum`, whose `Z_ChangeTag` would demote a patch the status
  bar cached PU_STATIC. Accepted
  selections are counted as ` ws:<n>` in `WoofIOS_DebugTouchWrites()`; the
  latch and the counter reset at session start with the other touch state.

- `src/mn_menu.c`, `src/woof_ios.c` / `src/woof_ios.h` (issue #576) -- the
  order of the episode menu. A map set that adds an episode through
  `UMAPINFO` (SIGIL: `Episode = "M_EPI5", "SIGIL", "S"`) has its entry
  appended after the IWAD's four by `MN_AddEpisode`, so the first row of
  "Which Episode?" started the base game's E1M1 and the game the player
  opened was the last row. Moving the cursor (this entry's first form) was
  not enough: a touch chooses the row it lands on. `MN_OrderEpisodesForMapSet()`
  (`WOOF_IOS`), called from `M_Init()` after the `gameversion < exe_ultimate`
  edit so it sees the final entry count, moves the rows the session's map set
  supplies to the top, in their own order, and leaves the others below in
  upstream's. The cursor stays on the first row.
  - *Which file is the map set*: the first file after the IWAD, in load
    order, holding a map marker lump (`ExMy` or `MAPxx`). The app passes a
    game's `fileIDs` to `-file` in order and gives a PWAD with such a lump the
    role "map set" (`WADParser.mapFormat`), so this is the first map set in
    the game's file list and the app passes nothing new. A file attached
    after it is never the map set, whatever it replaces. If the app ever
    needs to name a different file (a game whose own map set is not its first
    one), it would have to pass that file's path, and Woof refuses an
    argument that is not in `params.h`, so that would be a setter in
    `woof_ios.c`, not an argument.
  - *Which rows are its own*: a row whose starting map
    (`EpiMenuEpi[]`/`EpiMenuMap[]`) is a lump of that file, or, in an episodic
    game, whose episode has any `ExMy` lump in that file. It asks what the
    file holds, not which file the name resolves to, so a later file
    overriding the same marker changes nothing.
  - *Why it is presentation only*: a row's name, alt text, hotkey and
    (episode, map) move together and its rect stays with the position.
    With `UMAPINFO` episodes the engine already starts
    `EpiMenuEpi/Map[epiChoice]`, so moved rows start what they did. Without
    them it takes the row for the episode (`epiChoice + 1`), so `M_Episode()`
    first turns the row into its episode with `EpiMenuEpi[choice] - 1`, the
    identity until rows move; the shareware and registered checks after it
    then see an episode, as upstream's do. `G_DeferedInitNew` receives the
    same (skill, episode, map) for an entry as before, and nothing a demo,
    save or netgame reads is touched.
  - *Across sessions*: `MN_ResetMenuTables()` already restores all three
    tables. Its loop freed any `alttext` that differed from the pristine one
    at the same index, which after a reorder is a string literal in another
    row; it now frees only a pointer that is none of the pristine ones.
  - *Results*: SIGIL on a four-episode base lists Sigil, then the four. With
    SIGIL II attached to a SIGIL game: Sigil, the four, Sigil II (and the
    other way round in a SIGIL II game). The "compat" WAD (episode 3 replaced,
    no `UMAPINFO`): Inferno, then 1, 2, 4. A megawad replacing every episode,
    or one whose `UMAPINFO` clears the list and adds only its own: unchanged.
    A base game alone: unchanged. Doom II family without `UMAPINFO`
    episodes: no episode menu, nothing runs.
  - *Telemetry*: `WoofIOS_DebugMenuState` gains `ep=` (the map each row of
    the episode menu starts, from `MN_DebugEpisodeRows()`) and `map=` (the
    level being played, `-` outside one or under demo playback). Both
    format their names with `MN_DebugMapName()` and never call `MapName()`:
    the engine runs on the main thread and the HUD's timer fires whenever it
    pumps the run loop, `MapName()` writes one static buffer, and engine code
    keeps the pointer it returns (the generic map title), so a HUD refresh
    would rewrite a name the engine still reads.
  `MenuStateAcrossSessionsTests.testEpisodeMenuListsTheMapSetsOwnEpisodeFirst`
  and `testEpisodeOrderForOtherKindsOfMapSet` are the checks.

- `st_stuff.c` `DrawMiniMap` (issue #754), `#ifdef WOOF_IOS`, with its
  bookkeeping in `woof_ios.c` -- two calls in one
  block, made only when the widget is really drawn. A list measures its
  members in a dry pass from (0, 0), where the coordinates are relative to
  the list and not places in the picture, so that pass is left as upstream
  has it. `WoofIOS_ClampMinimapOrigin` moves the widget's
  top-left right and down to the window point the app named in
  `WoofIOS_SetMapPlace` (the safe area's corner, a margin in), never
  left or up from where the status bar data put it and never out of the
  picture: upstream draws it 2 units from the picture's edge, which on a
  closed iPhone Duo on its side is under the system's status column and on
  an upright phone is against the glass. `WoofIOS_NoteMinimapDrawn` then records where, in window points;
  the end of the frame turns that into "the last frame drew a
  minimap here", which `WoofIOS_GetMinimapRect` answers. The app lays its
  MAP button over that rect (`MinimapStandIn`), so it must be the frame's
  truth and not a prediction: the widget is absent in strict mode, with a
  WAD whose own SBARDEF has none, and while the full map is up. The status
  bar data (`base/all-all/sbardef.json`, `sbhuddef.json`) is upstream's,
  unchanged, and the setting itself is upstream's (`minimap` in `woof.cfg`,
  off by default); the app writes it from Settings.
  `MinimapMapButtonTests` (UI) is the end-to-end check. On a re-vendor,
  keep both calls inside `if (!dry)`: the size a list measures for the
  minimap is the widget's own, and the clamp moves it only after the list
  has placed it.

- `am_map.c` `AM_MiniRecorder` and `st_stuff.c` `DrawMiniMap` (issue #765),
  `#ifdef WOOF_IOS`, with the buffer in `woof_ios.c` -- the minimap handed
  to the app as line segments where the app has room for it outside the
  picture. `AM_MiniRecorder` points `AM_drawFline` at a recorder for the
  length of one `AM_MiniDrawer` call and puts it back, so the view, the
  zoom and every decision about what is on the map are the minimap's own
  code; `DrawView` skips the crosshair and the mark numbers while recording,
  the two things it draws without `AM_drawFline`. In `DrawMiniMap`, when the
  app has a place outside (`WoofIOS_SetMapPlace`), `WoofIOS_RecordMinimap`
  runs in place of the #754 clamp and the drawing, in the real pass only;
  the widget's extent is still reported. The end of the frame makes the
  recorded frame the one `WoofIOS_GetMapLines` answers with.
  `AM_MiniRecorder` sizes the minimap's view itself, before it swaps the
  line function, and only then calls `AM_MiniDrawer`: sizing a view ends in
  `AM_EnableSmoothLines`, which assigns `AM_drawFline`, so a swap made
  first was undone on the first frame of every level and after every
  change of the place's size, and that frame's map was drawn into the
  picture (`docs/learnings/sizing-an-automap-view-resets-its-line-function.md`). Because the
  hook is where the widget is drawn, strict mode, a WAD's own SBARDEF and
  the full map being up switch the outside map off exactly as they switch
  the minimap off. The framebuffer's rows are shown 6/5 as tall, so with
  aspect correction on `AM_transformPoint` draws the map 5/6 as tall; the
  app's points are square, so the recorder draws into a window 5/6 as tall
  as the one asked for and hands every y over times 6/5. Neither minimap
  is drawn over the title screen's demo loop (`demoplayback &&
  !singledemo` in `DrawMiniMap`), which also takes #754's corner minimap
  off the title screen. `AM_DebugRecordedSquare`, read as
  `WoofIOS_DebugMapStrip`, sends a square through the recorder and reports
  the size it comes out. `MapStripScreenTests` (UI) is the check for all
  of it. On a re-vendor: anything upstream adds to `DrawView` that draws
  without `AM_drawFline` needs the same skip, or it lands in the picture's
  corner while the map is outside; and anything else upstream squashes
  for the picture's aspect needs undoing in the recorder. And anything
  upstream adds to `AM_MiniDrawer` before `DrawView` that can assign
  `AM_drawFline` has to move into the recorder's own sizing, ahead of the
  swap; `MapPlaceSessionTests` (UI) fails on a frame handed over with no
  lines.

- `d_main.c` `D_Display` (issues #754, #765), `#ifdef WOOF_IOS`, with
  `WoofIOS_MapHost` in `woof_ios.c` -- three calls. `WoofIOS_BeforeFrame`,
  before anything of a frame is drawn and again directly above
  `ST_Drawer`, asks the app where the map goes
  whenever the window or the picture is not what it last asked about (the
  session's first frame included), and the app answers with
  `WoofIOS_SetMapPlace` before the call returns; the app's overlay is
  installed and laid out from that same call. So no frame is drawn that the
  app has not spoken for, and nothing waits, polls or times out: a session
  that starts in a level (Continue) used to draw its first frame, and hold
  it through the wipe, before the app's timer had installed the overlay.
  `WoofIOS_MapFrameComposed`, after `wipe_EndScreen` and before the wipe's
  loop, ends the map's frame early: the loop shows that frame for over a
  second without returning to `D_DoomLoop`, and the app has to put its map
  and its MAP button for it when the wipe starts, not when it ends
  (`map_shown` is called with `held` true, and the app commits before it
  returns).
  `WoofIOS_MarkFrameDrawn` does the same for a frame with no wipe. The
  place is forgotten at the start of every session (`ResetSessionCounters`).
  `MapPlaceSessionTests` (UI) is the check, by the counts in
  `WoofIOS_DebugMapStrip`. On a re-vendor: the first `WoofIOS_BeforeFrame`
  stays after everything in `D_Display` that can change the window or the
  picture before drawing starts (`I_StartDisplay`, which pumps events,
  `I_ResetScreen`, `R_ExecuteSetViewSize`) and ahead of every drawer; asked
  before `I_StartDisplay`, a turn that arrived in its pump was drawn by the
  answer for the window before it. The second stays directly above
  `ST_Drawer` with nothing that pumps events between it and the minimap:
  `R_RenderPlayerView` calls `NetUpdate`, which pumps them whenever a tic
  has come due, so the first question alone is not the last word. If
  upstream adds a `NetUpdate` or an event pump inside the status bar's
  drawing, the question has to move below it. And
  `WoofIOS_MapFrameComposed` stays between the frame's last drawer and the
  wipe loop.

Related (not upstream files): `Scripts/build-engine.sh` passes
`-DCMAKE_FIND_ROOT_PATH="$OUT/$platform"` in addition to
`-DCMAKE_PREFIX_PATH`. When `CMAKE_SYSTEM_NAME=iOS`, CMake restricts
`find_package` to `CMAKE_FIND_ROOT_PATH` (seeded with just the SDK
sysroot), so `CMAKE_PREFIX_PATH` alone is silently ignored — confirmed
still the case on this tree (configure fails to find SDL3 without it).
Do not switch to `CMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH` instead: that
lets `find_package` silently fall through to host Homebrew packages
(observed resolving a macOS SDL for an iOS build under the previous pin).

Also in `Scripts/build-engine.sh`: exports `PKG_CONFIG_LIBDIR=""` and
`PKG_CONFIG_PATH=""` before configuring. `CMAKE_FIND_ROOT_PATH` has no
effect on `find_package(... QUIET)` calls that resolve via pkg-config
(`FindPkgConfig.cmake` shells out to the system `pkg-config`, which has
its own search path independent of CMake's). Without this,
`third-party/CMakeLists.txt`'s `find_package(libebur128 QUIET)` resolved
to a Homebrew-installed macOS dylib on the build machine instead of
falling back to the vendored `third-party/libebur128` source, producing
a `woof` static-library target with a link *requirement* that never
turns into an actual archive our xcframework assembly can merge — the
app's final link then fails with undefined `ebur128_*` symbols.

## Updating to a new upstream pin

The patch set is 59 files over 53 commits, most of which also edit `App/`, so
replaying commits one by one is no longer the cheap path; a three-way merge in
a scratch clone of upstream is. The 2026-10-03 move (111 upstream commits, 32
files touched on both sides) produced five textual conflicts this way. See
`docs/learnings/revendor-woof-with-a-three-way-merge.md` for the traps.

1. Note the current pristine vendor commit `<old-pristine>` (the latest
   `engine: vendor Woof! ...` commit) and record the patched file set:
   `git diff --name-status <old-pristine>..main -- Engine/woof`.
2. In a scratch clone of upstream: `git checkout -b patches <old-pin>`, then
   `rsync -a --delete --exclude .git Engine/woof/ <clone>/`, commit; then
   `git checkout -b merged <new-pin>` and `git merge patches`. Resolve the
   conflicts. Then read every `WOOF_IOS` block in every file upstream touched,
   not only the conflicted ones: a per-session free mirrors an allocation
   upstream may have replaced without a textual conflict (brightmaps,
   colormaps and light tables all did in 2026-10), and grep new upstream files
   for allocations at init that need the same treatment (`v_palette.c` did).
3. Update `WOOF_COMMIT` in `Scripts/vendor-woof.sh`, run it (this wipes the
   tree) and commit the pristine tree as `engine: vendor Woof! master <commit>`.
4. `rsync -a --delete --exclude .git <clone>/ Engine/woof/`, then
   `git checkout --` any file that differs only between the tarball and a git
   checkout (`toolsrc/defswani.dat`, line endings). Compare
   `git diff --name-status <new-pristine> -- Engine/woof` with the list from
   step 1: every file must still be there, plus whatever the bump added, and
   `src/woof_ios.c`, `src/woof_ios.h` and `src/i_easmusic.c` must still be
   pure additions. A file that dropped out is a lost patch no test notices.
5. `cmake --build Vendor/build/woof-iphoneos --target woof -- -k 0` collects
   every compile error in one pass (renamed identifiers surface here, not in
   the merge); then `Scripts/build-engine.sh`.
6. Run the unit suite and the multi-session UI suites (`EngineSmokeTests`,
   `SessionStartStateTests`, `MenuStateAcrossSessionsTests`,
   `BackgroundSuspendTests`, `QuitGameTests`, `TouchControlsTests`): the unit
   suite links the framework but never starts a second session, which is where
   most of the patch set lives. Then update this file's pin and patch notes,
   `CLAUDE.md`, `README.md` and `docs/learnings/woof-engine-pin.md`.

## When the pins get looked at

Two things watch them. Renovate opens a pull request for each tagged pin in
`Scripts/build-deps.sh` and `Scripts/fetch-freedoom.sh` (next section). It
does not, and must not, watch `WOOF_COMMIT` or the libraries under
`Engine/woof/third-party`; `renovate.json`'s description says why. For
those, and as the backstop for a pin Renovate has quietly stopped matching,
the schedule is this repository's own (issue #79):

- **Weekly, automatically.** `.github/workflows/cold-build.yml` runs
  `Scripts/check-deps-current.sh` every Monday, after rebuilding every
  dependency from source, and writes the report to the job summary. It
  reports; it does not gate. A pin it cannot determine fails the step, so a
  broken query is never read as "current".
- **Immediately, by hand,** on any upstream fix touching WAD, zip/pk3 or map
  parsing in Woof or miniz: that is the untrusted-input surface
  (`App/Sources/Library/LoadoutArguments.swift` hands imported files straight
  to the engine). Woof's commit log and miniz's `ChangeLog.md` are where such
  fixes show; `cc1d13e9`, `42470994` and miniz 3.1.2 were all of this kind.
- **How each pin moves.** Woof: the procedure above. SDL, OpenAL Soft, SONiVOX,
  the libsndfile stack and FluidSynth: Renovate's pull request, or by hand the same
  way: edit the tag in `Scripts/build-deps.sh`; any local
  fix lives in `Scripts/patches/<dep>/` and the build refuses a patch that no
  longer applies either way. Freedoom: `FREEDOOM_VERSION` in
  `Scripts/fetch-freedoom.sh`, SHA-256 verified. The libraries under
  `third-party/`: only with the Woof pin, except where this file records a
  local drop-in (miniz, above). Every bump except Freedoom's invalidates the
  engine fingerprint, so `Scripts/build-engine.sh` must be re-run and CI
  builds cold; `Scripts/engine-fingerprint.sh` hashes `Engine/woof`, the two
  build scripts and `Scripts/patches/`, and nothing Freedoom touches, so a
  Freedoom bump needs only `Scripts/fetch-freedoom.sh` again.

## Renovate pull requests for the native pins

Renovate's custom regex manager (`customManagers` in `renovate.json`) reads
the `# renovate:` comment directly above each pin and opens one pull request
per library, labelled `ships-in-binary`, titled `build(shipped-deps): update
dependency <owner>/<repo> from <old> to <new>`, no sooner than three days
after the upstream release. The scope matters: `Scripts/whats-to-test.sh`
lists a `shipped-deps` change under "In the app" in the TestFlight notes,
with the library, the versions and what to try, where `build(deps):` would
go behind the scenes and tell testers nothing changed. A bump made by hand
uses the same scope for the same reason. It never merges one. Each needs a green CI run, the
independent review and the owner's merge, and merging it ships a TestFlight
build (`Scripts/release-due.sh` counts both scripts as binary inputs).

| Pin | Upstream, as Renovate reads it | Versioning | Ships as |
| --- | --- | --- | --- |
| `SDL_TAG` | libsdl-org/SDL releases, `release-X.Y.Z` | regex; even minor only | linked into the engine |
| `OPENAL_TAG` | kcat/openal-soft releases, `X.Y.Z` | semver | linked into the engine |
| `SONIVOX_TAG` | pedrolcl/sonivox tags, `vX.Y.Z` (no releases published) | semver | linked into the engine |
| `LIBOGG_TAG` | xiph/ogg releases, `vX.Y.Z` | semver | linked into the engine |
| `LIBVORBIS_TAG` | xiph/vorbis tags, `vX.Y.Z` (releases incomplete) | semver | linked into the engine |
| `LIBFLAC_TAG` | xiph/flac releases, `X.Y.Z` | semver | linked into the engine |
| `LIBOPUS_TAG` | xiph/opus tags, `vX.Y` or `vX.Y.Z` (releases lag the tags) | regex | linked into the engine |
| `LIBSNDFILE_TAG` | libsndfile/libsndfile releases, `X.Y.Z` | semver | linked into the engine |
| `FLUIDSYNTH_TAG` | FluidSynth/fluidsynth releases, `vX.Y.Z`; builds with its `gcem` submodule at the commit that tag records (`signalsmith-audio-basics` is configured out: its CMake downloads at configure time) | semver | linked into the engine |
| `FREEDOOM_VERSION` | freedoom/freedoom releases, `vX.Y.Z`, pin without the `v` | semver | game data in the bundle |

What the one-line change carries with it, and what it does not:

- **Nothing committed records the version a second time.** There is no
  checksum, fingerprint or cache key to update. `Scripts/engine-fingerprint.sh`
  and both CI cache keys hash `Scripts/build-deps.sh` itself, so the pull
  request misses both caches and CI builds every dependency from source; that
  cold build is the check. Locally, re-run `Scripts/build-deps.sh` and
  `Scripts/build-engine.sh`, or `Scripts/check-engine-fresh.sh` refuses the
  archive. Freedoom's SHA-256 is read from the release being downloaded, so
  it shows the download is intact and nothing more; the three-day age is the
  only hedge against a release upstream pulls or replaces.
- **A red run is the bump asking for a second edit.** Renovate cannot make it
  (the hosted app runs no `postUpgradeTasks`), so a person or an agent pushes
  it to Renovate's branch. Renovate stops rebasing a branch someone else has
  committed to, which is what is wanted here.
  - *SDL*: `Scripts/build-deps.sh` stops with `applies neither forward nor in
    reverse` when a patch under `Scripts/patches/SDL/` no longer fits, and
    prints these steps. The patch's header names the upstream commit it
    backports. If the new release contains that commit (compare the files the
    patch touches under `Vendor/src/SDL` with the patch's `+` lines), delete
    the patch with `git rm`; if not, re-base it on the new tag and update the
    header's "applies unchanged to" line. Either way push the change to the
    same pull request and update whatever under `docs/learnings/` names the
    patch. The first such pull request was SDL `release-3.4.20` (#489),
    which carries the iOS 27 orientation fix as a cherry-pick and so deleted
    `0001-ios27-interface-orientation.patch`; no SDL patch is carried since,
    so the directory is gone until the next one is needed. A patch that
    applies in reverse is skipped without a word, so a release that contains
    the fix verbatim leaves a dead file: check `Scripts/patches/SDL/` on
    every SDL pull request, red or green.
  - *SONiVOX*: `Scripts/check-eas-bank.sh` fails with `instrument bank
    changed` when the wavetable bank differs. Listen on a device before
    accepting; only then regenerate the hashes with `--print`.
    `Scripts/check-eas-realtime.sh` runs in the same step.
  - *The libsndfile stack*: the build fails if libsndfile configures without
    the Xiph codecs (`docs/learnings/libsndfile-codecs-are-all-or-nothing.md`).
  - *OpenAL Soft*: `-DHAVE_WFUNCTION_EFFECTS=OFF` in `Scripts/build-deps.sh`
    works around a 1.25.2 warning-as-error; re-read that comment on a bump
    and drop the flag once upstream no longer needs it.
- **What no check sees.** A new SDL on a device (orientation, touch, audio
  session and gamepad behaviour live there, and the simulator suites cover
  little of it): run the multi-session UI suites listed in step 6 above and
  play a level on hardware. A licence text that changed upstream
  (`App/Resources/Licenses/` is copied by hand). A Freedoom release changes
  maps, so saves and demos from the previous one may not load, and
  `App/UITests/Fixtures/` is derived from the release its README names.
- **Adding a pin.** Give it a `# renovate:` line in the same shape, directly
  above it, and a row in `Scripts/check-deps-current.sh`. A pin without the
  comment is not watched, and nothing says so.
