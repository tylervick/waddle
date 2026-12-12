# FluidSynth on an iPhone costs about 37 ms of an efficiency core per second of music, and its peak memory misses the budget

Measured 2026-12-11, issue #612. Verdict first: **on the one phone measured,
FluidSynth is cheap in CPU, never late with a buffer, and loads fast. It
misses the memory-growth budget (B4), marginally for FluidR3_GM and clearly
for TimGM6mb. Three budgets are still open**: the cold read (B5), the
memory limit on the oldest phone (B6), and the owner's listen. No feature
was changed for the miss; its follow-up is issue #652.

| # | Budget | Measured | Verdict |
|---|---|---|---|
| B1 | Synth CPU, effects off, ≤ 100 ms per 1 s of audio | 36.6, 36.8 ms (and 36.2, 36.4 in the battery runs) | **pass** |
| B2 | Worst buffer while playing ≤ 23 ms, 0 underruns, effects on and off | off: 6.74, 6.64 ms; on: 7.71, 7.35, 7.61 ms; 0 underruns in all eight FluidR3_GM runs | **pass** |
| B3 | Synth CPU, effects on, ≤ 150 ms per 1 s | 44.4, 39.5, 43.5 ms | **pass** |
| B4 | Peak footprint growth over EAS: FluidR3_GM ≤ 100 MB, TimGM6mb ≤ 30 MB | FluidR3_GM +157, +94 MB (Time Profiler pair), +159, +32 MB (battery pair); TimGM6mb +45, +45 MB | **miss** (FluidR3_GM marginal and noisy, TimGM6mb clear) → #652 |
| B5 | Load: cold adds ≤ 1.0 s to `WoofIOS_Run` → first level frame; warm ≤ 0.3 s | the SoundFont load itself, the only part of the launch FluidSynth adds, is 22–47 ms; first-frame time against EAS is +0.01 to +0.22 s when runs are paired by recording and position, a range that depends on the pairing | warm **pass**; cold **not measured** |
| B6 | 500 MB generated SoundFont on the oldest iPhone that runs iOS 26 | on this phone, which is not the oldest: both runs finished, peak 678.6 and 676.2 MB, 19 % of the 3 512 MB available | **open**: not the oldest phone, and no level change was exercised |
| B7 | Battery, reported for the owner to judge | whole phone 7.2, 5.6 %/hr with FluidR3_GM against 6.9, 5.8 %/hr with EAS; app CPU instructions +21 % | reported, no budget |

MB here is 10⁶ bytes, as `Scripts/profile-summary.py` prints it.

## Conditions

Recorded with `Scripts/profile-session.sh --signing development --device
<UDID> --runs 2`, summarised with `Scripts/profile-summary.py`. Every
condition is in the `conditions.json` beside each trace.

| | |
|---|---|
| Device | iPhone19,4, iOS 27.2.1 (24B91034), 12 125 765 632 bytes of RAM, 6 cores. Connected over the local network, not a cable; on battery for every run (the battery traces hold no charging interval); thermal state Nominal in the battery traces, the only ones that record it |
| App | Release, development-signed, clean tree. App code is `main` at `8c519437`; the recorded commits are `68dd69fa` and `ce8ce998`, which change only `Scripts/` (see "What the tooling needed") |
| Workload | Freedoom Phase 2 `DEMO1`, MAP03, 2664 tics (76.1 s), `-playdemo -nogui`, nobody touching the phone |
| SoundFonts | `TimGM6mb.sf2`, 5 969 788 B, SHA-1 `63e4eab3162ef10ffd99e89f13e4e67f751e9900` (Debian `timgm6mb-soundfont`); `FluidR3_GM.sf2`, 148 398 306 B, SHA-1 `4fd467afcb45c8b4cfd1eadac9372a819e35d46d` (Debian `fluid-soundfont-gm`); `make-test-soundfont.py --size 500`, 500 000 000 B, SHA-1 `8ed1a4b2c7708a2aef496cfe78ef8192edd48a50` |
| Recordings | Time Profiler template for B1–B6; `--instrument 'Power Profiler'` for B7 |
| Kept | `~/Downloads/waddle-profile-612-2026-12-11/` on the recording Mac: every `conditions.json`, session report, summary and trace |

## The numbers

