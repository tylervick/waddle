//
// iOS host-app entry points for Woof! (WOOF_IOS builds only).
//
#ifndef WOOF_IOS_H
#define WOOF_IOS_H

// Runs a complete engine session on the calling thread (must be the app's
// main thread; SDL on iOS requires it). Blocks until the engine quits or
// aborts via I_Error. Returns the engine exit code (0 = clean quit,
// negative = error). May be called again after it returns.
int WoofIOS_Run(int argc, char **argv);

// Asks the running engine to quit, as if the user chose Quit in the menu.
// Safe to call from any thread. No-op if the engine is not running.
void WoofIOS_RequestQuit(void);

// Internal: called by I_SafeExit instead of exit(). Unwinds to WoofIOS_Run.
void WoofIOS_ExitUnwind(int rc);

// --- Touch-control shim (Plan 3) ---
// The native overlay drives a virtual SDL gamepad; the engine consumes it
// through its normal, user-remappable gamepad bindings. Turn is injected
// into a shim-owned accumulator (there is no SDL event path from a pushed
// SDL_EVENT_MOUSE_MOTION to I_ReadMouse's polled SDL_GetRelativeMouseState
// -- see WoofIOS_ConsumeTouchTurn below and the i_input.c patch documented
// in WOOF_UPSTREAM.md). All functions are main-thread-only (same thread as
// WoofIOS_Run; SDL pumps the run loop, so UIKit callbacks qualify).

#include <stdbool.h>

bool WoofIOS_AttachTouchGamepad(void);
void WoofIOS_DetachTouchGamepad(void);
void WoofIOS_SetTouchAxis(int sdl_axis, float value);
void WoofIOS_SetTouchButton(int sdl_button, bool down);

// Drives a trigger axis (SDL_GAMEPAD_AXIS_LEFT_TRIGGER/RIGHT_TRIGGER) as a
// digital press/release rather than a scaled float. Required because the
// virtual joystick auto-maps both trigger inputs as FULL-RANGE axes (plain
// "a4"/"a5", no "+" half-axis prefix -- see the fix-round comment on this
// function in woof_ios.c for the full citation trail), so writing a scaled
// float through WoofIOS_SetTouchAxis leaves the gamepad-layer trigger value
// stuck around 50% on release instead of 0%, permanently above
// trigger_threshold (i_gamepad.c) -- the FIRE-autofires-forever regression.
// `down` true writes SDL_JOYSTICK_AXIS_MAX; false writes SDL_JOYSTICK_AXIS_MIN.
void WoofIOS_SetTouchTrigger(int sdl_axis, bool down);

void WoofIOS_InjectRelativeTurn(float dx_points);
void *WoofIOS_GetUIWindowPointer(void);
int WoofIOS_DebugTouchEventCount(void);

// Debug/test telemetry only (issue #48): the writes behind that count, per
// control. How many times the overlay wrote a given SDL gamepad button
// (SDL_GAMEPAD_BUTTON_*), a given axis (SDL_GAMEPAD_AXIS_*; triggers are
// axes), or injected a turn, this session. Out-of-range indices read 0.
int WoofIOS_DebugTouchButtonWrites(int sdl_button);
int WoofIOS_DebugTouchAxisWrites(int sdl_axis);
int WoofIOS_DebugTouchTurnWrites(void);
int WoofIOS_DebugTouchKeyWrites(int key); // keys from WoofIOS_InjectKey
// The same as one line, non-zero entries only:
//   "touchWrites: b<button>:<n> ... a<axis>:<n> ... k<key>:<n> ... turn:<n>
//    ws:<n>"
// so one USE tap reads "touchWrites: b0:2 turn:0 ws:0" and a stick drag lists
// axes and no button. ws counts weapon-grid selections the engine accepted
// (WoofIOS_SelectWeapon and WoofIOS_SelectBestWeapon calls that passed
// their gate; accepted is not necessarily applied, see there) and is always
// present.
// Shown after a session under WADDLE_DEBUG_INPUT_COUNTS.
const char *WoofIOS_DebugTouchWrites(void);

// Last engine error text (Woof!'s i_system.c errmsg buffer). Empty string
// when the previous session exited cleanly. Reset at each session start.
const char *WoofIOS_LastErrorMessage(void);

// True whenever Woof's escape-menu system (mn_menu.c) is overlaying the
// game -- title/demo state does not count, only an actually-open menu
// screen (main menu, options, Load/Save, etc.). A thin wrapper around the
// engine's own `menuactive` global (doomstat.h) so the overlay can suppress
// controls whose gameplay binding collides with a *menu-context* binding
// on the same physical button -- see the fix-round comment on
// WoofIOS_IsMenuActive's implementation in woof_ios.c for the MAP/NORTH
// case this was added for.
bool WoofIOS_IsMenuActive(void);

