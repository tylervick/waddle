//
// iOS host-app entry point. Replaces i_main.c: instead of letting the
// engine exit() the process (fatal on iOS), all exits unwind back here.
//
#include "woof_ios.h"

#include <locale.h>
#include <math.h>
#include <pthread.h>
#include <setjmp.h>
#include <stdatomic.h>
#include <signal.h>
#include <stdarg.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// SDL_MAIN_HANDLED tells SDL_main.h we are supplying our own entry point
// (SwiftUI's synthesized main) instead of letting it inject its normal
// platform trampoline (which on iOS would otherwise compile an actual
// main()/UIApplicationMain shim into this translation unit and collide
// with Swift's). We still need the header for the SDL_SetMainReady()
// declaration used in WoofIOS_Run() below.
#define SDL_MAIN_HANDLED
#include "SDL3/SDL.h"
#include "SDL3/SDL_main.h"

#include <ctype.h>

#include "config.h"
#include "d_event.h"  // event_t / ev_keydown / ev_text
#include "d_main.h"   // D_PostEvent
#include "doomdef.h"  // gamestate_t, GS_LEVEL
#include "doomkeys.h" // KEY_BACKSPACE, KEY_ENTER
#include "doomtype.h" // `boolean` typedef backing the `menuactive` extern below
#include "i_printf.h"
#include "m_argv.h"
#include "m_array.h"
#include "z_zone.h"  // pu_tag for the session-start seam
// Weapon-select grid (WoofIOS_GetWeaponSelectState and friends):
#include "d_items.h"  // weaponinfo[]
#include "deh_misc.h" // deh_bfg_cells_per_shot
#include "doomstat.h" // players[], consoleplayer, mbf21
#include "info.h"     // states[], num_states, num_sprites
#include "m_swap.h"   // SHORT, LONG for the patch header
#include "mn_internal.h" // mrect_t for the setup-screen telemetry
#include "r_state.h"  // sprites, firstspritelump, numspritelumps
#include "v_palette.h" // playpal_global, PLAYPAL_BYTES
#include "v_patch.h"  // V_CachePatchNum, V_LumpSize
#include "w_wad.h"    // lumpcache, numlumps

void D_DoomMain(void);

static jmp_buf exit_env;
static int exit_env_valid;
static pthread_t session_thread;

// Previous SIGTERM disposition, saved/restored around each session (static:
// locals don't reliably survive the longjmp back into WoofIOS_Run's frame).
static struct sigaction previous_sigterm;

// Touch-control shim state (Plan 3; see the block comment further down).
// Declared here, ahead of WoofIOS_Run, because the unwind path below must
// reset them across sessions -- same stale-global hazard as the statics
// documented in WOOF_UPSTREAM.md's Task 10 section, extended to this
// module by Plan 3 Task 1's fix round 1.
static SDL_JoystickID touch_joystick_id;
static SDL_Joystick *touch_joystick;
static int touch_event_count;
static float touch_turn_accum;

// Per-control write counts behind touch_event_count (issue #48): which SDL
// button or axis each write went to, so a test can attribute an input to
// the control that drove it rather than to "some input". Counted at the
// write sites below and reset with touch_event_count at session start.
#define TOUCH_BUTTON_SLOTS 32
#define TOUCH_AXIS_SLOTS 8
static int touch_button_writes[TOUCH_BUTTON_SLOTS];
static int touch_axis_writes[TOUCH_AXIS_SLOTS];
static int touch_turn_writes;
// Touch-menu counters (WoofIOS_DebugMenuState) and the held press.
static int touch_menu_pointer_writes;
static int touch_menu_tap_writes;
static int touch_menu_tap_dropped;
static bool touch_menu_tap_held;
// Keys injected by WoofIOS_InjectKey (issue #113: the automap's pan and
// zoom are held keys), counted per Doom key code the same way.
#define TOUCH_KEY_SLOTS 256
static int touch_key_writes[TOUCH_KEY_SLOTS];
// Weapon-grid selections the engine accepted (WoofIOS_SelectWeapon and
// WoofIOS_SelectBestWeapon), the ws:<n> of WoofIOS_DebugTouchWrites.
static int touch_weapon_selects;

// Lazily-opened gamepad-layer view of touch_joystick, used only by
// WoofIOS_DebugTriggerValue (test telemetry) to read back the value Woof's
// gamepad API reports, as opposed to the raw joystick axis the overlay
// writes. SDL ref-counts the underlying joystick per instance ID (see
// SDL_OpenJoystick), so opening this alongside touch_joystick is safe and
// closing it independently does not invalidate touch_joystick.
static SDL_Gamepad *touch_gamepad;

void WoofIOS_ExitUnwind(int rc)
{
    if (exit_env_valid)
    {
        // longjmp may only unwind the stack of the thread that called
        // setjmp. I_Error is occasionally reachable from helper threads
        // (e.g. sound callbacks); jumping from one of those into the main
        // thread's frame is undefined behavior that would corrupt both
        // stacks. Fail hard and diagnosably instead.
        if (!pthread_equal(pthread_self(), session_thread))
        {
            abort();
        }
        exit_env_valid = 0;
        // setjmp cannot distinguish 0, so shift non-negative codes up by 1.
        longjmp(exit_env, rc >= 0 ? rc + 1 : rc);
    }
    // Not running under WoofIOS_Run (should not happen on iOS).
    exit(rc);
}

void WoofIOS_RequestQuit(void)
{
    SDL_Event event = {0};
    event.type = SDL_EVENT_QUIT;
    SDL_PushEvent(&event);
}

// --- Session-entry state (issue #268) ---
//
// What WoofIOS_Run hands D_DoomMain: values a fresh process has before its
// first session, captured after every per-session reset above has run. Kept
// apart from the session-start string (captured later, at the game loop)
// because these are rewritten during init, so only the entry point can see
// whether the previous session's values were still there.
static char session_entry_state[384];

static const char *DebugGameStateName(void);

static void WoofIOS_DebugSessionEntryCheckpoint(void)
{
    extern void AM_DebugSessionEntry(char *buf, size_t len);
    extern int ST_DebugMessageLeft(void);
    extern int ST_DebugStatusbarSet(void);
    extern int G_DebugRewindCount(void);
    extern int I_DebugStaleGamepad(void);
    extern int I_DebugRumbleGamepadSet(void);
    extern int I_DebugVideoTextureSet(void);
    extern boolean skipblstart;
    extern int R_DebugColormapsSet(void);
    extern unsigned DEH_DebugTablesHash(void);
    extern int DEH_DebugStringCount(void);
    extern int DEH_DebugFileCount(void);
    extern int M_DebugCheatsChanged(void);
    extern int DEH_DebugPartimesChanged(void);
    extern int D_DebugDemoLoopsChanged(void);
    extern int P_DebugDirtyLevelCount(void);
    extern int G_DebugRestoreCompPending(void);
    extern int G_DebugPlayerCheats(void);
    char am[96];
    AM_DebugSessionEntry(am, sizeof(am));
    snprintf(session_entry_state, sizeof(session_entry_state),
             "%s msg=%d sbar=%d rewind=%d pad=%d rumble=%d tex=%d cmap=%d skipbl=%d"
             " dehtab=%08x dehstr=%d dehfiles=%d cheats=%d pars=%d dloop=%d"
             " dirtylv=%d compres=%d pcheats=%d gs=%s",
             am, ST_DebugMessageLeft(), ST_DebugStatusbarSet(),
             G_DebugRewindCount(), I_DebugStaleGamepad(), I_DebugRumbleGamepadSet(),
             I_DebugVideoTextureSet(), R_DebugColormapsSet(), skipblstart,
             DEH_DebugTablesHash(), DEH_DebugStringCount(), DEH_DebugFileCount(),
             M_DebugCheatsChanged(), DEH_DebugPartimesChanged(), D_DebugDemoLoopsChanged(),
             P_DebugDirtyLevelCount(), G_DebugRestoreCompPending(), G_DebugPlayerCheats(),
             DebugGameStateName());
}

// Debug/test telemetry only: "pcheats=<flags>", the console player's cheat
// flags as they stand right now. Read after a session that typed a cheat,
// it shows the cheat took (issue #304); the statics outlive the session, so
// this is also what the next session would inherit without
// G_ResetSessionPlayers. ContentView appends it to the zone line.
const char *WoofIOS_DebugPlayerCheatsNow(void)
{
    extern int G_DebugPlayerCheats(void);
    static char buf[24];
    snprintf(buf, sizeof(buf), "pcheats=%d", G_DebugPlayerCheats());
    return buf;
}

const char *WoofIOS_DebugSessionEntryState(void)
{
    return session_entry_state;
}

const char *WoofIOS_DebugLevelStateNow(void)
{
    extern int P_DebugDirtyLevelCount(void);
    extern int G_DebugRestoreCompPending(void);
    extern const char *P_DebugLastBSPFormatName(void);
    extern const char *P_DebugLastBlockmapFormatName(void);
    static char buf[96];
    // nodes= and bmap= name the last level's node and blockmap formats (issue
    // #79: CompressedNodesTests reads them); "none" before a level loads.
    snprintf(buf, sizeof(buf), "now dirtylv=%d compres=%d nodes=%s bmap=%s",
             P_DebugDirtyLevelCount(), G_DebugRestoreCompPending(),
             P_DebugLastBSPFormatName(), P_DebugLastBlockmapFormatName());
    return buf;
}

const char *WoofIOS_DebugDehNow(void)
{
    extern unsigned DEH_DebugTablesHash(void);
    extern int DEH_DebugFileCount(void);
    extern int M_DebugCheatsChanged(void);
    extern int DEH_DebugPartimesChanged(void);
    extern int DEH_DebugWarningCount(void);
    static char buf[128];
    snprintf(buf, sizeof(buf),
             "now dehtab=%08x dehfiles=%d cheats=%d pars=%d dehwarn=%d"
             " inithealth=%d",
             DEH_DebugTablesHash(), DEH_DebugFileCount(), M_DebugCheatsChanged(),
             DEH_DebugPartimesChanged(), DEH_DebugWarningCount(),
             deh_initial_health);
    return buf;
}

// What the frames of this session showed of the map, for
// WoofIOS_DebugMapStrip. Frames are finished frames with a level on screen.
static struct
{
    int in_picture;   // drew the minimap in the picture
    int recorded;     // handed the map over for the app's place instead
    int empty;        // ...of which handed over no line at all
    int handovers;    // times the map went from one of those to the other
    int corner_moves; // times the minimap in the picture changed its rect
    int levels;       // levels those frames were of, one after another
    int unanswered;   // drawn with a host that had not said where the map goes
    int home;         // 0 none yet, 1 the picture, 2 the app's place
    int level;        // the level of the last such frame
} map_count;

// The first time the minimap in the picture changed its rect, said in full:
// its rect, the corner the app gave and the window and picture, each before
// and after. Which of the three moved is who moved it.
static char map_first_move[300];

const char *WoofIOS_DebugMapStrip(void)
{
    extern void AM_DebugRecordedSquare(char *buf, size_t len);
    extern int WoofIOS_DebugMapLineCount(void);
    static char buf[560];
    char square[32];
    AM_DebugRecordedSquare(square, sizeof(square));
    snprintf(buf, sizeof(buf),
             "maplines=%d %s inpicture=%d recorded=%d empty=%d handovers=%d "
             "cornermoves=%d levels=%d unanswered=%d",
             WoofIOS_DebugMapLineCount(), square, map_count.in_picture,
             map_count.recorded, map_count.empty, map_count.handovers,
             map_count.corner_moves, map_count.levels, map_count.unanswered);
    if (map_first_move[0])
    {
        const size_t used = strlen(buf);
        snprintf(buf + used, sizeof(buf) - used, " firstmove=%s",
                 map_first_move);
    }
    return buf;
}

const char *WoofIOS_DebugAutomapBounds(void)
{
    extern void AM_DebugBounds(char *buf, size_t len);
    static char buf[64];
    AM_DebugBounds(buf, sizeof(buf));
    return buf;
}

// The Debug-only re-apply seam's state, defined further down; reset at every
// session start (review of PR #620).
extern void (*WoofIOS_TicHook)(void);
static int midi_reapplies;

// --- Session cost counters (issue #612; woof_ios.h) ---
// The music thread writes the buffer counters and the main thread reads
// them after the session, once that thread has been joined; atomics keep a
// read during a session (a debugger, a future HUD) from tearing a value.
static _Atomic uint64_t session_synth_ns;
static _Atomic uint64_t session_frames_rendered;
static _Atomic uint64_t session_audio_ns;
static _Atomic int session_sample_rate;
static _Atomic uint64_t session_buffers_rendered;
static _Atomic uint64_t session_worst_buffer_ns;
static _Atomic uint64_t session_worst_prefill_buffer_ns;
static _Atomic uint64_t session_underruns;
static _Atomic int64_t session_soundfont_load_ns = -1;
static _Atomic int session_soundfont_loads;
static uint64_t session_run_started_ns;
static int64_t session_first_level_frame_ns = -1;

