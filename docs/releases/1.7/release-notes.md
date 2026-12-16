# Waddle 1.7: release notes for the owner

Written 2026-12-16 from `main` at `5210576` (the merge of #638, SDL 3.4.22), the commit the owner froze 1.7 at. Nothing else that changes the app goes into 1.7.

The test plan is `test-plan.md` beside this file. The What's New is in `docs/app-store/listing/whats-new.txt`, approved by the owner as written on 2026-12-16; 1.6's text moved to `docs/app-store/metadata.md` §15.

## What this release is

**Basis.** 1.6 is build 355, tag `build-355`, at `7edf14b` (the merge of #621). It went live on the App Store on 2026-12-07 (#640's description).

**Range.** `7edf14b..5210576`: 47 merged pull requests on the first-parent line (#565 to #705) and no direct commits. Each was read from its description; the ones that reach the app were also checked against the diff where this document says so.

**Candidate build.** The TestFlight build made from `5210576` by #638's on-merge release. When this was written (2026-12-16 07:30 UTC) it did not exist yet: `main`'s CI run for `5210576` was queued, and the newest tag was `build-380` at `ddfd4e1` (#705). That makes the candidate most likely **build 381**; confirm with `git tag --points-at 5210576` once the release has run. **Do not submit build 380 or earlier**: they lack SDL 3.4.22 (#638). If anything that reaches the binary merges before submission, its build becomes the candidate and the P0 tier of the test plan runs again on it.

**Count by group** (each pull request counted once, under its main effect):

| Group | PRs | Count |
|---|---|---|
| Freedoom is no longer in the app | #565, #656, #668, #655, #660 | 5 |
| Music: FluidSynth and SoundFonts | #613, #620, #630, #634, #636 | 5 |
| Touch controls and layout | #648, #659, #625 | 3 |
| Engine and dependency fixes | #654, #638 | 2 |
| In the binary, nothing visible in a Release build | #640, #643, #651, #671, #695, #699 | 6 |
| CI, tests, docs, scripts and release tooling only (not in the binary) | listed at the end | 26 |
| **Total** | | **47** |

**Legend.** Unmarked entries were checked against the code at `5210576`. Entries marked **[desc]** rest on the pull request's description.

---

## What an updating player sees at the first launch

There is no SwiftData model change in this range (`git diff 7edf14b 5210576 -- App/Sources` has no `@Model` edit), so the library store opens as it did on 1.6.

**Coming from 1.6 (the usual case).** 1.6's copy step (#563) already put `freedoom1.wad` and `freedoom2.wad` in `Documents/WADs/` and pointed the rows at them. 1.7 finds them there: same games, same saves, no download, no Get Freedoom tile. The one visible change is in **Settings › Files**: both Freedoom files now read **Imported** instead of Bundled, and have Show in Files and Delete like any other file (with a confirmation if a save would go). Settings gains **Sound › Music**, set to SONiVOX, which is what they already heard.

**Skipped 1.6 (from 1.5 or older).** Their Freedoom rows have no file, because the bundle that held it is gone and the 1.6 copy never ran. The rows are kept, with their ids and saves. Both Freedoom tiles stay on the shelf, each badged **Needs download · 24.1 MB**, with the Get Freedoom tile beside them. Every way of starting one (tile, Continue, New Game, the page's Play) asks **"Get Freedoom?"**; Get downloads 24 MB from Freedoom's GitHub release, and the games come back under the same ids with their saves. Offline, they cannot play Freedoom until they are online. This is the owner's two-release plan of 2026-11-28; #565 measured it on a simulator with Debug builds of `61c5b36` (1.5) and `7edf14b` (1.6), never on a device or with Release builds.

**New install.** Welcome card over the Get Freedoom tile ("Free · 24.1 MB"). Nothing playable until Get or an import.

---

## Changes a player can see

### Freedoom is no longer in the app

| PR | Change | Risk |
|---|---|---|
| #565 | **The app bundle carries no Freedoom** (closes #505). A new install gets it from the Get Freedoom tile. Updaters through 1.6 keep their copy; updaters who skipped 1.6 see "Needs download" tiles and "Get Freedoom?" on every launch route (above). Freedoom rows read **Imported** in Settings › Files and can be deleted. A game missing any other file says "A file in this game is missing from the library." instead of reaching the engine. The two Freedoom files (57.6 MB uncompressed) are no longer in the app; the size change on the store is not measured yet (test plan, section 5). | **High.** Changes what every player has on first launch. The skipped-1.6 path depends on a real download, never run on a device. Check: test plan U1–U3, F1–F4. |
| #656 | While a link's download is running, trying to start a Freedoom game that needs the download says **"Freedoom Has to Wait"** (OK only) instead of a Get that silently did nothing (closes #567). | Low. Check: F5. |
| #668 | **A game's page shows the Get Freedoom download it started**: "Downloading Freedoom", the progress line and a ring that cancels; after a failure, Play with the reason under it ("You're offline") (closes #568). Before, the page showed nothing until the download landed. | Low. iPad and Duo columns run only in CI's iPad leg. Check: F4. |
| #655 | **The import notice no longer says "No base game found"** for a map set that was paired a moment later in the same import (a zip with both, several links, a drop of files and links) (closes #569). | Low. Check: F6. |
| #660 | **A return from the background is seen.** The app re-reads the library from disk when it comes back from the background; before, that check never ran because iOS passes through "inactive" on the way back (closes #622). So a Freedoom file deleted in the Files app while Waddle was in the background now shows its tile as "Needs download" on return, not at the next launch. | **Medium.** Runs on every return to the app. It only re-reads; nothing is moved or deleted. A file *added* to Waddle's folder in the background is still not imported until the next launch (#661, open). Check: G2, E3. |

### Music: FluidSynth and SoundFonts

Nothing a player hears changes unless they import a SoundFont and choose it. SONiVOX stays the default.

| PR | Change | Risk |
|---|---|---|
| #613 | **FluidSynth 2.6.3 is built into the engine**, last in the music device list and unused by default. The engine's own Music Options page gains FluidSynth Gain, Reverb and Chorus; a WAD with a `SNDFONT` lump adds a "FluidSynth: SNDFONT" entry. Three licence rows on the About screen (FluidSynth LGPL, gcem Apache-2.0 and its NOTICE). Release binary +505 KB. | **Medium.** A shipped library; the device order is what keeps SONiVOX the default (`Scripts/check-midi-module-order.sh` guards it). Check: M1. |
| #620 | **SoundFonts come from the app's own folder only**, and a chosen SoundFont that is missing or will not load falls back to SONiVOX by name (never to "the next device in the list"), with a notice after the session: "Alpha.sf2 couldn't be loaded, so music played with SONiVOX." No modal box. Dynamic sample loading is on. | Medium. Engine patch. Check: M4. |
| #630 | **Import `.sf2` and `.sf3` SoundFonts** by every route: Add, Open In, drag and drop, links, Files adoption, zips. Taken by their header (RIFF `sfbk`), not their name. Up to 512 MB each, 256 at most. Stored in `Library/Application Support/SoundFonts/`, **excluded from backups**, so a restore or a new phone loses them and music falls back to SONiVOX with the notice. Waddle registers as an alternate handler for SoundFonts in Open In. | Medium. New file type on every import route. No warning about the memory a large SoundFont uses (#652, below). Check: M2. |
| #634 | **Settings › Files lists SoundFonts** in their own group with sizes, footer "SoundFonts are not included in device backups." Swipe or menu deletes; the one playing the music is marked "Plays the music" and asks first. | Low. Check: M5. |
| #636 | **Settings › Sound › Music** picks the synth: SONiVOX (Default), OPL3 (Doom's original), OPL3 (DMXOPL patches), or any imported SoundFont. It writes the engine's `woof.cfg` and nothing else; it refuses while a game is running. Choosing OPL3 also marks the old OPL3-to-SONiVOX migration (#116) done, so the choice stands. | **Medium.** Rewrites a line of `woof.cfg` in place for every player who touches it. Check: M3. |

Device cost (#612, verdict in `docs/learnings/fluidsynth-device-cost.md`, measured on an iPhone19,4 on 2026-12-11): CPU, worst buffer and load time pass. **Memory misses its budget**: FluidR3_GM adds 32 to 159 MB over SONiVOX, TimGM6mb adds 45 MB against a 30 MB budget. The oldest-phone run (B6) and the owner's listening check are still open.

### Touch controls and layout

| PR | Change | Risk |
|---|---|---|
| #648 | **Resize each on-screen button** in the layout editor (Settings › Control Feel › Edit Layout…): FIRE, USE, both weapon buttons, MAP and MENU. Tap a button, then the size slider under Cancel / Reset / Done ("Fire size: 150%"). Sizes are kept with the positions, one layout for every orientation; Reset clears both. The sticks cannot be resized. | **Medium.** Adds a `sizes` table to the stored layout. 1.6 reads every position from it (the new key is separate), so a downgrade keeps positions and drops sizes. **[desc]** for the downgrade. Check: T1. |
| #659 | **The layout editor keeps unsaved changes through a turn** of an iPhone (closes #649). Before, turning the phone with the editor open reset every unsaved drag to the saved layout. iPad never did this. | Low. Check: T2. |
| #625 | **The game page's art stays one size while the page scrolls**, and the rows under it stop jumping (closes #624). Most visible on a closed iPhone Duo; iOS 27 shrinks the navigation bar as a page scrolls. The shelf gets the same one-line fix. | Low. Check: T3. |

### Engine and dependency fixes

| PR | Change | Risk |
|---|---|---|
| #654 | **Clearing an engine list entry removes the right one.** Woof's `array_delete` removed the wrong element for any index but the first; upstream's report was the wrong key bindings cleared. Backport of upstream `beceb3c6` (closes #597, a known issue in 1.6). | Low. Three lines, upstream's verbatim, with eight unit tests. Reproduced only at the function, never in the Key Bindings menu. Check: E1. |
| #638 | **SDL 3.4.20 → 3.4.22.** The one iOS change is in `SDL_mfijoystick.m`: a controller's Menu / Start button, which iOS reports as an instant pulse, now reads as held for at least 250 ms after each press (`PAUSE_BUTTON_PRESS_DURATION_MS`). Also newer controller support (8BitDo, Flydigi), which matters only through HIDAPI. | **Medium.** The menu key is what opens and closes Doom's menu; a press that is now held 250 ms could open and close it, or skip a menu screen, if the engine repeats it. Never tried with a controller. Check: E2. |

---

## In the binary, with no visible effect in a Release build

| PR | Change | Risk |
|---|---|---|
| #640 | `MARKETING_VERSION` 1.7. | None. |
| #643 | Music cost counters in the engine, always on and cheap (synth time, worst buffer, underruns); the profiling harness that reads them is `#if DEBUG \|\| WADDLE_PROFILE_HARNESS`, neither of which a Release archive sets. | None. |
| #651 | An accessibility identifier on the Settings list, for UI tests. | None. |
| #671 | Debug-only seam that ends a running engine session for UI tests. | None. |
| #695, #699 | **Debug-only feedback capture**: a store for feedback reports, and a banner offering one when a tester takes a screenshot (Settings › Feedback Capture, Debug only). Every file in `App/Sources/FeedbackCapture/` is wholly `#if DEBUG`. #698's guard, `Scripts/check-feedback-capture-debug-only.sh`, checks the tree on every pull request and the built Release app inside `Scripts/archive.sh`. **Checked for this release on 2026-12-16** on an unsigned Release build of `5210576` (`xcodebuild -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO`, Xcode 27.1): `check-feedback-capture-debug-only.sh Waddle.app` printed "none of it is in … Waddle.app (1 Mach-O file(s))" and exited 0, and `strings` finds no "Feedback Capture" in the binary. The same build has no `.wad` in it. | None if the guard holds. Privacy label stays "Data Not Collected" (checklist §4). |

---

## Every change that alters existing behaviour or touches existing data

| What a player has | What this release does to it | PR |
|---|---|---|
| Freedoom rows, updated through 1.6 | Unchanged; they now read "Imported" and can be deleted | #565 |
| Freedoom rows, skipped 1.6 | Kept with ids and saves, but without a file until the player taps Get (24 MB) | #565 |
| The app bundle | No Freedoom files (57.6 MB uncompressed) | #565 |
| `woof.cfg` | `midi_player_string` rewritten in place when the player picks music in Settings, or deletes the SoundFont that plays it (then `FluidSynth: SNDFONT`); OPL3 also writes `waddle_midi_migrated 1` | #636, #634 |
| `Library/Application Support/SoundFonts/` | New folder, made at launch, excluded from backup | #630 |
| The touch layout in UserDefaults | Gains a `sizes` table when a button is resized | #648 |
| Key Bindings in the engine | Clearing one now clears the one chosen. A binding already broken by the old bug stays broken | #654 |
| Every return from the background | Re-reads the library from disk | #660 |

---

## Known issues shipping in this release

Open issues that affect `5210576`, checked 2026-12-16. "Likelihood" is how likely a player is to meet it.

| Issue | What happens | Likelihood |
|---|---|---|
| #612, #652 | FluidSynth's memory cost misses its budget (above); a large SoundFont imports with no warning. The 500 MB SoundFont run on the oldest supported phone (B6) is not done. On an old phone a big SoundFont could get the app killed for memory. | Low: needs a player to import a large SoundFont and choose it. |
| #661 | A file put into Waddle's folder in the Files app while Waddle is in the background is not imported until the next launch. Same as 1.6. | Low. |
| #704 | A paletted PNG under 8 bits per pixel in a WAD is read past its buffer (upstream crash fix `28e36f51` not in the pin). Same as 1.6. | Low: needs such a WAD. |
| #603 | A save's state, thing type and colormap numbers are read back unchecked. Same as 1.6. | Low. |
| #598, #558, #627 | Panel bookkeeping on an open Duo or a resized iPad: a closed panel can come back, an old question can outlive its page, a column can keep its width. Cosmetic. Same as 1.6. | Low to medium for Duo owners. |
| #243 | After an audio interruption (call, Siri) SDL restarts audio without asking whether it should. Never measured on a device. | Unknown. |
| Unfiled, from 1.6 | The app sets no audio session category of its own, so the ring/silent switch silences all game audio. Same as 1.6. | Medium. |
| #483 | On a Mac ("Designed for iPad") the shelf clips in narrow windows; keyboard and mouse play unverified. | Low. |
| #566 | The 1.6 copy step's code (#563) is still in the app with nothing to copy. It does nothing on a 1.7 install. | None for players. |
| #51 | Touch dead zone and turn feel never tuned on a device. | Every touch player; not a defect as such. |

Fixed in this release and no longer shipping: #597 (`array_delete`, by #654); 1.6's unfiled finding that a Freedoom copy deleted in the Files app while Waddle runs was noticed only at the next launch (by #565 and #660).

---

## Not in the binary (26)

CI, tests, docs, scripts and release tooling. None reaches the app.

- **CI and UI-test tooling:** #618 (run the UI test classes a pull request changes), #629 (retry a UI test once on a simulator failure; `release-due.sh` stops counting UI-test helpers as binary changes), #642 (delete unused simulator runtimes), #683 (fewer macOS runners), #635, #645, #650, #657, #670, #675 (UI test fixes).
- **Dependencies of the tooling:** #637, #672 (mise-action), #639 (uv), #673 (mise tools).
- **Release and licence scripts:** #662 and #666 (`archive.sh` checks the bundled notices against the trees it archives, and stops at a failing xcodegen), #664 and #667 (the notices guard reads more licence wordings), #658 (What to Test takes a pull request's summary only from the top of its body), #698 (the feedback-capture guard, above).
- **Docs and learnings:** #631 (1.6 notes corrected for build 355), #653 (the FluidSynth device verdict and the profiling fixes a phone needed), #694, #696 (feedback-capture learnings).
- **App Store assets:** #697 (product page header and search-results image, and the script that draws them; not yet uploaded).
- **Scripts:** #705 (pull a phone's feedback reports to the Mac).