// Debug/test telemetry only: returns the RIGHT_TRIGGER axis value as Woof's
// *gamepad* layer (not the raw joystick axis) reports it, normalized to
// 0..1, or -1 if the touch gamepad isn't attached / can't be opened. Lets a
// UITest verify the MAPPED value actually seen by TriggerToButton
// (i_input.c), not just the raw value the overlay wrote.
float WoofIOS_DebugTriggerValue(void);

// Debug/test telemetry only: the main-menu and episode-menu table values
// ("main=<numitems>@<y> epi=<numitems>@<y>") as mn_menu.c holds them right
// now. The tables are process-lifetime statics, so read after a session
// ends this is what the next session inherits (issue #253).
const char *WoofIOS_DebugMenuGeometry(void);

// Debug/test telemetry only: the values issue #266 found a session
// inheriting from the one before it, as they stood when the most recent
// session reached its game loop (after init and the first tic, before the
// first frame) --
//   "exit=<fast_exit> wipe=<wipegamestate>/<screen_wipe_internal>
//    oldgs=<D_Display's oldgamestate> view=<viewactivestate>
//    demoprev=<demoloop_prev set> autoload=<autoload dirs> states=<n>
//    mobj=<n> sfx=<n> spr=<n> colors=<colorized messages>
//    faces=<status-bar face patches> music=<songs started this session>
//    arenas=<MB of address space reserved by live arenas>
//    compdb=<compatibility database records>"
// Two sessions of one game must report the same string. Empty before the
// first session reaches its game loop.
const char *WoofIOS_DebugSessionStartState(void);

// Debug/test telemetry only: what the process does with each signal that is
// a crash, read with sigaction() when the most recent session reached its
// game loop (the checkpoint above) --
//   "segv=<d> bus=<d> abrt=<d> ill=<d> fpe=<d> trap=<d>"
// where <d> is "default", "ignored" or "handler". Every one must be
// "default": the OS writes the crash report MetricKit hands the app only
// while nothing catches the signal first, and upstream's I_Signal(), whose
// one caller is the i_main.c this build leaves out, would catch four of
// them (issue #750). Empty before the first session reaches its game loop.
const char *WoofIOS_DebugSignalDispositions(void);

// Debug/test telemetry only: KB of PU_STATIC zone memory with no owner
// pointer (module-owned tables, not cached lumps) when the most recent
// session reached its game loop. Two title-only sessions of one game should
// report about the same; every session used to add ~1.4 MB (issue #269).
int WoofIOS_DebugSessionStartZoneKB(void);

// Debug/test telemetry only: KB of PU_STATIC and PU_CACHE zone memory that
// does have an owner pointer (cached lumps and patches) at the same point.
// Two title-only sessions of one game should report about the same; the
// previous session's lump cache used to stay behind (issue #269).
int WoofIOS_DebugSessionStartLumpsKB(void);

// Debug/test telemetry only: "zipwads=<live>/<total>", the decompressed WADs
// that w_zip.c's AddWadInMem (a .wad at the root of a zip or pk3) holds right
// now, and how many it has allocated in this process. Read after a session;
// every session used to leave its buffers behind, and a load that failed
// part-way its one buffer (issue #38).
const char *WoofIOS_DebugZipWadBuffers(void);

// Debug/test telemetry only: "bgsave=<n> bgpause=<n> bglt=<leveltime>", how
// many times the app's lifecycle has made the engine write the suspend save
// (background entry in a live level) and open the menu (resign-active in a
// live level) in this process, and the leveltime the last such save captured
// (issue #111). Counted where the acts happen, never reset.
const char *WoofIOS_DebugBackgroundState(void);

// Issue #608, SoundFonts for the FluidSynth music device. The folder the
// engine lists SoundFonts from (and the only one it reads); NULL or "" lists
// none. Call before WoofIOS_Run; it applies from that session on.
void WoofIOS_SetSoundFontDirectory(const char *path);

// After a session: the SoundFont the player chose that the session could not
// use (missing from the folder, or unreadable), as its file name; "" if the
// session played what was chosen. The music played with SONiVOX EAS instead.
// Cleared when the next session starts. The name is the SoundFont's full file
// name, even where the engine's menu shortens it.
const char *WoofIOS_MusicFallback(void);

// True when what fell back was the SNDFONT lump of the WAD being played, not
// a SoundFont of the player's: WoofIOS_MusicFallback() is then "SNDFONT",
// which names no file the player has.
bool WoofIOS_MusicFallbackIsWADSoundFont(void);

// Debug/test only: asks the engine to re-initialise the MIDI device that is
// playing at its next tic, as its own menu does when a FluidSynth or OPL3
// setting is toggled (review of PR #620).
void WoofIOS_DebugRequestMidiReapply(void);

// Debug/test telemetry only:
// "dev=<device that played>|fmt=<last song's format>|fallback=<as above>|
//  fallbackwad=<1 if it was a WAD's SNDFONT>|fldevices=<n>|
//  saved=<the device name woof.cfg saves>"
// for the most recent session, n being the FluidSynth devices it listed.
const char *WoofIOS_DebugMusicState(void);