// The corner minimap (#754): see woof_ios.h. All of it runs on the engine's
// thread, which is the thread the app polls from.
static WoofIOS_MapHost map_host;
static bool map_host_answered;          // for map_host_geometry
static WoofIOS_FrameGeometry map_host_geometry;
static WoofIOS_MapPlace map_place;
static bool map_place_set;              // this session
static bool map_frame_composed;         // finished early, for a screen wipe
static bool minimap_noted;      // drawn in the frame now being built
static bool minimap_drawn;      // drawn in the last finished frame
static float minimap_noted_rect[4];
static float minimap_rect[4];

// The map outside the picture (#765): see woof_ios.h.
static WoofIOS_MapLine *map_lines;
static int map_lines_count, map_lines_capacity;
static bool map_lines_noted;    // recorded in the frame now being built
static bool map_lines_ready;    // recorded in the last finished frame
static uint32_t map_lines_serial;
static int map_lines_most;

static void ResetSessionCounters(void)
{
    atomic_store_explicit(&session_synth_ns, 0, memory_order_relaxed);
    atomic_store_explicit(&session_frames_rendered, 0, memory_order_relaxed);
    atomic_store_explicit(&session_audio_ns, 0, memory_order_relaxed);
    atomic_store_explicit(&session_sample_rate, 0, memory_order_relaxed);
    atomic_store_explicit(&session_buffers_rendered, 0, memory_order_relaxed);
    atomic_store_explicit(&session_worst_buffer_ns, 0, memory_order_relaxed);
    atomic_store_explicit(&session_worst_prefill_buffer_ns, 0, memory_order_relaxed);
    atomic_store_explicit(&session_underruns, 0, memory_order_relaxed);
    atomic_store_explicit(&session_soundfont_load_ns, -1, memory_order_relaxed);
    atomic_store_explicit(&session_soundfont_loads, 0, memory_order_relaxed);
    map_lines_noted = false;
    map_lines_ready = false;
    minimap_noted = false;
    minimap_drawn = false;
    memset(&map_count, 0, sizeof(map_count));
    map_first_move[0] = '\0';
    // A session starts not having asked, and with the place nobody gave it:
    // the minimap in the picture, where the status bar data puts it.
    memset(&map_place, 0, sizeof(map_place));
    map_place_set = false;
    map_host_answered = false;
    map_frame_composed = false;
    session_first_level_frame_ns = -1;
    session_run_started_ns = SDL_GetTicksNS();
}

void WoofIOS_CountMusicBuffer(uint64_t ns, int frames, int rate, bool prefill)
{
    atomic_fetch_add_explicit(&session_synth_ns, ns, memory_order_relaxed);
    if (frames > 0 && rate > 0)
    {
        atomic_fetch_add_explicit(&session_audio_ns,
                                  (uint64_t)frames * 1000000000u / (uint64_t)rate,
                                  memory_order_relaxed);
        atomic_store_explicit(&session_sample_rate, rate, memory_order_relaxed);
    }
    if (frames > 0)
    {
        atomic_fetch_add_explicit(&session_frames_rendered, (uint64_t)frames,
                                  memory_order_relaxed);
        atomic_fetch_add_explicit(&session_buffers_rendered, 1,
                                  memory_order_relaxed);
    }
    // One writer (the music thread), so a plain compare-then-store is enough.
    _Atomic uint64_t *worst =
        prefill ? &session_worst_prefill_buffer_ns : &session_worst_buffer_ns;
    if (ns > atomic_load_explicit(worst, memory_order_relaxed))
    {
        atomic_store_explicit(worst, ns, memory_order_relaxed);
    }
}

void WoofIOS_CountMusicUnderrun(void)
{
    atomic_fetch_add_explicit(&session_underruns, 1, memory_order_relaxed);
}

void WoofIOS_CountSoundFontLoad(uint64_t ns)
{
    atomic_store_explicit(&session_soundfont_load_ns, (int64_t)ns, memory_order_relaxed);
    atomic_fetch_add_explicit(&session_soundfont_loads, 1, memory_order_relaxed);
}

void WoofIOS_SetMapHost(const WoofIOS_MapHost *host)
{
    if (host)
    {
        map_host = *host;
    }
    else
    {
        memset(&map_host, 0, sizeof(map_host));
    }
    map_host_answered = false;
}

void WoofIOS_SetMapPlace(const WoofIOS_MapPlace *place)
{
    map_place = *place;
    if (map_place.outside_w <= 0.0f || map_place.outside_h <= 0.0f)
    {
        map_place.outside_w = map_place.outside_h = 0.0f;
    }
    map_place_set = true;
}

static bool FrameGeometry(WoofIOS_FrameGeometry *geometry)
{
    extern boolean I_PictureRectInWindow(float *, float *, float *, float *);
    extern void *I_GetSDLWindow(void);
    int w = 0, h = 0;
    if (!I_PictureRectInWindow(&geometry->picture_x, &geometry->picture_y,
                               &geometry->picture_w, &geometry->picture_h)
        || !SDL_GetWindowSize(I_GetSDLWindow(), &w, &h))
    {
        return false;
    }
    geometry->window_w = (float)w;
    geometry->window_h = (float)h;
    return true;
}

void WoofIOS_BeforeFrame(void)
{
    if (!map_host.place_map)
    {
        return;
    }
    // More than once, because the answer can move the picture (the app
    // confines it to the upper half of a Duo standing half open), and the
    // moved picture is a new question. It settles in two.
    for (int pass = 0; pass < 4; pass++)
    {
        WoofIOS_FrameGeometry geometry;
        if (!FrameGeometry(&geometry))
        {
            return;
        }
        if (map_host_answered
            && !memcmp(&geometry, &map_host_geometry, sizeof(geometry)))
        {
            return;
        }
        map_host_geometry = geometry;
        map_host_answered = map_host.place_map(&geometry);
        if (!map_host_answered)
        {
            return;
        }
    }
}

void WoofIOS_ClampMinimapOrigin(int *x, int *y, int w, int h, int deltaw,
                                int unscaledw)
{
    extern boolean I_PictureRectInWindow(float *, float *, float *, float *);
    float px, py, pw, ph;
    if (!map_place_set || unscaledw <= 0
        || !I_PictureRectInWindow(&px, &py, &pw, &ph))
    {
        return;
    }
    const int min_x =
        (int)ceilf((map_place.corner_x - px) / pw * unscaledw) - deltaw;
    const int min_y = (int)ceilf((map_place.corner_y - py) / ph * 200.0f);
    // Never out of the picture, and never back to the left of or above
    // where the status bar data put it.
    const int max_x = MAX(*x, unscaledw - deltaw - w);
    const int max_y = MAX(*y, 200 - h);
    *x = MIN(MAX(*x, min_x), max_x);
    *y = MIN(MAX(*y, min_y), max_y);
}

void WoofIOS_NoteMinimapDrawn(int x, int y, int w, int h, int deltaw,
                              int unscaledw)
{
    extern boolean I_PictureRectInWindow(float *, float *, float *, float *);
    float px, py, pw, ph;
    if (unscaledw <= 0 || !I_PictureRectInWindow(&px, &py, &pw, &ph))
    {
        return;
    }
    minimap_noted_rect[0] = px + (float)(x + deltaw) / unscaledw * pw;
    minimap_noted_rect[1] = py + (float)y / 200.0f * ph;
    minimap_noted_rect[2] = (float)w / unscaledw * pw;
    minimap_noted_rect[3] = (float)h / 200.0f * ph;
    minimap_noted = true;
}

bool WoofIOS_GetMinimapRect(float *x, float *y, float *w, float *h)
{
    if (!minimap_drawn)
    {
        return false;
    }
    *x = minimap_rect[0];
    *y = minimap_rect[1];
    *w = minimap_rect[2];
    *h = minimap_rect[3];
    return true;
}

static void RecordMapLine(int x1, int y1, int x2, int y2, int color)
{
    if (map_lines_count == map_lines_capacity)
    {
        const int capacity = map_lines_capacity ? map_lines_capacity * 2 : 1024;
        WoofIOS_MapLine *grown = realloc(map_lines, capacity * sizeof(*grown));
        if (grown == NULL)
        {
            return;
        }
        map_lines = grown;
        map_lines_capacity = capacity;
    }
    const byte *rgb = playpal_global->data + (color & 0xff) * 3;
    map_lines[map_lines_count++] = (WoofIOS_MapLine){
        .x1 = x1, .y1 = y1, .x2 = x2, .y2 = y2,
        .r = rgb[0], .g = rgb[1], .b = rgb[2]};
}

int WoofIOS_RecordMinimap(int width_units, int scale, int unscaledw)
{
    extern boolean I_PictureRectInWindow(float *, float *, float *, float *);
    extern void AM_MiniRecorder(int, int, fixed_t,
                                void (*)(int, int, int, int, int));
    float px, py, pw, ph;
    if (map_place.outside_w <= 0.0f || width_units <= 0 || unscaledw <= 0
        || !playpal_global || !playpal_global->data
        || playpal_global->length < PLAYPAL_BYTES
        || !I_PictureRectInWindow(&px, &py, &pw, &ph))
    {
        return 0;
    }
    // The minimap in the picture would be this many points wide and show
    // `scale` map units across them. Keep that zoom over the place's width.
    const float minimap_points = (float)width_units / unscaledw * pw;
    const float across = (float)scale * map_place.outside_w / minimap_points;
    const int width = (int)(map_place.outside_w * WOOFIOS_MAP_LINE_SCALE);
    const int height = (int)(map_place.outside_h * WOOFIOS_MAP_LINE_SCALE);
    if (width < 2 || height < 2 || width > INT16_MAX || height > INT16_MAX
        || across < 1.0f || across > 1.0e6f)
    {
        return 0;
    }
    map_lines_count = 0;
    AM_MiniRecorder(width, height, (fixed_t)across, RecordMapLine);
    map_lines_most = MAX(map_lines_most, map_lines_count);
    map_lines_noted = true;
    return 1;
}

// The most segments one frame of this process recorded, for
// WoofIOS_DebugMapStrip.
int WoofIOS_DebugMapLineCount(void)
{
    return map_lines_most;
}

int WoofIOS_GetMapLines(const WoofIOS_MapLine **lines, uint32_t *serial)
{
    if (!map_lines_ready)
    {
        return -1;
    }
    *lines = map_lines;
    *serial = map_lines_serial;
    return map_lines_count;
}

static void CountMapFrame(void)
{
    // What the last frame with the minimap in the picture was drawn by.
    static float last_corner[2];
    static WoofIOS_FrameGeometry last_geometry;
    const int home = minimap_noted ? 1 : map_lines_noted ? 2 : 0;
    const int level = gameepisode * 100 + gamemap;
    if (level != map_count.level)
    {
        map_count.level = level;
        map_count.levels++;
    }
    if (home == 1)
    {
        map_count.in_picture++;
        if (minimap_drawn)
        {
            for (int i = 0; i < 4; i++)
            {
                if (fabsf(minimap_noted_rect[i] - minimap_rect[i]) > 0.5f)
                {
                    map_count.corner_moves++;
                    break;
                }
            }
        }
        WoofIOS_FrameGeometry geometry = {0};
        FrameGeometry(&geometry);
        if (map_count.corner_moves == 1 && !map_first_move[0])
        {
            snprintf(map_first_move, sizeof(map_first_move),
                     "rect:%.0f,%.0f,%.0f,%.0f>%.0f,%.0f,%.0f,%.0f"
                     ";corner:%.0f,%.0f>%.0f,%.0f"
                     ";window:%.0fx%.0f>%.0fx%.0f"
                     ";picture:%.0f,%.0f,%.0f,%.0f>%.0f,%.0f,%.0f,%.0f"
                     ";frame:%d",
                     minimap_rect[0], minimap_rect[1], minimap_rect[2],
                     minimap_rect[3], minimap_noted_rect[0],
                     minimap_noted_rect[1], minimap_noted_rect[2],
                     minimap_noted_rect[3], last_corner[0], last_corner[1],
                     map_place.corner_x, map_place.corner_y,
                     last_geometry.window_w, last_geometry.window_h,
                     geometry.window_w, geometry.window_h,
                     last_geometry.picture_x, last_geometry.picture_y,
                     last_geometry.picture_w, last_geometry.picture_h,
                     geometry.picture_x, geometry.picture_y,
                     geometry.picture_w, geometry.picture_h,
                     map_count.in_picture);
        }
        last_corner[0] = map_place.corner_x;
        last_corner[1] = map_place.corner_y;
        last_geometry = geometry;
    }
    else if (home == 2)
    {
        map_count.recorded++;
        if (map_lines_count == 0)
        {
            map_count.empty++;
        }
    }
    if (home && map_count.home && home != map_count.home)
    {
        map_count.handovers++;
    }
    if (home)
    {
        map_count.home = home;
    }
}

