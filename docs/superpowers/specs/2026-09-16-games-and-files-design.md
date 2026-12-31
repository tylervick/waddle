# Games and Files — launcher reframing

> **Historical record, frozen 2026-12-30.** This file says what was planned when it was written, not how the app is now; its status line and checkboxes were not kept up. GitHub issues are the live backlog (`CLAUDE.md`, "How work flows"). See `docs/superpowers/README.md`.

**Date:** 2026-09-16
**Status:** Approved design, pending implementation plan
**Supersedes:** the Play/Library rework's two-level "playable items vs. raw
files" model (`2026-07-23-play-library-rework-design.md`, §"Design
philosophy") and the Manage door of the launcher UX spec
(`2026-08-13-launcher-ux-design.md`, §3). Everything else in the launcher
UX spec — the shelf, hero, welcome card, dark shell, Freedoom decisions —
stands.

## 1. Problem

The launcher has two stored playable things and one adapter over them.

- `WADFile` is a file *and*, when its kind is IWAD, a game: it carries
  `lastPlayed`, `schemeOverrideRaw`, `isHidden` and a saves directory that
  mean nothing for a PWAD or DEH row.
- `Loadout` (shown as "Preset") carries the same three fields again plus a
  file list, and is the only way to play a mod.
- `PlayableItem` switches between the two so the shelf can pretend they are
  one kind of thing.

That duplication leaks into the UI as three pains, all confirmed on
2026-09-16:

1. **Manage is a grab-bag.** One screen holds files grouped by kind, a
   Presets list, a Hidden-from-Shelf list, Import, and New Preset. It has no
   single job.
2. **Presets are heavy and second-class.** Playing a mod means constructing
   and naming a thing, in a different place from the base game it came from,
   through a Save/Cancel form reached by a Details → Edit two-step (with the
   dismiss/present transaction workaround that two-step needs).
3. **Saves are hard to reason about.** They hang off an IWAD row or a Loadout
   row; deleting a preset forks into keep/delete-saves; the player can only
   see them deep in Details.

## 2. The model

Two nouns.

**A Game is what you play.** One base IWAD, zero or more other files in load
order, a compat level, a touch-layout override, a hidden flag, a last-played
date, and its saves. Every IWAD is a game with no other files. Every imported
PWAD that carries maps becomes a game, paired to a base of its family.

**A File is what is on disk.** Bundled or imported, with a size and a
derived role. Files show up in two places only: a storage screen under
Settings, and the Add picker on a game's page.

"Preset", "Loadout", "Manage" and "Base game" as a tile subtitle leave the
UI. The shelf shows games. Nothing else is a tile.

### 2.1 Roles

Derived from the file, never stored as a separate kind:

| File | Role | Becomes |
|---|---|---|
| IWAD | base | a game (its own, `isBaseGame`) |
| PWAD with maps (`mapFormat != .none`) | map set | a game, paired to a base |
| PWAD without maps | add-on | nothing; attachable to any game |
| DEH / BEX | patch (an add-on) | nothing; attachable to any game |

### 2.2 `Game`

```swift
@Model final class Game {
    @Attribute(.unique) var id: UUID   // see §5: migration reuses old ids
    var name: String
    var baseID: UUID?                  // an IWAD WADFile; nil = unpaired
    var fileIDs: [UUID]                // every non-base file, in load order
    var complevel: String?
    var schemeOverrideRaw: String?
    var isHidden: Bool
    var lastPlayed: Date?
    var createdAt: Date
    var isBaseGame: Bool               // the IWAD's own game: hide-only, base locked
}
```

One ordered `fileIDs` list, not separate mod and patch lists: load order is
one sequence in the engine, and each entry's role comes from its `WADFile`.
Argument building emits `-file` for the WAD entries in order and `-deh` for
the patch entries in order, exactly as `LoadoutArguments.build` does today.
The saves key is `game.id`.

### 2.3 `WADFile`

Becomes purely a file. Gains `hasMaps: Bool`, set at import from
`WADParser.mapFormat`. Loses `lastPlayed`, `schemeOverrideRaw` and
`isHidden` to `Game` (dropped in plan 4, see §5).

### 2.4 Removed

`Loadout` (plan 4), `PlayableItem`, `PresetName`,
`PresetCreationFlow`, `LoadoutEditorView`, and `LibraryView` (Manage).

## 3. Screens

Four screens plus About, down from seven. Wireframes from the design
session live in `.superpowers/brainstorm/` (gitignored) and are summarized
here.

### 3.1 Shelf