// Debug/test telemetry only: "win=<w>x<h>", the engine's SDL window size in
// points right now (0x0 before it exists). In the in-game debug HUD so a UI
// test can compare it with the screen: a session started with the device in
// landscape kept the portrait size (issue #291).
const char *WoofIOS_DebugWindowState(void);

// Debug/test telemetry only: "gs=<level|demo|inter|finale|title|none>
// load=<-loadgame argument, -1 without> lt=<leveltime, 0 outside a level>",
// as they stand right now; demo is a level under demo playback, and none is
// a session that has reached neither its title nor a level yet (issue #379:
// it used to read level there, from a gamestate nothing had set). In the
// in-game debug HUD, so a test can tell a resumed save (load=254, gs=level)
// from the title a failed command-line load falls back to (whose demo loop
// reaches a level within seconds), and from a -warp (load=-1).
const char *WoofIOS_DebugGameState(void);

// Debug/test telemetry only (issue 594): "nopic=<n> badpic=<n> badtex=<n>
// fallback=<n>" in a level, all -1 outside one. nopic counts the sector
// floors and ceilings that are NO_TEXTURE (a flat the WADs lack, drawn as
// the missing-flat pattern), badpic those that are neither that nor a flat
// R_FlatIsDrawable() accepts, badtex the wall textures past this game's
// texture table, and fallback the saved flat and texture numbers the loaders
// replaced in this session (R_SavedSurfaceFallbacks). What a save loaded
// under other WADs leaves behind, read without drawing it: a bad number
// crashes the renderer only on the frames that happen to read through it.
// Reads only; it never fills the lump cache. Too long for the HUD strip;
// the overlay publishes it, in Debug builds only, on its own element.
const char *WoofIOS_DebugSurfaceState(void);
// Debug/test telemetry only (issue #704): the patches the engine made of the
// lumps WADDLE_TEST_PATCH_PROBE names ("LUMPA,LUMPB"; a name is looked up
// as a global lump, then as a sprite), read once per session
// at the session-start checkpoint, through V_CachePatchNum, so a PNG lump is
// reported as the engine decoded it:
//   "<name>=<w>x<h>@<leftoffset>,<topoffset>:<pixels> <name>=..."
// <pixels> is two hex digits of palette index per pixel, row by row, "--"
// where the patch has no post. "missing" stands for a name no lump has,
// "unreadable" for a patch whose posts run past its buffer, and "big" for
// the pixels of one over 16 pixels wide. One over 16 pixels tall has
//   "tall:<column>/<column>..." for its pixels, a column being its runs of
// rows "<top>+<count>" joined by "." and then "#<sum>", four hex digits of
// the sum of (row + 1) * palette index over its pixels; rows are placed as
// the renderer places them, tall-patch posts included. "+<n>" ends a patch whose
// block of memory is n bytes longer than the patch in it. "none" when the
// variable is unset, which is every session outside a test; nothing is read
// then.
const char *WoofIOS_DebugPatchProbe(void);
// Debug/test telemetry only: the state the most recent session was handed at
// entry, before D_DoomMain (issue #268) --
//   "amlvl=<AM_Start's last map>/<episode> amstop=<automap stopped>
//    amdef=<AMAPDEF parsed> amcol=<AM_ApplyColors first call pending>
//    msg=<message tics left>/<centred message element set>
//    sbar=<statusbar set> rewind=<keyframes queued> pad=<stale gamepad>
//    rumble=<stale rumble gamepad> tex=<stale video texture>
//    cmap=<colormaps set> skipbl=<skipblstart>
//    dehtab=<hash of the weapon/ammo/misc tables DEHACKED patches>
//    dehstr=<string replacements> dehfiles=<-deh files listed>
//    cheats=<cheat codes replaced> pars=<par times changed>
//    dloop=<default demo-loop entries edited>
//    dirtylv=<levels in p_dirty's archive> compres=<COMPDB restore pending>
//    pcheats=<console player's cheat flags> gs=<WoofIOS_DebugGameState's gs>"
// A fresh process reads "amlvl=-1/-1 amstop=1 amdef=0 amcol=1 msg=0
// sbar=0 rewind=0 pad=0 rumble=0 tex=0 cmap=0 skipbl=0 dehtab=<its own>
// dehstr=0 dehfiles=0 cheats=0 pars=0 dloop=0 dirtylv=0 compres=0 pcheats=0
// gs=none",
// and so must every later
// session; dehtab must equal the first session's.
const char *WoofIOS_DebugSessionEntryState(void);

// Debug/test telemetry only: "pcheats=<flags>", the console player's cheat
// flags (d_player.h cheat_t: CF_NOCLIP 1, CF_GODMODE 2) right now. Read after
// a session that typed iddqd, it shows the cheat took; the statics outlive
// the session (issue #304). Shown on the post-session zone line.
const char *WoofIOS_DebugPlayerCheatsNow(void);

