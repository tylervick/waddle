# Demos replay the patched engine against upstream, on a Mac, without a simulator

`Scripts/demo-differential.sh` is the check; this file is what it took to
make one, and what it found.

**What it does.** Woof's own CI plays seven speedrun demos (Doom 1.9, Final
Doom, Boom and MBF21; 139 level exits between them) and diffs each run's level times,
kills, items and secrets against `Engine/woof/demotest/expected/`. The script
plays the same demos through the engine as the app compiles it and, with
`--pristine`, through upstream at the pin. `demo-differential.yml` runs it
when `Engine/woof` changes. It is the only test that would notice a patch, or
a mis-resolved merge at a pin move, changing what the game *does*: the unit
suite links the engine and the UI suites start sessions, but none of them
plays a known input and checks where it ends up.

**The patched tree builds for macOS with `WOOF_IOS` on, and not with it off.**
`Scripts/demo-host/CMakeLists.txt` sets `IOS` in a project whose platform is
macOS, which selects the static-library shape of `src/CMakeLists.txt`
(`woof_ios.c`, `WOOF_IOS` defined) and nothing else; `host_main.c` calls
`WoofIOS_Run` as `EngineSession.swift` does. That compiles and links as it
stands. A plain upstream-style build of the patched tree does not:
`mn_menu.c` increments `menu_moves`, declared under `WOOF_IOS`, on two lines
that are not. So "build our tree the way upstream builds theirs" was never
available, and would have tested little: most of the patch set is behind the
guard.

**A demo only sees what the simulation reads.** Proving the check could fail
took two tries. One more `P_Random(pr_misc)` per level load changed nothing:
`pr_misc` is the engine's stream for things that must not affect a demo. The
same line with `pr_damage` failed all seven demos, as did friction `0xE800`
changed to `0xE801`. The `P_Random` line was added inside a `WOOF_IOS` block
(`G_DoLoadLevel`'s), so the guard is on in the build that is tested.

**What it cannot see.** Rendering, sound, music, input, menus, saves and
loads, the touch code paths (`G_BuildTiccmd`'s auto-use and weapon latch do
not run during playback) and anything that differs between this Mac build
and the iOS one: the compiler target, SDL's UIKit backend, FluidSynth,
SONiVOX and libsndfile, which are not linked here. A patch that breaks a map
no demo visits passes.

**`-statdump` cannot be used across sessions.** `statdump.c` keeps captured
levels in a static array that nothing resets, so in a second session the
dump begins with the first session's levels, and stops for good at 32. The
app never passes the flag. `--sessions` therefore compares `-levelstat`
against the same demo played alone, which is itself checked against
upstream's expected file.

**`--sessions` found a WAD's UMAPINFO outliving its session** (issue 805,
2026-12-30, pin `1462fadc`). Played as successive sessions of one process,
every multi-level demo after a `Judgment.wad` session came out different:
Going Down ended at MAP26 of 32, Alien Vendetta and Plutonia 2 at level 6,
Cyberdreams at 15 of 30. In the reverse order (Judgment last) all seven
matched. `g_umapinfo.c`'s `umapinfo` table is only ever added to, and upstream
parses once per process; here the next game, having no entry of its own for
MAP07 or MAP26, ran those maps under Judgment's, boss actions and next map
included. It had nothing to do with MBF21 or demos: an ordinary new game on
Alien Vendetta's MAP07 after a new game on Judgment showed the same 17
entries and Judgment's MAP07 as the current map's. `MI_ResetSession()` clears
the table at session start, and the workflow passes `--sessions`.

Two things about finding it. Switching one lump kind off at a time on the
first session's command line (`-nodeh`, `-nooptions`, `-nomapinfo`) named the
module in three runs, where a diff of writable globals would have listed
hundreds of variables. And the Freedoom-only session tests could never have
seen it: neither Freedoom IWAD has a UMAPINFO lump, so the table stayed empty
in every session they ran.

**A host run writes under the home directory unless told otherwise.** The
engine's config, saves and translucency cache go where `SDL_GetPrefPath`
says, which on macOS is `~/Library/Application Support/woof`. The runner
sets `CFFIXED_USER_HOME` (and `HOME`) to a scratch directory; upstream's
`demotest` harness does not, and running it by hand rewrites a developer's
own `woof.cfg`.

**Provenance:** the scoping and build of the check, 2026-12-30. Measured on
an M-series Mac: 1m45s to build SDL3 and OpenAL Soft once, about 20 CPU
seconds per engine build, 30 s to replay the seven demos alone, 50 s with
upstream as well, 100 s with `--sessions`.
