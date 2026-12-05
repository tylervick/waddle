# A saved music device that is gone falls back by index, and the index means something else now

Woof restores the MIDI player by name (`midi_player_string`), but when that
name is not in this session's device list, `I_InitMusic` leaves the saved
`midi_player_menu` index to choose. With a list whose length changes, that
index points at whatever sits there now. With SoundFonts A and B and A
chosen, delete A and the next session played B, from A's old slot; then
`I_SetMidiPlayer` saved B's name over the player's choice, so nothing recorded
that anything had changed. Shown for #608 by putting the index fallback back
under `SoundFontSessionTests` (2026-12-05). Deleting the *last* SoundFont does
not show it: the index then points past the end and the fallback happens to
land on SONiVOX, which is why the test deletes the first.

It never bit before FluidSynth (#607), because the list was the fixed
`[EAS, OPL3 GENMIDI, OPL3 DMXOPL]`. Any device list that depends on files
(SoundFonts) or on the loaded WAD (a `SNDFONT` lump collapses FluidSynth's
part to one entry) makes the index meaningless.

Two more traps in the same place:

- **The lists were built once per process.** `I_DeviceList`,
  `I_OAL_DeviceList`, `I_FL_DeviceList` and the SoundFont list are statics
  filled on first use. On iOS, one process runs many engine sessions, so the
  first session's SoundFonts and its WAD's `SNDFONT` lump fixed the list for
  every later one (review of PR #613).
- **The fallback for a device that fails to initialise is "the first module
  that initialises, device 0"**, which is EAS only by the order of the lists
  (`Scripts/check-midi-module-order.sh` pins that order).

- **The name is cut to 25 characters.** Upstream names a FluidSynth device
  by the first 25 characters of its file, so two SoundFonts sharing them were
  one name, and a restore by name picked the first (review of PR #620).
- **The saved name is rewritten by more than a device choice.** The engine
  menu re-runs `I_SetMidiPlayer` when FluidSynth Reverb or Chorus (or an OPL3
  setting) changes, and that wrote the playing device's list entry over the
  saved choice. In a game with a SNDFONT lump that entry is
  `FluidSynth: SNDFONT`, which then played SONiVOX in every later game
  without a notice (review of PR #620).

#608 fixed all of these as Waddle patches (listed in `Engine/WOOF_UPSTREAM.md`).
The lists are rebuilt in each `I_InitMusic`. A missing FluidSynth choice plays
the WAD's `SNDFONT` lump if there is one, and otherwise EAS by name. A device
that fails falls back to EAS by name. The player's FluidSynth choice is kept,
so it returns when the SoundFont does, and the app says what fell back.
`SoundFontSessionTests` pins it: delete the chosen first of two SoundFonts
between two sessions of one launch, and SONiVOX plays, never the other
SoundFont; put it back, and it plays again.