// Debug/test telemetry only: the DEHACKED-patched state as it stands right
// now -- "now dehtab=<hash> dehfiles=<n> cheats=<n> pars=<n> dehwarn=<n>
// inithealth=<n>" (fields as in WoofIOS_DebugSessionEntryState; dehwarn is
// how many DEH_Warning lines this session's patches drew and inithealth the
// Misc value "Initial Health", 100 unless a patch set it; issue #741). Read
// after a session that loaded a patch, it shows the patch took (issue #270).
const char *WoofIOS_DebugDehNow(void);

// Debug/test telemetry only: "now dirtylv=<n> compres=<0|1>", p_dirty's
// archived levels and the COMPDB restore flag as they stand right now. Read
// after a session run with WADDLE_DEBUG_ARCHIVE_LEVEL/_COMPDB_MATCH, it shows
// the hooks fired (issue #268).
const char *WoofIOS_DebugLevelStateNow(void);

// Debug/test telemetry only: "ambox=<min x>,<min y>,<max x>,<max y>", the
// map bounds the automap last computed (AM_LevelInit), in map units. Read
// after a session that opened the automap, it is that session's map's.
const char *WoofIOS_DebugAutomapBounds(void);

// Debug readout for the map (#754, #765): "maplines=<n> square=<w>x<h>
// inpicture=<a> recorded=<b> empty=<c> handovers=<d> cornermoves=<e>
// levels=<f> unanswered=<g>".
//
// n is the most segments one frame of this process handed over. w and h are
// what a square of map lines comes out as through the recorder, in the units
// of WoofIOS_GetMapLines; they must be equal, or the app draws a map of the
// wrong shape. Both read the minimap's view as the last recorded frame left
// it, so they are good after a session as well.
//
// The rest count the last session's finished frames with a level on screen:
// a drew the minimap in the picture, b handed it over for the app's place
// instead, and c of those handed over no line at all, which no frame of a
// level should (the player's arrow is lines). d is how often the map went
// from the picture to the app's place or back, and e how often the minimap
// in the picture changed its rect. In a session whose window never changes,
// c, d and e are 0: the map is in one place from its first frame. f is how
// many levels those frames were of, one after another. A seventh field,
// unanswered=<g>, counts the frames drawn while a host was set and had not
// yet said where the map goes; with the app's controls up it is 0. When e is
// not 0 the readout ends in firstmove=<...>, one token: the minimap's rect,
// the corner the app gave, the window and the picture, each before and after
// the first such change, and the frame's number. Whichever moved is the cause.
const char *WoofIOS_DebugMapStrip(void);

// Debug/test telemetry only: what the engine sees of the overlay's input,
// for the in-game debug HUD --
//   "pad=<name> <virtual|foreign|none> pads=<count> btn=<events> menu=<item|off>"
// where virtual means the gamepad the engine has open IS the overlay's
// virtual pad (so its axes are read), foreign means some other controller
// got there first (buttons still arrive, axes do not), btn counts gamepad
// button events the engine has turned into its own events this session, and
// menu is the cursor item while a menu is up. Built so a Revyl device run
// can read from a screenshot why a USE tap or a stick drag did nothing.
const char *WoofIOS_DebugInputState(void);

// Make the engine read its gamepad input from the overlay's virtual pad even
// if another controller was opened first. The host app calls this whenever
// the overlay is the intended input (visible, or forced by the proof
// harness); with a real controller in use the overlay hides and this is not
// called, so the engine keeps that controller. No-op before the pad exists.
void WoofIOS_SelectTouchGamepad(void);

// The converse: a physical controller connected and the host app hid its
// overlay, so the engine should read that controller. Picks the first
// gamepad SDL lists that is not the overlay's virtual pad; no-op when there
// is none. The virtual pad stays attached, so WoofIOS_SelectTouchGamepad can
// take input back when the controller goes away.
void WoofIOS_SelectPhysicalGamepad(void);

// Debug/test telemetry only, engine-internal (called from d_main.c at the top
// of the game loop): with WADDLE_DEBUG_GLOBALS_DIFF in the environment,
// snapshots the writable data sections of the image the engine is linked
// into and, from the second call on, prints one GLOBALDIFF line per byte
// range that changed since the previous call. Scripts/globals-diff.py names
// the variables. This is how the stale-static family behind issue #253 gets
// enumerated instead of found one crash at a time.
void WoofIOS_DebugGlobalsCheckpoint(void);

// Engine-internal: called only from i_input.c's I_ReadMouse (WOOF_IOS
// build), not part of the overlay-facing API above. Returns the turn
// accumulated since the last call and resets it to 0.
float WoofIOS_ConsumeTouchTurn(void);

// --- Soft-keyboard text injection (touch cheat/text entry) ---
// The overlay summons the iOS system keyboard on a four-finger tap and
// funnels each keystroke here. These post synthesized events directly onto
// the engine queue via D_PostEvent, bypassing SDL text input (which is
// stopped on iOS and flaky on the simulator). Main-thread-only, same
// contract as the touch-control functions above.

