# Waddle 1.6: test plan

For the owner, on real devices with a TestFlight build, and for agents, for the parts marked as theirs. Written 2026-12-05 against `main` at `4feeec1`. **Run this plan on build 355, at `7edf14b`** (the merge of #621), the candidate after the pre-submission checks of 2026-12-05. **Do not submit build 354**: it lacks the System boot time declaration. Wherever a step says "the candidate build", it means 355. If anything that reaches the binary merges before submission, its build becomes the candidate: re-run the P0 tier on it.

What the release contains, and what each pull request risks, is in `release-notes.md` beside this file. This plan refers to pull requests by number; "not verified" items from the steward's review reports (its working files for each pull request, not in the repo) are what most cases below are built from.

**Time.** P0 about 75 minutes in one sitting (one iPhone, plus 15 minutes on the Duo). P1 about 2 hours across the three devices. P2 about 1.5 hours, whenever there is time.

---

## 1. Devices and setups

| Device | Why |
|---|---|
| **iPhone** (the owner's own, iOS 27) | Where most players are. The copy step and the one-time pass are judged here on a real library. Landscape on iOS 27 changed under SDL 3.4.20 (#489, a local patch dropped). Nothing in CI runs on hardware. |
| **iPad** (any, iOS 27) | The shelf with a page or Settings as a column beside it (#573, #577, #584, #524), drag and drop from Files in Split View (#545, #555), and a narrowed window. CI has an iPad simulator leg, not hardware. |
| **iPhone Duo**, closed, open (wide and tall), half open | The half-open launcher (#461), panels across folds and turns (#593, #539, #554, #598), the launch hang fix (#434), save slots and Options rows under buttons (#438, #449: worst on the closed Duo in landscape). CI never runs UI tests on a Duo; the hinge has only ever been driven through Device Hub. |

| Install state | Why | How to get it |
|---|---|---|
| **A. Fresh install** | New installs start on Modern (#537); the copy runs on an empty library; no one-time pass. | Delete Waddle, install the candidate build from TestFlight. |
| **B. Update from 1.5 with a real library** | The cases that matter most. The library must have: Freedoom with saves on both phases; your own DOOM.WAD and DOOM2.WAD; at least two map sets (one with saves); a hidden game; **SIGIL paired with Freedoom Phase 1 beside DOOM.WAD** (import SIGIL first, then DOOM.WAD, on 1.5: this is the state the one-time pass fixes); a game whose base you chose by hand on its page. | Back up (section 2), install build **295** from TestFlight › Waddle › Previous Builds (it is the 1.5 binary; it expires about 2027-02-17), build the library, then update to the candidate build. |
| **C. Update from an older TestFlight build** (the newest you have before 1.6, or a 1.4 build) | Old placeholder hashes (#507), Loadout-era games (#589's date rule), a scheme never chosen. | TestFlight › Previous Builds, then the candidate build. |
| **D. Low storage** | The copy needs file size + 100 MB free per file, else it waits silently for a later launch. | Fill the device to under ~150 MB free (a large video, or a big file into Files), then update. |
| **E. Offline** | Link download and Get Freedoom failure paths; the copy step needs no network. | Airplane mode. |

**Never install build 295 over a device that has run 1.6 with a library you care about.** 1.6 adds a field to the library database; an older build opening the newer store may fail at launch (`fatalError("SwiftData container failed")`). Not tried; assume it breaks.

---

## 2. Protect the library first

What Waddle keeps where (checked on a simulator container):

| Where | What | Visible in the Files app? |
|---|---|---|
| `Documents/WADs/` | imported WADs, and from 1.6 the two Freedoom copies | yes, On My iPhone › Waddle › WADs |
| `Documents/Saves/<game id>/` | saves, per game | yes |
| `Library/Application Support/default.store*` | the library: rows, games, pairings, hidden, names | **no** |
| `Library/Preferences/com.tylervick.waddle.plist` | settings, scheme, one-time flags | **no** |

So a copy made in the Files app saves the files and saves, not the library itself. Use both:

1. **Full device backup, encrypted, on a Mac.** Finder › the device › General › "Back up all of the data on your iPhone to this Mac", tick **Encrypt local backup**, Back Up Now. Note the time. This is the only way to get the library database back on a TestFlight build.
2. **Quick copy of the files.** Files › On My iPhone › Waddle: select all, Copy, paste into a new folder in iCloud Drive or On My iPhone (not inside Waddle). Also: About › Export Diagnostics, keep the file (it records the library's state at that moment).
3. **Screenshot the shelf and each game page you care about**, including Base game and Saves count. These are the "before" for the pass checks.

**Restoring.** If a case fails and the library is damaged: Finder › Restore Backup… with the backup from step 1. That restores the whole device to that moment. Without it, delete Waddle, reinstall, and copy the step-2 folder back into Waddle's folder in Files; the files and saves come back as imports, the pairings, names and hidden state do not.

**Better still:** run install state B first on a spare iPhone or iPad with a copy of the library (step 2 copied across), and on your own phone only once B has passed there.

For agents on a simulator: `xcrun simctl get_app_container <udid> com.tylervick.waddle data` and `cp -R` the whole container before, and back after with the app terminated.

---

## 3. Upgrade and data safety (do these first)

Every case here is P0 unless marked. "Auto" names the automated test that covers the same ground in CI; "never on a device" means no one has run it on hardware.

### U1. The update launches and the library is intact (#580 store field, #563, #537)

- **Device:** iPhone, state B. Then iPad or Duo, state C (P1).
- **Steps:** with the backup taken, update from 295 to the candidate build in TestFlight. Open Waddle. Wait 30 s on the shelf.
- **Look at:** the shelf against your "before" screenshots: every game, same names, same art, the Continue hero on the same game, the hidden game still hidden (Settings › Hidden Games). Open two game pages: Saves counts as before.
- **Pass:** launches with no crash; nothing missing, renamed or duplicated; no second Freedoom tile.
- **Auto:** `BasePairingStoreMigrationTests` (old model on disk), `BundledFreedoomCopyTests` (23 cases, existing installs never touched / with saves / hidden). **Never on a device.**

### U2. The copy step (#563)

- **Device:** iPhone, states A and B.
- **Steps:** after U1, open the Files app › On My iPhone › Waddle › WADs. Then iPhone Settings › General › iPhone Storage › Waddle. Then Waddle › Settings › Files.
- **Look at:** `freedoom1.wad` (28.8 MB) and `freedoom2.wad` (28.8 MB) are in WADs. Documents & Data has grown by about 58 MB over the "before". Waddle's own Files screen still shows both Freedoom files as **Bundled**, with no Delete and no Show in Files. Play Freedoom Phase 1 › Continue: your save loads.
- **Pass:** both files present, rows still "Bundled", saves load, nothing else changed. Second launch: no change, no third copy, no `.partial-*` files in WADs.
- **Auto:** `BundledFreedoomCopyTests`, `FilesScreenTests` ("Bundled"). **Never on a device**: copy time, real free-space reading.

### U3. Low storage (#563) (P1)

- **Device:** iPhone, state D.
- **Steps:** fill the device to under 150 MB free. Update from 295. Launch, play Freedoom briefly, quit. Check WADs in Files. Free space, then cold-launch Waddle again (swipe it away from the app switcher first).
- **Pass:** with no room, nothing is copied, nothing is shown, Freedoom still plays from the bundle. After freeing space and relaunching, both copies appear. No crash, no error.
- **Auto:** `BundledFreedoomCopyTests` (no room, room for one). **Never on a device.**

### U4. Copy interrupted (#563) (P2)

- **Steps:** state B, update, open Waddle and swipe it away within a second of the shelf appearing. Relaunch.
- **Pass:** at most one copy then two; no `.partial-` file left after the second launch; library as in U1.
- **Auto:** planted partial and finished copies in `BundledFreedoomCopyTests`; a SIGKILL mid-copy was run once on a simulator by #563's reviewer. **Never on a device.**

### U5. A copy deleted in the Files app (#563) (P1)

- **Steps:** after U2, delete `freedoom2.wad` in Files › Waddle › WADs while Waddle is in the background. Return to Waddle. Look at the shelf. Tap Freedoom Phase 2 (expect it may fail). Then swipe Waddle away and launch it again.
- **Look at:** whether the Get Freedoom tile appears (by the code it should; on my simulator run it did not), and what playing Phase 2 does.
- **Pass:** no crash; after the relaunch `freedoom2.wad` is back, Phase 2 plays and its saves are there. Record what the shelf showed before the relaunch; a confusing message there is a known issue, not a stop.
- **Auto:** `GetFreedoomTests.testOfferedWhenOneRowHasLostItsFile` (rule only). **Never on a device.**

### U6. The one-time pass (#589, with #580's rules and #588's shareware rule)

- **Device:** iPhone, state B (the library must have SIGIL on Freedoom Phase 1 beside DOOM.WAD, plus one map set on Freedoom **with** saves).
- **Steps:** before updating, note each map set's Base game on its page. Update. Open Waddle and watch the bottom of the screen for 20 s; do not tap.
- **Look at:** a banner like "X has saves, so it still uses Freedoom Phase 1. You can change its base on its page. · SIGIL now uses The Ultimate DOOM instead of Freedoom Phase 1. You can change it on its page." Then each map set's page › Base game. Then Settings › Files: DOOM.WAD lists SIGIL among the games using it.
- **Pass:** SIGIL now on your DOOM; the map set with saves still on Freedoom and named in the banner; the game whose base you chose by hand unchanged; nothing on Freedoom that you meant to keep there moved (see #589's list of eight edge cases in its PR). The banner stays long enough to read, and does not come back at the next launch. Start SIGIL › New Game: "Which Episode?" lists SIGIL first and starts E5M1.
- **Variants (P1):** send Waddle to the background while the banner is up and come back: the banner returns. Launch a game before the banner has gone: it returns after the session.
- **Auto:** `ExistingLibrarySwitchTests` (32), `ImportNoticesTests`, `PairingTests`. **Never on a device; never on a real library or real IWADs or SIGIL** (all reviews used stand-ins).

### U7. Importing an IWAD moves map sets (#580, #588) (P1)

- **Device:** iPhone, state A.
- **Steps:** import SIGIL (no DOOM.WAD yet): it pairs with Freedoom Phase 1. Give it no save. Import DOOM.WAD. Read the banner. Repeat with a second map set that has a save before DOOM.WAD arrives. Separately: import the shareware DOOM1.WAD, then a Doom 1 map set.
- **Pass:** "Added DOOM · SIGIL now uses The Ultimate DOOM instead of Freedoom Phase 1…"; the one with a save stays and is named; the map set imported beside the shareware episode pairs with Freedoom Phase 1 (or says "No base game found"), never with DOOM1.WAD.
- **Auto:** `ImportServiceTests`, `GameServiceTests`, `PairingTests`. **Never with real files.**

### U8. Saves after a base change (#601, #604, #606, #592)

- **Device:** iPhone (P0); iPad column and open Duo column (P1: #606 was never tried there).
- **Steps:**
  1. Duplicate Freedoom Phase 1 from its page. Play the copy from its own page's Play, get into E1M1, swipe home (it suspends and saves), come back, quit to the shelf.
  2. On the page you never left: Continue and a save row should be showing.
  3. Change Base game to Freedoom Phase 2. The warning reads "… has 1 save / After this change they may load with the wrong floors, ceilings and walls, or fail to load. Duplicate Instead …". Choose **Change Anyway**.
  4. Continue.
  5. With your own IWADs: repeat with a map set saved on DOOM.WAD, changed to Freedoom Phase 1 and back (this is the cross-IWAD case no one has run).
- **Pass:** step 2 shows the save without leaving the page; step 3 asks; step 4 loads with wrong-looking floors or walls at worst, **no crash, no engine error**; step 5 the same. Saving again then changing back must not crash either.
- **Auto:** `SaveSurfaceNumberTests` (7, forged numbers), `LegacySaveLoadTests`, `BackgroundSuspendTests.testAPageThatStartedASessionShowsItsSaveAndAsksBeforeABaseChange`, `LibraryServiceTests.testTheAskFirstDecisionReadsTheSavesOnDiskAtTheMomentOfTheChange`. **Never on a device, never with a real cross-IWAD save.**

### U9. Old saves still load (#601, #604)

- **Device:** iPhone, state B or C.
- **Steps:** Continue three games whose saves were made on 1.5 or earlier (one Freedoom, one IWAD, one map set). Load an older save from the in-game Load menu too.
- **Pass:** each loads where it was, looks right, plays.
- **Auto:** `LegacySaveLoadTests` (Waddle 1.3 format), `SaveSurfaceNumberTests`. Woof-15 binary saves: no test.

### U10. Controls and settings survive the update (#537, #401)

- **Device:** iPhone state B (scheme never changed, so Classic by default), and a device where you had picked Modern.
- **Steps:** after updating, Settings: the scheme; start a level and wait 5 s without touching.
- **Pass:** scheme unchanged on both; the Weapons hint appears (plus Move/Aim on Modern), any touch hides it, Settings › Show Control Hints off stops it. On a fresh install (state A) the scheme reads Modern.
- **Auto:** `TouchControlSchemeTests`, `ControlHintModelTests`, `ControlHintViewTests`. **Never on a device.**

---

## 4. By area

Columns: **ID · protects · device · steps · expected · automated?** Priority in the ID's suffix.

### Getting games in

| ID | Protects | Device | Steps | Expected | Automated? |
|---|---|---|---|---|---|
| G1-P0 | #515 | iPhone | Add › From a Link…, paste an https link to a small WAD (for example a map on a GitHub release). Download. | Progress, then the import banner; the game is on the shelf and plays. | `LinkImportTests` (stubbed network). Real GitHub download run once on a simulator. **Never on a device.** |
| G2-P1 | #515 | iPhone | From a Link… with: an `http://` link; a link to a web page; a `.pk3`; a link to a zip of several WADs; Cancel mid-download. | Refused with a reason for the first three; the zip imports each WAD; Cancel leaves nothing behind and the sheet usable. | `LinkImportTests`, `ZipExtractorTests` |
| G3-P1 | #515, state E | iPhone | Airplane mode, From a Link…, Download. | A failure message; no hang; the sheet can be closed. | stubbed only |
| G4-P1 | #545 | iPad | Split View with Files. Drag a `.wad`, then a `.zip`, then a `.txt` onto the shelf. | The shelf lights up; the first two import; the third is refused with a banner and stays in Files. | `WADDropTests` (unit). **Never on a device.** |
| G5-P1 | #555 | iPad | Split View with Safari. Drag one link to a WAD onto the shelf; then three links at once. | The link sheet opens already downloading; the three download one after another, "Downloading 1 of 3…", one notice at the end. | unit only. **Never on a device.** |
| G6-P2 | #521 | any | Import a zip with more than 64 WADs, or a zip bomb fixture. | Refused before extracting, banner says why. | `ZipExtractorTests` |
| G7-P2 | #506 | any | Rename a WAD to have no extension, import it from Files. | Imports as a WAD. | `ImportServiceTests` |
| G8-P2 | #545 | Mac (Designed for iPad) | Drag a WAD from Finder onto the shelf. | Imports. | **Never run.** |

### Library, pages and saves

| ID | Protects | Device | Steps | Expected | Automated? |
|---|---|---|---|---|---|
| L1-P0 | #578 | iPhone | Play SIGIL (on DOOM.WAD) › New Game. Then quit and start Freedoom Phase 1 › New Game. | SIGIL first in "Which Episode?", cursor on it, starts E5M1. The next game's menu is normal, no crash. | `MenuStateAcrossSessionsTests` (`ep=` order). **Never with real SIGIL.** |
| L2-P1 | #573, #577 | iPad | Open a game's page as the column. Long-press its tile › Hide from Shelf; repeat with Delete. | The column closes each time; no crash. Restore from Hidden Games. | `DeletedGamePanelTests`, `HiddenGamePanelTests` |
| L3-P1 | #577, #584 | iPad | Open a page, narrow the window (Stage Manager or Split View) so it becomes a sheet, swipe it away, widen. | It stays closed. | `SwipedPanelTests`, `KeptPanelTests` (iPad simulator) |
| L4-P1 | #536, #543, #548 | iPhone, Duo | Tap a tile in the second row: the action popover points at it. Long-press › Delete: confirmation points at it. Rotate with it up. | Arrow on the tile throughout; Cancel leaves the game. | `ShelfActionAnchorTests` |

### Shelf and panels on iPad and iPhone Duo

| ID | Protects | Device | Steps | Expected | Automated? |
|---|---|---|---|---|---|
| D1-P0 | #461 | Duo half open | Stand it half open on the shelf. Then open Settings, then a game's page, then Control Feel. Then open it flat and close it. | Shelf in the upper half scrolls; the lower half shows the last-played game's page with nothing open; Settings and pages open below the fold at full width; flat and closed lay out as on 1.5. | `HalfOpenLauncherTests` (seam on a simulator). **Never on hardware.** |
| D2-P0 | #434, #476, #554 | Duo open | Settings › Accessibility › Larger Text at the maximum. Open flat, held tall, launch Waddle. Then held wide. Then quit Waddle with Settings open and launch again held wide. | Draws every time (no white screen); the shelf is not cut at the sides; no empty band on the right. | `ShelfContainerWidthTests`, `HeroCaptionFitTests`. **Never on hardware.** |
| D3-P1 | #593, #598 | Duo open | Settings open as the column held wide; turn tall; turn wide. Then close Settings by tapping the dimmed shelf while tall, and turn wide. | Settings stays open across the turns. In the second half it may come back (known issue #598): record, not a stop. | `WindowWidthPanelTests` (model) |
| D4-P1 | #524, #539 | Duo, iPad | Game with a save, change its base so the warning is up, then bend the Duo (or narrow the iPad window). Answer the warning. | The warning is still (or again) up after the bend, and its answer applies. | `PlayTabTests.testAFoldKeepsTheSaveWarningUpAndItsAnswerStillApplies` |
| D5-P2 | #427, #428, #435, #451, #452, #470, #478, #546, #553 | iPhone, Duo closed | At the largest text size: the shelf (Continue hero, tiles), a game page, Files, Settings, Hidden Games, the layout editor, an import banner. | No word broken mid-word; Continue and New Game whole and on screen. | Several layout unit tests; `DuoLayoutSweepTests` is manual-only (skipped in CI). |

### Controls

| ID | Protects | Device | Steps | Expected | Automated? |
|---|---|---|---|---|---|
| C1-P0 | #438 | iPhone landscape | In a level, ≡ › Save Game. Tap slot 7 and slot 8 (under USE/FIRE). Repeat in Load Game. | Each tap chooses that slot; the list does not close. | `TouchMenuTests.testATouchOnASaveSlotUnderAButtonChoosesTheSlot` |
| C2-P1 | #449, #460 | Duo closed, landscape | ≡ › Options › General: touch a slider and a setting under a button. On a screen with a reset button: touch Reset, then touch anywhere else. | The touched row changes; reset waits for Yes or No. | `SetupScreenOverlapTests` |
| C3-P1 | #467 | iPhone | Options › Key Bindings: touch Run, then touch FIRE, then empty screen. Then play: FIRE and USE work. | Nothing rebound. | `SetupScreenOverlapTests.testNothingFromTheOverlayIsBoundWhileAKeyBindingRowWaits` |
| C4-P1 | #489 | iPhone and iPad, iOS 27 | Start a game in landscape, rotate to portrait and back; on the Duo, closed in landscape. | The picture fills the right area each time; no portrait-shaped picture in landscape. | none for the device; the patch it replaced was for this. |
| C5-P2 | #51 | iPhone | Play a level of Freedoom on Modern, then Classic. | Feel is acceptable. Not a stop. | — |

### About, feedback, diagnostics

| ID | Protects | Device | Steps | Expected | Automated? |
|---|---|---|---|---|---|
| A1-P1 | #492 | iPhone | About › Report a bug: confirm. About › Send feedback. | GitHub's issue form opens with version, iOS and model filled; submit nothing. A mail sheet opens with the diagnostics file attached. With no mail account: a sensible message. | `FeedbackRoutesTests`. **Never on a device.** |
| A2-P2 | #491 | iPhone | Play two sessions; About › View Usage Summary; Reset. | Counts rise; no game names; reset zeroes. | `UsageSummaryTests` |
| A3-P2 | #540, #538 | iPhone | Quit a game to the shelf. | No "Engine exited" pill. | Release only; checked by `strings` in #540. |

### Audio (nothing changed; a spot check because nothing in CI can hear)

| ID | Protects | Device | Steps | Expected | Automated? |
|---|---|---|---|---|---|
| S1-P1 | #489 | iPhone | Play Freedoom with sound on: music and effects. Take a Siri request mid-level and return. Flip the silent switch. | Music and effects play; they come back after Siri. Silent switch silences all (known, unchanged). | **None can hear.** |

---

## 5. What automation already proves

Do not repeat these by hand except where a case above says the device matters.

**Unit tests** (`WaddleTests`, 94 files): **1,247 tests, 0 failures** on `4feeec1` and again on the release commit `7edf14b` (CI run 47582421515), run on every push and pull request on three simulators: iPhone, iPad and iPhone Duo (`ci.yml`, jobs "Unit tests (iPhone/iPad/iPhone Duo)"). These cover the copy step, the pass, pairing, import, zip caps, link download (stubbed), drop handling, notices, the scheme settle, control hints, usage, feedback routes, layout arithmetic at every text size.

**UI tests** (`WaddleUITests`): on a push to `main`, a full iPhone leg and a full iPad leg, each in two shards sharing one build (`ui-tests.yml`, #600). On `4feeec1` (run 47534476029), all green, and with the same counts on the release commit `7edf14b` (run 47582421482):

| Leg | Executed | Skipped | Failures |
|---|---|---|---|
| iPhone 18 Pro, iOS 27.0 | 126 | 29 | 0 |
| iPad Pro 13-inch, iOS 27.0 | 126 | 22 | 0 |

What is skipped, everywhere: `DuoLayoutSweepTests` (14, run only from `Scripts/duo-layout-sweep.sh`), `ScreenshotCaptureTests` (4, capture only), `DemoLoopReplayTests.testDoom2AfterFreedoomDoesNotCrashOnReplay` and `FilesScreenTests.testSwipingATallImportedRowRevealsDelete` (need DOOM2.WAD and SCYTHE.WAD provisioned). On the iPhone also the eight iPad-only panel cases (`PlayTabTests.testAKeptPanel…`, `…Deleting/HidingAGameFromTheShelfClosesItsPageInTheColumn`, `…NarrowingTheWindow…`, `…SheetSwipedAway…`). On the iPad, the two that need a window that changes width class on turning. A pull request runs only an iPhone smoke subset, so a class first runs in full on `main` (#617). The iPad leg also runs nightly. Red UI runs on `main` this week (`26fb496`, `c86ed28`, `e3594cc`) were test-side and fixed by #605 and #616.

**The honest gaps:**

- **Nothing runs on a physical device**, ever. Copy time, real free space, real downloads, real drag and drop, touch feel, and iOS 27 landscape on hardware are all unmeasured.
- **Nothing can hear.** Sound is checked only by the engine logging that it registered music.
- **The iPhone Duo has no UI test leg.** Unit tests run on a Duo simulator; the half-open and fold UI tests use a test seam on an iPhone or iPad simulator; the real hinge has been driven only through Device Hub, by hand or by desktop control.
- **No real commercial IWADs or SIGIL** in any test or review of #580, #588, #589, #578, #601. Stand-ins only.
- **No real upgrade from 1.5's binary** on a device. The authors of #563 and #537 installed `main` then the branch over it on a simulator.

---

## 6. Agent-runnable checks before submission

All with `DEVELOPER_DIR=/Applications/Xcode-27.1.0.app/Contents/Developer`, on the agent's own uniquely named simulator, `uptime` checked first. None of these uploads anything. **Do not run `Scripts/archive.sh` for real, `Scripts/upload.sh`, the TestFlight workflow, or any workflow with `apply=true`.**

1. **Cold bootstrap.** In a fresh worktree of the release commit: `DEVELOPER_DIR=… mise run bootstrap`. Or dispatch the weekly cold build: `gh workflow run cold-build.yml --ref main`. Pass: exit 0. (Run 1 at `7edf14b`: 151 s, exit 0.)
2. **Release build, unsigned.** `xcodebuild -project App/Waddle.xcodeproj -scheme Waddle -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/rel CODE_SIGNING_ALLOWED=NO build`. Then on the product: `plutil -p Waddle.app/PrivacyInfo.xcprivacy` (expect four categories: UserDefaults CA92.1, FileTimestamp C617.1, DiskSpace E174.1, SystemBootTime 35F9.1; `Scripts/check-required-reason-apis.sh Waddle.app` prints five `ok` lines); `strings Waddle.app/Waddle | grep -c -E 'Engine exited|softKeyboardActive|stickEngaged|turnEngaged'` (expect 0); `ls Waddle.app/GameData` (both Freedoom WADs still present); `ls Waddle.app/Licenses/BUNDLED-COMPONENTS.txt` (#619). Run 1 at `7edf14b`: all as expected, `.app` 74 MB. Also run `Scripts/check-bundled-notices.sh --require-build` on a cold tree; the archive job does not run it.
3. **Archive dry run.** `ARCHIVE_PRINT_ONLY=1 Scripts/archive.sh` prints the archive and export command lines without running them; check the version and signing settings in them. The owner's signed preflight is `gh workflow run testflight.yml --ref main -f validate_only=true` (signs and validates against App Store Connect, consumes no build number): owner only.
4. **Engine freshness and repo guards.** `Scripts/check-engine-fresh.sh`, `Scripts/check-substrate.sh`, `Scripts/check-name-consistency.sh`, `Scripts/check-suites-registered.sh`, `Scripts/check-ui-test-shards.sh`, `Scripts/check-icons-fresh.sh`.
5. **Listing and screenshot checks in the repo.** `Scripts/test-update-store-listing.sh`, `Scripts/test-upload-screenshots.sh`, `Scripts/test-whats-to-test.sh`; `wc -m docs/app-store/listing/whats-new.txt` (under 4,000); `Scripts/whats-to-test.sh --print`. Then the dry runs, which read App Store Connect and change nothing: `gh workflow run app-store-listing.yml --ref main -f build=<N>` and `gh workflow run app-store-screenshots.yml --ref main` (and `-f device=duo`). Agent may run these only with the owner's go-ahead, since they use the store's API key.
6. **Full UI suite on the release commit**, if it is not already green there: `gh workflow run ui-tests.yml --ref main -f leg=iPhone` and `-f leg=iPad`. Compare any red class with the last green `main` run before blaming the release (`docs/learnings/ui-test-failures-need-a-main-baseline.md`).
7. **Unit suite:** CI runs it on every push; locally `DEVELOPER_DIR=… mise run test` is the whole scheme (`RealWADTests` failures without fixtures are expected).
8. **Upgrade rehearsal on a simulator** (the closest an agent gets to U1–U6): build `61c5b36` in its own worktree (its own `mise run bootstrap`, since the engine differs), install it on a fresh simulator, launch, seed a library (import a map set before a stand-in IWAD, give a game a save with `WADDLE_TEST_SEED_SAVE_FOR`, hide a game), terminate, copy the container, install the candidate over it, launch, and compare: rows by id, `Documents/WADs`, `Saves/`, the defaults keys `touchControlScheme` and the pass flag, and the notice on screen. Debug builds only for the seeds.
9. **Size against 1.5.** From App Store Connect (key in the environment):
   ```sh
   JWT=$(Scripts/asc-jwt.sh)
   API=https://api.appstoreconnect.apple.com
   for N in 295 355; do
     for BB in $(curl -s -g -H "Authorization: Bearer $JWT" "$API/v1/builds?filter[app]=6792905089&filter[version]=$N&include=buildBundles" \
                 | jq -r '.included[]? | select(.type=="buildBundles") | .id'); do
       curl -s -H "Authorization: Bearer $JWT" "$API/v1/buildBundles/$BB/buildBundleFileSizes?limit=200" \
         | jq -r --arg n "$N" '.data[].attributes | select(.deviceModel=="Universal") | "\($n) download=\(.downloadBytes) install=\(.installBytes)"'
     done
   done
   ```
   `GET /v1/builds/{id}/buildBundles` is refused with 403 ("The relationship 'buildBundles' has no allowed operations defined"); the bundles come only through `include=buildBundles` on the builds query. The Universal row's `osVersion` is the string "Universal", not an iOS version. Run 1 measured 295 at 35,272,992 B download / 72,617,984 B install and 355 at 36,156,695 B / 73,672,704 B: +0.88 MB to download, +1.05 MB installed. The real growth is the 57.6 MB copy in Documents after first launch, which this does not show.

---

## 7. Submission checklist (against `docs/app-store/submission-checklist.md`)

| Item | State on `main` | To do |
|---|---|---|
| Version | `MARKETING_VERSION` 1.6 (#413). **Version 1.6 does not exist in App Store Connect yet** (run 1), so the listing and screenshot dry runs stop before diffing | **owner:** create it with `app-store-listing.yml` (`apply` and `create`), then re-run the dry runs |
| Build number | derived from the newest `build-*` tag; the candidate is **355** (`7edf14b`, VALID) | select build 355 in the listing run (`-f build=355`); never 354 |
| What's New | the fuller variant, chosen by the owner, in `listing/whats-new.txt` (1,773 characters after the uploader's trailing-newline strip; run 1's count of 1,774 included the newline); 1.5's text in `metadata.md` §15 | none; the listing workflow writes it when dispatched with `apply` |
| Description, promotional text, keywords | unchanged; description says "Import WAD files you own from the Files app, iCloud Drive, or the share sheet" | optional: mention links and drops. Note: the share sheet line holds for files, not for links from Safari (#551) |
| Screenshots | iPhone and iPad sets from 2026-10-01; no screen they show changed in a way that misstates it. In-game shots were taken on Classic before control hints; a recapture now would show Modern with hints (#537's note) | none required. **iPhone Duo set** (#409, required from April 2027) has never been uploaded: optional for 1.6, and its `apply` run is still an experiment (checklist §3) |
| App Review notes | `listing/review-notes.txt` already describes the link download, drops and the Get Freedoom tile, and still says both Freedoom games are bundled (true) | none. The checklist's §5 summary now says the app makes a network request only for a download the player asks for |
| Privacy manifest | DiskSpace E174.1 (#563) and SystemBootTime 35F9.1 (#621, closing #564) declared; `Scripts/archive.sh` checks the manifest against the archived binary, and passed on build 355 | none |
| App Privacy (nutrition label) | "Data Not Collected", **confirmed by the owner on 2026-12-05** for 1.6: link downloads (#500, #515) and Report a bug / Send feedback collect nothing (checklist §4) | none; the questionnaire stays as published |
| Age rating | 13+ per §8 | no change: still no web view or browser, so "Unrestricted Web Access" stays No |
| Export compliance | `ITSAppUsesNonExemptEncryption = NO`; the link download is OS HTTPS | none |
| Content rights | `USES_THIRD_PARTY_CONTENT` | none |
| GPL posture | source on `main`; #619's notices in the bundle | the release commit (`7edf14b`) is on `main` |
| Signing | certificate and profile valid to 2027-05-02 | none |
| Mac / Vision Pro | on sale by default (#483) | owner's call, unchanged |
| TestFlight What to Test on build 355 | attached automatically; it reads "No tests pinned the old behaviour, so none were changed." as a tester bullet (a pull request body fragment) | **owner:** set 355's notes by hand before promoting it to external testers; App Store users never see them |

---

## 8. Exit criteria

**Go:** every P0 case passes on the build to be submitted; U1, U2, U6 and U8 pass on a real library on a device; at least half the P1 cases run with no stop-level failure; CI unit and both UI legs green on the release commit; the agent checks in section 6 pass; the checklist rows above done.

**Stop (do not submit):**
- any crash at launch after an update, or a library row, game, save or hidden state lost or duplicated (U1, U2, U4);
- the pass moving a game that has saves, or one whose base you chose (U6);
- a crash or engine error loading any save (U8, U9);
- a P0 case failing on a device where CI passed.

**Anything else** (a layout glitch, a confusing message, a P1 or P2 failure): file it with the `waddle-filing-an-issue` skill, note it under Known issues in `release-notes.md`, and decide whether it waits for 1.6.1.

**On a failure:**
1. Before touching anything, About › Export Diagnostics, and AirDrop the file to the Mac. For a crash, TestFlight's feedback lands in issue #299 within a day.
2. If the library was harmed, restore from the section 2 backup.
3. Check whether `main` before this release (build 295) did the same: many layout findings are older than 1.6.
4. A fix lands by pull request; the new TestFlight build is re-tested on the P0 tier and on the failed case.
