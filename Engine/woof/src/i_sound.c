//
//  Copyright (C) 1999 by
//  id Software, Chi Hoang, Lee Killough, Jim Flynn, Rand Phares, Ty Halderman
//  Copyright(C) 2020-2023 Fabian Greffrath
//
//  This program is free software; you can redistribute it and/or
//  modify it under the terms of the GNU General Public License
//  as published by the Free Software Foundation; either version 2
//  of the License, or (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
// DESCRIPTION:
//      System interface for sound.
//
//-----------------------------------------------------------------------------

#include <string.h>

#include "i_sound.h"

#include "deh_strings.h"
#include "doomstat.h"
#include "doomtype.h"
#include "i_exit.h"
#include "i_oalstream.h"
#include "i_printf.h"
#include "i_rumble.h"
#include "m_array.h"
#include "m_misc.h"
#include "mn_menu.h"
#include "p_mobj.h"
#include "s_sound.h"
#include "sounds.h"
#include "w_wad.h"
#include "m_config.h"

static int snd_module;

static const sound_module_t *sound_modules[] =
{
    &sound_mbf_module,
    &sound_3d_module,
#if defined(HAVE_AL_BUFFER_CALLBACK)
    &sound_pcs_module,
#endif
};

static const sound_module_t *sound_module;

static music_module_t *music_modules[] =
{
#if defined(HAVE_ALSA)
    &music_oal_module,
    &music_mid_module,
#else
    &music_mid_module,
    &music_oal_module,
#endif
};

static music_module_t *active_module = NULL;
static music_module_t *midi_module = NULL;

static int midi_player_menu;
static const char *midi_player_string = "";

// Waddle patch (#116): set once, the first time a build carrying the wavetable
// synth actually plays through it. See the two halves in I_InitMusic.
static int waddle_midi_migrated;

// haleyjd: safety variables to keep changes to *_card from making
// these routines think that sound has been initialized when it hasn't
static boolean snd_init = false;

typedef struct
{
    // SFX id of the playing sound effect.
    // Used to catch duplicates (like chainsaw).
    sfxinfo_t *sfx;

    boolean enabled;
} channel_info_t;

static channel_info_t channelinfo[MAX_CHANNELS];

boolean snd_ambient;
boolean snd_limiter;
int snd_channels_per_sfx;
int snd_volume_per_sfx;

//
// StopChannel
//
// cph
// Stops a sound, unlocks the data
//
static void StopChannel(int channel)
{
#ifdef RANGECHECK
    // haleyjd 02/18/05: bounds checking
    if (channel < 0 || channel >= MAX_CHANNELS)
    {
        return;
    }
#endif

    if (channelinfo[channel].enabled)
    {
        sound_module->StopSound(channel);

        channelinfo[channel].enabled = false;
    }

    I_ResetRumbleChannel(channel);
}

//
// I_AdjustSoundParams
//
// Outputs adjusted volume, separation, and priority from the sound module.
// Returns false if no sound should be played.
//
boolean I_AdjustSoundParams(const mobj_t *listener, const mobj_t *source,
                            sfxparams_t *params)
{
    if (!snd_init)
    {
        return false;
    }

    return sound_module->AdjustSoundParams(listener, source, params);
}

//
// I_UpdateSoundParams
//
// Changes sound parameters in response to stereo panning and relative location
// change.
//
void I_UpdateSoundParams(int channel, const sfxparams_t *params)
{
    if (!snd_init)
    {
        return;
    }

#ifdef RANGECHECK
    if (channel < 0 || channel >= MAX_CHANNELS)
    {
        I_Error("channel out of range");
    }
#endif

    sound_module->UpdateSoundParams(channel, params);
}

void I_UpdateListenerParams(const mobj_t *listener)
{
    if (!snd_init || !sound_module->UpdateListenerParams)
    {
        return;
    }

    sound_module->UpdateListenerParams(listener);
}

void I_DeferSoundUpdates(void)
{
    if (!snd_init)
    {
        return;
    }

    sound_module->DeferUpdates();
}

void I_ProcessSoundUpdates(void)
{
    if (!snd_init)
    {
        return;
    }

    sound_module->ProcessUpdates();
}

void I_SetGain(int channel, float gain)
{
    if (!snd_init || !sound_module->SetGain)
    {
        return;
    }

#ifdef RANGECHECK
    if (channel < 0 || channel >= MAX_CHANNELS)
    {
        I_Error("channel out of range");
    }
#endif

    sound_module->SetGain(channel, gain);
}