// Which text-entry context the engine is in right now, so the overlay can
// gate the keyboard: only summon during live gameplay (cheats) or while the
// save-name field is capturing input -- never at the title or in menus.
typedef enum
{
    WOOF_TEXT_CTX_NONE = 0,   // title, menus, intermission/finale, demo, etc.
    WOOF_TEXT_CTX_GAMEPLAY,   // in a live level, no menu, not paused (cheats)
    WOOF_TEXT_CTX_SAVENAME,   // menu save-name entry is active
} WoofIOS_TextInputContext;

WoofIOS_TextInputContext WoofIOS_GetTextInputContext(void);

// Inject one typed character. Posts BOTH an ev_keydown (data2 = lowercased
// char) that the cheat matcher (m_cheat.c M_FindCheats) reads, AND an
// ev_text (data1 = char) that menu save-name entry (mn_menu.c) reads -- so
// one call serves cheats and save-name typing wherever the responder chain
// currently is.
void WoofIOS_InjectChar(char c);

// One edge of a held key, by Doom key code (doomkeys.h): ev_keydown when
// `down`, ev_keyup otherwise. The overlay's automap gestures use it (issue
// #113), since the automap pans and zooms while the arrows, '=' and '-' are
// held; the caller pairs every down with an up. Not gated on the text
// context, unlike WoofIOS_InjectChar. Main-thread-only.
void WoofIOS_InjectKey(int key, bool down);

// Auto-use (issue #114): when on, a usable line within use range ahead of a
// forward-moving player presses USE for them, once per line. Off by default;
// the host app turns it on for touch input and off while a physical
// controller or hardware keyboard drives the session. Main-thread-only.
void WoofIOS_SetAutoUse(bool enabled);

// Debug/test telemetry only: "autoUse: enabled=<0|1> presses=<n>", the
// switch as it stands and how many times auto-use pressed USE this session
// (counted at the press, reset at session start).
const char *WoofIOS_DebugAutoUseState(void);

// Debug/test telemetry only (issue #597): builds the array 0, 1, ..., count-1
// with array_push, runs the engine's own array_delete_n(v, index, n) on it
// (M_ArrayDelete, m_array.c; n = 1 is array_delete) and returns what is left,
// in order, as "0,1,3" -- "" when nothing is left, "bad" when count is not in
// 1...32 or index and n do not name elements of the array. Touches no engine
// state and needs no session, so a unit test can call it at any time.
const char *WoofIOS_DebugArrayDelete(int count, int index, int n);

// True while the engine's automap is up (doomstat's `automapactive`), so the
// overlay can route free-area touches to the map instead of the sticks.
bool WoofIOS_IsAutomapActive(void);

// Inject a Backspace keypress (ev_keydown, KEY_BACKSPACE) -- edits the
// save-name field.
void WoofIOS_InjectBackspace(void);

// Inject an Enter keypress (ev_keydown, KEY_ENTER) -- commits the save-name
// field (input_menu_enter -> MENU_ENTER). Harmless during gameplay.
void WoofIOS_InjectMenuConfirm(void);

// --- Touch menus: a touch as the engine menu's pointer ---
// Woof's menus take an absolute pointer; the overlay feeds one from touches
// through these. Main-thread-only, same contract as the touch-control
// functions above.

// Move the menu pointer to a point in the SDL window's coordinate space
// (UIKit points, as the overlay reads a touch). Posts ev_mouse_state; no-op
// when no menu is up or before the window exists. Post this BEFORE a press.
void WoofIOS_InjectMenuPointer(float x_points, float y_points);

// Press (`down`) or release the pointer as the left mouse button, which is
// menu-enter. A press is dropped, returning false, when no menu is up or
// while a Y/N prompt or a save-delete confirmation is showing (a click
// there answers "yes"). A release is posted whenever a press was, even if
// the menu has since closed, so the button never stays held.
bool WoofIOS_InjectMenuTap(bool down);

// True when this window point (UIKit points) is on something the engine's
// menu draws and a press there would act on: a slot of the Load or Save
// list (issue 430), or on a setup screen a tab or the touchable part of a
// row -- its label and setting, or for a slider the slider (issue 440).
// False for the main menu and the other big-font menus, whose items' rects
// are the whole width of the screen; with no menu up; during a Y/N prompt,
// a delete or reset confirmation, or while a setup item is being changed;
// and beside the picture. The overlay asks before giving a touch to one of
// its buttons drawn over the picture, so what is drawn under the finger is
// chosen instead.
bool WoofIOS_IsDrawnMenuItemAtPoint(float x_points, float y_points);

// Answer the Y/N prompt or save-delete confirmation on screen: a paired
// keydown/keyup of 'y' or 'n'. Dropped unless one is showing.
void WoofIOS_InjectMenuAnswer(bool yes);

