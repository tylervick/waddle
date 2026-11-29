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

The same field has two more such samples, both from the source only and
neither observed:

- **A demo that has just ended.** `G_CheckDemoStatus` clears `demoplayback`
  (through `G_ReloadDefaults`) and calls `D_AdvanceDemo`, which only sets a
  flag. `gamestate` stays `GS_LEVEL`, and `leveltime` stays at the demo's
  length, until the next `RunTic` runs `D_DoAdvanceDemo`. A sample in between
  reads `gs=level lt=<the demo's length>` with no save loaded.
- **A save that is loading correctly.** `DoLoadGameBinary` calls `G_InitNew`
  and reads the saved `leveltime` back only after it returns. A sample in
  between reads `gs=level lt=0` on a load that is about to succeed.

Why a sample can land in any of these: the engine and the HUD's timer share
the main thread, so the timer fires only when the engine pumps the run loop.
`G_DoLoadLevel` does that itself after `P_SetupLevel`, through `G_ClearInput`
(`SDL_PumpEvents` in `I_FlushGamepadSensorEvents` and
`I_ResetRelativeMouseState`), and the tic loop does between tics. A stale
label then stays for the timer's 0.5 s.

So `gs=level` alone does not say the player is in a level, `gs=level lt=0`
does not say a load failed, and "no `gs=level` for N seconds" is a claim about
how fast the runner is.

- Judge a command-line load by the first sample that settles it, as both
  `LegacySaveLoadTests` cases do (`loadVerdict(of:)`): `gs=title` or `gs=demo`
  is a refusal, since such a load runs before any title; `gs=level` at or past
  the save's own leveltime is a loaded save; anything else is not an answer
  yet.
- Only the first such sample counts. Once a demo has run to its end,
  `gs=level` with a large `lt` proves nothing, so do not keep sampling past
  the verdict and judge a later one.
- The demo's set-up sample was not reproduced locally: 60 s of samples
  through the demo loop on an M-series Mac read only `title` then `demo`. The
  reading above comes from the engine source and the one CI strip.

**Provenance:** issue #571, 2026-11-29. Related: issue #379, the other way
`gs=level` once appeared with no level (an unset `gamestate` at start-up).