float I_GetSoundOffset(int channel)
{
    if (!snd_init || !sound_module->GetOffset)
    {
        return 0.0f;
    }

#ifdef RANGECHECK
    if (channel < 0 || channel >= MAX_CHANNELS)
    {
        I_Error("channel out of range");
    }
#endif

    return sound_module->GetOffset(channel);
}

//
// I_SetChannels
//
// Init internal lookups (raw data, mixing buffer, channels).
// This function sets up internal lookups used during
//  the mixing process.
//
void I_SetChannels(void)
{
    int i;

    // Okay, reset internal mixing channels to zero.
    for (i = 0; i < MAX_CHANNELS; i++)
    {
        memset(&channelinfo[i], 0, sizeof(channel_info_t));
    }
}

//
// I_SetSfxVolume
//
void I_SetSfxVolume(int volume)
{
    // Identical to DOS.
    // Basically, this should propagate
    //  the menu/config file setting
    //  to the state variable used in
    //  the mixing.

    snd_SfxVolume = volume;
}

// jff 1/21/98 moved music volume down into MUSIC API with the rest

//
// I_GetSfxLumpNum
//
// Retrieve the raw data lump index
//  for a given SFX name.
//
int I_GetSfxLumpNum(sfxinfo_t *sfx)
{
    if (sfx->lumpnum == -1)
    {
        if (sfx->flags & SFX_NoPrefix)
        {
            sfx->lumpnum = W_CheckNumForName(sfx->name);
        }
        else
        {
            char namebuf[9] = {0};
            M_snprintf(namebuf, sizeof(namebuf), "ds%s", DEH_String(sfx->name));
            sfx->lumpnum = W_CheckNumForName(namebuf);
        }

    }

    return sfx->lumpnum;
}

// Almost all of the sound code from this point on was
// rewritten by Lee Killough, based on Chi's rough initial
// version.

//
// I_StartSound
//
// This function adds a sound to the list of currently
// active sounds, which is maintained as a given number
// of internal channels. Returns a free channel.
//
int I_StartSound(sfxinfo_t *sfx, const sfxparams_t *params)
{
    int channel;

    if (!snd_init)
    {
        return -1;
    }

    // haleyjd 06/03/06: look for an unused hardware channel
    for (channel = 0; channel < MAX_CHANNELS; channel++)
    {
        if (channelinfo[channel].enabled == false)
        {
            break;
        }
    }

    // all used? don't play the sound. It's preferable to miss a sound
    // than it is to cut off one already playing, which sounds weird.
    if (channel == MAX_CHANNELS)
    {
        return -1;
    }

    StopChannel(channel);

    if (sound_module->CacheSound(sfx) == false)
    {
        return -1;
    }

    channelinfo[channel].sfx = sfx;
    channelinfo[channel].enabled = true;

    I_UpdateSoundParams(channel, params);

    if (sound_module->StartSound(channel, sfx, params) == false)
    {
        I_Printf(VB_WARNING, "I_StartSound: Error playing sfx.");
        StopChannel(channel);
        return -1;
    }

    return channel;
}

//
// I_StopSound
//
// Stop the sound. Necessary to prevent runaway chainsaw,
// and to stop rocket launches when an explosion occurs.
//
void I_StopSound(int channel)
{
    if (!snd_init)
    {
        return;
    }

#ifdef RANGECHECK
    if (channel < 0 || channel >= MAX_CHANNELS)
    {
        I_Error("channel out of range");
    }
#endif

    StopChannel(channel);
}

void I_PauseSound(int channel)
{
    if (!snd_init || !sound_module->PauseSound)
    {
        return;
    }

#ifdef RANGECHECK
    if (channel < 0 || channel >= MAX_CHANNELS)
    {
        I_Error("channel out of range");
    }
#endif

    if (channelinfo[channel].enabled)
    {
        sound_module->PauseSound(channel);
    }
}

void I_ResumeSound(int channel)
{
    if (!snd_init || !sound_module->ResumeSound)
    {
        return;
    }

#ifdef RANGECHECK
    if (channel < 0 || channel >= MAX_CHANNELS)
    {
        I_Error("channel out of range");
    }
#endif

    if (channelinfo[channel].enabled)
    {
        sound_module->ResumeSound(channel);
    }
}

