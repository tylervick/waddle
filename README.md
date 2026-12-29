# Waddle

[![CI](https://github.com/tylervick/waddle/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/tylervick/waddle/actions/workflows/ci.yml)

A free, open-source WAD player for iPhone and iPad: organize games with map
sets and add-ons, and touch controls built around
[Woof!](https://github.com/fabiangreffrath/woof) (Boom/MBF21 compatibility).
The app ships no game data. One tap on its shelf downloads
[Freedoom](https://freedoom.github.io/), two complete free games (24.1 MB);
import your own WADs — commercial IWADs you own, community megawads,
DeHackEd patches — for everything else.

<p>
  <img src="docs/app-store/screenshots/iphone-6.9/05-ingame.png"
       alt="In-game: Freedoom Phase 1 with the touch control overlay" width="49%">
  <img src="docs/app-store/screenshots/iphone-6.9/01-play-tab.png"
       alt="The shelf: Continue hero, then games" width="49%">
</p>

## What Waddle replaces, and the parity bar it answers to

Waddle is the direct successor to the per-game apps of the id/Tom Kidd
DOOM-iOS lineage — DOOM, DOOM II, Final DOOM (TNT + Plutonia in one app) and
SIGIL — replacing that "one app per WAD" model with a single app and a WAD
library ([founding
spec](docs/superpowers/specs/2026-07-11-doom-ios-design.md)). It is meant to
keep those apps' players, so their load-bearing behaviors are the **parity
baseline** this app's UX answers to:

- **Zero-setup launch** — something playable on first open, with no import step.
- **One-tap resume** — the primary button continues the saved game, rather
  than landing on the title screen with menus to walk.
- **Auto-use** — walking into a door or switch operates it; no separate USE tap.
- **A drag-configurable HUD** — on-screen controls repositionable, positions
  persisted.
- **A pan/zoom automap** — drag to pan, pinch to zoom, drop marks.
- **Wavetable MIDI music** — not OPL3 synthesis.

The baseline exists because it changes scope calls. Judged as "is this good
iOS software," touch-layout customization is a nice-to-have — the founding
spec deferred it as exactly that. Judged against the predecessors, it is a
headline feature, because their players already had it.

The 2026-08-13 parity audit measured Waddle against this baseline and filed
every gap it found. This table is that filing record, not a live checklist —
each issue carries its own current state:

| Parity gap | Issue |
| --- | --- |
| Backgrounding mid-game neither pauses nor saves | [#111](https://github.com/tylervick/waddle/issues/111) |
| Resuming a saved game takes the title screen plus four menu steps | [#112](https://github.com/tylervick/waddle/issues/112) |
| Automap can be toggled but never panned, zoomed, or marked | [#113](https://github.com/tylervick/waddle/issues/113) |
| Doors need an explicit USE tap — no auto-use | [#114](https://github.com/tylervick/waddle/issues/114) |
| Touch overlay layout is fixed, with no HUD editor | [#115](https://github.com/tylervick/waddle/issues/115) |
| MIDI music is OPL3-only, not wavetable | [#116](https://github.com/tylervick/waddle/issues/116) |
| Nothing in the repo verifies music or SFX | [#117](https://github.com/tylervick/waddle/issues/117) |
| Library shows raw filenames instead of each game's identity | [#118](https://github.com/tylervick/waddle/issues/118) |
| Documented dead-zone slider range contradicted the code | [#119](https://github.com/tylervick/waddle/issues/119) |

## Working in this repository

`CLAUDE.md` carries the rules that apply to every change. `docs/learnings/`
records the traps this project has already paid for — read
[its index](docs/learnings/INDEX.md) before debugging anything that feels like
it should already work.

GitHub issues are the backlog. A steward bot or an attended agent session
starts work on an issue, and the work lands as a pull request the owner merges.
An issue is open to any agent unless it is labelled `needs:owner`, in which
case it says which step needs the owner and what would unblock it;
[`docs/owner-side-issues.md`](docs/owner-side-issues.md) covers working those.
The unattended loop that worked the backlog in August 2026 is retired; its
scripts are kept in
[`docs/archive/unattended-loop/`](docs/archive/unattended-loop/README.md).


## Licensing

Waddle is free software under the **GNU GPL v3** (see [COPYING](COPYING)).
The Woof!/Boom/MBF lineage it descends from is GPL-2.0-**or-later**, and
that "or later" grant is what this exercises: linking
[SONiVOX EAS](https://github.com/pedrolcl/sonivox) (Apache-2.0) for
wavetable MIDI requires GPL-3.0, since Apache-2.0 is incompatible with
GPL-2.0 and compatible with GPL-3.0. Bundled and
linked components: [Freedoom](https://freedoom.github.io/) artwork (its
title screen on the Get Freedoom tile, and the glyphs the icon and wordmark
are drawn from; BSD-style), [SDL3](https://libsdl.org) (zlib),
[OpenAL Soft](https://openal-soft.org) (LGPL-2.0, conveyed under the GPL),
SONiVOX EAS (Apache-2.0),
[libsndfile](https://libsndfile.github.io/libsndfile/) (LGPL-2.1, conveyed
under the GPL) with libogg, libvorbis, libFLAC and libopus (all BSD-3-Clause),
[FluidSynth](https://www.fluidsynth.org) (LGPL-2.1, conveyed under the GPL)
with GCE-Math (Apache-2.0),
and [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) (MIT). Full
license texts ship in the app (About screen) and live in
[`App/Resources/Licenses/`](App/Resources/Licenses/), with attribution
notes in
[`App/Resources/Licenses/NOTICES.md`](App/Resources/Licenses/NOTICES.md).
Those projects carry third-party material of their own (miniz, PFFFT, Nuked
OPL3, Apple's ALAC codec, Woof!'s CC BY artwork and others), compiled into
the same binary or packed into `woof.pk3`; each notice is in
[`App/Resources/Licenses/BUNDLED-COMPONENTS.txt`](App/Resources/Licenses/BUNDLED-COMPONENTS.txt),
and [`Scripts/check-bundled-notices.sh`](Scripts/check-bundled-notices.sh)
fails CI, and stops `Scripts/archive.sh` before a release archive, when
anything shipped is not covered.
The engine's provenance and the iOS patch set carried on top of upstream
are documented in [`Engine/WOOF_UPSTREAM.md`](Engine/WOOF_UPSTREAM.md).

No game data is included, and no commercial game content is ever
downloaded: the one game the app offers to download is the freely licensed
Freedoom, from the Freedoom project's own release, when you tap Get. This
project is not affiliated with or
endorsed by id Software or Bethesda. The app collects no data on its own;
the one thing it can send its developer is an anonymous crash report you
choose to send (see [PRIVACY.md](PRIVACY.md)).

## Building

Requirements: Xcode 27.1 (the `XCODE_VERSION` that `.github/workflows/ci.yml`
pins; Xcode 26.2 no longer builds the app), and the CLI tools `cmake`,
`ninja`, and `xcodegen`. The pinned versions are in `mise.toml` — with
[mise](https://mise.jdx.dev) installed, `mise install` fetches them all;
otherwise `brew install cmake ninja xcodegen` works too (unpinned). `uv`,
which only the icon scripts and their suites use, is pinned separately in
`.config/mise.toml`, and `mise install` fetches it as well.

```sh
mise install         # pinned cmake / ninja / xcodegen
mise run bootstrap   # build deps + engine, fetch Freedoom, generate Xcode project
```

Or run the steps individually:

```sh
Scripts/build-deps.sh          # SDL3, OpenAL Soft, SONiVOX, libsndfile stack, FluidSynth (device + simulator)
Scripts/build-engine.sh        # Woof! static lib + WoofEngine.xcframework; stages woof.pk3
Scripts/fetch-freedoom.sh      # Freedoom WADs into App/Resources/GameData (tests and scripts only)
Scripts/generate-build-info.sh # seeds App/Sources/Generated/ (gitignored) so xcodegen's
                                # static file scan picks it up; regenerated every build after
cd App && xcodegen generate    # generate Waddle.xcodeproj
```

Then build/run the `Waddle` scheme in Xcode, or from the command line
(`mise run test` is a shortcut for this):

```sh
xcodebuild -project App/Waddle.xcodeproj -scheme Waddle \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

`Scripts/build-deps.sh` also applies any patches under `Scripts/patches/<dep>/`
on top of a dependency's pinned checkout: fixes taken from upstream commits
that no pinnable release contains yet, each file carrying its provenance
above the diff. A patch that no longer applies stops the build rather than
being dropped, so a pin bump has to re-base or delete it deliberately.

`test` (not `build`) also runs the engine boot/quit/relaunch smoke check on
the simulator — the fastest way to confirm a from-scratch build actually
works end to end, not just compiles.

TestFlight builds run from CI — dispatch the **TestFlight** workflow
(`gh workflow run testflight.yml --ref main`), or add
`-f validate_only=true` to build, sign and validate without consuming a
build number. The build number is derived automatically; there is nothing to
bump by hand. `Scripts/archive.sh` still produces a Release archive and .ipa
locally as a fallback and is unchanged, but it needs signing credentials for
the configured team and does not manage the build number. Full procedure:
[`docs/app-store/submission-checklist.md`](docs/app-store/submission-checklist.md).

Tester feedback comes back on its own: the **TestFlight Feedback** workflow
posts new screenshot and crash submissions once a day to a digest issue in
the private repository `tylervick/waddle-crash-reports`, once each. They are a
tester's words, so do not quote them in an issue or pull request here:
describe the bug instead.
`Scripts/fetch-testflight-feedback.sh --download DIR` pulls the screenshots
and crash logs for a submission listed there.

**App Store screenshots** are produced by `Scripts/capture-screenshots.sh`,
which builds the app, provisions the marketing WADs into a 6.9" iPhone and a
13" iPad simulator, and runs `App/UITests/ScreenshotCaptureTests` on each,
exporting its attachments into `docs/app-store/screenshots/<device>/`. That
test is a committed, compiled member of the UI suite, so a change that breaks
what it navigates breaks the build; it skips under an ordinary `mise run test`
and runs only when the script sets `WADDLE_SCREENSHOT_CAPTURE`. Re-captured
images move together with the slot names in
[`docs/app-store/metadata.md`](docs/app-store/metadata.md) §12.

### Deviations worth knowing about

- **The Woof! source is committed (vendored) — do not run
  `Scripts/vendor-woof.sh` as part of a normal build.** It re-downloads the
  pinned upstream tree and clobbers the committed iOS patch set; it exists
  only for maintainers updating the engine pin, following the procedure in
  `Engine/WOOF_UPSTREAM.md`.
- **Woof! is pinned to a `master` commit, not a release tag.**
  `Scripts/vendor-woof.sh` hardcodes `WOOF_COMMIT` to a specific commit on
  the SDL3-based tree (currently `1462fadc`, which reports itself as
  "Woof 16.0.0"). The `woof_15.3.0` tag is the older SDL2-era tree and does
  not build against this project's SDL3-only iOS dependencies. See
  `Engine/WOOF_UPSTREAM.md` for the exact commit, provenance, the full iOS
  patch set carried on top of it, and when every native pin gets looked at
  (weekly, by the cold-build workflow; see "When the pins get looked at").
- **`woof.pk3` is staged at the app bundle root**
  (`App/Resources/woof.pk3`), *not* under `GameData/` — Woof! locates it via
  `SDL_GetBasePath()`, which resolves to the bundle root on iOS, and there
  is no command-line override for that search. IWADs are passed to the
  engine via an explicit `-iwad` path into `Documents/WADs/`, so their
  location is unconstrained.
- **The app bundle carries no game data.** `Scripts/fetch-freedoom.sh`
  stages `freedoom1.wad` and `freedoom2.wad` under `App/Resources/GameData/`
  for the UI-test runner, a few unit tests and scripts; the app target does
  not reference that folder (`BundleInfoTests` checks the built app), and
  players get Freedoom from the shelf's Get Freedoom tile. No folder
  reference in `App/project.yml` may be named `Resources`: a literal
  `Resources` folder reference makes Xcode emit macOS-style codesign rules
  that break `simctl install` on an iOS target, which is why `Licenses` is
  referenced as its own subdirectory.
- Engine sessions are launched with `-save <dir>` (not `-savedir`), pointing
  at a per-game directory (`Documents/Saves/<game-id>/`) so each
  game keeps its own save games, even games that share an IWAD.

## Continuous integration

Two workflows cover the test path, both on GitHub-hosted `xcode-27` runners
with the Xcode and simulator versions pinned in each workflow's `env:` block:

| Workflow | Runs when | What it does |
| --- | --- | --- |
| [`ci.yml`](.github/workflows/ci.yml) | Every pull request, and every push to `main` | The build-script helper suites, and the unit tests on three simulators, as four parallel jobs |
| [`ui-tests.yml`](.github/workflows/ui-tests.yml) | Every push to `main`, nightly, pull requests that touch the app, and manual dispatch | The UI test suite, in shards on a full run |

**`ci.yml`** runs the build-script helper tests and
`Scripts/check-substrate.sh` in one job (they guard the values the build
caches key on, and the release path), and in three more, one per simulator
(iPhone, iPad, iPhone Duo), builds the `Waddle` scheme and tests it with
`-only-testing:WaddleTests`. The jobs start together; a merge to `main` ships
to TestFlight only after all four passed. When one job of a `main` run fails
or is cancelled for a reason that is not the commit's, re-running that job
re-runs the release behind it. That ships only from `main`'s newest run: once
a later run has shipped, an older run's release answers "nothing to ship"
(`Scripts/release-due.sh` refuses a commit behind the newest `build-*` tag),
so re-run the newest run instead. That filter is required, not a tuning choice: the
scheme's test action also includes `WaddleUITests`, which boot the real engine
and belong to the workflow below. So `mise run test` locally is *broader* than
CI — it runs the whole scheme, UI tests included.

**`ui-tests.yml`** runs the whole of `WaddleUITests` on the phone and the
iPad on every push to `main`, on the iPad nightly, and on the leg a manual
dispatch names (`gh workflow run ui-tests.yml --ref <branch> -f leg=iPad`). A
real engine session in the simulator is the slow, flake-prone half of the
suite, so a pull request that touches the app runs only a five-class shell
smoke subset on the phone, in one job, plus the UI test classes it changes
(and those its changes reach through a shared helper), with any of their tests
that skip on a phone run again on the iPad in the same job;
`Scripts/ui-test-selection.sh` says how changed files become classes. A full leg is split into shard jobs
that share one build: [`.github/ui-test-shards.txt`](.github/ui-test-shards.txt)
puts every test class in exactly one shard, and
`Scripts/check-ui-test-shards.sh` fails CI on a class in no shard or in two,
so a new test class has to be given a line there. A dispatch takes three
inputs:

- `leg` — `iPhone` (the default) or `iPad`.
- `device` — simulator device name for the iPhone leg. Default `iPhone 18 Pro`.
- `only_testing` — an optional `-only-testing` filter, e.g.
  `WaddleUITests/EngineSmokeTests`, run as one job. Leave it blank to run all
  of `WaddleUITests` in shards.

**`WaddleUITests/RealWADTests` never runs in CI**, under either workflow.
`ui-tests.yml` passes `-skip-testing:WaddleUITests/RealWADTests`
unconditionally, so even an explicit `only_testing` dispatch cannot pull it
back in: it needs the non-redistributable WADs in `~/Downloads/doom-test-wads/`,
which no runner has and this repository will never ship. See
[Real-WAD test matrix](#real-wad-test-matrix) for what those tests cover and
how to provision the WADs locally.

**Stale-engine guard.** `Scripts/check-engine-fresh.sh` refuses a
`WoofEngine.xcframework` that does not match the sources that should have
produced it. It compares content, not modification times — the older
`find -newer` behaviour fired on any fresh worktree checkout or restored cache
and demanded a ~25-minute rebuild that changed nothing, so treat any
description of it as an mtime check as out of date. `Scripts/archive.sh` calls
it on the release path; CI runs its tests
(`Scripts/test-check-engine-fresh.sh`) rather than the guard itself, because a
framework restored from cache carries its fingerprint stamp inside the same
cache entry and would pass trivially. It is a staleness guard, not an
integrity guard.

TestFlight builds run from a third workflow, `testflight.yml` — see
[Building](#building) above.

## WAD library

The shelf is the home screen: a Continue hero when your last game has a save
to resume, then one grid of every game, most recently played first. A gear
opens player settings, where Files (storage) and Hidden Games live. The
**Add** button on the shelf imports. Long-press a tile for its context menu:
Continue / New Game / Details, then Hide from Shelf (base games) or Delete.
Rename and Duplicate live on the game page (Details), not the menu.

Import WADs three ways: the **Add** button on the shelf, "Share → Waddle"
from another app, or drop files into the app's folder in the Files app
(adopted on next launch). IWADs, PWADs, `.deh`/`.bex` patches, and zips
containing any of those all work; zips are recursed into and duplicates are
deduped by content hash. Files that fail to import (bad header, unsupported
type, etc.) are never silently deleted — they're moved to `Documents/Import
Failed/`, visible and recoverable from the Files app. A WAD with maps
becomes a game on the shelf as soon as it is imported, paired to a base
game of its family (or, if none is installed yet, when one arrives); patches and map-less WADs import as add-ons you attach
from a game's page. Any game can be duplicated and given map sets and
add-ons on its page; each game keeps its own save games.
No game is bundled: a new install's shelf offers Freedoom Phase 1+2 as one
free download (the Get Freedoom tile, 24.1 MB), and once downloaded they are
ordinary base games, deletable in Files and offered again by the tile. A
Freedoom game whose file is not on the device (an update from a version
that bundled it) stays on the shelf marked "Needs download · 24.1 MB", and
starting it offers that download instead of a session.

## Controls

- **Touch:** left side of the screen is a floating movement stick. On-screen
  buttons: FIRE, USE, weapon prev/next, automap (MAP), and menu (≡). With
  Show Minimap on in Settings, the minimap in the picture's top-left corner
  takes MAP's place: tap it to open the full map, and tap the MAP button
  that stands there while the map is up to close it. Where there is room
  outside the picture (a Duo standing half open, any upright window) the
  map is drawn there instead, takes no touches, and MAP stays a button. In the
  engine's menus, tap an item to choose it and drag a slider to set it; a
  Y/N prompt shows Yes/No buttons; tap the title screen to open the menu.
  Walking
  at a door or a switch presses USE for you (auto-use, once per line, as the
  predecessor apps did); the USE button still works for anything else. While
  the automap is up, a one-finger drag pans it and a two-finger pinch zooms
  it (the map follows the finger; buttons keep working). The buttons can
  be moved: "Control Feel…" → "Edit Layout…" opens a full-screen editor
  where dragging a button puts it where your thumb wants it; positions
  persist across launches, scale with the device like the defaults, are
  clamped to the window on every install, and Reset restores the stock
  arrangement. Two
  touch control schemes are available from the gear on the shelf, which
  opens a Settings sheet ("Touch Controls: Classic / Modern", persisted
  across launches):
  - **Classic:** the stick's horizontal axis turns, vertical axis
    moves forward/back — no strafe, matching how classic WADs expect to be
    played. The right side of the screen has no drag gesture; it only hosts
    buttons.
  - **Modern** (default on a new install; an install updated from an
    earlier version that never chose stays on Classic): twin-stick strafe — the stick moves in all directions
    (forward/back + strafe), and dragging on the right side turns. The
    right side shows the same base/knob visuals as the movement stick while
    dragging.

  The overlay drives a virtual gamepad, so all bindings are remappable in
  Woof!'s own setup menu.
- **Control feel tuning:** the same Settings sheet has a "Control Feel…" button
  with three persisted sliders (values are read when a session's overlay
  installs, so mid-session changes apply to the next session):
  - **Turn Speed** (0.25–3.0, default 1.0): multiplies the classic scheme's
    stick turn and the modern scheme's drag-to-turn sensitivity.
  - **Stick Dead Zone** (0.0–0.4, default 0.0): *extra* fraction of the
    movement stick's radius to ignore before movement registers, on top of
    the 15% inner dead zone Woof! already applies to gamepad axes
    engine-side.
  - **Move Sensitivity** (0.5–1.5, default 1.0): scales forward/back and
    strafe output.

  With "Show Debug Info" on, the in-session HUD shows the effective values
  (`turn`/`dz`/`move`) — see `docs/manual-testing.md` for the on-device
  tuning procedure.
- **Controllers:** Xbox/PlayStation/Switch/MFi via GameController — the
  touch overlay hides automatically while one is connected.
- **Keyboard & mouse:** hardware keyboards hide the overlay; mouse look
  works on iPad (indirect input events are enabled).
- **Debug HUD:** the same Settings sheet has a "Show Debug Info" toggle
  (persisted) that adds a build-stamp footer on the shelf and a live
  commit/scheme/touch-event/trigger-value overlay during engine sessions —
  see `docs/manual-testing.md` for what each field means.

### Real-WAD test matrix

`App/UITests/RealWADTests.swift` verifies vanilla/Boom/MBF21 content against
real community WADs. Its negative counterpart,
`App/UITests/UnrecognizedIWADTests.swift`, needs no real WAD and runs in CI:
it hands the app a synthetic, unrecognized 12-byte IWAD through the
`WADDLE_TEST_LOOSE_FILE` launch seam — not a real wrong-IWAD-pairing WAD.
(Woof never auto-warps into a level without an explicit `-warp` flag, which
this app never passes, so a real mismatched IWAD/PWAD pairing just idles
harmlessly on the title screen instead of erroring; an unrecognized IWAD is
the reliable way to make the engine actually fail.) The real-WAD cases expect
the real WADs in
`~/Downloads/doom-test-wads/` (see the script header) provisioned via
`Scripts/provision-test-wads.sh` after installing the app on the simulator;
without them, only that test class fails.