Unchanged in structure: hero zone, one adaptive grid, welcome card,
`Shelf`'s ordering and tap rules. Three changes:

- Toolbar is **Add** (opens the importer) and the gear. The Manage door is
  gone. The welcome card's Add Your Games and the ghost tile call the same
  importer.
- An unpaired game's tile carries a small **Needs a base game** badge.
  Tapping it opens the game page instead of launching.
- Long-press gains **Hide from Shelf** on a base game and **Delete** on any
  other game, alongside Continue / New Game / Details.

### 3.2 Game page

One screen for every tile, replacing `PlayableDetailView`,
`LoadoutEditorView` and `PresetCreationFlow`. **Edits apply in place**: no
Edit mode, no Save/Cancel. The page is pushed into the shelf's navigation stack, not presented as a sheet. Sections, top to bottom:

1. Title art, name (tap to rename) — a Rename alert with a text field, then **Continue** and **New Game** when a
   resumable save exists, else **Play** alone. Same rule as today
   (`PlayableLauncher.continuableSlot`).
2. **Base game** — a picker over installed IWADs. Locked on a base game's
   own page.
3. **Maps & Add-ons** — one reorderable list in load order. Each row shows
   the filename and its role (Map set / Add-on / Patch — the map count was dropped at implementation: it needs a column nothing else reads). Remove with the row's minus button (the page keeps edit mode on so load order can be dragged; that also replaces swipe-to-delete on this list and on Saves — an implementation amendment). An **Add…** row opens a picker of every non-base file not already
   in the list, grouped by role.
4. **Compatibility** — the existing complevel picker.
5. **Touch layout** — the existing per-item scheme override.
6. **Saves** — the existing list, minus-button delete, see item 3.
7. **Duplicate**, then **Delete Game** (or **Hide from Shelf** on a base
   game).

**Change-with-saves confirmation.** When a game has at least one save and
the player changes its base or its file list, a confirmation offers
**Duplicate Instead** (default), **Change Anyway**, and **Cancel**. Its
message is "After this change they may load with the wrong floors, ceilings
and walls, or fail to load. Duplicate Instead makes the change on a copy and
leaves this game and its saves alone." (issue #585: what a run showed the
engine does with such a save,
`docs/learnings/a-save-names-its-surfaces-by-number.md`). It does not say
that changing back restores the saves, because that stops being true once a
level is started again after the change.
Duplicate Instead copies the game with the pending change applied, named
"<name> copy", and leaves the original and its saves alone. Rename, compat
and touch layout never trigger it.

### 3.3 Settings sheet

Keeps touch layout, control feel, debug toggle and About. Gains a
**Library** group with two pushed rows:

- **Files** — §3.4.
- **Hidden games** — today's Restore list.

### 3.4 Files

Storage only. Grouped by role (Base games / Map sets / Add-ons). Each row:
filename, size, Bundled/Imported/Missing, and a "Used by …" line naming the
games that load it ("Not used by any game" otherwise; a map set with no base
shows a *no base* pill). Row actions: Show in Files where the file is in the
container, and Delete — blocked with the list of games while any game uses
it, exactly today's "File in use" alert. Bundled files cannot be deleted.
**No import button**: the shelf's Add is the one door.

### 3.5 Import

Machinery unchanged (multi-select, zip, hash dedupe, off-main hashing). Each
imported file lands as one of three outcomes, reported in the existing
bottom banner alongside today's duplicate/rejection lines:

- a new game tile on the shelf — "Added <names>";
- an add-on — "Imported smoothdoom.wad as an add-on. Attach it from any
  game's page."; several at once pluralize — "Imported smoothdoom.wad,
  other.wad as add-ons. Attach them from any game's page.";
- an unpaired game — "No base game found for sunlust.wad. Choose one on its
  page."; several at once pluralize — "No base game found for sunlust.wad,
  other.wad. Choose one on their pages."

## 4. Rules

### 4.1 Pairing

A new map set pairs with an installed IWAD of its family
(`WADParser.gameFamily`: MAPxx → doom2, ExMy → doom1), preferring an
imported IWAD over bundled Freedoom, and among several imported ones the
most recently played. No match → unpaired.

An unpaired map set is paired when a base of its family arrives (issue #505,
2026-11-29). With no game bundled, a new player can import a megawad before
there is any base; it lands "Needs a base game" and takes the base import
would choose for it once one is there, by Get Freedoom or by import. This is
a first pairing, made late: it asks the shareware test below exactly as
import does, so it never pairs with the shareware episode, and the choice
is recorded as the app's, so the switch below applies to it afterwards like
any other. Nothing else about a game with no base needs care: it cannot
have been started, so it has no saves and is not being played, and the
page's picker cannot clear a base, so "no base" is never the player's choice.