void I_MuteSound(void)
{
    if (!snd_init || !sound_module->MuteSound)
    {
        return;
    }

    sound_module->MuteSound();
}

void I_UnmuteSound(void)
{
    if (!snd_init || !sound_module->UnmuteSound)
    {
        return;
    }

    sound_module->UnmuteSound();
}

//
// I_SoundIsPlaying
//
// haleyjd: wow, this can actually do something in the Windows version :P
//
boolean I_SoundIsPlaying(int channel)
{
    if (!snd_init)
    {
        return false;
    }

#ifdef RANGECHECK
    if (channel < 0 || channel >= MAX_CHANNELS)
    {
        I_Error("channel out of range");
    }
#endif

    return sound_module->SoundIsPlaying(channel);
}

boolean I_SoundIsPaused(int channel)
{
    if (!snd_init || !sound_module->SoundIsPaused)
    {
        return false;
    }

#ifdef RANGECHECK
    if (channel < 0 || channel >= MAX_CHANNELS)
    {
        I_Error("channel out of range");
    }
#endif

    return sound_module->SoundIsPaused(channel);
}

//
// I_ShutdownSound
//
// atexit handler.
//
void I_ShutdownSound(void)
{
    if (!snd_init)
    {
        return;
    }

    sound_module->ShutdownSound();

    snd_init = false;
}

// add links for optional sounds

static void LinkOptionalSounds(void)
{
    struct
    {
        const int from, to;
    } const sfx_subst[] = {
        // "a secret is revealed" sound
        {sfx_secret, sfx_itmbk },
        {sfx_itmbk,  sfx_getpow},
        {sfx_getpow, sfx_itemup},
        {sfx_itemup, sfx_None  },

        // optional chaingun firing sound
        {sfx_chgun,  sfx_pistol},

        // sounds when hitting animated floor
        {sfx_splash, sfx_oof   },
        {sfx_ploosh, sfx_oof   },
        {sfx_lvsiz,  sfx_oof   },
        {sfx_splsml, sfx_None  },
        {sfx_plosml, sfx_None  },
        {sfx_lavsml, sfx_None  },

        // optional menu and intermission sounds
        {sfx_mnuopn, sfx_swtchn},
        {sfx_mnucls, sfx_swtchx},
        {sfx_mnuact, sfx_pistol},
        {sfx_mnubak, sfx_swtchn},
        {sfx_mnumov, sfx_pstop },
        {sfx_mnusli, sfx_stnmov},
        {sfx_mnusel, sfx_itemup},
        {sfx_mnuerr, sfx_oof   },
        {sfx_inttic, sfx_pistol},
        {sfx_inttot, sfx_barexp},
        {sfx_intnex, sfx_sgcock},
        {sfx_intnet, sfx_pldeth},
        {sfx_intdms, sfx_slop  },
    };

    for (int i = 0; i < arrlen(sfx_subst); i++)
    {
        sfxinfo_t *from = &S_sfx[sfx_subst[i].from],
                  *to = &S_sfx[sfx_subst[i].to];

        if (from->link)
        {
            from->link = &S_sfx[(size_t)from->link];
        }
        else if (from->lumpnum == -1)
        {
            from->link = to;
        }
    }
}

static void CacheSounds(void)
{
    // [FG] precache all sound effects
    for (int i = 1; i < num_sfx; i++)
    {
        // DEHEXTRA has turned S_sfx into a sparse array
        if (!S_sfx[i].name)
        {
            continue;
        }
        sound_module->CacheSound(&S_sfx[i]);
    }
}

//
// I_InitSound
//

void I_InitSound(void)
{
    if (nosfxparm && nomusicparm)
    {
        return;
    }

    I_Printf(VB_INFO, "I_InitSound:");

    sound_module = sound_modules[snd_module];

    if (!sound_module->InitSound())
    {
        I_Printf(VB_ERROR, "I_InitSound: Failed to initialize sound.");
        return;
    }

    I_AtExit(I_ShutdownSound, true);

    MN_UpdateAdvancedSoundItems(snd_module != SND_MODULE_3D);

    snd_init = true;

    if (nosfxparm)
    {
        return;
    }

    I_Printf(VB_INFO, " Precaching all sound effects... ");
    CacheSounds();
    I_Printf(VB_INFO, "done.");
    LinkOptionalSounds();
}

boolean I_AllowReinitSound(void)
{
    if (!snd_init)
    {
        I_Printf(VB_WARNING,
                 "I_AllowReinitSound: Sound was never initialized.");
        return false;
    }

    return sound_module->AllowReinitSound();
}