// True while a row of a Key Bindings screen is waiting for the input to
// bind. The engine binds whatever arrives next, and the overlay arrives as
// a mouse button (a touch) and as pad buttons (FIRE, USE, the weapon
// buttons, the stick), so while this is true the overlay sends none of
// them; WoofIOS_InjectMenuTap drops a press on its own account. The menu
// button still cancels. A real keyboard, controller or mouse is not the
// overlay's and binds as it always did.
bool WoofIOS_IsBindingPending(void);

// True while a Y/N prompt ("Quit?", "Load game?", ...) or the Load/Save
// delete confirmation is up, so the overlay can show its Yes/No buttons.
bool WoofIOS_IsMenuMessageShowing(void);

// True on the title screen or during a demo while no menu is up, so the
// overlay can open the menu on a tap (console "press any button").
bool WoofIOS_IsAttractMode(void);

// --- Weapon-select grid ---
// The overlay's grid of the nine weapons, in engine order (wp_fist,
// wp_pistol, wp_shotgun, wp_chaingun, wp_missile, wp_plasma, wp_bfg,
// wp_chainsaw, wp_supershotgun). Main-thread-only, same contract as the
// touch-control functions above.
#define WOOF_IOS_NUM_WEAPONS 9
typedef struct
{
    bool owned;    // the player has the weapon
    bool can_fire; // enough ammo for one shot, by P_CheckAmmo's rule
} WoofIOS_WeaponSlot;

// Fills all nine entries and returns true while the engine reports a live
// local player in a level (gamestate GS_LEVEL, no demo playback, PST_LIVE);
// otherwise returns false and leaves `out` untouched, and the grid may not
// open. WoofIOS_Run starts every session at GS_NONE (a fresh process would
// otherwise read zero, which is GS_LEVEL, and a later session the last
// one's final state), so the gate refuses a session's start before its
// first level load as well as intermission, finale, the title/demo screens
// and a dead player. It does not look at the menu or pause; the overlay
// checks the menu itself.
bool WoofIOS_GetWeaponSelectState(WoofIOS_WeaponSlot out[WOOF_IOS_NUM_WEAPONS]);

// The console player's weapon as the overlay's ring should see it: the
// pending weapon if a switch is under way, else the ready weapon, as 0..8 in
// the order above. -1 whenever WoofIOS_GetWeaponSelectState would return
// false (same gate, same gap before a session's first level load). The
// ring's shared slots (fist/chainsaw, shotgun/SSG) read it to know which
// partner is up.
int WoofIOS_GetSelectedWeapon(void);

// Switch to weapon 0..8 on the next built command, as a direct selection:
// the engine's fist/chainsaw and shotgun/SSG toggles are skipped. Out of
// range is ignored, and so is any call while WoofIOS_GetWeaponSelectState
// would return false; a weapon not owned is the engine's usual no-op.
// Accepted (and counted in ws) does not guarantee applied: a select made
// while a menu is open or the game is paused is latched all the same, and
// is then either applied under the menu or carried by a command the game
// discards, as is one built into a command that pause or save overwrites
// with BT_SPECIAL.
void WoofIOS_SelectWeapon(int weapon);

// Switch to the engine's best weapon for the ammo held (P_SwitchWeapon) on
// the next built command. Not routed through a key, so rebinding cannot
// break it. Ignored while WoofIOS_GetWeaponSelectState would return false;
// accepted is not guaranteed applied, as for WoofIOS_SelectWeapon.
void WoofIOS_SelectBestWeapon(void);

// Copies the Doom-format picture of frame 0 of the weapon's ready-state
// sprite into `buf` (a PNG sprite arrives converted), for the overlay to
// decode with PLAYPAL. Returns the bytes written, or 0 while gamestate is
// not GS_LEVEL, if there is no sprite, or if `cap` is too small. The
// gamestate check is the same one WoofIOS_GetWeaponSelectState makes.
int WoofIOS_CopyWeaponSprite(int weapon, unsigned char *buf, int cap);

// Copies the first 768 bytes of PLAYPAL (palette 0) into `buf`. Returns 768,
// or 0 while gamestate is not GS_LEVEL, if there is no PLAYPAL, or if `cap`
// is too small.
int WoofIOS_CopyPlaypal(unsigned char *buf, int cap);

// Debug/test telemetry only, its own debug-HUD segment:
//   "cm=<off|msg|setup|main|load|save|epi|skill|options|other> msg=<0|1>
//    mp=<pointer writes> mt=<press+release writes> md=<presses dropped>
//    iw=<item width> ep=<E5M1|E1M1|...> map=<E5M1> tgt=<x,y|x,y|...>"
// where ep lists the map each row of the episode menu starts, top to bottom
// ("-" on any other menu), map is the level being played ("-" outside one,
// demos included), tgt lists the current big-font menu's item centres as window
// points, so a UI test taps real screen positions, and iw is the width of
// an item's rect in window points (0 with no items), so it can tell how far
// along a row a tap is still on the item. Counters reset at session start.
const char *WoofIOS_DebugMenuState(void);