The shareware episode is never the match (issue #581): the engine ends a
session that loads another file with it, so a map set beside it pairs with
Freedoom Phase 1, and with no other Doom base is unpaired (which, since
Freedoom is no longer bundled, is where it stays until Freedoom or a
registered Doom arrives). It is told as the
engine tells it, in the engine's order: by the stored file's name where the
engine's table settles it (`doom1.wad` is shareware, `doomu.wad` and
`freedoom1.wad` are not), otherwise by content, a Doom IWAD with neither
`E3M1` nor `E4M1`. A row whose file is missing is told by its name, or by
its hash where `IWADCatalog` lists it as the shareware release. This one
test (`LibraryService.isSharewareEpisode`) is the one the first pairing
(at import, or late for a map set that was waiting), the switch below and
the one-time pass all ask. Where it cannot tell (the file
cannot be read and neither name nor hash says), the first pairing does not
count the IWAD as shareware, so a family's only base still pairs while its
file is missing; the switch and the pass do count it, and move nothing onto
it.

Pairing is revisited in one case, at two moments (owner's decisions,
2026-11-29, issues #575 and #587; they replace "once at import and never
revisited"). The first: when an IWAD of the player's own arrives, each map set of its family that **the app** had put on
the app's Freedoom moves to the base import would choose for it now, and the
import notice says so, naming the game and both bases: "SIGIL now uses The
Ultimate DOOM instead of Freedoom Phase 1. You can change it on its page."
Without this, which game the player got depended on whether they imported
the map set or the IWAD first. The move is never silent.

What does not move:

- **A game with saves.** A save holds the numbers of its IWAD's flats and
  textures, and the engine checks only the map's own lumps when it loads one,
  so under another IWAD it loads without a question and with the wrong
  surfaces. The game's page asks before a base change on a game with saves
  (§3.2); an import does not go round that. The game stays on Freedoom and
  the notice says so: "SIGIL has saves, so it still uses Freedoom Phase 1.
  You can change its base on its page."
- **The game being played.** An import can run during a session (adoption
  on return from the background, Open In). The engine has the old base
  loaded and may write the game's first save before it ends, so that game
  stays, and the notice says "SIGIL was being played, so it still uses
  Freedoom Phase 1. You can change its base on its page."
- **A base the player chose** on the game's page. Each game records who
  chose its base (`Game.basePairing`). A game from before that was recorded
  moves only if the library held no IWAD of the player's own in the family
  until this one, counting an IWAD whose file has gone missing: Freedoom was
  then the family's only base, so it cannot have been chosen over a real one.
  And never if it was a Loadout, which the player built by hand, base and
  all (how one is known is below, with the one-time pass).
- **Anything onto the shareware episode**, which is never a map set's base
  (above).
- **Anything onto another Freedoom.** A Freedoom the player imported
  themselves, of the release the app came with or of any other, is not the
  game a map set was made for, so no game is moved onto one (issue #587's
  review). It is known by the `FREEDOOM` lump every release carries, and a
  second row with the hash of the app's own file is the same file. Import's
  first pairing is unchanged: a new map set still prefers a Freedoom the
  player imported over the app's.
- A game on an imported base, a game of the other family, and a base game.
  A second IWAD of the player's own does not take games from the first.

A switch is saved and announced together, or it does not happen: if it
cannot be saved, every game is put back as it was and the import stands.

A sentence names three games and counts the rest ("SIGIL, SIGIL II, NEIS and
12 more now use The Ultimate DOOM instead of Freedoom Phase 1. You can
change them on their pages."), and the sentences about games that stayed
come before the ones about games that moved, so that no number of moved
games takes the one that asks something of the player past what the banner's
time lets anyone read. Which games moved is on the Files screen, where each
base lists the games that use it, and on each game's page.

The second moment is once, at the first launch of a build that has it, on an
install an earlier build has run on (issue #587). A library that earlier
build left with a map set on the app's Freedoom beside the player's own IWAD
has no import coming, so the switch would never reach it. One pass
(`LibraryService.switchExistingMapSetsOffFreedoom`) puts every game through
the same switch, by the same code and under every rule above. Then it is
done for good: a game it left where it was (it had saves, say) is not looked
at again at a later launch, only by a later import. A new install is marked
done at its first launch and never passed over.

"The app's Freedoom" is, since issue #505, not a bundled row: no build
bundles one. It is a row holding the bytes of the release the app offers
(`LibraryService.isFreedoom`), which is what the player who got #562's copy
has and what the player who tapped Get has, and also what the player who
skipped #562's release has, as rows whose files are gone. The pass treats
all three alike. For the last, a game it moves to the player's IWAD stops
waiting on the download. Any other Freedoom (another release, known by its
`FREEDOOM` lump) is the player's own file and is never the base a game is
moved to.

No game from an earlier build has a record of who chose its base. The pass
moves such a game only if both of these hold:

- **The app paired it.** A game that was a Loadout (1.0, 1.1) was built by
  hand, base and all, and 1.2 or 1.3 migrated it to a game; a base the
  player chose is never changed, so it stays. Nothing on the row says it was
  a Loadout. Its date does: the migration kept each Loadout's own
  `createdAt`, no Loadout could be made after the migration ran, and every
  base game on the install was made by that migration or later (by the
  seeder, on an install that began with 1.2 or later). So a game made before
  the install's oldest base game was a Loadout
  (`LibraryService.pairingBeganOnThisInstall`). The import switch leaves
  such a game alone too, by the same test in the code the two share.
- **Freedoom was the family's only base when it was paired**, as an import
  reads it. With no arriving IWAD to mark that moment, the pass asks the
  dates: the game was made before the first of the player's own IWADs of
  its family was imported (`WADFile.importDate`, counting an IWAD whose file
  has gone missing). A game made after that was paired with their IWAD by
  import, so on Freedoom it was put there by hand, and it stays.

What the dates cannot show:

- A base the player chose that the pass moves (unless the game has saves;
  the notice names it): a game from before the IWAD whose base was changed
  to the IWAD and back to Freedoom on an earlier build; a Duplicate, made
  before the IWAD, of a game that was a Loadout; a game made while the
  player had an IWAD whose row they later deleted, before importing one
  again; and any game on a device whose clock was wrong when the game was
  made or the IWAD imported.
- A game the app paired that stays: one made after the IWAD on a day the
  IWAD's file was missing, or as a plain Duplicate of an older game; and
  every game in a family whose only IWAD of the player's is the shareware
  episode, a Freedoom, or a row with no file at this launch. A full IWAD
  imported later does not move those either: import then finds an IWAD of
  theirs already there.

The notice of this pass is owed to the player until it has been shown. The
pass changes a library unasked, once, and the notice is the only account of
it, so what each step of the pass did is written down as it is saved and
kept across launches until the notice has been up for its whole time or
been tapped away. It goes up when it can be seen (the app in the foreground,
no game running over the shelf), is taken down unseen if either changes, and
comes back. No other notice replaces it: an import's notice waits and is
shown after it.

The pass is not on the launch path. It runs after the first frame, reads the
one WAD file it needs (the shareware test) off the main thread, and on every
later launch reads a flag and returns.

### 4.2 Naming

An auto-created game takes its file's `displayName` (already the catalog
title for recognized IWADs). Duplicate names "<name> copy". Rename is on the
game page.

### 4.3 Saves

Every game owns one saves directory, `Documents/Saves/<game.id>/`. Continue
and the hero read it as today. Deleting a game deletes it. Hiding keeps it.

### 4.4 Deletion

- **Delete Game** confirms "Delete <name> and its N saves?" and, when no
  other game uses the game's map-set files, offers **Also Delete
  <file>**. Add-on files are never deleted with a game.
- **Base games** are hidden, not deleted. Deleting the IWAD *file* happens in
  Files: it deletes the IWAD's own base game and that game's saves, and is
  blocked while any **other** game uses the IWAD. (Without this carve-out an
  imported IWAD could never be deleted, since its own base game always uses
  it.)
- **Delete a file** (Files screen) is blocked while any game uses it.
  Bundled files are never deletable (`LibraryError.wadIsBundled` stays).

### 4.5 Seeder

`seedBundledContentIfNeeded` creates each bundled Freedoom `WADFile` if
missing and its base game **only when no Game with that `baseID` and
`isBaseGame` exists, hidden or not**. A hidden game still exists, so it is
never resurrected — the guarantee the current `isHidden` design relies on.

## 5. Migration

A one-time launch step behind a `UserDefaults` flag, following the pattern
the (since-removed) Freedoom-loadout reconcile used — **not** a SwiftData
versioned schema. A custom SwiftData stage can read the old rows or write
the new ones but not both in one context, so it would need a scratch file
anyway; the launch step needs neither.

Steps, in order:

1. Create `Game.baseGame(for: wad)` for each IWAD row without a game.
2. For each PWAD `WADFile` whose file is present: parse the directory and
   set `hasMaps`. Missing files keep `hasMaps = false` and their status
   stays Missing; a game referencing one launches as today (the engine
   reports the missing file).
3. Set the flag. On a fresh install the step is a no-op.

Plan 1 shipped with a step 2 that turned each `Loadout` into a game and
copied the three legacy fields; plan 4 removed both the table and that step.

**Ids are reused on purpose**: the saves key was `WADFile.id` for base games
and `Loadout.id` for presets, and it is `game.id` now, so no directory under
`Documents/Saves/` moves and a player updating mid-campaign gets their
Continue hero back untouched.

**Schema (plan 4, 2026-09-18):** `Loadout` and the three moved `WADFile`
fields are dropped. Accepted window: a device updating from a pre-`Game`
build directly to a build with this change loses its presets and its base
games' hidden/last-played/touch-override state; saves are untouched. Ship
only after a release containing plans 1–3 has been available.

**Upgrade checks:** 1.1 `f9665a5` → this branch (2026-09-18) upgraded clean,
losing only the accepted window; plan 3 `7f3a1de` → this branch (2026-09-18)
preserved everything, including the renamed game and both Freedoom rows (see
`docs/learnings/schema-drop-cannot-wait-for-skipped-versions.md`).

Plan 3 adds a second flagged launch step, `adoptOrphanMapSets`, after the
seeder: every non-bundled map set no game loads gets a paired game once, so
files imported before pairing existed become tiles. The launch order is now
`migrateToGames` → `seedBundledContentIfNeeded` → `adoptOrphanMapSets`.

A third flagged step runs once after launch, not in that order and not
before the first frame: the pass that takes an existing library's map sets
off the app's Freedoom (§4.1, issue #587).

## 6. Testing

Hermetic unit tests, all under `WaddleTests`:

- **Roles**: IWAD → base; PWAD+maps → map set; PWAD−maps and DEH → add-on.
- **Pairing**: family match; imported-over-bundled; most-recent among
  several; unknown family and no installed base → unpaired; revisited on a
  later import only for a game the app put on Freedoom (§4.1), and once
  for a library an earlier build left that way (`ExistingLibrarySwitchTests`).
- **Migration**: one Game per IWAD row with the old id; `hasMaps` filled
  from present files; missing files tolerated; flag makes it run once;
  no-op on fresh store.
- **Seeder**: does not create a second base game for a hidden Freedoom game.
- **Arguments**: `-file`/`-deh` ordering from one `fileIDs` list matches
  today's `LoadoutArgumentsTests` expectations; saves path is
  `Saves/<game.id>`.
- **Deletion**: game delete removes saves; file offer only when unused
  elsewhere; add-ons never deleted; in-use file delete blocked with names.
- **Shelf**: `ShelfTests` re-pointed at `Game`; unpaired tap resolves to
  open-page, not launch.
- **Change-with-saves**: fires for base/file-list changes only; Duplicate
  Instead leaves the original untouched.

UI tests keep launching through the existing tile identifiers. `manageScreen`,
`managePreset-*`, `newLoadoutButton`, `createPresetBase-*`, `saveLoadoutButton`
and the preset editor's identifiers go away; `importButton` moves to the
shelf. Pinned user-facing strings ("Manage", "Preset", "New Preset") change —
see `docs/learnings/ui-tests-pin-user-facing-strings.md`.

## 7. Out of scope

- Automatic re-pairing when a better base is imported, other than off the
  app's Freedoom, at import or in the one pass after updating (§4.1).
- Guessing which family a map-less add-on belongs to.
- Any change inside the engine session.
- Per-game control *feel* (still deferred from the 2026-07-23 spec).

## 8. Decomposition

Landing order, each its own PR:

1. `Game` model + migration + seeder rule + `LibraryService` API over Game
   (`shelfItems`, `hiddenItems`, `games(using:)`, pairing, roles). Shelf and
   launcher switch to `Game`; `PlayableItem` deleted. UI otherwise unchanged.
2. Game page replacing Details + editor + creation flow; Manage door
   removed; Add on the shelf; Settings gains Files and Hidden games.
3. Import outcomes (auto-create game / add-on / unpaired) and the banner
   copy; unpaired tile badge.
4. Follow-up after TestFlight: drop `Loadout` and the moved fields. **Done**
   (plan 4, 2026-09-18).