void I_SetSoundModule(void)
{
    if (!snd_init)
    {
        I_Printf(VB_WARNING, "I_SetSoundModule: Sound was never initialized.");
        return;
    }

    if (snd_module < 0 || snd_module >= arrlen(sound_modules))
    {
        I_Printf(VB_WARNING, "I_SetSoundModule: Invalid choice.");
        return;
    }

    sound_module->ShutdownModule();

    sound_module = sound_modules[snd_module];

    if (!sound_module->ReinitSound())
    {
        I_Printf(VB_WARNING, "I_SetSoundModule: Failed to reinitialize sound.");
    }

    CacheSounds();
    MN_UpdateAdvancedSoundItems(snd_module != SND_MODULE_3D);
}

midiplayertype_t I_MidiPlayerType(void)
{
    if (active_module)
    {
        return active_module->I_MidiPlayerType();
    }
    return midiplayer_none;
}

#ifdef WOOF_IOS
// Waddle patches (#608): which MIDI device a session gets when the one the
// player chose cannot be had, and what the app is told about it.
#define EAS_DEVICE "SONiVOX EAS Wavetable"
#define FLUIDSYNTH_PREFIX "FluidSynth: "
#define SNDFONT_DEVICE FLUIDSYNTH_PREFIX "SNDFONT"

static const char **all_devices = NULL;

// The SoundFont the player chose that this session could not use (missing or
// unreadable), as its device name without the "FluidSynth: " prefix; empty
// when nothing fell back. Read by the app after the session through
// WoofIOS_MusicFallback, cleared at the next session's I_InitMusic.
static char music_fallback[256];
// What music_fallback names: the player's own SoundFont, or the SNDFONT
// lump of the WAD being played (WoofIOS_MusicFallbackIsWADSoundFont).
static boolean music_fallback_is_wad;
// The combined-list index of the device that is playing now, -1 before one
// does this session; I_SetMidiPlayer uses it to tell a re-initialisation of
// the same device (a synth setting changed) from a device the player chose.
static int playing_device = -1;
// The engine menu's copy of the device list, FluidSynth names shortened.
static const char **display_devices = NULL;
// Debug/test telemetry (WoofIOS_DebugMusicState): the device this session's
// music actually initialised, and the format of the last song registered.
// "FluidSynth: " plus a file name of up to 255 bytes.
static char music_device_now[512];
static char music_format_now[64];
// The player's FluidSynth choice, kept across a session that had to play
// something else (see I_InitMusic). Owned here; replaced, never shared.
static char *kept_choice;

static boolean IsFluidSynthDevice(const char *name)
{
    return !strncasecmp(name, FLUIDSYNTH_PREFIX, strlen(FLUIDSYNTH_PREFIX));
}

static int DeviceIndex(const char *name)
{
    const char **strings = I_DeviceList();
    for (int i = 0; i < array_size(strings); ++i)
    {
        if (!strcasecmp(strings[i], name))
        {
            return i;
        }
    }
    return -1;
}

static void NoteFallback(const char *device)
{
    // A WAD's own SoundFont is not a file the player has: the app words its
    // notice differently (review of PR #620).
    music_fallback_is_wad = !strcasecmp(device, SNDFONT_DEVICE);
    M_StringCopy(music_fallback, device + strlen(FLUIDSYNTH_PREFIX),
                 sizeof(music_fallback));
}

// Called by WoofIOS_Run at every session start: a session that ends before
// I_InitMusic (an I_Error while loading its WADs, -nomusic) must not report
// the previous session's fallback (review of PR #620).
void I_ResetSessionMusicReport(void)
{
    music_fallback[0] = '\0';
    music_fallback_is_wad = false;
    music_device_now[0] = '\0';
    music_format_now[0] = '\0';
}

boolean I_MusicFallbackIsWADSoundFont(void)
{
    return music_fallback_is_wad;
}

// Upstream builds the device lists once per process; see
// I_FL_ResetDeviceList. midi_player_string never points into them here:
// M_LoadDefaults has just given it this session's own block.
static void ResetMusicDeviceLists(void)
{
    extern void I_OAL_ResetDeviceList(void);
    I_OAL_ResetDeviceList();
    array_free(all_devices);
    for (int i = 0; i < array_size(display_devices); ++i)
    {
        free((char *)display_devices[i]);
    }
    array_free(display_devices);
    playing_device = -1;
    I_ResetSessionMusicReport();
}

