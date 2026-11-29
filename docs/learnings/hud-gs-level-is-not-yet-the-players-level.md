# The debug HUD's `gs=level` can be the demo loop setting up its level

The HUD's `gs=` field reads `demo` for a level under demo playback and `level`
otherwise (`DebugGameStateName` in `Engine/woof/src/woof_ios.c`). There is a
gap between the two. `G_DoPlayDemo` calls `G_InitNew`, whose `G_DoLoadLevel`
sets `gamestate = GS_LEVEL` before `P_SetupLevel`, and only after all of that
returns does `G_DoPlayDemo` set `demoplayback = true`. A HUD sample taken in
between reads `gs=level lt=0` on a session that is sitting at its title.

On a fast machine the gap is too short to meet. On a slow CI runner it was
met once: UI Tests run 46249348250 (2026-11-29) failed
`LegacySaveLoadTests.testAnUnknownStampIsRefusedWithoutAnEngineError`, which
then waited 15 s for any `gs=level` and asserted there was none, with the
strip `gs=level load=254 lt=0` about eleven seconds after the session
started, which is when the title's first demo begins (issue #571).

So `gs=level` alone does not say the player is in a level, and "no `gs=level`
for N seconds" is a claim about how fast the runner is.

- To assert a save was loaded, also require `lt` at or past the save's own
  leveltime, as both `LegacySaveLoadTests` cases do.
- To assert a load was refused, wait for what a refusal shows (`gs=title` or
  `gs=demo`; a command-line load runs before any title) instead of waiting
  for a level not to appear.
- The same sample was not reproduced locally: 60 s of samples through the
  demo loop on an M-series Mac read only `title` then `demo`. The reading
  above comes from the engine source and the one CI strip.

**Provenance:** issue #571, 2026-11-29. Related: issue #379, the other way
`gs=level` once appeared with no level (an unset `gamestate` at start-up).