Each row is one run. "Synth" is time inside `I_FillStream` per second of
audio rendered; "worst" is the slowest refill while the song plays, which
is what B2 is read against; "prefill" is the slowest of the four fills at a
song's start, reported but not judged. "First frame" is `WoofIOS_Run` to
the first level frame. "Music thread" and "process" come from the trace.

| config | run | synth ms/s | worst ms | prefill ms | underruns | SoundFont load ms | first frame ms | peak MB | end MB | music thread ms per 1 s | process, % of a core | on E cores |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| EAS | 1 | 10.3 | 5.39 | 0.17 | 0 | — | 1458 | 138.8 | 107.7 | 23.7 | 18.9 | 98.2 % |
| EAS | 2 | 10.1 | 3.43 | 0.07 | 0 | — | 1420 | 137.2 | 106.9 | 23.7 | 21.5 | 98.5 % |
| TimGM6mb | 1 | 33.2 | 7.79 | 6.57 | 0 | 6.8 | 2703 | 183.7 | 121.5 | 51.2 | 21.4 | 97.4 % |
| TimGM6mb | 2 | 35.0 | 8.16 | 7.92 | 0 | 11.1 | 1479 | 182.4 | 116.2 | 53.5 | 21.3 | 97.8 % |
| FluidR3_GM | 1 | 36.6 | 6.74 | 6.85 | 0 | 22.3 | 1592 | 295.7 | 133.5 | 61.4 | 24.3 | 97.7 % |
| FluidR3_GM | 2 | 36.8 | 6.64 | 22.92 | 0 | 46.7 | 1639 | 230.8 | 196.6 | 60.9 | 23.9 | 98.3 % |
| FluidR3_GM, effects on | 1 | 44.4 | 7.71 | 29.84 | 0 | 46.9 | 2577 | 233.0 | 200.6 | 68.5 | 24.2 | 98.3 % |
| FluidR3_GM, effects on, second recording | 1 | 39.5 | 7.35 | 21.48 | 0 | 39.4 | 2851 | 323.3 | 136.6 | 60.0 | 22.7 | 95.2 % |
| FluidR3_GM, effects on, second recording | 2 | 43.5 | 7.61 | 22.27 | 0 | 43.6 | 1551 | 285.6 | 197.3 | 68.5 | 24.7 | 98.1 % |
| generated 500 MB (not the oldest phone) | 1 | 12.0 | 2.26 | 1.01 | 0 | 191.1 | 2758 | 678.6 | 267.4 | 37.7 | 21.3 | 97.5 % |
| generated 500 MB (not the oldest phone) | 2 | 11.9 | 2.20 | 0.51 | 0 | 304.2 | 1769 | 676.2 | 267.4 | 37.4 | 21.1 | 97.5 % |

The battery runs (Power Profiler instrument, whole-phone power in battery
percent per hour, the app's CPU impact as Instruments' unitless score):

| config | run | system power %/hr | app CPU impact | CPU instructions | synth ms/s | first frame ms | peak MB |
|---|---|---|---|---|---|---|---|
| EAS | 1 | 6.9 | 0.30 | 37.76 billion | 10.1 | 2574 | 166.3 |
| EAS | 2 | 5.8 | 0.21 | 37.56 billion | 10.3 | 1489 | 231.6 |
| FluidR3_GM | 1 | 7.2 | 0.36 | 46.23 billion | 36.2 | 2760 | 325.2 |
| FluidR3_GM | 2 | 5.6 | 0.24 | 44.94 billion | 36.4 | 1501 | 263.8 |

Display brightness was 49–53 % in these four; GPU and display impact did
not differ between EAS and FluidSynth.

## How to read them

- **CPU (B1, B3).** FluidSynth costs 3.6 times what SONiVOX does per second
  of audio (36.7 against 10.2 ms), and it is still a twenty-seventh of one
  efficiency core. The spike's simulator figure was 18.7 ms on an M1 P core;
  the phone runs the work on E cores (97–98 %) at about twice that, not the
  three to four times the budgets allowed for. Reverb and chorus add 3 to 8
  ms. The whole process goes from about 20 % to about 24 % of one core.
- **Buffers (B2).** The slowest refill in any FluidR3_GM run was 7.71 ms of
  the 92.9 ms a buffer plays. The 21–31 ms figures are song-start prefills,
  where dynamic sample loading reads samples before the source plays; they
  cannot run the queue dry.