// The engine menu's MIDI Player strings (mn_setup.c): the device list with
// FluidSynth's file names shortened to 25 characters as upstream shows them.
// Display only: selection is by index, and woof.cfg saves the full name.
const char **I_DeviceDisplayList(void)
{
    if (array_size(display_devices))
    {
        return display_devices;
    }
    const char **strings = I_DeviceList();
    for (int i = 0; i < array_size(strings); ++i)
    {
        char *shown = M_StringDuplicate(strings[i]);
        const size_t limit = strlen(FLUIDSYNTH_PREFIX) + 25;
        if (IsFluidSynthDevice(shown) && strlen(shown) > limit)
        {
            shown[limit] = '\0';
        }
        array_push(display_devices, shown);
    }
    return display_devices;
}

const char *I_MusicFallback(void)
{
    return music_fallback;
}

const char *I_DebugMusicDevice(void)
{
    return music_device_now;
}

const char *I_DebugMusicFormat(void)
{
    return music_format_now;
}

// The device name woof.cfg would save right now.
const char *I_DebugSavedMidiPlayer(void)
{
    return midi_player_string ? midi_player_string : "";
}

// Initialises device `device` of the combined list, as upstream's first loop
// in I_SetMidiPlayer does; true and the module set up on success.
static boolean InitDevice(int device)
{
    int count_devices = 0;

    for (int i = 0; i < arrlen(music_modules); ++i)
    {
        const char **strings = music_modules[i]->I_DeviceList();

        if (device >= count_devices
            && device < count_devices + array_size(strings))
        {
            if (music_modules[i]->I_InitMusic(device - count_devices))
            {
                midi_module = music_modules[i];
                midi_player_menu = device;
                midi_player_string = strings[device - count_devices];
                playing_device = device;
                return true;
            }
            return false;
        }

        count_devices += array_size(strings);
    }
    return false;
}
#endif

void I_SetMidiPlayer(void)
{
    if (nomusicparm)
    {
        return;
    }

    const int device = midi_player_menu;

    if (midi_module)
    {
        midi_module->I_ShutdownMusic();
    }

#ifdef WOOF_IOS
    // Waddle patch (review of PR #620): what woof.cfg saves changes only when
    // the player picks another device. Re-initialising the device already
    // playing (FluidSynth Reverb or Chorus, an OPL3 setting: the engine menu
    // re-runs this) leaves the saved name alone, and so does selecting a
    // WAD's own SNDFONT lump, which is never the player's to keep: saved, it
    // played SONiVOX in every later game without a word. KeepSavedChoice()
    // below applies both after whichever device initialised.
    const char *saved_choice = midi_player_string;
    const boolean reinit = (device == playing_device);
#define KeepSavedChoice()                                               \
    do                                                                  \
    {                                                                   \
        if (reinit || !strcasecmp(midi_player_string, SNDFONT_DEVICE)) \
        {                                                               \
            midi_player_string = saved_choice;                          \
        }                                                               \
    } while (0)

    // Waddle patch (#608): when the chosen device does not initialise, fall
    // back to SONiVOX EAS by name. Upstream's loop below takes the first
    // module that initialises with its device 0, which is EAS only by the
    // order of the lists, and before this patch could be a different
    // SoundFont. A FluidSynth device that failed is recorded for the app.
    {
        const char **strings = I_DeviceList();
        if (device >= 0 && device < array_size(strings))
        {
            if (InitDevice(device))
            {
                M_StringCopy(music_device_now, midi_player_string,
                             sizeof(music_device_now));
                KeepSavedChoice();
                return;
            }
            if (IsFluidSynthDevice(strings[device]))
            {
                NoteFallback(strings[device]);
            }
        }
        const int eas = DeviceIndex(EAS_DEVICE);
        if (eas >= 0 && eas != device && InitDevice(eas))
        {
            M_StringCopy(music_device_now, midi_player_string,
                         sizeof(music_device_now));
            KeepSavedChoice();
            return;
        }
    }
#undef KeepSavedChoice
#endif

    int count_devices = 0;

    for (int i = 0; i < arrlen(music_modules); ++i)
    {
        const char **strings = music_modules[i]->I_DeviceList();

        if (device >= count_devices
            && device < count_devices + array_size(strings))
        {
            if (music_modules[i]->I_InitMusic(device - count_devices))
            {
                midi_module = music_modules[i];
                midi_player_string = strings[device - count_devices];
                return;
            }
        }

        count_devices += array_size(strings);
    }

    // Fall back the the first module that initializes, device 0.

    count_devices = 0;

    for (int i = 0; i < arrlen(music_modules); ++i)
    {
        const char **strings = music_modules[i]->I_DeviceList();

        if (music_modules[i]->I_InitMusic(0))
        {
            midi_module = music_modules[i];
            midi_player_menu = count_devices;
            midi_player_string = strings[0];
            return;
        }

        count_devices += array_size(strings);
    }

    I_Error("No music module could be initialized");
}