// What the frame just drawn shows of the map becomes what the app is told.
static void FinishMapFrame(bool in_level, bool held)
{
    if (in_level)
    {
        CountMapFrame();
        if (map_host.place_map && !map_host_answered)
        {
            map_count.unanswered++;
        }
    }
    const bool lines = map_lines_noted && in_level;
    const bool drawn = minimap_noted && in_level;
    bool changed = lines || lines != map_lines_ready || drawn != minimap_drawn;
    if (drawn && !changed)
    {
        for (int i = 0; i < 4; i++)
        {
            changed |= fabsf(minimap_noted_rect[i] - minimap_rect[i]) > 0.5f;
        }
    }
    map_lines_ready = lines;
    if (lines)
    {
        map_lines_serial++;
    }
    map_lines_noted = false;
    minimap_drawn = drawn;
    if (drawn)
    {
        memcpy(minimap_rect, minimap_noted_rect, sizeof(minimap_rect));
    }
    minimap_noted = false;
    if (changed && map_host.map_shown)
    {
        map_host.map_shown(held);
    }
}

void WoofIOS_MapFrameComposed(void)
{
    extern boolean screenvisible;
    extern gamestate_t gamestate; // doomstat.h
    FinishMapFrame(screenvisible && gamestate == GS_LEVEL, true);
    map_frame_composed = true;
}

void WoofIOS_MarkFrameDrawn(bool in_level)
{
    if (!map_frame_composed)
    {
        FinishMapFrame(in_level, false);
    }
    map_frame_composed = false;
    if (in_level && session_first_level_frame_ns < 0)
    {
        session_first_level_frame_ns =
            (int64_t)(SDL_GetTicksNS() - session_run_started_ns);
    }
}

void WoofIOS_GetSessionCounters(WoofIOS_SessionCounters *out)
{
    if (out == NULL)
    {
        return;
    }
    out->synth_ns = atomic_load_explicit(&session_synth_ns, memory_order_relaxed);
    out->frames_rendered =
        atomic_load_explicit(&session_frames_rendered, memory_order_relaxed);
    out->audio_ns = atomic_load_explicit(&session_audio_ns, memory_order_relaxed);
    out->sample_rate =
        atomic_load_explicit(&session_sample_rate, memory_order_relaxed);
    out->buffers_rendered =
        atomic_load_explicit(&session_buffers_rendered, memory_order_relaxed);
    out->worst_buffer_ns =
        atomic_load_explicit(&session_worst_buffer_ns, memory_order_relaxed);
    out->worst_prefill_buffer_ns = atomic_load_explicit(
        &session_worst_prefill_buffer_ns, memory_order_relaxed);
    out->underruns = atomic_load_explicit(&session_underruns, memory_order_relaxed);
    out->soundfont_load_ns =
        atomic_load_explicit(&session_soundfont_load_ns, memory_order_relaxed);
    out->soundfont_loads =
        atomic_load_explicit(&session_soundfont_loads, memory_order_relaxed);
    out->run_to_first_level_frame_ns = session_first_level_frame_ns;
}

int WoofIOS_Run(int argc, char **argv)
{
    // Because the host app's main() is SwiftUI's synthesized entry point
    // rather than SDL_main, SDL never saw the readiness registration its
    // SDL_main shim normally performs; SDL_Init would otherwise refuse
    // with "Application didn't initialize properly, did you include
    // SDL_main.h...". This is SDL3's documented escape hatch for
    // embedding it in a host-owned app. Safe to call more than once
    // (idempotent flag set), which matters since WoofIOS_Run may run
    // again for a later session.
    SDL_SetMainReady();

    // Issue #612: the cost counters start here, so the time to the first
    // level frame covers everything this call does before it.
    ResetSessionCounters();

    // Allow every interface orientation for the SDL-owned game window
    // (Plan 4 Task 7b, all-orientations + iPadOS windowed multitasking).
    // Without this hint, UIKit_GetSupportedOrientations
    // (Vendor/src/SDL/src/video/uikit/SDL_uikitwindow.m) falls back to the
    // window's aspect ratio -- Woof's window is wider than tall, so every
    // session forced the interface to landscape and device rotation was
    // ignored. SDL intersects this hint with the app's Info.plist
    // UISupportedInterfaceOrientations (and strips upside-down on iPhone
    // itself), so the plist remains the source of truth for what the app
    // as a whole allows.
    SDL_SetHint(SDL_HINT_ORIENTATIONS,
                "Portrait PortraitUpsideDown LandscapeLeft LandscapeRight");

    // Ignore SIGTERM for the duration of the session. SDL's default signal
    // handling (SDL_quit.c) turns SIGTERM into SDL_EVENT_QUIT -- a desktop
    // convention with no counterpart on iOS, where apps are never asked to
    // quit via SIGTERM (the OS uses lifecycle callbacks and SIGKILL).
    // Observed concretely: the XCUITest harness (xcodebuild, verified via a
    // SA_SIGINFO probe: si_pid = xcodebuild's pid, si_code = SI_USER)
    // delivers a stray SIGTERM to the app-under-test moments after the
    // second engine session's SDL window appears, which SDL converted to a
    // quit and silently ended the session ~2 s in, exit code 0 -- a "dead"
    // second session masquerading as a clean run (Task 10, fix round 1).
    // Installing SIG_IGN *before* SDL_Init also keeps SDL from installing
    // its own converter: SDL_EventSignal_Init only claims a signal whose
    // disposition is SIG_DFL. Explicit in-app quits are unaffected (they
    // are pushed directly as SDL_EVENT_QUIT by WoofIOS_RequestQuit or the
    // in-game menu). The previous disposition is restored on unwind so
    // process teardown outside a session (e.g. the test harness's normal
    // end-of-test terminate) behaves normally.
    struct sigaction ignore_term;
    memset(&ignore_term, 0, sizeof(ignore_term));
    sigemptyset(&ignore_term.sa_mask);
    ignore_term.sa_handler = SIG_IGN;
    sigaction(SIGTERM, &ignore_term, &previous_sigterm);

    int code = setjmp(exit_env);
    if (code != 0)
    {
        sigaction(SIGTERM, &previous_sigterm, NULL);

        // The session that just unwound already tore down every open
        // gamepad/joystick -- including our virtual one -- via Woof's own
        // I_ShutdownGamepad (i_input.c:411-415, `SDL_QuitSubSystem(SDL_INIT_GAMEPAD)`),
        // registered as an I_AtExit handler (i_input.c:486) that runs as
        // part of I_SafeExit's normal exit sequence, before it ever
        // unwinds back here. SDL_QuitSubSystem(GAMEPAD) itself cascades
        // into SDL_QuitSubSystem(JOYSTICK) too ("game controller implies
        // joystick", Vendor/src/SDL/src/SDL.c:614-619). So these statics
        // are stale/dangling now, not merely "detached" -- same
        // stale-global hazard as the module statics in WOOF_UPSTREAM.md's
        // Task 10 section. Reset them so the next session's
        // WoofIOS_AttachTouchGamepad attaches fresh instead of trusting a
        // pointer from a torn-down subsystem.
        touch_joystick = NULL;
        touch_joystick_id = 0;
        touch_turn_accum = 0.0f;
        // Same dangling-pointer hazard as touch_joystick above: the same
        // I_ShutdownGamepad-driven teardown already freed every open
        // gamepad along with every joystick, so touch_gamepad is stale,
        // not merely detached.
        touch_gamepad = NULL;

        return code > 0 ? code - 1 : code;
    }
    exit_env_valid = 1;
    session_thread = pthread_self();

    // Drop any error text accumulated by a previous session in this
    // process (see I_ResetErrorMessages in i_system.c).
    extern void I_ResetErrorMessages(void);
    I_ResetErrorMessages();

    // Put mn_menu.c's menu tables back the way the compiler initialised them
    // before D_DoomMain() edits them for this session's gamemode (issue #253;
    // see MN_ResetMenuTables for why this cannot live in M_Init).
    extern void MN_ResetMenuTables(void);
    MN_ResetMenuTables();
    // And the setup screens' own state: a session that ended with one up
    // left setup_active set, and the next session's main menu was steered
    // as a setup screen (see MN_ResetSessionSetup).
    extern void MN_ResetSessionSetup(void);
    MN_ResetSessionSetup();

    // The rest of what the writable-globals diff showed a session inheriting
    // from the one before it (issue #266; docs/engine-session-globals.md).
    // The DSDHacked translate maps reset in their own DSDH_*Init instead.
    extern void D_ResetSessionState(void);
    D_ResetSessionState();
    extern void DEH_ResetColorStrings(void);
    DEH_ResetColorStrings();
    // Everything DEHACKED patches in place that no DSDH_*Init rebuilds:
    // weapons, ammo, misc values, cheats, par times, string replacements,
    // the default demo loops and the -deh file list (issue #270).
    extern void DEH_ResetSession(void);
    DEH_ResetSession();
    // players[]: G_PlayerReborn preserves cheats and the visitedlevels pointer
    // through its memset, so the previous game's god mode would be on at the
    // start of this one (issue #304, from a tester).
    extern void G_ResetSessionPlayers(void);
    G_ResetSessionPlayers();
    extern void S_ResetSessionMusic(void);
    S_ResetSessionMusic();
    // What the app reads after this session about its music (#608). Reset
    // here, not only in I_InitMusic, so a session that ends before its music
    // starts reports nothing rather than the previous session's fallback.
    extern void I_ResetSessionMusicReport(void);
    I_ResetSessionMusicReport();
    // And the Debug-only re-apply request (review of PR #620): one that
    // arrived after the last session's final tic must not fire in this one.
    WoofIOS_TicHook = NULL;
    midi_reapplies = 0;

    // Automap, HUD, rewind and renderer state the next session read before
    // rewriting it (issue #268). The SDL objects (gamepad, rumble, texture)
    // are cleared where the previous session destroyed them instead.
    extern void AM_ResetSessionState(void);
    AM_ResetSessionState();
    extern void ST_ResetSessionMessages(void);
    ST_ResetSessionMessages();
    extern void ST_ResetSessionStatusbar(void);
    ST_ResetSessionStatusbar();
    extern void ST_ResetSbarDefFonts(void);
    ST_ResetSbarDefFonts();
    extern void HU_ResetSessionCrosshair(void);
    HU_ResetSessionCrosshair();
    extern void P_ResetSessionDirtyLevels(void);
    P_ResetSessionDirtyLevels();
    extern void P_ResetSessionLevelFormats(void);
    P_ResetSessionLevelFormats();
    extern void G_ResetSessionCompatibility(void);
    G_ResetSessionCompatibility();
    extern void G_ResetRewind(boolean force);
    G_ResetRewind(true);
    extern void R_ResetSessionColormaps(void);
    R_ResetSessionColormaps();
    // Set only by P_SetSkipBlockStart when a map's own blockmap is loaded; a
    // map whose blockmap is built instead inherited the last session's.
    extern boolean skipblstart;
    skipblstart = false;

    // Debug counter for the HUD's btn= field; per session, like the rest.
    extern void I_DebugResetGamepadCounters(void);
    I_DebugResetGamepadCounters();
    extern void S_DebugResetMusicStarted(void);
    S_DebugResetMusicStarted();

    // Same fresh-session hygiene for the touch shim's event counter: it
    // backs WoofIOS_DebugTouchEventCount(), which the app reads *after* a
    // session ends, so the reset must happen here at session start -- not
    // in the unwind branch above, which runs before that post-session read
    // and would zero out the count the ended session just produced.
    touch_event_count = 0;
    {
        extern void G_ResetAutoUseSession(void); // g_game.c
        G_ResetAutoUseSession();
        extern void G_ResetTouchWeaponSession(void); // g_game.c
        G_ResetTouchWeaponSession();
    }
    memset(touch_button_writes, 0, sizeof(touch_button_writes));
    memset(touch_axis_writes, 0, sizeof(touch_axis_writes));
    memset(touch_key_writes, 0, sizeof(touch_key_writes));
    touch_weapon_selects = 0;
    touch_turn_writes = 0;
    touch_menu_pointer_writes = 0;
    touch_menu_tap_writes = 0;
    touch_menu_tap_dropped = 0;
    touch_menu_tap_held = false;

    // gamestate has no initialiser, so a fresh process starts at 0, which is
    // GS_LEVEL, and a later session starts with whatever the last one ended
    // in. Until this session's title or first level load set it, everything
    // that asks "in a level?" was answered from that: the debug HUD read
    // gs=level during start-up (issue #379), and the weapon grid's gate
    // could pass with no level loaded. GS_NONE is the value that is true.
    extern gamestate_t gamestate; // doomstat.h
    gamestate = GS_NONE;

    WoofIOS_DebugSessionEntryCheckpoint();

    myargc = argc;
    myargv = argv;

    setlocale(LC_TIME, "");
    I_Printf(VB_ALWAYS, "%s (iOS)\n", PROJECT_STRING);

    D_DoomMain();

    // D_DoomMain never returns; quits funnel through I_SafeExit -> unwind.
    return 0;
}

