# Waddle 1.6: release notes for the owner

Written 2026-12-05 from `main` at `4feeec1`, updated the same day for the owner's decisions, and corrected after the pre-submission checks (run 1, 2026-12-05) for the candidate, **build 355 at `7edf14b`**. The decisions:

- the App Store What's New is the fuller variant, now in `docs/app-store/listing/whats-new.txt` (the 1.5 text is in `docs/app-store/metadata.md` §15);
- #619 (third-party notices) goes into 1.6; it is merged and in build 355;
- the App Privacy label stays "Data Not Collected" with link downloads, confirmed by the owner (`docs/app-store/submission-checklist.md` §4);
- FluidSynth (#613, #620 and what is stacked on them) is held for the release after 1.6.

The test plan is `test-plan.md` beside this file. "Review reports" below are the steward's working files for each pull request; they are not in the repo.

## What this release is

**Basis.** 1.5 is build 295, built from `61c5b36` (the merge of #391, the weapon-select ring). Three independent records agree:

- the tag `build-295` points at `61c5b36`; the release workflow pushes each `build-N` tag at the commit it archived;
- the 1.6 version cut (`6572c539`, PR #413) says "1.5 (build 295) went live on the store on 2026-11-20";
- Apple's own data, read by the weekly insights digest (issue #497), lists "1.5 (build 295)" as the live 1.5 binary.

**Range.** `61c5b36..4feeec1`: 104 merged pull requests on the first-parent line (#393 to #616) and no direct commits. Every one was read from its description and linked issue; the ones that change the app were also checked against the diff. Builds 296 and 297 were 1.5 TestFlight builds that never went to the store, so their changes (#395, #397, both CI/process only) are in this range too. Nothing is doubtful about the lower bound.

**Merged since `4feeec1`.** Four more pull requests, so the release range is `61c5b36..7edf14b` (108 pull requests), and `main` is one commit past it, which changes no file that reaches the app:

| PR | Commit | What it is | In the binary? |
|---|---|---|---|
| #619 | `aedfbc7` | third-party notices: `Licenses/BUNDLED-COMPONENTS.txt` in the bundle, a row on the About screen, and a check (`Scripts/check-bundled-notices.sh`) | yes (build 354) |
| #623 | `234d345` | these documents, the 1.6 What's New and checklist corrections | no |
| #621 | `7edf14b` | the privacy manifest declares System boot time (35F9.1), closing #564; `Scripts/archive.sh` now checks the manifest against the archived binary | yes (**build 355**) |
| #618 | `6a5421b` | CI and UI-test tooling: a pull request runs the UI test classes it changes | no file that reaches the app; it still makes **build 356** (below) |

**Candidate build: build 355, at `7edf14b`** (the merge of #621). It is VALID in App Store Connect and green in CI, both UI legs and the simulator upgrade rehearsal. The commit after it, `6a5421b` (#618), changes no file that reaches the app, but it does make a TestFlight build: `Scripts/release-due.sh` counts `Scripts/ui-test-selection.sh` as a binary change, because it excludes only `Scripts/test-*.sh` and `Scripts/check-*.sh`. On `main`'s CI run 47596514961, "testflight / Anything to ship?" answered yes and "Archive and upload" was queued when this was written, so **build 356 is expected from `6a5421b`** (not yet uploaded or tagged at the time of writing), with an app unchanged from 355. **355 stays the candidate**, because the pre-submission checks ran on it. The gate is being corrected in #629, which names the UI-test helper scripts out of `release-due.sh`. **The test plan is to be run on build 355.** **Do not submit build 354** (`aedfbc7`, #619 before #621): it lacks the System boot time declaration. If anything that reaches the binary merges before submission, the build it makes becomes the candidate and the P0 tier is run again on it.

**Not in this release** (checked 2026-12-05 after build 355; re-check before submitting):

| PR | State | What it is |
|---|---|---|
| #565 | open, draft | removes Freedoom from the app bundle; this release only prepares for it |
| #561 | open, draft (parked) | Waddle in Safari's share sheet |
| #613, #620 | open, held | FluidSynth and SoundFonts; the owner holds them, and what is stacked on them, for the release after 1.6 |

**Count by group**, for the 104 pull requests in `61c5b36..4feeec1` (each counted once, under the group of its main effect; the four merged since are in the table above):

| Group | PRs |
|---|---|
| Getting games in (links, drops, archives, import plumbing, Get Freedoom tile): #506, #515, #521, #545, #555, #556, #582 | 7 |
| Library: pairing, base games, saves and their warnings: #573, #577, #578, #580, #588, #589, #592, #606 | 8 |
| The shelf and panels on iPad and iPhone Duo: #461, #524, #536, #539, #543, #548, #554, #557, #584, #593 | 10 |
| Text and layout at large text sizes: #427, #428, #434, #435, #451, #452, #459, #470, #476, #478, #546, #553 | 12 |
| Controls (touch): #401, #438, #449, #460, #467, #537 | 6 |
| About, feedback and diagnostics: #399, #405, #411, #491, #492, #538, #540 | 7 |
| Engine fixes and dependency updates: #398, #489, #529, #530, #601, #604 | 6 |
| No visible effect in a Release build: #413, #507, #508, #514, #523, #544, #563 | 7 |
| CI, tests, docs and process only (not in the binary) | 41 |
| **Total** | **104** |

Audio: nothing in this release changes what a player hears. SDL moved from 3.4.18 to 3.4.20 (#489), whose changes for iOS are orientation and keyboard focus. FluidSynth (#613, #620) is held for the release after 1.6.

**Legend.** Unmarked entries were checked against the code on `main` (and, where it says so, run). Entries marked **[desc]** rest on the pull request description and its review report, without my own reading of the code.

---

## What an updating player sees at the first launch, in order

This is the sequence on `main` (`App/Sources/WaddleApp.swift`), for a player coming from 1.5.

1. **Before the first frame, invisibly:**
   - The touch scheme is settled once (#537). A player who never picked a scheme was on Classic by default; that is now written down as Classic, so their controls do not change. A player who picked one keeps it. Only a new install starts on Modern.
   - The library is opened. The database gains one optional field per game (who chose its base, #580); SwiftData migrates that by itself. If the store could not be opened the app stops with `fatalError("SwiftData container failed")`, as it always has, so this is the one first-launch step where a failure would be a crash at launch for every updater. `BasePairingStoreMigrationTests` covers it with the old model on disk; no device has run it.
   - The seeder runs as before. On an old install whose Freedoom rows still carry a placeholder hash, it now writes the real hash (#507).
2. **The shelf draws as it did on 1.5.** Same tiles, same Continue hero, same welcome card.
3. **Straight after, two things run side by side:**
   - **The copy step (#563).** Each of the two Freedoom files is copied from the app into the player's library (`Documents/WADs/freedoom1.wad`, `freedoom2.wad`, 57.6 MB together), off the main thread, checked against its hash, and the row is pointed at the copy. Ids, saves, hidden state and names stay. Nothing is shown. On the simulator it took about 0.1 s; on a device it is unmeasured. Checked for this document on a fresh Release install (iOS 27.0 simulator): both files were in `Documents/WADs/` within 12 s of launch, at 28,795,076 and 28,787,748 bytes, and the shelf looked as on 1.5. It needs the file's size plus 100 MB free for each file; with less, it does nothing and tries again at the next launch.
   - **The one-time pass (#589)**, only on a library that has a map set on the app's Freedoom while the player's own IWAD of that family is also there (SIGIL on Freedoom Phase 1 beside DOOM.WAD). Each such game that the app paired, that has no saves and is not being played, moves to the player's IWAD. Games with saves stay and are named. This runs once per install, in chunks of 32 games.
4. **A notice, if the pass did anything.** A banner such as: "halfsaved has saves, so it still uses Freedoom Phase 1. You can change its base on its page. · sigil now uses mydoom instead of Freedoom Phase 1. You can change it on its page." It names three games per sentence and counts the rest. It stays up for 6 s or about 17 characters a second (up to 20 s), and is not counted as seen until it has been up that long or tapped; if the app leaves the foreground or a game starts, it comes back later. Any notice of files adopted from the Files app waits behind it.
5. **Nothing else.** No prompt, no welcome back. What has changed and the player may notice later:
   - **Storage.** Waddle's Documents & Data grows by about 57.6 MB, and so do iCloud and computer backups. The app bundle still carries Freedoom too, until #565's release.
   - **The Files app** now lists `freedoom1.wad` and `freedoom2.wad` under On My iPhone › Waddle › WADs. A player whose only games were Freedoom sees a `WADs` folder for the first time. In the app's own Files screen they still read "Bundled" and cannot be deleted.
   - **In a level**, after 4 s without a touch, a translucent "Weapons" hint (and "Move"/"Aim" on Modern) shows where the controls are (#401). It is on for everyone, existing players included; Settings › Show Control Hints turns it off.
   - **After quitting a game**, the "Engine exited: 0" pill that 1.5 showed at the bottom of the shelf is gone (#540).
   - **In SIGIL**, "Which Episode?" lists SIGIL first (#578).

---

## Changes a player can see

### Getting games in

| PR | Change | Risk |
|---|---|---|
| #515 | **Add is a menu:** From Files… (the old picker) and From a Link…. The link sheet takes an `https` link to a `.wad`, `.deh`, `.bex` or `.zip`, downloads it with progress and Cancel, then imports it like a picked file. `http` (also as a redirect target), web pages, bodies over 512 MB and `.pk3` are refused. This is the app's first network code: one ephemeral session per download, no cookies or cache, fixed headers. Add Your Games and the add-hint tile still open the picker directly. | **Medium.** First networking; real servers (redirects, missing `Content-Length`, slow links, captive portals) were exercised only against GitHub and stubs. |
| #545 | **Drop files on the shelf.** A `.wad`, `.deh`, `.bex` or `.zip` dropped on the shelf (Files in iPad Split View; Finder on a Mac) is imported. Before, a drop did nothing. A rejected file is reported and left where it was. **[desc]** | Low. iPad drag sources only; never run on a Mac in this range. |
| #555 | **Drop a web link on the shelf.** Starts the same download as From a Link…; several links download one after another, with one notice for the whole drop. **[desc]** | Low. |
| #521 | **Zip limits.** An archive is refused before anything is extracted if its game files add up to more than 1 GiB, it holds more than 64 game files, or more than 10,000 entries. Extraction now counts the bytes actually written. A zip laid out like a pk3 with no name to go by is refused. | **Behaviour change:** a very large or very full zip that 1.5 imported is now refused, with a banner saying why. |
| #506 | **One import path.** Picker, Open In, adoption (and later link and drop) go through one entry point. A file whose name has no or a wrong extension is now recognised by its first bytes (`IWAD`/`PWAD`, zip). **[desc]** | **Behaviour change:** a WAD without `.wad` that 1.5 refused now imports. Low risk. |
| #582 | ZIPFoundation 0.9.21: fixes crashes and endless loops on malformed archives, among others. | Low. |
| #556 | **Get Freedoom tile.** Shown only when the library has no Freedoom 0.13.0 file present, or a Freedoom row has lost its file. Get downloads the release zip from GitHub (24.1 MB shown before the tap), checks the SHA-256, and restores the games under their old ids with their saves. **In this release a player normally never sees it**: the bundle always supplies Freedoom. Deleting a copied `freedoom*.wad` in the Files app while Waddle runs should bring it up by the code, but did not on my simulator run (see Known issues); the next launch copies the file back. | Low while dormant. |

### The library: pairing, base games, saves and their warnings

| PR | Change | Risk |
|---|---|---|
| #580 | **A map set moves off the app's Freedoom when the player imports their own IWAD**, and the import banner says so: "Added DOOM · SIGIL now uses The Ultimate DOOM instead of Freedoom Phase 1. You can change it on its page." A game moves only if the app chose its base, it has no saves, it is not being played, and the new base is not the shareware episode. Games now record whether the app or the player chose their base. Notices stay up longer for long text. Also: a tile's art now follows a base change at once. | **High: rewrites library rows.** Changes `baseID` of existing games. Guarded by many unit tests; no real commercial IWAD or device. |
| #589 | **One-time pass after updating** over an existing library (see the first-launch sequence above). Same rules as #580, plus: never a game that was a pre-1.2 Loadout, never onto a Freedoom the player imported. The result is a held notice. The PR lists eight cases where the date reading gets it wrong (a hand-chosen base that moves, an app-chosen one that stays); none moves a game with saves. | **High: rewrites library rows of every updating player who has the triggering state.** |
| #588 | **A map set is never paired with the shareware DOOM1.WAD** at import (the engine refuses to load any other file with it). It pairs with Freedoom Phase 1 instead, or is left unpaired with "No base game found…". The engine's own name-then-content rule is used. | Low. Only changes first pairing of new imports. |
| #592 | **The save warning says what a base or file change does.** "SIGIL has 2 saves / After this change they may load with the wrong floors, ceilings and walls, or fail to load. Duplicate Instead makes the change on a copy and leaves this game and its saves alone." Buttons unchanged. | Low (text only). |
| #606 | **A game's page shows the save its own session wrote** when the session ends (Continue and New Game appear, the save list fills), and a base or file change asks first whenever the game has a save on disk. Before, a page that started a session still showed Play afterwards and changed the base with no question. | Medium. Fixes a path to the save damage #601 guards against. Not tried in the iPad or open-Duo column. |
| #601, #604 | **Loading a save after a base change no longer crashes or errors** (see Fixes). | |
| #573, #577 | **A game's page closes when the game is deleted or hidden from its shelf tile** (iPad, open Duo), and a page swiped away no longer comes back for a game hidden or deleted since, which could crash the app. | Low. |
| #578 | **"Which Episode?" in a map set game lists the map set's own episodes first** (SIGIL, SIGIL II), with the cursor on the first row. An engine change (`WOOF_IOS`). | Medium: engine menu tables; the next session after a reordered one used to crash during development and is fixed. Never run with real SIGIL files. |

### The shelf and panels on iPad and iPhone Duo

| PR | Change | Risk |
|---|---|---|
| #461 | **iPhone Duo half open:** the shelf scrolls in the upper half; a game's page, Settings and what Settings opens are in the lower half, full width. With nothing open the lower half is the last-played game's page, and the shelf above drops its Continue hero. | Medium. Large layout change; driven through Device Hub's hinge, never on hardware. |
| #593 | An open panel stays open when an open Duo is turned from wide to tall. | Low. Makes #598 more likely (Known issues). |
| #584 | A game's page or Settings that the player swipes away (as a sheet) stays closed when the window widens. | Low. |
| #554 | An open Duo held wide no longer launches squeezed into the left 587 pt after a launch that ended with a panel open. **[desc]** | Low. |
| #524, #539 | The save warning stays up, and its answer still applies, across a fold and a narrowed iPad window. | Low. |
| #536, #543, #548 | A tile's Continue / New Game / Details popover, and its Delete confirmation, point at the tile (or the hero) they belong to, and stay on it through a turn or a change of pose. Before, they came up at the top of the screen whichever tile was tapped. | Low. Reported by the owner from TestFlight build 323. |
| #557 | Tests only, plus a DEBUG seam; listed here because it pins #539's fix for Control Feel bent mid-sheet. No Release effect. | None. |

### Text and layout at large text sizes

All at the accessibility text sizes unless said otherwise; the default size looks as before. **[desc]** for the measurements; the code paths were not re-measured by me.

| PR | Change |
|---|---|
| #434 | **A launch hang is gone:** an open Duo turned tall or half open, at the largest text size, could launch to a white screen at full CPU and never draw. Continue and New Game are whole. |
| #476 | The shelf's content no longer comes up cut at the sides on an open Duo (16 of 20 launches were cut on `main` before the fix). Default text size too. |
| #459 | The game page's hero row is measured by what it is offered, closing the same kind of layout loop on the game page. |
| #427 | The layout editor's Cancel, Reset and Done stay whole. |
| #428 | The import banner's text stays inside its background when it wraps. |
| #435, #452 | Words stay whole in Files, Settings, the game page, Hidden Games rows and one-word game titles. |
| #451 | A shelf tile's title takes two lines rather than cutting the name; a tile is never taller than the window. |
| #470 | The game page's Continue and New Game no longer break mid-word (also at the default size on a closed Duo held sideways). |
| #478, #546, #553 | The Continue hero gives way in order (last-played line, then title lines) so Continue and New Game stay on screen. |

### Controls

| PR | Change | Risk |
|---|---|---|
| #401 | **Control hints.** After 4 s without a touch in a level, a translucent "Weapons" shape over the spot that opens the weapon selector, plus "Move" and "Aim" in Modern. Any touch hides them. Settings › Show Control Hints (Controls section), **on by default for everyone**. | **Behaviour change for existing players.** Low risk. |
| #537 | **New installs start on Modern.** Existing installs keep their scheme, including those on Classic by default. | **Behaviour change** (new installs only). The existing-install test reads library rows and a migration flag; every 1.5 install has both. |
| #438 | A touch on a save or load slot under an on-screen button chooses the slot (before: USE closed the list, other buttons did nothing). Engine change. | Low. |
| #449 | A touch on an Options row, slider or tab under an on-screen button works that row. Engine change. | Low. |
| #460 | The Options screens' "reset to defaults?" is answered only by Yes/No (or USE/≡); before, the next touch anywhere said yes and reset the screen. Engine change. | Low. |
| #467 | On Key Bindings, touching the screen, FIRE, USE or a weapon button while a row waits no longer rebinds anything. On 1.5 it could leave FIRE or USE doing another action until the bindings were reset. Engine change. | Low. A player whose bindings were already broken this way on 1.5 keeps them broken; this fix does not repair them. |

### About, feedback and diagnostics

| PR | Change | Risk |
|---|---|---|
| #492 | **About › Feedback: Report a bug and Send feedback.** Report a bug opens a GitHub issue form after a confirmation; the app version, iOS version and device model reach GitHub when the page loads, and become public only if submitted. Send feedback opens a mail sheet with the diagnostics file attached, which the user can remove. `PRIVACY.md` was updated. | Low. Privacy label: see the submission checklist in the test plan. |
| #491 | **Usage counts kept on the device** (launches, sessions, play minutes, scheme, orientation, three game buckets with no names), in the diagnostics export, shown under About › View Usage Summary, with a reset. Excluded from backup. | Low. |
| #540 | The "Engine exited: <code>" pill after a session is gone from Release builds. | None. |
| #538 | An unlabelled 2 pt accessibility element that VoiceOver could meet while the soft keyboard was up is gone from Release builds. | None. |
| #399, #405, #411 | The session log tee no longer freezes the app when whatever reads its console output stops reading, and bounds what it holds after a session ends. Players would only meet this with a debugger or log reader attached. | Low. |

### Fixes to crashes and hangs

| PR | Fix | Risk |
|---|---|---|
| #601 | A save names its floors, ceilings and walls by number. After a base change those numbers could point past the new game's tables and crash the renderer (`EXC_BAD_ACCESS` in `R_GetColumn`) or end in an engine error. Each number is now checked on load; an invalid one falls back to the level's own surface. Covers today's saves, Waddle 1.0–1.3 saves and Woof's older binary saves. Engine change. | Medium. Engine loader code; the Woof-15 binary path has no test. |
| #604 | The same for a flat number that lands on a zero-length marker lump (crash in `R_DrawSpan`), and the "missing flat" value now survives a save and load exactly as before #601. Debug-only probe added. | Medium. |
| #530 | An imported PWAD with a disk icon (`STDISK`) bigger than 16×16 overflowed a heap buffer at every video start. Upstream fix backported. | Low. |
| #529 | yyjson 0.13.0 over Woof's 0.12.0: an uninitialised read and an integer truncation when parsing numbers in a WAD's JSON lumps. | Low. |
| #434 | Launch hang (white screen) on an open Duo at the largest text size, above. | |
| #577 | A crash when a kept page came back for a deleted game, above. | |
| #398 | Each engine session starts in "no game state" instead of reading as "in a level" before one exists. Readers of that state (weapon grid gate, soft-keyboard context) see the right answer during start-up. Engine change. | Low; changes the engine's start-up state from upstream's. |

---

## Changes with no visible effect

| PR | Change | Risk |
|---|---|---|
| #563 | **The copy step**, described above. Also: imports pick the row whose file is missing when two rows share a hash; the Get Freedoom tile is offered when one Freedoom row has lost its file; a new required-reason entry in the privacy manifest (`DiskSpace`, `E174.1`). Players see nothing in the app; storage and the Files app change. | **High: touches every install's library rows and files.** Copy is atomic (hidden partial file, hash check, no-replace rename), retried, and refuses names another row holds. Never run on a device, a real full disk or a real kill mid-copy. |
| #589 | **The one-time pass**, above. Visible only through its notice. | High (above). |
| #507 | Groundwork for a build without bundled Freedoom: the seeder no longer crashes when the bundle lacks it, a released row keeps its id and saves, a legacy placeholder hash is replaced with the real one, and pairing prefers a base whose file is present. **[desc]** | Low while the bundle is there; the hash rewrite touches old installs' rows. |
| #508, #514 | Test-only seams (`WADDLE_TEST_FREEDOOM_DIR`, `#if DEBUG`), and the UI tests' own Freedoom copies. No Release effect. | None. |
| #523 | Moves debug touch markers behind `#if DEBUG`; UI test geometry. No Release effect. | None. |
| #489 | SDL 3.4.18 → 3.4.20. The local iOS 27 orientation patch is dropped because 3.4.20 carries the fix. | Medium: a landscape window on iOS 27 sized as portrait was the bug that patch fixed; check landscape on an iOS 27 device. |
| #413 | `MARKETING_VERSION` 1.6. | None. |
| #544 | Build scripts retry transient download failures. | None. |
| #619 | Third-party notices for code vendored inside SDL, OpenAL Soft, libsndfile and Woof (closes #614): `Licenses/BUNDLED-COMPONENTS.txt` (29 sections) and one About row, "Bundled third-party code and assets" (below). | Low. |
| #621 | The privacy manifest declares `NSPrivacyAccessedAPICategorySystemBootTime` (35F9.1) for `systemUptime` and SDL's `mach_absolute_time` (closes #564). `Scripts/archive.sh` refuses an archive whose manifest and binary disagree; on build 355 it printed five `ok` lines. | Low. |

The other 41 pull requests change only CI, tests, docs, the steward's process or App Store tooling, and do not reach the binary: #393 (1.5 What's New), #395, #397, #400, #402, #403, #404, #406, #407, #408, #412, #414, #417, #418, #419, #420, #421 (Duo layout sweep), #432, #433, #448, #455, #456, #471, #473, #474, #477, #490, #495, #498 (weekly Apple insights digest), #510, #512, #518, #542, #549, #560, #572, #583, #591, #600, #605, #616. #412, #417 and #418 produced the iPhone Duo screenshot sets, which matter for submission.

---

## Every change that alters existing behaviour or touches existing data

| What a player has | What this release does to it | PR |
|---|---|---|
| Freedoom library rows | Rewritten in place to point at a copy in `Documents/WADs/`; ids, saves, hidden state and names kept. Legacy placeholder hashes replaced. | #563, #507 |
| Files on the device | Two new files, 57.6 MB, visible in the Files app; backups grow by as much | #563 |
| Map sets on the app's Freedoom | May be moved to the player's own IWAD, once at update and at each later IWAD import; never a game with saves | #589, #580 |
| Every game row | Gains a "who chose the base" field (empty for old rows; filled as games are paired or changed) | #580 |
| Game pages | Ask before a base or file change whenever a save exists on disk; reworded warning | #606, #592 |
| Settings | Touch scheme written down (Classic if never chosen); Show Control Hints added, on | #537, #401 |
| UserDefaults | New keys for the copy record, the pass's done flag and its unannounced notice | #563, #589 |
| Saves | Load with invalid surface numbers replaced by the level's own; no save file is rewritten unless the player saves again | #601, #604 |
| Key bindings | Not repaired if already broken on 1.5 | #467 |
| Imports | Large or crowded zips refused; extensionless WADs accepted; shareware never chosen as a map set's base | #521, #506, #588 |
| Engine menus | SIGIL episode order; touch on rows under buttons; reset confirmation | #578, #438, #449, #460 |

---

## Known issues shipping in this release

Open bug issues (and two unfiled findings) that affect the candidate, build 355 (checked on build 353 and corrected for 354 and 355). "Likelihood" is how likely a player is to meet it.

| Issue | What happens | Likelihood |
|---|---|---|
| Observation (pre-submission rehearsal) | The one-time pass's notice names a hidden game it moved ("SIGIL, HIDDEN now use DOOM…"). The game stays hidden. Consistent with the pass's rules; a player may be puzzled to read a name they hid. | Low: needs a hidden map set on the app's Freedoom beside the player's IWAD. |
| #603 | A save's state, thing type and colormap numbers are still read back unchecked, as its surfaces were before #601. A save made with a DeHackEd patch that adds states, loaded after removing that patch (or after a base change), can crash. Source reading only. | Low: needs a save, then removing a patch or changing the base and choosing Change Anyway past the warning. |
| #597 | Woof's `array_delete` removes the wrong element for any index but the first (upstream fix `beceb3c6` not in the pin). Upstream's symptom: the wrong key bindings cleared. In 1.5 as well. | Low: clearing a key binding in the engine's Key Bindings menu. |
| #598 | On an open Duo held tall, a panel closed by a tap on the dimmed shelf comes back at the next turn to wide; a close soon after a size change can be undone. #593 makes the first more likely. | Low to medium for Duo owners; cosmetic. |
| #558 | An old resting page's waiting question outlives a change of resting game (half-open Duo) and can make a fold take down the wrong alert. Traced in code, not seen on screen. | Low. |
| #243 | After an audio interruption (call, Siri) SDL restarts audio without asking whether it should. Never measured on a device. | Unknown; a phone call during play. |
| #483 | On a Mac ("Designed for iPad") the shelf clips in narrow windows; keyboard and mouse play unverified; Vision Pro untested. The app is on sale there. | Low (Mac buyers). |
| #51 | Touch dead zone and turn feel never tuned on a device. | Every touch player; not a defect as such. |
| Unfiled (from the steward's Sigil investigation of 2026-11-29) | The app sets no audio session category of its own, so the ring/silent switch silences all game audio. Source reading, never measured on a device. Same as 1.5. | Medium: any player with the switch on silent hears nothing. |
| Unfiled (found while writing this) | If a player deletes a copied `freedoom1.wad` or `freedoom2.wad` in the Files app while Waddle is running, that row's file is missing until the next launch, and by the code (`Shelf.freedoomIsMissing`) the Get Freedoom tile is due. **Run on my simulator (Release build of `4feeec1`, iOS 27.0):** after deleting `freedoom2.wad` and a background/foreground cycle, the shelf still showed both Freedoom tiles and no Get Freedoom tile; a cold relaunch copied the file back (same size, new mtime). Starting Phase 2 between the delete and the relaunch was not tried and should fail. | Low: needs a deliberate delete in the Files app. |

Fixed in build 355 and no longer shipping: #564 (System boot time undeclared, fixed by #621) and #614 (vendored notices missing, fixed by #619). Not affecting this build: #567, #568 and #569 exist only with #565 merged; #415, #386, #517 and #617 are CI or test flakes.

---

## Included: #619, third-party notices

The owner decided on 2026-12-05 that #619 goes into 1.6. It merged as `aedfbc7` (build 354) and is in build 355. It brings:

- a new bundled file `App/Resources/Licenses/BUNDLED-COMPONENTS.txt` (29 sections) and one new row on the About screen, "Bundled third-party code and assets", under "Third-party notices";
- `NOTICES.md` and `README.md` lines, a check script and its suite, and CI steps that build the dependencies cold when the notices change;
- no change to what the app does. Its first review found gaps (Woof's CC BY artwork, an OpenAL Soft BSD block, and more) and the author says they are fixed; there is an owner question in it about `M_strcasestr`'s CC BY-SA 3.0 origin.

Risk: low for players. The pre-submission checks found `Licenses/BUNDLED-COMPONENTS.txt` in the Release bundle, and the cold check passed on the release commit (1,985 shipped files, 29 notice sections). The archive job does not run that check on its own build; CI's cold leg and `cold-build.yml` do. The store screenshot sets do not show this row (they show the shelf, the game page, Control Feel and play).