boolean I_InitMusic(void)
{
    if (nomusicparm)
    {
        return false;
    }

    // Always initialize the OpenAL module, it is used for software synth and
    // non-MIDI music streaming.

    I_OAL_InitStream();

    I_AtExit(I_ShutdownMusic, true);

#ifdef WOOF_IOS
    ResetMusicDeviceLists();
#endif

    // Waddle patch (#116), first half: move existing installs onto the
    // wavetable synth once. Woof restores the MIDI player by NAME, so without
    // this an upgrading player keeps OPL3 forever and never hears the parity
    // fix. The marker is why this is a migration and not a policy -- someone
    // who deliberately picks OPL3 back must keep it.
    //
    // The marker is NOT set here; see the second half below. Appearing in the
    // device list only proves the module registered, not that it initialises.
    boolean eas_offered = false;

    if (!waddle_midi_migrated)
    {
        const char **available = I_DeviceList();

        for (int i = 0; i < array_size(available); ++i)
        {
            if (!strcasecmp(available[i], "SONiVOX EAS Wavetable"))
            {
                eas_offered = true;
                break;
            }
        }

        if (eas_offered
            && (!strcasecmp(midi_player_string, "OPL3 Emulation: GENMIDI")
                || !strcasecmp(midi_player_string, "OPL3 Emulation: DMXOPL")))
        {
            midi_player_string = "SONiVOX EAS Wavetable";
        }
    }

    const char **strings = I_DeviceList();
#ifdef WOOF_IOS
    boolean named = false;
#endif
    for (int i = 0; i < array_size(strings); ++i)
    {
        if (!strcasecmp(strings[i], midi_player_string))
        {
            midi_player_menu = i;
#ifdef WOOF_IOS
            named = true;
#endif
            break;
        }
    }

#ifdef WOOF_IOS
    // Waddle patch (#608): a saved device that is not in this session's list
    // no longer leaves the saved midi_player_menu INDEX to choose. That index
    // pointed at whatever sits there now: with SoundFonts A and B and A
    // chosen, deleting A played B from A's old slot, and the engine then
    // saved B over the player's choice (SoundFontSessionTests). Instead:
    //  - a FluidSynth choice in a WAD that carries its own SNDFONT lump
    //    plays that lump: the player chose FluidSynth, and this WAD brings
    //    the SoundFont it was made for;
    //  - any other missing FluidSynth choice plays SONiVOX EAS, by name, and
    //    the app is told which SoundFont it could not use;
    //  - any other unknown name plays EAS too.
    // A FluidSynth choice is kept (below), so it returns when the SoundFont
    // does. A fresh config's empty name is not "missing": device 0 is EAS.
    const char *requested = midi_player_string;

    // Review of PR #620: device names were cut to 25 characters before this
    // patch, so a saved FluidSynth name may be that cut form. It restores to
    // the one SoundFont whose full name it begins, and is saved in full from
    // now on; two such SoundFonts make it ambiguous, so it counts as missing.
    if (!named && IsFluidSynthDevice(requested)
        && strlen(requested) == strlen(FLUIDSYNTH_PREFIX) + 25)
    {
        int match = -1;
        for (int i = 0; i < array_size(strings); ++i)
        {
            if (IsFluidSynthDevice(strings[i])
                && !strncasecmp(strings[i], requested, strlen(requested)))
            {
                match = (match == -1) ? i : -2;
            }
        }
        if (match >= 0)
        {
            midi_player_menu = match;
            midi_player_string = strings[match];
            requested = strings[match];
            named = true;
        }
    }

    if (!named && *requested)
    {
        const int eas = DeviceIndex(EAS_DEVICE);
        const int sndfont = DeviceIndex(SNDFONT_DEVICE);

        if (IsFluidSynthDevice(requested) && sndfont >= 0)
        {
            midi_player_menu = sndfont;
        }
        else
        {
            midi_player_menu = eas >= 0 ? eas : 0;
            if (IsFluidSynthDevice(requested)
                && strcasecmp(requested, SNDFONT_DEVICE))
            {
                NoteFallback(requested);
            }
        }
    }
#endif

    I_SetMidiPlayer();

    // Waddle patch (#116), second half -- the only place the marker is set.
    // I_SetMidiPlayer leaves midi_player_string naming whatever module
    // actually initialised, which is not necessarily the one selected above:
    // if EAS is listed but I_EAS_InitStream fails, the fallback loop takes the
    // first module that does initialise (OPL3) and rewrites the name back.
    // Recording the migration before that point would mark as done something
    // that did not happen, and it would never be retried -- stranding that
    // player off wavetable permanently, silently, on every later build.
    //
    // Leaving the marker unset is always the safe direction: it costs one list
    // walk next launch. Setting it wrongly costs a player their music.
    if (eas_offered && !strcasecmp(midi_player_string, "SONiVOX EAS Wavetable"))
    {
        waddle_midi_migrated = 1;
    }

#ifdef WOOF_IOS
    // Waddle patch (#608), after the #116 marker so it reads the device that
    // really initialised: a FluidSynth choice this session could not honour
    // stays the saved choice. The session plays what it plays (the device
    // menu shows it, by index), but woof.cfg keeps the player's SoundFont, so
    // re-importing it brings it back, and every session until then tells the
    // app. A device picked in the engine's own menu replaces this as usual.
    if (IsFluidSynthDevice(requested)
        && strcasecmp(midi_player_string, requested))
    {
        free(kept_choice);
        kept_choice = M_StringDuplicate(requested);
        midi_player_string = kept_choice;
    }
#endif

    return true;
}