// --- Touch-control shim (Plan 3) ---
//
// The native overlay creates a single virtual SDL gamepad shaped like a
// standard controller (SDL_JOYSTICK_TYPE_GAMEPAD, full axis/button counts,
// no explicit button_mask/axis_mask -- SDL's virtual-joystick driver fills
// both in from naxes/nbuttons when they're left zero, covering every
// SDL_GAMEPAD_BUTTON_*/SDL_GAMEPAD_AXIS_* index 1:1). Woof! then picks it up
// through its normal SDL_EVENT_GAMEPAD_ADDED handling -- see Step 3's
// verification in Engine/WOOF_UPSTREAM.md / the commit body for the exact
// code path -- so the overlay never touches Woof!'s input tables directly;
// it just drives the gamepad Woof! already knows how to read (respecting
// the user's own gamepad bindings).
//
// Turn is different: there is no SDL event path from a pushed
// SDL_EVENT_MOUSE_MOTION into Woof!'s mouse handling. I_ReadMouse polls
// SDL_GetRelativeMouseState() once per tic, which reads SDL's internal
// accumulator that only SDL_SendMouseMotion (not part of the public API)
// updates, and i_video.c's ProcessEvent has no motion case to relay a
// pushed event into that accumulator either. So turn is delivered through
// a shim-owned accumulator instead: WoofIOS_InjectRelativeTurn adds to
// touch_turn_accum, and a small WOOF_IOS-guarded hook added to
// I_ReadMouse (documented as an i_input.c patch in WOOF_UPSTREAM.md)
// drains it via WoofIOS_ConsumeTouchTurn every tic.

bool WoofIOS_AttachTouchGamepad(void)
{
    if (touch_joystick)
    {
        return true;
    }
    if (!SDL_WasInit(SDL_INIT_JOYSTICK))
    {
        return false; // engine hasn't initialized input yet; caller retries
    }

    SDL_VirtualJoystickDesc desc;
    SDL_INIT_INTERFACE(&desc);
    desc.type = SDL_JOYSTICK_TYPE_GAMEPAD;
    desc.naxes = SDL_GAMEPAD_AXIS_COUNT;
    desc.nbuttons = SDL_GAMEPAD_BUTTON_COUNT;
    desc.name = "Waddle Touch Controls";

    touch_joystick_id = SDL_AttachVirtualJoystick(&desc);
    if (touch_joystick_id == 0)
    {
        return false;
    }
    touch_joystick = SDL_OpenJoystick(touch_joystick_id);
    if (!touch_joystick)
    {
        SDL_DetachVirtualJoystick(touch_joystick_id);
        touch_joystick_id = 0;
        return false;
    }

    // A virtual joystick's axes default to 0 on attach. Under the
    // full-range trigger mapping (see WoofIOS_SetTouchTrigger), a raw axis
    // of 0 reads as ~50% pulled at the gamepad layer -- both triggers would
    // start every session already above trigger_threshold (i_gamepad.c),
    // an instant latent autofire before any touch. Initialize both to
    // released up front.
    SDL_SetJoystickVirtualAxis(touch_joystick, SDL_GAMEPAD_AXIS_LEFT_TRIGGER,
                               SDL_JOYSTICK_AXIS_MIN);
    SDL_SetJoystickVirtualAxis(touch_joystick, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER,
                               SDL_JOYSTICK_AXIS_MIN);

    // Open the debug-telemetry gamepad view now rather than waiting for
    // WoofIOS_DebugTriggerValue's first call. Empirically, a freshly opened
    // SDL_Gamepad's very first SDL_GetGamepadAxis read after an axis change
    // can observe a stale value (observed returning 0 immediately after a
    // write that should read back ~0.5) -- opening it here, well before any
    // FIRE press/release, means the first *measurement* is never also the
    // first *open*, so telemetry reflects reality instead of this
    // early-access artifact.
    touch_gamepad = SDL_OpenGamepad(touch_joystick_id);
    return true;
}

void WoofIOS_DetachTouchGamepad(void)
{
    if (!touch_joystick)
    {
        return;
    }
    if (!SDL_WasInit(SDL_INIT_JOYSTICK))
    {
        // The joystick subsystem has already torn down (e.g. mid-quit,
        // via the exit handlers I_SafeExit runs before unwinding back to
        // WoofIOS_Run) and freed every open joystick/gamepad along with
        // it. touch_joystick/touch_gamepad are dangling pointers at this
        // point; closing or detaching through them would be a
        // use-after-free. Just drop our references -- WoofIOS_Run's
        // unwind path resets them too, but a caller may invoke this
        // directly before that happens.
        touch_joystick = NULL;
        touch_joystick_id = 0;
        touch_gamepad = NULL;
        return;
    }
    // Defensive: unreachable in the current production call graph. The
    // only caller (TouchGamepad.detach(), via OverlayPresenter.end()) only
    // ever runs after WoofIOS_Run has returned, by which point
    // I_ShutdownGamepad has already torn the subsystem down (see the
    // WoofIOS_Run unwind branch above) -- so SDL_WasInit(SDL_INIT_JOYSTICK)
    // is always false by the time we'd get here today, and this branch
    // never executes. Kept for a caller that might one day detach while a
    // session is still fully live.
    if (touch_gamepad)
    {
        // Ref-counted alongside touch_joystick (see the touch_gamepad
        // declaration above); closing this first just drops the debug
        // telemetry's own reference, it does not close touch_joystick.
        SDL_CloseGamepad(touch_gamepad);
        touch_gamepad = NULL;
    }
    SDL_CloseJoystick(touch_joystick);
    SDL_DetachVirtualJoystick(touch_joystick_id);
    touch_joystick = NULL;
    touch_joystick_id = 0;
}

void WoofIOS_SetTouchAxis(int sdl_axis, float value)
{
    if (!touch_joystick)
    {
        return;
    }
    if (value > 1.0f) value = 1.0f;
    if (value < -1.0f) value = -1.0f;
    SDL_SetJoystickVirtualAxis(touch_joystick, sdl_axis,
                               (Sint16)(value * 32767.0f));
    touch_event_count++;
    if (sdl_axis >= 0 && sdl_axis < TOUCH_AXIS_SLOTS)
    {
        touch_axis_writes[sdl_axis]++;
    }
}

void WoofIOS_SetTouchButton(int sdl_button, bool down)
{
    if (!touch_joystick)
    {
        return;
    }
    SDL_SetJoystickVirtualButton(touch_joystick, sdl_button, down);
    touch_event_count++;
    if (sdl_button >= 0 && sdl_button < TOUCH_BUTTON_SLOTS)
    {
        touch_button_writes[sdl_button]++;
    }
}

// Fix round (user device-testing): FIRE autofired forever after a single
// press, working only once as a menu-select. Root cause: Woof!'s default
// gamepad bindings read FIRE through the *gamepad* layer's RIGHT_TRIGGER,
// but the virtual joystick's auto-generated mapping exposes both trigger
// inputs as FULL-RANGE axes -- plain "a4"/"a5", no "+" half-axis prefix.
// VIRTUAL_JoystickGetGamepadMapping sets each trigger's mapping .kind to
// EMappingKind_Axis without setting a half_axis_positive/negative flag
// (Vendor/src/SDL/src/joystick/virtual/SDL_virtualjoystick.c:953-961), and
// the mapping-string serializer only emits a "+"/"-" prefix when one of
// those flags is set (Vendor/src/SDL/src/joystick/SDL_gamepad.c:2285-2290)
// -- so the generated input mapping is a bare "a5", full-range. SDL then
// linearly maps that full raw range (SDL_JOYSTICK_AXIS_MIN..MAX) onto the
// trigger's gamepad-axis output range (0..SDL_JOYSTICK_AXIS_MAX): a raw
// axis of 0 (what WoofIOS_SetTouchAxis's `down ? 1.0 : 0.0` wrote on
// release) reads back as ~50% pulled at the gamepad layer -- permanently
// above trigger_threshold (i_gamepad.c), which is exactly what
// TriggerToButton (i_input.c) polls to synthesize the FIRE button event.
// Released must therefore write the raw axis all the way to
// SDL_JOYSTICK_AXIS_MIN (maps to gamepad-axis 0); pressed writes
// SDL_JOYSTICK_AXIS_MAX (maps to gamepad-axis max). Digital press/release
// only -- there is no partial-pull touch gesture to preserve here.
void WoofIOS_SetTouchTrigger(int sdl_axis, bool down)
{
    if (!touch_joystick)
    {
        return;
    }
    SDL_SetJoystickVirtualAxis(touch_joystick, sdl_axis,
                               down ? SDL_JOYSTICK_AXIS_MAX : SDL_JOYSTICK_AXIS_MIN);
    touch_event_count++;
    if (sdl_axis >= 0 && sdl_axis < TOUCH_AXIS_SLOTS)
    {
        touch_axis_writes[sdl_axis]++;
    }
}

void WoofIOS_InjectRelativeTurn(float dx_points)
{
    touch_turn_accum += dx_points;
    touch_event_count++;
    touch_turn_writes++;
}

int WoofIOS_DebugTouchButtonWrites(int sdl_button)
{
    if (sdl_button < 0 || sdl_button >= TOUCH_BUTTON_SLOTS)
    {
        return 0;
    }
    return touch_button_writes[sdl_button];
}

int WoofIOS_DebugTouchAxisWrites(int sdl_axis)
{
    if (sdl_axis < 0 || sdl_axis >= TOUCH_AXIS_SLOTS)
    {
        return 0;
    }
    return touch_axis_writes[sdl_axis];
}

int WoofIOS_DebugTouchTurnWrites(void)
{
    return touch_turn_writes;
}

int WoofIOS_DebugTouchKeyWrites(int key)
{
    if (key < 0 || key >= TOUCH_KEY_SLOTS)
    {
        return 0;
    }
    return touch_key_writes[key];
}

// A held key from the overlay's automap gestures (issue #113): the automap
// pans and zooms while its bound keys are down (AM_Responder reads
// M_InputActivated/Deactivated for the arrows, '=' and '-'), so unlike
// WoofIOS_InjectChar this posts one edge at a time and the caller owns the
// pairing. No text-context gate: these are not typed characters.
void WoofIOS_InjectKey(int key, bool down)
{
    event_t ev = {0};
    ev.type = down ? ev_keydown : ev_keyup;
    ev.data1.i = key;
    D_PostEvent(&ev);
    if (key >= 0 && key < TOUCH_KEY_SLOTS)
    {
        touch_key_writes[key]++;
    }
}

void WoofIOS_SetAutoUse(bool enabled)
{
    extern void G_SetAutoUse(boolean enabled); // g_game.c
    G_SetAutoUse(enabled);
}

const char *WoofIOS_DebugAutoUseState(void)
{
    extern void G_DebugAutoUseCounts(int *enabled, int *presses); // g_game.c
    static char buf[48];
    int enabled, presses;
    G_DebugAutoUseCounts(&enabled, &presses);
    snprintf(buf, sizeof(buf), "autoUse: enabled=%d presses=%d", enabled, presses);
    return buf;
}

const char *WoofIOS_DebugArrayDelete(int count, int index, int n)
{
    static char buf[128];
    buf[0] = '\0';
    if (count < 1 || count > 32 || index < 0 || n < 1 || index > count - n)
    {
        snprintf(buf, sizeof(buf), "bad");
        return buf;
    }

    int *v = NULL;
    for (int i = 0; i < count; i++)
    {
        array_push(v, i);
    }
    array_delete_n(v, index, n);

    int len = 0;
    for (int i = 0; i < array_size(v) && len < (int)sizeof(buf); i++)
    {
        len += snprintf(buf + len, sizeof(buf) - len, i ? ",%d" : "%d", v[i]);
    }
    array_free(v);
    return buf;
}