- **Memory (B4).** Peak footprint is noisy on this phone: SONiVOX alone
  peaked at 137–139 MB under Time Profiler and at 166 and 232 MB under the
  Power Profiler instrument, with the same workload. FluidR3_GM's eight
  peaks range from 231 to 325 MB. Paired by recording, its growth is +157
  and +94 MB, then +159 and +32 MB: over the 100 MB budget in two of four.
  The footprint at session end is steadier and smaller: about +26 to +93 MB
  over EAS. TimGM6mb's two runs agree with each other (+45 MB) and are over
  its 30 MB budget. The run-to-run variation has no consistent direction:
  FluidR3_GM's first run peaked higher than its second in both pairs (295.7
  then 230.8, 325.2 then 263.8 MB), while EAS under the Power Profiler
  instrument (166.3 then 231.6 MB) and the first effects-on recording
  (233.0 then 242.6 MB) went the other way. Its cause was not established.
- **What the miss costs here: nothing.** The app had 3 512 MB available at
  session start, and the largest FluidR3_GM peak is 9 % of it. The miss
  matters on a phone with less memory, which is what B6 is for.
- **Load (B5, warm).** The warm pass rests on the measured SoundFont load:
  22–47 ms for FluidR3_GM, against a 300 ms budget. The time to the first
  level frame is too uneven to carry it. Six of the eight first runs of a
  recording took about a second longer than the second run, whatever the
  music (EAS 2574 ms, FluidR3_GM 2760 ms under the Power Profiler
  instrument), but the Time Profiler first runs of EAS (1458 ms) and
  FluidR3_GM (1592 ms) did not. So the difference from EAS depends on
  which runs are paired: by recording and position it is +134 and +219 ms
  (Time Profiler), +186 and +12 ms (battery runs), all under 300 ms, while
  pairing a slow first run with a fast one would give a second either way.
  A 500 MB SoundFont loads in 191–304 ms.
- **Battery (B7).** Whole-phone power is the same within run-to-run spread
  (EAS 6.9 and 5.8, FluidR3_GM 7.2 and 5.6 %/hr): the first run of each pair
  is the higher one, more than the synth changes anything. The app executes
  21 % more CPU instructions with FluidSynth.

## Still open

- **B5, cold read.** Needs the phone rebooted and unlocked by a person, then
  `--reuse-soundfont` (the command is in #612). `FluidR3_GM.sf2` was left in
  the app's SoundFonts folder for it.
- **B6, oldest phone.** The run above is on a 12 GB phone and says only that
  a 500 MB SoundFont that loads every sample peaks near its own size plus
  180 MB (678 MB). The demo is one map, so "two level changes" was not
  exercised on any phone.
- **The owner's listen** (#612, "Needs the owner", item 2).

## One run was thrown away

The first effects-on recording's run 2 rendered 55.2 s of audio instead of
77, with exit code 0 and a complete trace. Why the session ended early was
not established. Its figures (27.9 ms/s) are not in the verdict; the
configuration was recorded again and both runs of the second recording ran
the full demo. Check `audio_ns` in a session report against the demo's
length before using a run.

## What the tooling needed on a real phone

Three things the simulator runs could not show, all fixed in
`Scripts/profile-session.sh` and pinned in `Scripts/test-profile-session.sh`:

- **A phone the team has never built for stops the build.** xcodebuild said
  `Device "…" isn't registered in your developer account`:
  `-allowProvisioningUpdates` does not register a device by itself. The
  development-signed device build now passes
  `-allowProvisioningDeviceRegistration` too. A registration lasts until the
  membership year renews, so the owner approves it first.
- **Xcode 27.1's `Power Profiler` template crashes xctrace.** It died with
  SIGTRAP in `NetworkConnectionStatsModeling` while saving, both times, and
  left a `.trace` folder that `xctrace export` rejects with "Document
  Missing Template Error". `--instrument 'Power Profiler'` records the power
  tables on the Blank template without the Network Connections instrument,
  and saves.
- **The script counted those crashed recordings as done**, because a
  `.trace` folder existed. A run xctrace died on (exit status above 128) is
  now refused.

`profile-summary.py` reads a Power Profiler trace as well as a Time Profiler
one, and prints the phone's memory size from the trace's table of contents,
which `devicectl` does not report.

Also worth knowing: `os_proc_available_memory()` was 3.5 GB on a phone with
12 GB of RAM, so B6's "50 % of available" is a much tighter test than "50 %
of RAM"; and the phone's own `woof.cfg` is left on the last run's music, so
save a copy before the first run and copy it back after the last.