void I_ShutdownMusic(void)
{
    if (active_module)
    {
        if (active_module != midi_module)
        {
            midi_module->I_ShutdownMusic();
        }
        active_module->I_ShutdownMusic();
    }
    I_OAL_ShutdownStream();
}

void I_SetMusicVolume(int volume)
{
    if (active_module)
    {
        active_module->I_SetMusicVolume(volume);
    }
}

void I_PauseSong(void *handle)
{
    if (active_module)
    {
        active_module->I_PauseSong(handle);
    }
}

void I_ResumeSong(void *handle)
{
    if (active_module)
    {
        active_module->I_ResumeSong(handle);
    }
}

boolean IsMid(byte *mem, int len)
{
    return len > 4 && !memcmp(mem, "MThd", 4);
}

// Waddle patch (#196): names the container a refused music lump appears to be,
// so "no music" in the session log says WHICH format nobody could play.
//
// Deliberately says only what the bytes are, not what would fix it. Which
// modules exist is a build-time question -- libsndfile is on in this app's
// engine but a standalone Woof build may have it off -- so naming a library
// here would be a guess that reads as fact. The caller already says no module
// accepted the lump; this says what the lump was.
static const char *MusicFormatHint(byte *mem, int len)
{
    if (len < 4)
    {
        return "truncated";
    }
    // MIDI and MUS are normally accepted, so reaching here with one means it
    // parsed badly rather than being an unsupported container -- worth saying
    // distinctly instead of lumping it in with "unrecognised".
    if (!memcmp(mem, "MThd", 4))            { return "MIDI (malformed?)"; }
    if (!memcmp(mem, "MUS\x1a", 4))         { return "MUS (malformed?)"; }
    if (!memcmp(mem, "OggS", 4))            { return "Ogg"; }
    if (!memcmp(mem, "fLaC", 4))            { return "FLAC"; }
    // RIFF is a container marker shared by AVI and WEBP among others, so the
    // WAVE tag at offset 8 is what actually makes it a WAV.
    if (len >= 12 && !memcmp(mem, "RIFF", 4) && !memcmp(mem + 8, "WAVE", 4))
    {
        return "WAV";
    }
    if (!memcmp(mem, "IMPM", 4))            { return "Impulse Tracker module"; }
    if (!memcmp(mem, "SCRM", 4))            { return "ScreamTracker module"; }
    // The full 15 bytes, not min(15, len): a shorter compare classifies any
    // 4-byte lump beginning "Exte" as an XM module.
    if (len >= 15 && !memcmp(mem, "Extended Module", 15))
    {
        return "XM module";
    }
    return "unrecognised";
}

