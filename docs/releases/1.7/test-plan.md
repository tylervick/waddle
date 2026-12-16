# Waddle 1.7: test plan

For the owner, by hand, on the 1.7 TestFlight build that carries `5210576` (the merge of #638; most likely build 381, see `release-notes.md`), before submitting. What each pull request changes and risks is in `release-notes.md` beside this file; the IDs below are referred to from there.

Each step is short and has its expected result. **P0** must pass before submitting. **P1** should run; a failure is filed and judged. **P2** when there is time.

**Time.** P0 about 60 minutes (one iPhone, one iPad). P1 about 60 minutes. P2 about 20 minutes.

---

## 1. Devices and install states

| Device | Why |
|---|---|
| **iPhone**, iOS 27, the owner's own | Upgrade from the store's 1.6 with a real library; touch, layout editor, audio. Nothing in CI runs on hardware. |
| **iPad**, iOS 27 | A real drag from Files (carried over from #481, never done on hardware); the page's download in a column (#668). |
| **A game controller** with a Menu / Start button (Xbox, PlayStation or MFi) | SDL 3.4.22's Start-button change (#638). |
| **iPhone Duo**, closed (P2) | The game page's art while scrolling (#625). |

| State | How to get it |
|---|---|
| **A. 1.6 from the App Store, real library** | The iPhone as it is. It must hold both Freedoom games with saves, at least one of your own IWADs and a map set. Back up first (section 2). |
| **B. Skipped 1.6** | A spare device (or the iPad): delete Waddle, install build **295** (1.5) from TestFlight › Waddle › Previous Builds, add a Freedoom save, then update straight to the 1.7 build. Build 295 expires about 2027-02-17. If it has expired, use the newest pre-1.6 build TestFlight still offers and say so in the results. |
| **C. Fresh install** | Delete Waddle, install the 1.7 build. |

**Never install an older build over a device whose library you care about.**

---

## 2. Before you start

1. **Encrypted Finder backup of the iPhone** (Finder › the device › Back Up Now, with Encrypt local backup). It is the only way to get the library database back.
2. **Screenshot** the shelf, Settings › Files, and the page of each game you care about (base game, saves count).
3. Note what music you hear in Freedoom Phase 1, E1M1 (SONiVOX unless you changed it).

On a failure: About › Export Diagnostics first, then restore from the backup if the library was harmed.

---

## 3. Upgrade (P0, do these first)

### U1. 1.6 → 1.7 on a real device (#565, #660)

Device: iPhone, state A.

| Step | Expected |
|---|---|
| Update from the store's 1.6 to the 1.7 TestFlight build. Open Waddle, wait 30 s. | Launches, no crash. The shelf matches the "before" screenshot: same games, names, art, Continue hero. **No Get Freedoom tile. No "Needs download" badge.** |
| Freedoom Phase 1 › Continue. | Your save loads where it was. |
| Freedoom Phase 2: load a save from the in-game Load menu. | Loads. |
| A map set on your own IWAD › Continue. | Loads. |
| Settings › Hidden Games. | The same hidden games as before. |

### U2. Settings › Files shows Freedoom as Imported (#565)

Device: iPhone, state A, after U1.

| Step | Expected |
|---|---|
| Settings › Files. | `freedoom1.wad` and `freedoom2.wad` under Base games, each **"28.8 MB · Imported"**, not Bundled. |
| Swipe left on `freedoom1.wad`. Then Cancel. | **Delete** is offered; choosing it would warn that its saves go. Cancel leaves everything. |
| Long-press `freedoom2.wad` › Show in Files. | The Files app opens at Waddle › WADs with the file. |

### U3. A player who skipped 1.6 (#565)

Device: state B.

| Step | Expected |
|---|---|
| Update from 295 to 1.7. Open Waddle. | No crash. Both Freedoom tiles are there, each badged **"Needs download · 24.1 MB"**, with the **Get Freedoom** tile beside them. Your other games as before. |
| Tap Freedoom Phase 1. | **"Get Freedoom?"** with Get and Cancel. No game starts. |
| Cancel. Try Continue on the hero, then the page's Play. | The same question each time. |
| Get (online). | Progress, then both tiles lose their badge. The Get Freedoom tile goes. |
| Freedoom Phase 1 › Continue. | **The save you made on 1.5 loads.** |

**Stop** if a save is lost, a game is duplicated, or a Freedoom tile vanishes.

---

## 4. Fresh install and Get Freedoom

### F1. Offline (P0, #565)

Device: iPhone, state C, Airplane Mode on.

| Step | Expected |
|---|---|
| Open Waddle. | Welcome card over the Get Freedoom tile, **"Free · 24.1 MB"**. No other game. |
| Tap Get. | It reads **"You're offline"** with a banner. No hang. |

### F2. Online (P0, #565)

Same device, Airplane Mode off.

| Step | Expected |
|---|---|
| Tap Get again. | Progress up to 24.1 MB, then Freedoom Phase 1 and Phase 2 tiles. |
| Freedoom Phase 1 › New Game, play a minute, save. Quit. | Plays with music and sound. The page shows the save. |
| Settings › Files. | Both Freedoom files, **Imported**. |

### F3. Cancel mid-download (P1)

| Step | Expected |
|---|---|
| State C, tap Get, then the ring to cancel at about half. | The tile is back to Get. Get again completes. |

### F4. The download from a game's page (P1, #668)

Device: iPad, state B before its Get (or delete `freedoom1.wad` in Settings › Files to get a "Needs download" tile).

| Step | Expected |
|---|---|
| Open the game's page (as the column), Play › Get. | The page shows **"Downloading Freedoom"**, the progress line and a ring. No Play while it runs. |
| Turn Airplane Mode on mid-download. | Play is back with **"You're offline"** under it. Play offers Get again. |

### F5. Get waits for a link download (P2, #656)

| Step | Expected |
|---|---|
| With a Freedoom game needing its file, start Add › From a Link… with a large WAD. While it runs, tap the Freedoom game. | **"Freedoom Has to Wait"**, OK only. After the link finishes, tapping the game offers Get. |

### F6. Map set and its base in one import (P2, #655)

| Step | Expected |
|---|---|
| State C with no IWAD. Import one zip holding a Doom II map set and your DOOM2.WAD. | The notice names the map set as added and paired. It does **not** say "No base game found". |

---

## 5. Getting files in

### G1. A real drag of a .wad from Files on iPad (P0, carried over from #481)

Device: iPad.

| Step | Expected |
|---|---|
| Split View: Waddle and Files. Drag a `.wad` from Files onto Waddle's shelf. | The shelf highlights; the import banner; the game is on the shelf and plays. |
| Drag a `.txt` file. | Refused with a banner; the file stays in Files. |

### G2. Return from the background (P1, #660)

Device: iPhone, after F2.

| Step | Expected |
|---|---|
| Home screen. Files › On My iPhone › Waddle › WADs: delete `freedoom2.wad`. Back to Waddle. | Freedoom Phase 2's tile now reads **"Needs download"** and the Get Freedoom tile appears, without a relaunch. |
| Get. | Phase 2 comes back, with its saves. |

A file *added* to Waddle's folder while it is in the background is still imported only at the next launch (#661, known).

---

## 6. Music: SoundFonts

Get a General MIDI SoundFont first: TimGM6mb (about 6 MB) and, for M6, FluidR3_GM (about 141 MB).

### M1. Nothing changes until you choose (P0, #613, #620)

| Step | Expected |
|---|---|
| After U1, Settings › Sound › Music. | **SONiVOX** is chosen. |
| Freedoom Phase 1, E1M1. | The music you noted before the update. |

### M2. Import (P0, #630)

| Step | Expected |
|---|---|
| Add › From Files…, pick `TimGM6mb.sf2`. | Imported with a banner. No new tile on the shelf. |
| Import the same file again. | Reported as a duplicate. |
| Import a `.txt` renamed to `.sf2`. | Refused: "Not a SoundFont". |

### M3. Choosing the music (P0, #636)

| Step | Expected |
|---|---|
| Settings › Sound › Music: choose `TimGM6mb.sf2`. Start Freedoom Phase 1. | Music plays through the SoundFont (it sounds different from SONiVOX). No stutter. |
| Quit to the shelf. Settings. | The Music row names the SoundFont. |
| Choose **OPL3 (Doom's original)**. Play. Quit. Play again. | OPL3 both times: the choice is not reset to SONiVOX. |
| Choose SONiVOX. | Back to the default sound. |

### M4. A chosen SoundFont that is gone (P1, #620, #634)

| Step | Expected |
|---|---|
| Choose `TimGM6mb.sf2`. Settings › Files › SoundFonts: it reads **"Plays the music"**. Delete it. | Asks first: "Delete the SoundFont that plays the music?" Delete removes it. |
| Settings › Sound › Music. | SONiVOX, with "Games that bring their own SoundFont still play it." |
| Play. | SONiVOX music, no error box. |

### M5. Files group (P1, #634)

| Step | Expected |
|---|---|
| Import two SoundFonts. Settings › Files. | A **SoundFonts** group with both, sizes, and the footer "SoundFonts are not included in device backups." |
| Swipe one away. | Deleted at once (it is not the chosen one). |

### M6. A large SoundFont (P2, #612, #652)

| Step | Expected |
|---|---|
| Import FluidR3_GM, choose it, play E1M1 of Freedoom Phase 2 for five minutes on the oldest phone you have. | No crash, no memory kill, no audio stutter. A kill here is a known issue to record, not a surprise. |

---

## 7. Touch layout editor

### T1. Resize a button (P0, #648)

Device: iPhone.

| Step | Expected |
|---|---|
| Settings › Control Feel › Edit Layout…. Tap FIRE. | FIRE has a yellow ring; a size control under Cancel / Reset / Done reads **"Fire size: 100%"**. |
| Slide to about 150%. Tap USE, slide to about 70%. Done. | Both change size as you slide. |
| Start a game. | FIRE bigger, USE smaller, both work where they are drawn. |
| Rotate the phone. | The sizes hold in the other orientation. |
| Edit Layout… › Reset › Done. | Every button back to its default size and place. |

### T2. Unsaved changes through a turn (P1, #659)

| Step | Expected |
|---|---|
| Edit Layout…, drag FIRE somewhere new, do not tap Done. Turn the phone to landscape and back. | FIRE is still where you dragged it. |
| Cancel, then open Edit Layout… again. | The saved layout, without that drag. |

### T3. Game page art (P2, #625)

| Step | Expected |
|---|---|
| iPhone Duo closed (or iPhone): open a game's page and scroll slowly up and down. | The title art stays one size; the rows under it do not jump. |

---

## 8. Controller, engine and audio

### E1. Clearing a key binding (P1, #654)

| Step | Expected |
|---|---|
| In a game, ≡ › Options › Key Bindings. Clear the second or third binding of an action with several. | The binding you chose is cleared, not another. |

### E2. Controller Start / Menu button (P0, #638)

Device: iPhone with a paired controller.

| Step | Expected |
|---|---|
| In a level, press Start / Menu once, quickly. | Doom's menu opens **and stays open**. |
| Press it again. | The menu closes. Play resumes. |
| Press it twice quickly (under a quarter of a second). | The menu ends up open or closed, never flickering or skipping into a submenu. |
| In the menu, choose Options with the D-pad and A, then press Start. | Goes back one step as before; nothing is chosen by the Start press. |

**Stop** if one press opens and closes the menu, or a single press is taken as two.

### E3. Audio across backgrounding (P0, #660, #620)

Device: iPhone, music on SONiVOX, then on a SoundFont.

| Step | Expected |
|---|---|
| In a level with music, swipe home. Wait 10 s. Return. | The game is where it was. Music and effects play again, without a burst of noise or a long silence. |
| Repeat with a SoundFont chosen (M3). | The same. |
| Lock the phone mid-level for 30 s, unlock. | The same. |
| Take a Siri request mid-level, return (P1). | Sound comes back. (#243 is known; record what happens.) |

---

## 9. Agent checks (no device)

These need no device; run on an agent's own simulator with `DEVELOPER_DIR=/Applications/Xcode-27.1.0.app/Contents/Developer`.

1. **Feedback capture absent from Release.** Unsigned Release build of `5210576`, then `Scripts/check-feedback-capture-debug-only.sh <Waddle.app>`. Pass: exit 0. **Done 2026-12-16: exit 0.**
2. **No game data in the bundle.** `find <Waddle.app> -iname '*.wad'` is empty. **Done 2026-12-16: empty.**
3. **Size against 1.6.** The App Store Connect query in `docs/releases/1.6/test-plan.md` §6 item 9, with builds 355 and the 1.7 candidate.
4. **Full UI suite** on `5210576`, if not already green there; compare any red class with the last green `main` run (`docs/learnings/ui-test-failures-need-a-main-baseline.md`).

---

## 10. Submission checklist (against `docs/app-store/submission-checklist.md`)

| Item | To do |
|---|---|
| Version | Create 1.7 in App Store Connect with the listing workflow (`create`, then `apply`). |
| What's New | Approve the draft in `listing/whats-new.txt` (it is a draft in the pull request that added it). |
| Screenshots | Slot 3 (`02-library.png`, Settings › Files) showed "Bundled". Re-captured for the iPhone and iPad sets on 2026-12-16 (`metadata.md` §12). Then the screenshots workflow, dry run, then `apply`. The open-Duo set's slot 3 still shows "Bundled": re-capture it with Device Hub, or leave it out, before any Duo upload. |
| Description, review notes | Already say no game data is bundled (#565); no change needed. Optional: mention SoundFonts. |
| App Privacy | "Data Not Collected" stands: the feedback capture is Debug-only (#698), SoundFonts stay on the device. |
| Content rights | `USES_THIRD_PARTY_CONTENT` stands. |
| Licences | FluidSynth (LGPL-2.1) and gcem (Apache-2.0) are in the About screen and `NOTICES.md` (#613). The source for the submitted build is on `main`. |

---

## 11. Exit criteria

**Go:** every P0 passes on the build to be submitted; CI unit and both UI legs green on `5210576`; the checklist rows above done.

**Stop (do not submit):**
- a crash at launch after an update, or a game, save or hidden state lost or duplicated (U1, U3);
- Freedoom shown as Bundled, or a 1.6 updater asked to download Freedoom (U1, U2);
- Get Freedoom failing online on a fresh install (F2);
- music changed for a player who chose nothing (M1);
- one Start press opening and closing the menu (E2);
- no sound after a return from the background (E3).

**Anything else:** file it with the `waddle-filing-an-issue` skill, add it to Known issues in `release-notes.md`, and decide whether it waits for 1.7.1.