bool WoofIOS_IsAutomapActive(void)
{
    extern boolean automapactive; // am_map.h
    return automapactive;
}

const char *WoofIOS_DebugTouchWrites(void)
{
    static char buf[256];
    int n = snprintf(buf, sizeof(buf), "touchWrites:");
    for (int b = 0; b < TOUCH_BUTTON_SLOTS && n < (int)sizeof(buf); b++)
    {
        if (touch_button_writes[b])
        {
            n += snprintf(buf + n, sizeof(buf) - n, " b%d:%d", b, touch_button_writes[b]);
        }
    }
    for (int a = 0; a < TOUCH_AXIS_SLOTS && n < (int)sizeof(buf); a++)
    {
        if (touch_axis_writes[a])
        {
            n += snprintf(buf + n, sizeof(buf) - n, " a%d:%d", a, touch_axis_writes[a]);
        }
    }
    for (int k = 0; k < TOUCH_KEY_SLOTS && n < (int)sizeof(buf); k++)
    {
        if (touch_key_writes[k])
        {
            n += snprintf(buf + n, sizeof(buf) - n, " k%d:%d", k, touch_key_writes[k]);
        }
    }
    if (n < (int)sizeof(buf))
    {
        n += snprintf(buf + n, sizeof(buf) - n, " turn:%d", touch_turn_writes);
    }
    if (n < (int)sizeof(buf))
    {
        snprintf(buf + n, sizeof(buf) - n, " ws:%d", touch_weapon_selects);
    }
    return buf;
}

float WoofIOS_ConsumeTouchTurn(void)
{
    float value = touch_turn_accum;
    touch_turn_accum = 0.0f;
    return value;
}

void *WoofIOS_GetUIWindowPointer(void)
{
    int count = 0;
    SDL_Window **windows = SDL_GetWindows(&count);
    void *result = NULL;
    if (windows && count > 0)
    {
        result = SDL_GetPointerProperty(SDL_GetWindowProperties(windows[0]),
                                        SDL_PROP_WINDOW_UIKIT_WINDOW_POINTER,
                                        NULL);
    }
    SDL_free(windows);
    return result;
}

// Fix round (device testing): MAP's gameplay default is correct
// (GAMEPAD_NORTH, see the TouchButton doc comment in TouchGamepad.swift /
// the wiring audit in TouchOverlayView.swift), but NORTH is *also*
// input_menu_clear's default binding (m_input.c:624-628) -- see the audit
// block's second table for the menu-context collision this causes with
// USE (SOUTH = gamepad_confirm, m_input.c:564,576): in the Load/Save menu,
// MENU_CLEAR on a populated slot arms a delete confirmation
// (`delete_verify`, mn_menu.c:3368-3378, gated on AnyLoadSaveMenu() +
// AllowDeleteSaveGame()), and a subsequent MENU_ENTER (USE) confirms
// M_DeleteGame (mn_menu.c:2806-2814) -- two overlay taps silently delete a
// save. Rather than rebind MAP away from its correct gameplay default,
// the overlay (TouchOverlayView) polls this to hide/disable the automap
// button whenever a menu is on screen. `menuactive` (doomstat.h:251,
// defined mn_menu.c:104) is only true while an actual menu screen -- main
// menu, options, Load/Save, etc. -- is overlaying the game; the title/demo
// state does not set it.
extern boolean menuactive;

bool WoofIOS_IsMenuActive(void)
{
    return menuactive != 0;
}

// --- Soft-keyboard text injection (see woof_ios.h) ---
// Post synthesized events directly onto the engine queue via D_PostEvent,
// bypassing SDL text input entirely. Cheats read ev_keydown.data2
// (m_cheat.c's M_FindCheats); the menu save-name field reads ev_text.data1
// plus the KEY_BACKSPACE/KEY_ENTER keydowns (mn_menu.c). D_ProcessEvents
// runs M_InputTrackEvent then the responder chain on each queued event, so
// a KEY_ENTER keydown activates input_menu_enter -> MENU_ENTER exactly as a
// real key would (m_input.c M_InputActivated matches ev_keydown.data1).
// Main-thread-only, same as the touch functions.
extern gamestate_t gamestate; // doomstat.h
extern int paused;            // doomstat.h
boolean MN_SaveStringEntering(void); // mn_menu.c (saveStringEnter is static)

WoofIOS_TextInputContext WoofIOS_GetTextInputContext(void)
{
    if (MN_SaveStringEntering())
    {
        return WOOF_TEXT_CTX_SAVENAME;
    }
    if (gamestate == GS_LEVEL && !menuactive && !paused)
    {
        return WOOF_TEXT_CTX_GAMEPLAY;
    }
    return WOOF_TEXT_CTX_NONE;
}

void WoofIOS_InjectChar(char c)
{
    // Belt-and-suspenders gate: keyboard visibility is reconciled by a 0.25s
    // poll, so a keystroke can land in the poll window after the engine has
    // left a text context. Drop it here (synchronous, authoritative) so a
    // stray letter can't reach an ordinary menu.
    if (WoofIOS_GetTextInputContext() == WOOF_TEXT_CTX_NONE)
    {
        return;
    }

    int lower = tolower((unsigned char)c);

    event_t key = {0};
    key.type = ev_keydown;
    key.data1.i = lower; // Doom key id; letters == lowercase ASCII
    key.data2.i = lower; // cheat matcher reads data2 (lowercase ASCII)
    D_PostEvent(&key);

    event_t text = {0};
    text.type = ev_text;
    text.data1.i = (unsigned char)c; // save-name reads data1; menu uppercases
    D_PostEvent(&text);

    // Release immediately: an ev_keydown that no responder consumes (every
    // non-final cheat letter -- M_FindCheats returns 0 until a full sequence
    // matches) otherwise latches gamekeydown[data1] in G_Responder (g_game.c),
    // and letters like w/a/s/d and digits are bound to movement/weapon
    // actions, so the player would move forever. The paired keyup clears it
    // in the same event batch (processed before the next ticcmd is built).
    event_t up = {0};
    up.type = ev_keyup;
    up.data1.i = lower;
    D_PostEvent(&up);
}

void WoofIOS_InjectBackspace(void)
{
    // Backspace only means anything in save-name entry; drop it elsewhere so it
    // can't trigger MENU_BACKSPACE navigation if the keyboard outlives the
    // context by a poll tick (see WoofIOS_InjectChar).
    if (WoofIOS_GetTextInputContext() != WOOF_TEXT_CTX_SAVENAME)
    {
        return;
    }

    event_t down = {0};
    down.type = ev_keydown;
    down.data1.i = KEY_BACKSPACE; // mn_menu save-name reads ch (= data1)
    D_PostEvent(&down);

    event_t up = {0};
    up.type = ev_keyup;
    up.data1.i = KEY_BACKSPACE; // pair the release (see WoofIOS_InjectChar)
    D_PostEvent(&up);
}

void WoofIOS_InjectMenuConfirm(void)
{
    // Confirm (Enter) only means "commit save name"; drop it elsewhere so it
    // can't activate a menu item if the context changed under the poll.
    if (WoofIOS_GetTextInputContext() != WOOF_TEXT_CTX_SAVENAME)
    {
        return;
    }

    event_t down = {0};
    down.type = ev_keydown;
    down.data1.i = KEY_ENTER; // input_menu_enter -> MENU_ENTER commits the save
    D_PostEvent(&down);

    event_t up = {0};
    up.type = ev_keyup;
    up.data1.i = KEY_ENTER; // pair the release (see WoofIOS_InjectChar)
    D_PostEvent(&up);
}

// --- Touch menus: a touch as the menu's pointer (see woof_ios.h) ---
// Woof's menus already take an absolute pointer: mn_menu.c highlights the
// item under an ev_mouse_state and activates it on an ev_mouseb_down
// (MouseResponder/CursorPosition; MOUSE_BUTTON_LEFT is input_menu_enter by
// default). Nothing fed one on iOS because the overlay consumes every touch
// before SDL's touch-to-mouse synthesis sees it. These post the same events
// the SDL mouse path would. The host posts position BEFORE the press: a
// press is checked against the item highlighted by the most recent
// position, so the other order lands on the previously highlighted item.

void WoofIOS_InjectMenuPointer(float x_points, float y_points)
{
    extern boolean I_MenuPointFromWindow(float, float, float *, float *);
    float mx, my;
    if (!menuactive || !I_MenuPointFromWindow(x_points, y_points, &mx, &my))
    {
        return;
    }
    event_t ev = {0};
    ev.type = ev_mouse_state;
    ev.data1.i = 0; // not EV_RESIZE_VIEWPORT
    ev.data2.f = mx;
    ev.data3.f = my;
    D_PostEvent(&ev);
    touch_menu_pointer_writes++;
    touch_event_count++;
}

bool WoofIOS_InjectMenuTap(bool down)
{
    extern boolean MN_MenuMessageShowing(void);
    extern boolean MN_BindingPending(void);
    if (down)
    {
        // A press on a Y/N prompt or a delete confirmation is "yes"
        // (docs/learnings/menu-click-answers-prompt-yes.md); the overlay's
        // Yes/No buttons are the only way to answer those.
        // Nor on a key-binding row that is waiting for its input: the press
        // would be bound to it as the left mouse button, and taken from Fire
        // (issue 462).
        if (!menuactive || MN_MenuMessageShowing() || MN_BindingPending())
        {
            touch_menu_tap_dropped++;
            return false;
        }
        touch_menu_tap_held = true;
    }
    else
    {
        // Always release a press that was posted, even if the item it
        // activated closed the menu: G_Responder clears the button, and a
        // button left held would otherwise fire on the first tic of play.
        if (!touch_menu_tap_held)
        {
            return false;
        }
        touch_menu_tap_held = false;
    }
    event_t ev = {0};
    ev.type = down ? ev_mouseb_down : ev_mouseb_up;
    ev.data1.i = MOUSE_BUTTON_LEFT;
    ev.data2.i = down ? 1 : 0; // click count, read only by G_Responder
    D_PostEvent(&ev);
    touch_menu_tap_writes++;
    touch_event_count++;
    return true;
}

bool WoofIOS_IsDrawnMenuItemAtPoint(float x_points, float y_points)
{
    extern boolean MN_PointOnSaveLoadSlot(int, int);
    extern boolean MN_PointOnSetupItem(int, int);
    extern boolean I_MenuPointFromWindow(float, float, float *, float *);
    extern boolean I_PictureRectInWindow(float *, float *, float *, float *);
    float px, py, pw, ph, mx, my;
    // I_MenuPointFromWindow clamps to the picture's edge, as the mouse path
    // does. A point beside the picture is not on anything drawn in it.
    if (!menuactive || !I_PictureRectInWindow(&px, &py, &pw, &ph)
        || x_points < px || x_points > px + pw
        || y_points < py || y_points > py + ph
        || !I_MenuPointFromWindow(x_points, y_points, &mx, &my))
    {
        return false;
    }
    // Truncated to int exactly as the pointer is when mn_menu.c reads it.
    return MN_PointOnSaveLoadSlot((int)mx, (int)my)
           || MN_PointOnSetupItem((int)mx, (int)my);
}

void WoofIOS_InjectMenuAnswer(bool yes)
{
    extern boolean MN_MenuMessageShowing(void);
    // Synchronous gate, like WoofIOS_InjectMenuConfirm: the overlay shows
    // the Yes/No buttons from a 0.25 s poll, so a press can land after the
    // prompt has gone, and a stray 'y' or 'n' in an ordinary menu is a
    // hotkey.
    if (!MN_MenuMessageShowing())
    {
        return;
    }
    int key = yes ? 'y' : 'n'; // the message responder and delete_verify read these
    event_t down = {0};
    down.type = ev_keydown;
    down.data1.i = key;
    D_PostEvent(&down);
    event_t up = {0};
    up.type = ev_keyup;
    up.data1.i = key;
    D_PostEvent(&up);
    touch_event_count++;
}

bool WoofIOS_IsBindingPending(void)
{
    extern boolean MN_BindingPending(void);
    return menuactive && MN_BindingPending();
}

bool WoofIOS_IsMenuMessageShowing(void)
{
    extern boolean MN_MenuMessageShowing(void);
    return MN_MenuMessageShowing() != 0;
}

// Title screen or a demo, with no menu up: a tap there opens the menu
// (MN_Responder's !menuactive branch treats KEY_ESCAPE as "open").
bool WoofIOS_IsAttractMode(void)
{
    extern boolean demoplayback; // doomstat.h
    return !menuactive && (gamestate == GS_DEMOSCREEN || demoplayback);
}