boolean IsMus(byte *mem, int len)
{
    return len > 4 && !memcmp(mem, "MUS\x1a", 4);
}

void *I_RegisterSong(void *data, int size)
{
    for (int i = 0; i < arrlen(music_modules); ++i)
    {
        void *result = music_modules[i]->I_RegisterSong(data, size);
        if (result)
        {
            active_module = music_modules[i];
            active_module->I_SetMusicVolume(snd_MusicVolume);
#ifdef WOOF_IOS
            M_StringCopy(music_format_now, active_module->I_MusicFormat(),
                         sizeof(music_format_now));
#endif
            return result;
        }
    }
    // Waddle patch (#196): refusing every module used to return NULL in
    // silence, and the caller logged the track as though it had played. A
    // player heard nothing and neither the log nor the diagnostics bundle
    // could tell that apart from a map with no music.
    active_module = NULL;
    I_Printf(VB_ERROR,
             "I_RegisterSong: no music module accepted this lump -- %s; "
             "it will be silent",
             MusicFormatHint((byte *)data, size));
    return NULL;
}

void I_PlaySong(void *handle, boolean looping)
{
    if (active_module)
    {
        active_module->I_PlaySong(handle, looping);
    }
}

void I_StopSong(void *handle)
{
    if (active_module)
    {
        active_module->I_StopSong(handle);
    }
}

void I_UnRegisterSong(void *handle)
{
    if (active_module)
    {
        active_module->I_UnRegisterSong(handle);
    }
}

const char **I_DeviceList(void)
{
#ifdef WOOF_IOS
    const char **devices = all_devices;
#else
    static const char **devices = NULL;
#endif

    if (array_size(devices))
    {
        return devices;
    }

    for (int i = 0; i < arrlen(music_modules); ++i)
    {
        const char **strings = music_modules[i]->I_DeviceList();

        for (int k = 0; k < array_size(strings); ++k)
        {
            array_push(devices, strings[k]);
        }
    }

#ifdef WOOF_IOS
    all_devices = devices;
#endif
    return devices;
}

const char *I_MusicFormat(void)
{
    if (active_module)
    {
        return active_module->I_MusicFormat();
    }
    return "Unknown";
}

void I_BindSoundVariables(void)
{
    M_BindNum("sfx_volume", &snd_SfxVolume, NULL, 8, 0, 15, ss_none, wad_no,
        "Sound effects volume");
    M_BindNum("music_volume", &snd_MusicVolume, NULL, 8, 0, 15, ss_none, wad_no,
        "Music volume");
    BIND_BOOL_SFX(pitched_sounds, false,
        "Variable pitch for sound effects");
    BIND_BOOL_SFX(full_sounds, false, "Play sounds in full length (prevent cutoffs)");
    BIND_NUM_SFX(snd_channels, MAX_CHANNELS, 1, MAX_CHANNELS,
        "Number of sound channels");
    BIND_BOOL_SFX(snd_limiter, false, "Use sound output limiter");
    BIND_NUM(snd_channels_per_sfx, 5, 0, MAX_CHANNELS,
        "[Limiter] Max number of channels to play the same sound (0 = Off)");
    BIND_NUM(snd_volume_per_sfx, 5 * 100, 0, MAX_CHANNELS * 100,
        "[Limiter] Max volume for sounds played by multiple channels [percent] (0 = Off)");
    BIND_NUM_GENERAL(snd_module, SND_MODULE_MBF, 0, NUM_SND_MODULES - 1,
        "Sound module (0 = Standard; 1 = OpenAL 3D; 2 = PC Speaker Sound)");
    for (int i = 0; i < arrlen(sound_modules); ++i)
    {
        if (sound_modules[i]->BindVariables)
        {
            sound_modules[i]->BindVariables();
        }
    }
    BIND_NUM_MENU(midi_player_menu, 0, UL);
    M_BindStr("midi_player_string", &midi_player_string, "", wad_no,
              "MIDI Player string");
    // Waddle patch (#116). Bound purely so it survives a launch: without
    // persistence the migration fires every time and overrules a player who
    // switched back to OPL3. ss_none keeps it out of the setup menus.
    BIND_NUM(waddle_midi_migrated, 0, 0, 1,
             "Waddle: MIDI player already migrated to wavetable (internal)");
    for (int i = 0; i < arrlen(music_modules); ++i)
    {
        music_modules[i]->I_BindVariables();
    }
}