// Debug/test telemetry only (issue 440): the engine's setup screen that is
// up, or "ss=-1" with none:
//   "ss=<screen> pg=<page> on=<cursor item> sel=<0|1>
//    tabs=<x,y,w,h|...> items=<K[x]:press:drawn:value|...>"
// Every rect is "x,y,w,h" in whole window points. For an item, K is its
// kind (T slider, O on/off, C choice, N number, I input binding, F opens a
// screen, R reset button, W weapon number, - title or other), a following x
// says the cursor cannot land on it, `press` is where a press acts on it,
// `drawn` is what it draws, and `value` its integer setting (0 where it has
// none). Too long for the HUD strip; the overlay publishes it on its own
// accessibility element.
const char *WoofIOS_DebugSetupState(void);

// --- Overlay layout: where the picture is ---
// The rectangle the engine is drawing the game into, in the SDL window's
// coordinate space (UIKit points, the space the overlay lays out in). The
// picture only fills the window when their shapes agree; otherwise it is
// letterboxed or pillarboxed, and Doom's status bar (the bottom 32 of the
// picture's 200 rows) sits inside the window rather than along its bottom
// edge. Returns false, leaving the outputs untouched, before the window and
// renderer exist. Main-thread-only, same contract as the touch-control
// functions above.
bool WoofIOS_GetPictureRect(float *x, float *y, float *w, float *h);

// --- Half-open fold: where the picture may be ---
// Confines the picture to one part of the window, given in the same space
// WoofIOS_GetPictureRect answers in. The engine fits the picture's own shape
// inside the area and centres it there, and WoofIOS_GetPictureRect, menu taps
// and the mouse all follow. For an iPhone Duo standing half open, where the
// picture belongs above the fold (issue 373). An area with no size is the
// same as clearing. The engine forgets the area when a session starts, so
// the overlay sets it per session. Main-thread-only.
void WoofIOS_SetPictureArea(float x, float y, float w, float h);

// Gives the picture the whole window back.
void WoofIOS_ClearPictureArea(void);

// --- Session cost counters (issue #612) ---
// Always on and cheap: two clock reads per 4096-frame music buffer (one
// every 92.9 ms at 44,100 Hz) and two per SoundFont load. Reset when
// WoofIOS_Run starts a session; read them after it returns. Times are in
// nanoseconds from SDL_GetTicksNS.
#include <stdint.h>
typedef struct
{
    // Every I_FillStream call of the music device that played (EAS,
    // FluidSynth, OPL3, or a streamed format), on the music thread.
    uint64_t synth_ns;          // total time inside I_FillStream
    uint64_t frames_rendered;   // stereo frames those calls returned
    // How long those frames play, each at its stream's own rate (EAS
    // renders at 22,050 Hz, FluidSynth at 44,100), and the last such rate.
    uint64_t audio_ns;
    int sample_rate;
    uint64_t buffers_rendered;  // calls that returned at least one frame
    // The longest single call, kept in two: refills while the song plays
    // (UpdatePlayer), which are what can run the queue dry and what a
    // real-time budget is read against; and the four fills at each song's
    // start (StartPlayer), made before the source plays, where dynamic
    // sample loading reads the song's first samples.
    uint64_t worst_buffer_ns;
    uint64_t worst_prefill_buffer_ns;
    // Times the OpenAL music source stopped because its queue of four
    // buffers ran dry while the song was neither paused nor being stopped,
    // and the music thread restarted it. An audio-session interruption that
    // stops the source counts too; a profiled run has none.
    uint64_t underruns;
    // The last successful fluid_synth_sfload this session (a player's
    // SoundFont or a WAD's SNDFONT lump); -1 when none loaded. With dynamic
    // sample loading on, this reads the SoundFont's structure; samples load
    // later, as presets are chosen, inside the synth time above.
    int64_t soundfont_load_ns;
    int soundfont_loads;        // how many loads succeeded this session
    // From WoofIOS_Run's entry to the first frame drawn with the game in a
    // level (a demo's level included); -1 if the session never drew one.
    int64_t run_to_first_level_frame_ns;
} WoofIOS_SessionCounters;

void WoofIOS_GetSessionCounters(WoofIOS_SessionCounters *out);

// Engine-internal recorders for the counters above: i_oalmusic.c (buffers,
// underruns), i_flmusic.c (SoundFont loads) and d_main.c (first level frame).
void WoofIOS_CountMusicBuffer(uint64_t ns, int frames, int rate, bool prefill);
void WoofIOS_CountMusicUnderrun(void);
void WoofIOS_CountSoundFontLoad(uint64_t ns);
void WoofIOS_MarkFrameDrawn(bool in_level);