// --- Weapon-select grid ---
// The table the overlay's grid is drawn from. NUMWEAPONS is the engine's own
// count, so a mismatch with the header's constant fails the build.
_Static_assert(WOOF_IOS_NUM_WEAPONS == NUMWEAPONS,
               "WOOF_IOS_NUM_WEAPONS must match the engine's weapon count");

// A live local player in a level, as gamestate reports it: when the grid
// may open and its selects count. WoofIOS_Run starts each session at
// GS_NONE, so this cannot pass before the session's first level load; menu
// and pause are not checked (see the header).
static bool WeaponSelectAllowed(void)
{
    return gamestate == GS_LEVEL && !demoplayback
           && players[consoleplayer].playerstate == PST_LIVE;
}

bool WoofIOS_GetWeaponSelectState(WoofIOS_WeaponSlot out[WOOF_IOS_NUM_WEAPONS])
{
    if (!WeaponSelectAllowed())
    {
        return false;
    }
    const player_t *player = &players[consoleplayer];
    for (int w = 0; w < WOOF_IOS_NUM_WEAPONS; w++)
    {
        // P_CheckAmmo's test (p_pspr.c), asked of weapon w rather than the
        // ready weapon, and without its demo-compatibility weapon switch.
        const int ammo = weaponinfo[w].ammo;
        int count = 1;
        if (mbf21)
        {
            count = weaponinfo[w].ammopershot;
        }
        else if (w == wp_bfg)
        {
            count = deh_bfg_cells_per_shot;
        }
        else if (w == wp_supershotgun)
        {
            count = 2;
        }
        out[w].owned = player->weaponowned[w] != 0;
        out[w].can_fire = ammo == am_noammo
                          || (ammo >= 0 && ammo < NUMAMMO
                              && player->ammo[ammo] >= count);
    }
    return true;
}

int WoofIOS_GetSelectedWeapon(void)
{
    if (!WeaponSelectAllowed())
    {
        return -1;
    }
    const player_t *player = &players[consoleplayer];
    const int weapon = player->pendingweapon != wp_nochange
                           ? (int)player->pendingweapon
                           : (int)player->readyweapon;
    return weapon >= 0 && weapon < WOOF_IOS_NUM_WEAPONS ? weapon : -1;
}

void WoofIOS_SelectWeapon(int weapon)
{
    if (weapon < 0 || weapon >= WOOF_IOS_NUM_WEAPONS || !WeaponSelectAllowed())
    {
        return;
    }
    extern void G_TouchSelectWeapon(int weapon); // g_game.c
    G_TouchSelectWeapon(weapon);
    touch_weapon_selects++;
}

void WoofIOS_SelectBestWeapon(void)
{
    if (!WeaponSelectAllowed())
    {
        return;
    }
    extern void G_TouchSelectBestWeapon(void); // g_game.c
    G_TouchSelectBestWeapon();
    touch_weapon_selects++;
}

// The byte length of a Doom-format patch: the furthest post terminator any
// column reaches. 0 when the header or any post would read past `size`, the
// size of the buffer the engine holds the patch in.
static int WeaponPatchLength(const byte *patch, int size)
{
    if (size < 8)
    {
        return 0;
    }
    const patch_t *header = (const patch_t *)patch;
    const int width = SHORT(header->width);
    const int table_end = 8 + 4 * width;
    if (width <= 0 || table_end > size)
    {
        return 0;
    }
    int end = table_end;
    for (int c = 0; c < width; c++)
    {
        int32_t raw_ofs;
        memcpy(&raw_ofs, patch + 8 + 4 * c, sizeof(raw_ofs));
        int ofs = LONG(raw_ofs);
        if (ofs < table_end)
        {
            return 0;
        }
        // Each post is topdelta, length, a pad byte, length pixels and a
        // pad byte; 0xff in place of a topdelta ends the column.
        while (ofs < size && patch[ofs] != 0xff)
        {
            if (ofs + 1 >= size)
            {
                return 0;
            }
            ofs += patch[ofs + 1] + 4;
        }
        if (ofs >= size)
        {
            return 0;
        }
        if (ofs + 1 > end)
        {
            end = ofs + 1;
        }
    }
    return end;
}

int WoofIOS_CopyWeaponSprite(int weapon, unsigned char *buf, int cap)
{
    // Outside a level the sprite tables may be a finished session's. This
    // refuses intermission, finale, the title/demo screens and a session's
    // start before its first level load (GS_NONE, set in WoofIOS_Run).
    if (gamestate != GS_LEVEL || weapon < 0 || weapon >= WOOF_IOS_NUM_WEAPONS
        || !buf || cap <= 0 || !states || !sprites)
    {
        return 0;
    }
    const int state = weaponinfo[weapon].readystate;
    if (state < 0 || state >= num_states)
    {
        return 0;
    }
    const int sprite = states[state].sprite;
    if (sprite < 0 || sprite >= num_sprites)
    {
        return 0;
    }
    const spritedef_t *def = &sprites[sprite];
    if (def->numframes <= 0 || !def->spriteframes)
    {
        return 0;
    }
    const int lump = def->spriteframes[0].lump[0];
    if (lump < 0 || lump >= numspritelumps)
    {
        return 0;
    }
    const int lumpnum = firstspritelump + lump;
    if (lumpnum < 0 || lumpnum >= numlumps)
    {
        return 0;
    }
    // The engine's cached patch, so a PNG sprite arrives already converted
    // to Doom picture format; V_LumpSize is that converted size. A patch
    // already cached is read in place, keeping its owner's tag: the status
    // bar caches sprite patches PU_STATIC, and V_CachePatchNum would demote
    // one to PU_CACHE, to be freed under that owner at the next level load.
    const byte *patch = lumpcache[lumpnum]
                            ? (const byte *)lumpcache[lumpnum]
                            : (const byte *)V_CachePatchNum(lumpnum, PU_CACHE);
    const int length = WeaponPatchLength(patch, V_LumpSize(lumpnum));
    if (length <= 0 || length > cap)
    {
        return 0;
    }
    memcpy(buf, patch, length);
    return length;
}

int WoofIOS_CopyPlaypal(unsigned char *buf, int cap)
{
    // The palette V_InitPalette holds PU_STATIC, read in place: re-caching
    // the lump would demote it to PU_CACHE (W_CacheLumpNum's Z_ChangeTag),
    // and the next level load's Z_FreeTag(PU_CACHE) would free it from under
    // playpal_global->data.
    if (gamestate != GS_LEVEL || !buf || cap < PLAYPAL_BYTES || !playpal_global
        || !playpal_global->data || playpal_global->length < PLAYPAL_BYTES)
    {
        return 0;
    }
    memcpy(buf, playpal_global->data, PLAYPAL_BYTES);
    return PLAYPAL_BYTES;
}

const char *WoofIOS_DebugMenuState(void)
{
    extern const char *MN_DebugCurrentMenuName(void);
    extern boolean MN_MenuMessageShowing(void);
    extern boolean MN_DebugMenuItemCenter(int, float *, float *);
    extern boolean I_WindowPointFromMenu(float, float, float *, float *);

    extern boolean MN_DebugMenuItemWidth(int, float *);

    // iw=: the first item's rect width in window points (every item of a
    // menu has the same one), 0 where there are no item rects to report.
    int item_width = 0;
    float iw, left, right, unused;
    if (MN_DebugMenuItemWidth(0, &iw) && I_WindowPointFromMenu(0.0f, 0.0f, &left, &unused)
        && I_WindowPointFromMenu(iw, 0.0f, &right, &unused))
    {
        item_width = (int)(right - left);
    }

    // ep=: what each row of the episode menu starts, "-" on any other menu.
    // map=: the level being played, "-" outside one (title and demos too),
    // so a test that chose a row can say which map that started.
    extern const char *MN_DebugEpisodeRows(void);
    const char *episode_rows = MN_DebugEpisodeRows();
    // Formatted here, never with MapName(): see MN_DebugMapName.
    extern void MN_DebugMapName(char *buf, size_t len, int episode, int map);
    char level[16] = "-";
    if (gamestate == GS_LEVEL && !demoplayback)
    {
        MN_DebugMapName(level, sizeof(level), gameepisode, gamemap);
    }

    static char buf[384];
    size_t len = snprintf(buf, sizeof(buf), "cm=%s msg=%d mp=%d mt=%d md=%d iw=%d ep=%s map=%s tgt=",
                          MN_DebugCurrentMenuName(), MN_MenuMessageShowing() ? 1 : 0,
                          touch_menu_pointer_writes, touch_menu_tap_writes,
                          touch_menu_tap_dropped, item_width,
                          episode_rows[0] ? episode_rows : "-",
                          level);
    for (int i = 0; i < 12 && len < sizeof(buf) - 16; i++)
    {
        float mx, my, wx, wy;
        if (!MN_DebugMenuItemCenter(i, &mx, &my) || !I_WindowPointFromMenu(mx, my, &wx, &wy))
        {
            break;
        }
        len += snprintf(buf + len, sizeof(buf) - len, "%s%d,%d", i ? "|" : "", (int)wx, (int)wy);
    }
    return buf;
}

// One rect of menu space as "x,y,w,h" in whole window points.
static size_t AppendWindowRect(char *buf, size_t cap, const mrect_t *rect)
{
    extern boolean I_WindowPointFromMenu(float, float, float *, float *);
    float x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    if (rect->w <= 0 || rect->h <= 0
        || !I_WindowPointFromMenu(rect->x, rect->y, &x0, &y0)
        || !I_WindowPointFromMenu(rect->x + rect->w, rect->y + rect->h, &x1, &y1))
    {
        return snprintf(buf, cap, "0,0,0,0");
    }
    return snprintf(buf, cap, "%d,%d,%d,%d", (int)x0, (int)y0,
                    (int)(x1 - x0), (int)(y1 - y0));
}

const char *WoofIOS_DebugSetupState(void)
{
    extern boolean MN_DebugSetupCursor(int *, int *, int *, int *);
    extern boolean MN_DebugSetupTab(int, mrect_t *);
    extern boolean MN_DebugSetupItem(int, mrect_t *, mrect_t *, char *, int *, int *);

    static char buf[4096];
    int screen, page, item_on, selecting;
    if (!menuactive || !MN_DebugSetupCursor(&screen, &page, &item_on, &selecting))
    {
        return "ss=-1";
    }
    size_t len = snprintf(buf, sizeof(buf), "ss=%d pg=%d on=%d sel=%d tabs=",
                          screen, page, item_on, selecting);
    mrect_t press, drawn;
    for (int i = 0; len < sizeof(buf) - 64 && MN_DebugSetupTab(i, &press); i++)
    {
        len += snprintf(buf + len, sizeof(buf) - len, "%s", i ? "|" : "");
        len += AppendWindowRect(buf + len, sizeof(buf) - len, &press);
    }
    len += snprintf(buf + len, sizeof(buf) - len, " items=");
    char kind;
    int skip, value;
    for (int i = 0; len < sizeof(buf) - 96
                    && MN_DebugSetupItem(i, &press, &drawn, &kind, &skip, &value); i++)
    {
        len += snprintf(buf + len, sizeof(buf) - len, "%s%c%s:", i ? "|" : "",
                        kind, skip ? "x" : "");
        len += AppendWindowRect(buf + len, sizeof(buf) - len, &press);
        len += snprintf(buf + len, sizeof(buf) - len, ":");
        len += AppendWindowRect(buf + len, sizeof(buf) - len, &drawn);
        len += snprintf(buf + len, sizeof(buf) - len, ":%d", value);
    }
    return buf;
}

int WoofIOS_DebugTouchEventCount(void)
{
    return touch_event_count;
}

const char *WoofIOS_LastErrorMessage(void)
{
    // Declared locally rather than in i_system.h, same as the
    // I_ResetErrorMessages extern in WoofIOS_Run above — both live in
    // i_system.c's WOOF_IOS-only patch block.
    extern const char *I_GetErrorMessage(void);
    return I_GetErrorMessage();
}

// --- Writable-globals diff (Scripts/globals-diff.py) ---
//
// Everything below D_DoomMain was written for one run per process, so any
// file-scope static it writes during init can outlive a session here and be
// inherited by the next one (WOOF_UPSTREAM.md, "Task 10"; issue #253 is the
// seventh instance). Rather than find each one from a crash, this compares
// the bytes of every writable data section between two checkpoints taken at
// the same point of two sessions: whatever differs between two sessions of
// the SAME game is a candidate. It looks at the whole image the engine is
// linked into (the Debug dylib or the app binary), so SDL, OpenAL and Swift
// statics show up too; the script filters to Engine/woof/ by default.
//
// The snapshot buffers are heap, but the table holding their pointers and
// the checkpoint counter live in these very sections, so the counter always
// appears in the diff. That is the mechanism's own liveness check.
static struct
{
    const char *segment;
    const char *section;
    uint8_t *snapshot;
    unsigned long size;
} globals_sections[] = {
    {"__DATA",       "__data"  },
    {"__DATA",       "__bss"   },
    {"__DATA",       "__common"},
    {"__DATA_DIRTY", "__data"  },
    {"__DATA_DIRTY", "__bss"   },
    {"__DATA_DIRTY", "__common"},
};
static int globals_checkpoints;