// Where the map goes (#754, #765).
//
// The engine draws its minimap as a status bar widget near the picture's
// top-left corner. Two things about that are the app's to say, because only
// it knows the window: how far in from the corner the widget has to start (a
// notch, a status column, a rounded screen corner), and whether there is
// room for the map outside the picture instead (the lower display of a Duo
// standing half open, the band above the picture in an upright window), in
// which case the widget is not drawn and each frame hands its line segments
// over for the app to stroke. What is on the map and whether there is one at
// all stay the engine's decisions.
//
// The app owns the place and the engine never draws without having asked:
// before a session's first frame, and again before the first frame after
// its window or its picture changed, it calls the host's `place_map` on its
// own thread and draws only when that has returned. The host answers by
// calling WoofIOS_SetMapPlace before it returns. So there is no frame the
// app has not spoken for, and nothing here waits or times out. The app may
// also call WoofIOS_SetMapPlace at any other time, when something only it
// can see has changed (the safe area, a controller hiding the controls);
// that applies from the next frame.
//
// `place_map` returns false when the app cannot answer yet (its controls
// are not up). The engine then draws that frame as it would with no host,
// the minimap in the picture's corner, and asks again before the next one.
//
// After every frame that changed what is shown of the map (it appeared,
// went, moved, or a frame's segments are ready), the engine calls
// `map_shown`, and the app reads WoofIOS_GetMinimapRect and
// WoofIOS_GetMapLines. A frame the screen wipe is about to bring in counts
// from when the wipe starts, not from when it ends, and `held` is true for
// it: the engine will show that frame for over a second without letting the
// run loop turn, so whatever the app changes for it has to be committed
// before `map_shown` returns.
//
// Main thread only, like everything here. Set the host before WoofIOS_Run
// and clear it (NULL) after; the place is forgotten when a session starts.
typedef struct
{
    // The engine's window, and the picture inside it, in window points (the
    // space WoofIOS_GetPictureRect answers in), as the frame about to be
    // drawn has them.
    float window_w, window_h;
    float picture_x, picture_y, picture_w, picture_h;
} WoofIOS_FrameGeometry;

typedef struct
{
    // The window point the minimap in the picture may not start left of or
    // above. It only ever moves the widget right and down from where the
    // status bar data puts it, and never out of the picture.
    float corner_x, corner_y;
    // The size, in window points, of the place the app will draw the map
    // in; zero or less for none, which leaves the minimap in the picture.
    float outside_w, outside_h;
} WoofIOS_MapPlace;

typedef struct
{
    bool (*place_map)(const WoofIOS_FrameGeometry *geometry);
    void (*map_shown)(bool held);
} WoofIOS_MapHost;

void WoofIOS_SetMapHost(const WoofIOS_MapHost *host);
void WoofIOS_SetMapPlace(const WoofIOS_MapPlace *place);

// WoofIOS_GetMinimapRect: where the last frame drew the minimap, in window
// points. False, leaving the outputs untouched, when that frame drew none:
// the setting is off, strict mode is on, the WAD's own status bar has no
// minimap, the full map is up, the map is outside, or no level is on screen.
bool WoofIOS_GetMinimapRect(float *x, float *y, float *w, float *h);

// WoofIOS_GetMapLines: the segments of the last frame, or -1 when that frame
// recorded none (no place outside, and every other case in which
// WoofIOS_GetMinimapRect is false). Coordinates count from the place's top
// left corner in units of 1 / WOOFIOS_MAP_LINE_SCALE of a point, already
// clipped to it. The zoom is the minimap's own: a point shows as much map as
// a point of the minimap in the picture would. `serial` changes with every
// recorded frame. The array is the engine's and is overwritten by the next
// frame; read it on the engine's thread and copy what must outlast the call.
#define WOOFIOS_MAP_LINE_SCALE 2

typedef struct
{
    int16_t x1, y1, x2, y2;
    uint8_t r, g, b, reserved;
} WoofIOS_MapLine;

int WoofIOS_GetMapLines(const WoofIOS_MapLine **lines, uint32_t *serial);

// Engine-internal, d_main.c. WoofIOS_BeforeFrame: asks the host where the
// map goes when it has to. Called twice a frame: before anything is drawn,
// and again directly above the status bar, which is what draws the map,
// because the renderer between the two lets events in (NetUpdate).
// WoofIOS_MapFrameComposed: a frame is drawn and about to be brought in by a
// screen wipe; what it shows of the map counts from now.
void WoofIOS_BeforeFrame(void);
void WoofIOS_MapFrameComposed(void);

// Engine-internal, st_stuff.c: records the minimap for the app instead of
// drawing it, when the app has a place outside. `width_units` is the widget's width in
// status bar units, `scale` its SBARDEF scale. Nonzero if it recorded.
int WoofIOS_RecordMinimap(int width_units, int scale, int unscaledw);

// Engine-internal, st_stuff.c: `x` and `y` are in status bar units (200 rows;
// x counted from the 4:3 frame's left edge, which is `deltaw` units in from
// the picture's left edge, the picture being `unscaledw` units wide).
void WoofIOS_ClampMinimapOrigin(int *x, int *y, int w, int h, int deltaw,
                                int unscaledw);
void WoofIOS_NoteMinimapDrawn(int x, int y, int w, int h, int deltaw,
                              int unscaledw);

#endif