#define GLOBALDIFF_HEX_BYTES 16
#define GLOBALDIFF_MAX_RANGES 20000

static void HexBytes(char *out, const uint8_t *bytes, unsigned long len)
{
    unsigned long n = len < GLOBALDIFF_HEX_BYTES ? len : GLOBALDIFF_HEX_BYTES;
    for (unsigned long i = 0; i < n; i++)
    {
        sprintf(out + 2 * i, "%02x", bytes[i]);
    }
    out[2 * n] = '\0';
}

void WoofIOS_DebugGlobalsCheckpoint(void)
{
    if (!getenv("WADDLE_DEBUG_GLOBALS_DIFF"))
    {
        return;
    }

    Dl_info info;
    if (!dladdr((void *)WoofIOS_Run, &info) || !info.dli_fbase)
    {
        I_Printf(VB_WARNING, "GLOBALDIFF: dladdr could not find the engine's image");
        return;
    }
    const struct mach_header_64 *header = info.dli_fbase;
    intptr_t slide = 0;
    for (uint32_t i = 0; i < _dyld_image_count(); i++)
    {
        if (_dyld_get_image_header(i) == (const struct mach_header *)header)
        {
            slide = _dyld_get_image_vmaddr_slide(i);
            break;
        }
    }

    globals_checkpoints++;
    if (globals_checkpoints == 1)
    {
        I_Printf(VB_ALWAYS, "GLOBALDIFF-IMAGE %s slide=0x%lx", info.dli_fname,
                 (unsigned long)slide);
    }

    int ranges = 0;
    for (size_t s = 0; s < arrlen(globals_sections); s++)
    {
        unsigned long size = 0;
        uint8_t *data = getsectiondata(header, globals_sections[s].segment,
                                       globals_sections[s].section, &size);
        if (!data || !size)
        {
            continue;
        }

        uint8_t *snapshot = globals_sections[s].snapshot;
        if (snapshot && globals_sections[s].size == size)
        {
            for (unsigned long i = 0; i < size;)
            {
                if (data[i] == snapshot[i])
                {
                    i++;
                    continue;
                }
                unsigned long start = i;
                while (i < size && data[i] != snapshot[i])
                {
                    i++;
                }
                if (++ranges > GLOBALDIFF_MAX_RANGES)
                {
                    continue;
                }
                char old_hex[2 * GLOBALDIFF_HEX_BYTES + 1];
                char new_hex[2 * GLOBALDIFF_HEX_BYTES + 1];
                HexBytes(old_hex, snapshot + start, i - start);
                HexBytes(new_hex, data + start, i - start);
                I_Printf(VB_ALWAYS, "GLOBALDIFF %s,%s unslid=0x%lx len=%lu old=%s new=%s",
                         globals_sections[s].segment, globals_sections[s].section,
                         (unsigned long)((uintptr_t)(data + start) - slide),
                         i - start, old_hex, new_hex);
            }
        }
        else
        {
            uint8_t *fresh = malloc(size);
            if (!fresh)
            {
                I_Printf(VB_WARNING, "GLOBALDIFF: could not allocate %lu bytes for %s,%s",
                         size, globals_sections[s].segment, globals_sections[s].section);
                continue;
            }
            free(snapshot);
            snapshot = fresh;
            globals_sections[s].snapshot = snapshot;
            globals_sections[s].size = size;
        }
        memcpy(snapshot, data, size);
    }
    if (globals_checkpoints > 1)
    {
        I_Printf(VB_ALWAYS, "GLOBALDIFF-END checkpoint=%d ranges=%d%s", globals_checkpoints,
                 ranges, ranges > GLOBALDIFF_MAX_RANGES ? " (truncated)" : "");
    }
}

void WoofIOS_SelectTouchGamepad(void)
{
    extern void I_SelectGamepad(SDL_JoystickID instance_id);
    if (touch_joystick_id)
    {
        I_SelectGamepad(touch_joystick_id);
    }
}

void WoofIOS_SelectPhysicalGamepad(void)
{
    extern void I_SelectGamepad(SDL_JoystickID instance_id);
    int count = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&count);
    for (int i = 0; i < count; i++)
    {
        if (ids[i] != touch_joystick_id)
        {
            I_SelectGamepad(ids[i]);
            break;
        }
    }
    SDL_free(ids);
}

const char *WoofIOS_DebugInputState(void)
{
    // All four live in i_input.c's and mn_menu.c's WOOF_IOS blocks; declared
    // here rather than in a header, same as the other debug accessors.
    extern const char *I_DebugGamepadName(void);
    extern SDL_JoystickID I_DebugGamepadID(void);
    extern int I_DebugGamepadCount(void);
    extern const char *I_DebugGamepadNames(void);
    extern int I_DebugGamepadButtonEvents(void);
    extern int I_DebugLeftStickY(void);
    extern int I_DebugLeftStickYPeak(void);
    extern int I_DebugAxisButtonDowns(void);
    extern int MN_DebugMenuCursor(void);
    extern int MN_DebugMenuMoves(void);

    static char buf[320];
    const char *name = I_DebugGamepadName();
    SDL_JoystickID id = I_DebugGamepadID();
    const char *kind = !name ? "none"
                       : (touch_joystick_id && id == touch_joystick_id) ? "virtual"
                       : "foreign";
    int cursor = MN_DebugMenuCursor();
    // ly is the engine's read of the left stick's Y axis, and vly the raw
    // value the overlay wrote to its virtual pad: equal while the engine
    // holds our pad, and the pair says whether a drag reached the engine.
    int vly = touch_joystick ? SDL_GetJoystickAxis(touch_joystick, SDL_GAMEPAD_AXIS_LEFTY) : 0;
    if (cursor < 0)
    {
        snprintf(buf, sizeof(buf), "pad=%s %s pads=%d%s btn=%d ly=%d lypk=%d vly=%d ab=%d mv=%d menu=off",
                 name ? name : "none", kind, I_DebugGamepadCount(), I_DebugGamepadNames(),
                 I_DebugGamepadButtonEvents(), I_DebugLeftStickY(), I_DebugLeftStickYPeak(), vly,
                 I_DebugAxisButtonDowns(), MN_DebugMenuMoves());
    }
    else
    {
        snprintf(buf, sizeof(buf), "pad=%s %s pads=%d%s btn=%d ly=%d lypk=%d vly=%d ab=%d mv=%d menu=%d",
                 name ? name : "none", kind, I_DebugGamepadCount(), I_DebugGamepadNames(),
                 I_DebugGamepadButtonEvents(), I_DebugLeftStickY(), I_DebugLeftStickYPeak(), vly,
                 I_DebugAxisButtonDowns(), MN_DebugMenuMoves(), cursor);
    }
    return buf;
}

// --- Session-start state (issue #266) ---
//
// The values the writable-globals diff found a session inheriting from the
// one before it, read at the same point as that diff's checkpoint: after
// D_DoomMain's init and the first tic, before the first frame. Captured
// there rather than read on demand, because after the session they hold the
// session's END state, which is what the next one would inherit, not what
// this one started with. WaddleUITests/SessionStartStateTests compares the
// string across sessions of the same game.
static char session_start_state[256];
// Kept apart from the string: it differs between games, and the string is
// compared exactly (here and by .revyl/tests/session-start-state.yaml).
static int session_start_zone_kb;
static int session_start_lumps_kb;

// --- Patch probe (issue #704; woof_ios.h) ---
static char patch_probe[1024] = "none";

static void PatchProbeAppend(int *len, const char *fmt, ...) PRINTF_ATTR(2, 3);
static void PatchProbeAppend(int *len, const char *fmt, ...)
{
    if (*len >= (int)sizeof(patch_probe) - 1)
    {
        return;
    }
    va_list args;
    va_start(args, fmt);
    const int n = vsnprintf(patch_probe + *len, sizeof(patch_probe) - *len, fmt, args);
    va_end(args);
    *len = (n < 0 || *len + n >= (int)sizeof(patch_probe))
               ? (int)sizeof(patch_probe) - 1
               : *len + n;
}

#define PATCH_PROBE_MAX 16 // a probed patch is at most this wide and tall

// One lump, as "<name>=<w>x<h>@<leftoffset>,<topoffset>:<pixels>".
static void PatchProbeOne(int *len, const char *name)
{
    PatchProbeAppend(len, "%s%s=", *len ? " " : "", name);
    int lump = W_CheckNumForName(name);
    if (lump < 0)
    {
        lump = (W_CheckNumForName)(name, ns_sprites);
    }
    if (lump < 0)
    {
        PatchProbeAppend(len, "missing");
        return;
    }
    // The engine's cached patch, so a PNG arrives converted to Doom picture
    // format (or as the stand-in V_CachePatchNum gives for one it refused).
    // Read in place when already cached, as WoofIOS_CopyWeaponSprite does.
    const byte *patch = lumpcache[lump]
                            ? (const byte *)lumpcache[lump]
                            : (const byte *)V_CachePatchNum(lump, PU_CACHE);
    const int size = V_LumpSize(lump);
    const int patch_length = WeaponPatchLength(patch, size);
    if (patch_length <= 0)
    {
        PatchProbeAppend(len, "unreadable");
        return;
    }
    // What the block holds past the patch's last column, for the "+<n>"
    // that ends the report.
    extern size_t Z_DebugBlockSize(const void *p); // z_zone.c
    const int extra = (int)Z_DebugBlockSize(patch) - patch_length;
    const patch_t *header = (const patch_t *)patch;
    const int width = SHORT(header->width), height = SHORT(header->height);
    PatchProbeAppend(len, "%dx%d@%d,%d:", width, height,
                     SHORT(header->leftoffset), SHORT(header->topoffset));
    if (width > PATCH_PROBE_MAX || height <= 0)
    {
        PatchProbeAppend(len, "big");
        return;
    }
    if (height > PATCH_PROBE_MAX)
    {
        // Too tall to list: each column as its runs of rows and a sum of
        // its pixels weighted by row. Posts are placed as R_DrawMaskedColumn
        // places them (r_things.c): a topdelta no greater than the last
        // post's top is added to it, which is how a patch reaches past row
        // 254.
        PatchProbeAppend(len, "tall:");
        for (int c = 0; c < width; c++)
        {
            int32_t raw_ofs;
            memcpy(&raw_ofs, patch + 8 + 4 * c, sizeof(raw_ofs));
            int top = -1, run_top = -1, run_len = 0, runs = 0;
            unsigned sum = 0;
            for (int ofs = LONG(raw_ofs); patch[ofs] != 0xff; ofs += patch[ofs + 1] + 4)
            {
                const int count = patch[ofs + 1];
                top = patch[ofs] <= top ? top + patch[ofs] : patch[ofs];
                for (int i = 0; i < count; i++)
                {
                    sum = (sum + (unsigned)(top + i + 1) * patch[ofs + 3 + i]) & 0xffff;
                }
                if (count && run_len && top == run_top + run_len)
                {
                    run_len += count;
                }
                else if (count)
                {
                    if (run_len)
                    {
                        PatchProbeAppend(len, "%s%d+%d", runs++ ? "." : "", run_top, run_len);
                    }
                    run_top = top;
                    run_len = count;
                }
            }
            if (run_len)
            {
                PatchProbeAppend(len, "%s%d+%d", runs++ ? "." : "", run_top, run_len);
            }
            PatchProbeAppend(len, "#%04x%s", sum, c + 1 < width ? "/" : "");
        }
        if (extra > 0)
        {
            PatchProbeAppend(len, "+%d", extra);
        }
        return;
    }
    short pixels[PATCH_PROBE_MAX * PATCH_PROBE_MAX];
    for (int i = 0; i < width * height; i++)
    {
        pixels[i] = -1;
    }
    for (int c = 0; c < width; c++)
    {
        int32_t raw_ofs;
        memcpy(&raw_ofs, patch + 8 + 4 * c, sizeof(raw_ofs));
        // WeaponPatchLength walked every post of every column inside `size`.
        for (int ofs = LONG(raw_ofs); patch[ofs] != 0xff; ofs += patch[ofs + 1] + 4)
        {
            for (int i = 0; i < patch[ofs + 1]; i++)
            {
                const int row = patch[ofs] + i;
                if (row < height)
                {
                    pixels[row * width + c] = patch[ofs + 3 + i];
                }
            }
        }
    }
    for (int i = 0; i < width * height; i++)
    {
        if (pixels[i] < 0)
        {
            PatchProbeAppend(len, "--");
        }
        else
        {
            PatchProbeAppend(len, "%02x", pixels[i]);
        }
    }
    if (extra > 0)
    {
        PatchProbeAppend(len, "+%d", extra);
    }
}

// Runs at the session-start checkpoint: every lump and the palette are
// loaded, and nothing has been drawn yet.
static void PatchProbeCheckpoint(void)
{
    snprintf(patch_probe, sizeof(patch_probe), "none");
    const char *names = getenv("WADDLE_TEST_PATCH_PROBE");
    if (!names || !*names)
    {
        return;
    }
    int len = 0;
    patch_probe[0] = '\0';
    while (*names)
    {
        char name[9] = {0};
        int n = 0;
        for (; *names && *names != ','; ++names)
        {
            if (n < 8)
            {
                name[n++] = *names;
            }
        }
        if (*names == ',')
        {
            ++names;
        }
        if (n)
        {
            PatchProbeOne(&len, name);
        }
    }
}

const char *WoofIOS_DebugPatchProbe(void)
{
    return patch_probe;
}

// --- Fatal-signal dispositions (issue #750; woof_ios.h) ---
static char session_start_signals[128];

static void SignalDispositionsCheckpoint(void)
{
    static const struct
    {
        int sig;
        const char *name;
    } fatal[] = {
        {SIGSEGV, "segv"}, {SIGBUS, "bus"}, {SIGABRT, "abrt"},
        {SIGILL, "ill"},   {SIGFPE, "fpe"}, {SIGTRAP, "trap"},
    };
    int len = 0;
    session_start_signals[0] = '\0';
    for (size_t i = 0; i < sizeof(fatal) / sizeof(fatal[0]); ++i)
    {
        struct sigaction current;
        const char *disposition = "unreadable";
        if (sigaction(fatal[i].sig, NULL, &current) == 0)
        {
            // sa_handler and sa_sigaction share storage, so this reads a
            // handler installed either way.
            disposition = current.sa_handler == SIG_DFL   ? "default"
                          : current.sa_handler == SIG_IGN ? "ignored"
                                                          : "handler";
        }
        len += snprintf(session_start_signals + len,
                        sizeof(session_start_signals) - len, "%s%s=%s",
                        i ? " " : "", fatal[i].name, disposition);
    }
}

const char *WoofIOS_DebugSignalDispositions(void)
{
    return session_start_signals;
}

void WoofIOS_DebugSessionStartCheckpoint(void)
{
    PatchProbeCheckpoint();
    SignalDispositionsCheckpoint();
    extern const char *D_DebugSessionState(void);
    extern int DEH_DebugColorCount(void);
    extern int ST_DebugFaceCount(void);
    extern int S_DebugMusicStarted(void);
    extern int M_DebugArenaReservedMB(void);
    extern int G_DebugCompDatabaseSize(void);
    extern int Z_DebugUnownedKB(pu_tag tag);
    extern int Z_DebugOwnedKB(pu_tag tag);
    extern int M_DebugStringDefaultsLive(void);
    extern int num_states, num_mobj_types, num_sfx, num_sprites;
    snprintf(session_start_state, sizeof(session_start_state),
             "%s states=%d mobj=%d sfx=%d spr=%d colors=%d faces=%d music=%d"
             " arenas=%d compdb=%d cfgstr=%d",
             D_DebugSessionState(), num_states, num_mobj_types, num_sfx,
             num_sprites, DEH_DebugColorCount(),
             ST_DebugFaceCount(), S_DebugMusicStarted(), M_DebugArenaReservedMB(),
             G_DebugCompDatabaseSize(), M_DebugStringDefaultsLive());
    session_start_zone_kb = Z_DebugUnownedKB(PU_STATIC);
    session_start_lumps_kb = Z_DebugOwnedKB(PU_STATIC) + Z_DebugOwnedKB(PU_CACHE);
}

const char *WoofIOS_DebugSessionStartState(void)
{
    return session_start_state;
}

int WoofIOS_DebugSessionStartZoneKB(void)
{
    return session_start_zone_kb;
}

int WoofIOS_DebugSessionStartLumpsKB(void)
{
    return session_start_lumps_kb;
}

extern gamestate_t gamestate; // doomstat.h
extern boolean demoplayback;  // doomstat.h

// "none" is GS_NONE: a session that has not yet reached its title or loaded
// a level (WoofIOS_Run sets it; issue #379).
static const char *DebugGameStateName(void)
{
    switch (gamestate)
    {
        // A demo's level is not the player's: the title's demo loop reaches
        // GS_LEVEL within seconds, and a failed -loadgame falls back to it.
        case GS_LEVEL:        return demoplayback ? "demo" : "level";
        case GS_INTERMISSION: return "inter";
        case GS_FINALE:       return "finale";
        case GS_DEMOSCREEN:   return "title";
        default:              return "none";
    }
}

const char *WoofIOS_DebugGameState(void)
{
    extern int startloadgame; // d_main.c: -loadgame's argument, -1 without
    extern int leveltime;     // doomstat.h
    static char buf[48];
    snprintf(buf, sizeof(buf), "gs=%s load=%d lt=%d", DebugGameStateName(),
             startloadgame, gamestate == GS_LEVEL ? leveltime : 0);
    return buf;
}

const char *WoofIOS_DebugSurfaceState(void)
{
    extern boolean R_FlatIsDrawable(int num); // r_data.h
    extern int R_SavedSurfaceFallbacks(void); // r_data.h
    extern int numtextures;                   // r_state.h
    static char buf[96];

    if (gamestate != GS_LEVEL || !sectors || !sides)
    {
        return "nopic=-1 badpic=-1 badtex=-1 fallback=-1";
    }

    int nopic = 0, badpic = 0, badtex = 0;
    for (int i = 0; i < numsectors; i++)
    {
        const short pics[2] = {sectors[i].floorpic, sectors[i].ceilingpic};
        for (int j = 0; j < 2; j++)
        {
            if (pics[j] == NO_TEXTURE)
            {
                nopic++;
            }
            else if (!R_FlatIsDrawable(pics[j]))
            {
                badpic++;
            }
        }
    }
    for (int i = 0; i < numsides; i++)
    {
        const short tex[3] = {sides[i].toptexture, sides[i].bottomtexture,
                              sides[i].midtexture};
        for (int j = 0; j < 3; j++)
        {
            if (tex[j] < 0 || tex[j] >= numtextures)
            {
                badtex++;
            }
        }
    }
    snprintf(buf, sizeof(buf), "nopic=%d badpic=%d badtex=%d fallback=%d",
             nopic, badpic, badtex, R_SavedSurfaceFallbacks());
    return buf;
}

bool WoofIOS_GetPictureRect(float *x, float *y, float *w, float *h)
{
    extern boolean I_PictureRectInWindow(float *, float *, float *, float *);
    return I_PictureRectInWindow(x, y, w, h);
}

void WoofIOS_SetPictureArea(float x, float y, float w, float h)
{
    extern void I_SetPictureArea(const SDL_FRect *area); // i_video.c
    const SDL_FRect area = {x, y, w, h};
    I_SetPictureArea(&area);
}

void WoofIOS_ClearPictureArea(void)
{
    extern void I_SetPictureArea(const SDL_FRect *area); // i_video.c
    I_SetPictureArea(NULL);
}

const char *WoofIOS_DebugWindowState(void)
{
    extern void I_DebugWindowSize(int *w, int *h); // i_video.c
    static char buf[32];
    int w, h;
    I_DebugWindowSize(&w, &h);
    snprintf(buf, sizeof(buf), "win=%dx%d", w, h);
    return buf;
}

// Issue #608: SoundFonts. The folder is copied, so the caller's string need
// not outlive the call; it applies from the next session's I_InitMusic.
void WoofIOS_SetSoundFontDirectory(const char *path)
{
#if defined (HAVE_FLUIDSYNTH)
    extern void I_FL_SetSoundFontDirectory(const char *dir);
    I_FL_SetSoundFontDirectory(path);
#else
    (void)path;
#endif
}

const char *WoofIOS_MusicFallback(void)
{
    extern const char *I_MusicFallback(void);
    return I_MusicFallback();
}

// Debug/test seam (review of PR #620): re-initialises the MIDI device that
// is playing, exactly as the engine menu's SetMidiPlayer does when FluidSynth
// Reverb or Chorus (or an OPL3 setting) is toggled. The request is taken at
// the next tic boundary (d_loop.c), never inside the UIKit callback.
void (*WoofIOS_TicHook)(void) = NULL;
// Re-applies this session (WoofIOS_DebugMusicState's reapplied=).
static int midi_reapplies;

static void ServiceMidiReapply(void)
{
    WoofIOS_TicHook = NULL;
    midi_reapplies++;
    extern void I_SetMidiPlayer(void);
    extern void S_StopMusic(void);
    extern void S_RestartMusic(void);
    extern void S_SetMusicVolume(int volume);
    extern int snd_MusicVolume;
    S_StopMusic();
    I_SetMidiPlayer();
    S_SetMusicVolume(snd_MusicVolume);
    S_RestartMusic();
}

// Only the app's #if DEBUG seam calls this (EngineSession), so a Release
// link drops it and ServiceMidiReapply with it.
void WoofIOS_DebugRequestMidiReapply(void)
{
    WoofIOS_TicHook = ServiceMidiReapply;
}

bool WoofIOS_MusicFallbackIsWADSoundFont(void)
{
    extern boolean I_MusicFallbackIsWADSoundFont(void);
    return I_MusicFallbackIsWADSoundFont();
}

const char *WoofIOS_DebugMusicState(void)
{
    extern const char *I_DebugMusicDevice(void);
    extern const char *I_DebugMusicFormat(void);
    extern const char *I_MusicFallback(void);
    extern const char **I_DeviceList(void);
    extern boolean I_MusicFallbackIsWADSoundFont(void);
    extern const char *I_DebugSavedMidiPlayer(void);
    static char buf[1024];
    const char **devices = I_DeviceList();
    int fluidsynth = 0;
    for (int i = 0; i < array_size(devices); ++i)
    {
        if (!strncmp(devices[i], "FluidSynth: ", 12))
        {
            fluidsynth++;
        }
    }
    snprintf(buf, sizeof(buf),
             "dev=%s|fmt=%s|fallback=%s|fallbackwad=%d|fldevices=%d|saved=%s|"
             "reapplied=%d",
             I_DebugMusicDevice(), I_DebugMusicFormat(), I_MusicFallback(),
             I_MusicFallbackIsWADSoundFont() ? 1 : 0, fluidsynth,
             I_DebugSavedMidiPlayer(), midi_reapplies);
    return buf;
}

const char *WoofIOS_DebugBackgroundState(void)
{
    extern void G_DebugBackgroundCounts(int *saves, int *pauses,
                                        int *saved_leveltime);
    static char buf[64];
    int saves, pauses, saved_leveltime;
    G_DebugBackgroundCounts(&saves, &pauses, &saved_leveltime);
    snprintf(buf, sizeof(buf), "bgsave=%d bgpause=%d bglt=%d", saves, pauses,
             saved_leveltime);
    return buf;
}

const char *WoofIOS_DebugZipWadBuffers(void)
{
    extern void W_ZIP_DebugWadBuffers(int *live, int *total);
    static char buf[48];
    int live, total;
    W_ZIP_DebugWadBuffers(&live, &total);
    snprintf(buf, sizeof(buf), "zipwads=%d/%d", live, total);
    return buf;
}

const char *WoofIOS_DebugMenuGeometry(void)
{
    // Lives in mn_menu.c's WOOF_IOS block; declared here rather than in a
    // header, same as I_ResetErrorMessages above.
    extern const char *MN_DebugMenuGeometry(void);
    return MN_DebugMenuGeometry();
}

float WoofIOS_DebugTriggerValue(void)
{
    if (!touch_joystick || touch_joystick_id == 0)
    {
        return -1.0f;
    }
    if (!touch_gamepad)
    {
        // Lazily open a gamepad-layer view of the same instance;
        // ref-counted alongside touch_joystick, see the declaration above.
        touch_gamepad = SDL_OpenGamepad(touch_joystick_id);
        if (!touch_gamepad)
        {
            return -1.0f;
        }
    }
    Sint16 raw = SDL_GetGamepadAxis(touch_gamepad, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER);
    return (float)raw / (float)SDL_JOYSTICK_AXIS_MAX;
}
