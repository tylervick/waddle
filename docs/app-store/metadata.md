# App Store metadata — Waddle

**Status: APPROVED at the Plan 4 Task 7 user gate (2026-07-18).**
Decisions recorded in the log at the bottom.

**The listing text lives in [`listing/`](listing/)** (since 2026-09-23): one
plain-text file per field, exactly as the store shows it. The **App Store
listing** workflow (`Scripts/update-store-listing.sh`) writes them to App Store
Connect and diffs first; the sections below keep the reasoning behind each
field, not a second copy of it.

---

## 1. App name (30 chars max) — DECIDED

**Store name: "Waddle: WAD Player"** (18 chars). **The bare "Waddle" is not
available** — see the availability finding below. Everything internal (bundle
ID, target, repo) stays plain `Waddle`; only the App Store *display name*
carries the suffix.

> **Done 2026-09-16, with version 1.1.** The live record carried the
> pre-2026-08-16 wordmark spelling through all of 1.0, because app names are
> only editable while a version is editable and 1.0 spent its whole life in
> review or released. Version 1.1 created a second, editable `appInfo`
> (`67d33a97-…`, `PREPARE_FOR_SUBMISSION`), and `PATCH
> /v1/appInfoLocalizations/{id}` on **its** en-US localization took the name
> to **Waddle: WAD Player**. The released 1.0 record still reads the wordmark
> spelling and will until 1.1 ships — that is expected, not drift.
>
> No duplicate-name rejection: display names match case-insensitively, so the
> new casing resolves to the name this account already holds. That is also why
> this was never the same request as the bare "Waddle" below, which is taken by
> another account.

**Availability (tested 2026-07-30, against the live ASC record).** Renaming
the App Store Connect record to plain "Waddle" was attempted via the API —
`PATCH /v1/appInfoLocalizations/{id}` on the **en-US** localization, which is
the only one the record has — and **rejected**:

> `409 ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE.DIFFERENT_ACCOUNT` — "The app
> name you entered is already being used. If you have trademark rights to this
> name and would like it released for your use, submit a claim."

App Store display names are globally unique and matched case-insensitively, so
one of the unrelated *Waddle* apps catalogued below already holds it. Name
availability is per-locale, so if further localizations are ever added the
same check has to be repeated for each. The
claim route is not open to us: the knock-out research found the registered
WADDLE mark belongs to Waddle IP Pty Ltd, so there are no trademark rights
here to assert. The suffix is therefore forced, not chosen — but *which*
suffix is still open, and any 30-char-max variant that avoids "Doom" would
work equally well if the owner prefers a different one.

The original naming rationale stands otherwise: the name is *Waddle*, and the
wordmark capitalizes its first three letters so that **WAD** — the Doom file
format the app plays — is visible inside it, in the whimsical spirit of the
source-port lineage it belongs to (its engine is **Woof!**, alongside *Crispy
Doom* and *Chocolate Doom*). That stylization is a visual treatment, not a
spelling: it lives in `Design/` and never in typed text. See
`docs/learnings/the-name-is-waddle.md`. The suffix does double duty against the
crowding risk noted below: it separates us from the *Waddle* cluster and makes
the listing searchable on "wad player", while the subtitle still carries the
plain description.

**Scope note:** there have been two renames, both pre-submission while they
were still free to change. The first (2026-07) moved everything off BoomBox —
the bundle ID (`com.tylervick.waddle`, lowercase), the Xcode
target/scheme/project, the GitHub repo (`tylervick/waddle`), the UTI
identifiers (`com.tylervick.waddle.*`), and the `WADDLE_*` test-seam env vars.
The second (2026-08-16) settled the casing: the name is plain *Waddle*
everywhere text is typed, and the stylized form is the wordmark only. Nothing
user- or developer-facing retains "BoomBox".

**Knock-out checks (2026-07-20):**
- **Trademark — clear for this use.** A live registered "WADDLE" mark exists
  in Nice Class 9 (software), but it is owned by Waddle IP Pty Ltd, an
  Australian invoice-lending fintech (now part of Commonwealth Bank).
  Confusion turns on related goods; a B2B lending platform and a retro FPS
  game do not overlap.
- **App Store — crowded but category-separated.** Several unrelated "Waddle"
  apps exist (couples, family activities, navigation, a drawing game), none
  an FPS/source-port. Similar names coexist commonly on the store and the
  Games category separates us; a similarity rejection is possible but
  unlikely. The crowding was explicitly accepted by the owner.

The earlier "BoomBox" research and alternatives are kept below for the record.

**Research (2026-07-18):** the bare name "BoomBox" is crowded on the App
Store — *Boombox.io*, *Boombox: Social Music Recs*, *The Boombox*, and
*BoomBoxx* all exist as music apps. The exact name may be rejected for
similarity to existing apps, and on its own it mis-signals the category
(music, not games).

**Hard constraint:** the name must **not** contain "Doom" — id Software /
Bethesda trademark. ("Doom" used *descriptively* in the subtitle,
description, and keywords is nominative use and is how comparable approved
apps — GenZD, for example — describe themselves; the risk concentrates in
the app *name*.)

| # | Name | Chars | Pros | Cons |
|---|------|-------|------|------|
| 1 | **BoomBox: WAD Player** *(recommended)* | 19 | Keeps the working name, bundle ID (`com.tylervick.BoomBox`), icon, and repo branding; the suffix disambiguates from the music apps and states the function; searchable by both "boombox" and "wad" | "BoomBox" prefix still sits adjacent to the music-app cluster; a strict similarity reviewer could still object |
| 2 | **WADBox** | 6 | Short, functional, no music-app collision found; opaque only to people outside the target audience (who know exactly what a WAD is) | Generic "-box" construction; abandons existing branding; less memorable |
| 3 | **Boomslayer** | 10 | Punchy, game-flavored, nods to the Boom engine lineage; clearly not a music app | "Slayer" is adjacent to Bethesda's "Doom Slayer" marketing — low but nonzero trademark-adjacency risk; says nothing about function (subtitle has to work hard) |
| 4 | **Boomport** | 8 | Portmanteau of *Boom* + *source port* — names the exact engine family; unique in research; zero music collision | Reads as "boom port" (shipping?) to laypeople; drier than the alternatives |

All four avoided "Doom", as does the chosen name **Waddle**. The knock-out
search called for here was run on Waddle on 2026-07-20 (results recorded
above). The App Store *display name* is independent of the bundle ID, so
Waddle does not require a bundle-ID change.

## 2. Subtitle (30 chars max)

> **Play classic Doom WADs** *(22 chars)*

Uses "Doom" descriptively (nominative use — the file format/ecosystem being
played). Fallback if App Review objects: **"Classic FPS WAD player"** (22
chars).

## 3. Promotional text (170 chars max)

**Canonical text: [`listing/promotional-text.txt`](listing/promotional-text.txt)** (126 chars as drafted for #505; the line live before it is 165).

**Entered for the first time 2026-09-16, with version 1.1.** The field was
empty on the live record through all of 1.0 — this section drafted it and
nobody ever pasted it in. The wording also drops the earlier draft's "a
faithful Boom/MBF21 source port": describing the app as a source port is the
framing that drew the 4.3(a) rejection
(`docs/learnings/app-review-notes-argue-the-wrong-guideline.md`), and this was
the last surface still carrying it. "Boom/MBF21 compatible" keeps the signal
that matters to a Doom player and drops the self-label. Promotional text is
editable **without** a review, so it can be changed between releases.

## 4. Description

**Canonical text: [`listing/description.txt`](listing/description.txt).** Plain text, exactly as the store shows it: the lead-in phrases that were `**bold**` here are plain sentences there, because the App Store renders no markdown.

**DRAFT for the release that stops bundling Freedoom (#505), for the owner's
approval; nothing is uploaded until the owner dispatches the listing
workflow.** One paragraph goes and two change:

- **"Ready to play out of the box"** is removed, and nothing replaces it.
  It said Freedoom is bundled, which stops being true. The first draft put
  "Start with Freedoom, free" in its place (the two games as one 24 MB
  download behind Get); the owner had the whole paragraph taken out on
  2026-12-04. The description now says nothing about how Freedoom is got
  beyond the closing paragraph's "a free download"; only the review
  notes (§11) name the Get tile.
- The closing paragraph's "Only the freely licensed Freedoom data is bundled"
  becomes "Waddle includes no game data. Freedoom is a free download from
  the Freedoom project's own release". "Data", not "content": the app still
  carries Freedoom's title-screen art (on the Get tile) and the glyphs its
  icon and wordmark are drawn from, so "no game content" would be untrue.
- **"Every map set is a game"** loses one word: "already paired with the
  right base game" becomes "paired with the right base game". On a new
  install a megawad can now be imported before there is any base game; it
  lands unpaired and is paired when its base arrives (Get Freedoom, or an
  import), so "already" was not true in that order.

The promotional text (§3) changes with it: the opener "Freedoom out of the
box" is replaced by "Play the WADs you own." and the rest stands (126
characters of 170). The first draft opened "Get Freedoom free in one tap -
or import the WADs you already own."; the owner asked on 2026-12-04 for
something generic that does not name Freedoom. The new line is true of the
build that still bundles Freedoom too, so unlike the first draft it would
mislead nobody if it went live early; it is still entered only when the
owner dispatches the listing workflow.

**Revised 2026-09-23 for version 1.2.** The Games and Files rework
(`docs/superpowers/specs/2026-09-16-games-and-files-design.md`) removed
presets: an imported map set is now a game on the shelf, paired to a base at
import, and add-ons and patches are attached on a game's page. The intro's "a
preset system" is gone, and the **Presets** paragraph is replaced by **Every
map set is a game**, which describes the same capability (load order,
compatibility level, saves per game) under the model that now ships. It says
"map set", not "mod", on purpose: a PWAD without maps and a DeHackEd patch do
not become games (`LibraryService` creates one only for a map set), so "every
mod" would promise something import does not do.

## 5. Keywords (100 chars max)

**Canonical text: [`listing/keywords.txt`](listing/keywords.txt)** — `doom,wad,fps,retro,source port,freedoom,boom,classic` (52 chars; room for more — candidates: `megawad`, `shooter`, `90s`).

## 6. URLs

- **Support URL:** https://github.com/tylervick/waddle/issues — the issue
  tracker, not the repo root: it is where a user with a problem should
  actually land, and it is what the live ASC record has been set to
  (reconciled 2026-07-30). The repo is **public**, which is what the GPL
  source-availability requirement needs — though "public repo" alone is not
  the whole of it: compliance is about the *corresponding* source for the
  binary actually shipped, so the release process still has to put the
  submitted build's commit, its build materials and the licence notices
  within reach. That is gated by the "GPL posture check" in
  `docs/app-store/submission-checklist.md`, not by this line.
- **Marketing URL (optional):** same repo, or none.
- **Privacy Policy URL:**
  https://github.com/tylervick/waddle/blob/main/PRIVACY.md — `PRIVACY.md`
  at the repo root (decided 2026-07-18). The app collects nothing on its
  own, and the one thing it can send the developer is an anonymous crash
  report the player chooses to send (#750), which is the label's and
  `App/PrivacyInfo.xcprivacy`'s one entry: Crash Data, not linked to the
  player. The policy says both in plain language.

## 7. Category

- **Primary:** Games → Action
- **Secondary:** none (optional; Games → Adventure would fit if desired)

## 8. Age-rating questionnaire

These are the answers for the **current (2025) questionnaire**, which the
App Store Connect API exposes as the 29-field `ageRatingDeclaration` on
the app's `appInfo`. Every field below has either a documented answer or
an explicit "leave unset" decision, so the form can be filled straight
from this table without re-deriving anything at the form. Rows are
grouped in the order the ASC questionnaire presents them.

Reading the **Answer** column:

- Frequency fields are three-state: **`NONE`, `INFREQUENT`,
  `FREQUENT`**. Use those if writing via the API — `INFREQUENT_OR_MILD`
  and `FREQUENT_OR_INTENSE` are still accepted but are **deprecated**
  (App Store Connect API 4.1 release notes). The Answer column below
  spells them the long way (Infrequent/Mild, Frequent/Intense) to match
  the questionnaire's own prose; they mean `INFREQUENT` and `FREQUENT`.
- Yes/No fields are booleans in the API (`true`/`false`).

### In-app controls

| Questionnaire item | API field | Answer | Rationale |
|---|---|---|---|
| Parental Controls | `parentalControls` | **No** | The app ships no parental-control feature of its own, and there is nothing to gate: no purchases, no accounts, and no network use but a download the player asks for and a crash report the player chooses to send (#750). OS-level Screen Time still applies, but that is not the app offering controls |
| Age Assurance | `ageAssurance` | **No** | No age gate, age estimation, or ID check anywhere in the app |

### Capabilities

| Questionnaire item | API field | Answer | Rationale |
|---|---|---|---|
| Unrestricted Web Access | `unrestrictedWebAccess` | **No** | The app embeds no browser or web view and shows no web content. Its network requests are a download of one https link the player pastes (Add → From a Link…, #500), whose bytes go straight to the importer and are refused if they are a web page, the Get Freedoom download (#552), and one POST of a crash report when the player taps Send (#750), whose answer is a status and is never shown. The owner reviews this answer before the first submission that ships #500, and again if the in-app web view (#501) ever ships, which would make it **Yes** |
| User-Generated Content | `userGeneratedContent` | **No** | Imported WADs are local files the user chooses; they stay on device and are never uploaded, shared, or hosted, so no user's content can reach another user |
| Social Media | `socialMedia` | **No** | No feeds, profiles, follows, or sharing |
| Age-Restricted Social Media | `socialMediaAgeRestricted` | **No** | N/A — follows from Social Media = No |
| Messaging and Chat | `messagingAndChat` | **No** | No chat, no comments, no networked or local multiplayer (the port exposes no netgame surface) |
| Advertising | `advertising` | **No** | No ads and no ad SDKs; `App/PrivacyInfo.xcprivacy` declares no tracking, and its one collected data type is the crash report a player chooses to send, used only to fix crashes |

### Mature themes

| Questionnaire item | API field | Answer | Rationale |
|---|---|---|---|
| Profanity or Crude Humor | `profanityOrCrudeHumor` | **None** | Freedoom's text, level names, and art contain none |
| Horror or Fear Themes | `horrorOrFearThemes` | **None** | Monster combat is declared under fantasy violence; Freedoom adds no horror framing, jump scares, or dread-building presentation of its own |
| Alcohol, Tobacco, or Drug Use or References | `alcoholTobaccoOrDrugUseOrReferences` | **None** | No such content or references |

### Medical or wellness

| Questionnaire item | API field | Answer | Rationale |
|---|---|---|---|
| Medical or Treatment Information | `medicalOrTreatmentInformation` | **None** | Medkit and stimpack pickups are an abstract score mechanic, not medical or treatment information |
| Health or Wellness Topics | `healthOrWellnessTopics` | **No** | The app presents no health, fitness, nutrition, or wellness content |

### Sexuality or nudity

| Questionnaire item | API field | Answer | Rationale |
|---|---|---|---|
| Mature or Suggestive Themes | `matureOrSuggestiveThemes` | **None** | — |
| Sexual Content or Nudity | `sexualContentOrNudity` | **None** | Freedoom's sprites and art contain none |
| Graphic Sexual Content and Nudity | `sexualContentGraphicAndNudity` | **None** | Distinct API field from the row above (the form asks the graphic variant separately); same answer for the same reason |

### Violence

| Questionnaire item | API field | Answer | Rationale |
|---|---|---|---|
| Cartoon or Fantasy Violence | `violenceCartoonOrFantasy` | **Frequent/Intense** | Core gameplay: shooting fantasy monsters (Freedoom's demons-replacement bestiary), pixelated gibs |
| Realistic Violence | `violenceRealistic` | **Infrequent/Mild** | Conservative. Combat is against fantasy creatures in low-res 1993-era sprites, but a few enemies read as humanoid and blood is depicted. Infrequent/Mild and None both land the app at 13+, so the cautious answer costs nothing — see the outcome note below before ever raising this one |
| Prolonged Graphic or Sadistic Realistic Violence | `violenceRealisticProlongedGraphicOrSadistic` | **None** | Combat is instantaneous hitscan/projectile fire against monsters; nothing is prolonged, torture-themed, or sadistic |
| Guns or Other Weapons | `gunsOrOtherWeapons` | **Frequent/Intense** | New field, and the only new one that is a real judgement call. This is a first-person shooter: a gun-shaped weapon (pistol, shotgun, chaingun, rocket launcher) is drawn on screen for essentially all of playtime and firing it is the primary verb. "Infrequent" would be indefensible regardless of how stylised the 1993-era sprites are, and under-declaring it would contradict the Frequent/Intense fantasy-violence answer directly above it |

### Chance-based activities

| Questionnaire item | API field | Answer | Rationale |
|---|---|---|---|
| Gambling | `gambling` | **No** | No real-money gambling, wagering, or casino content. (Split from Contests in the current questionnaire — both are answered) |
| Simulated Gambling | `gamblingSimulated` | **None** | No slot, card, or casino minigames; nothing simulates wagering |
| Contests | `contests` | **None** | No contests, sweepstakes, tournaments, or leaderboards; there is no Game Center integration |
| Loot Boxes | `lootBox` | **No** | No purchases of any kind and no randomized-reward mechanic — item pickups sit at fixed, level-designer-placed positions |

### Situational and administrative fields

| Questionnaire item | API field | Answer | Rationale |
|---|---|---|---|
| Kids Age Band | `kidsAgeBand` | **Leave unset** (`null`) | N/A — the app is not and never was Made for Kids (`isOrEverWasMadeForKids` = `false`) |
| Developer age-rating info URL | `developerAgeRatingInfoUrl` | **Leave unset** | Optional. Nothing here needs an explanation beyond the App Review notes in §11 |
| Age rating override | `ageRatingOverride` (deprecated) | **NONE** | Already `NONE` on the record. Take the computed rating rather than forcing one |
| Age rating override (V2) | `ageRatingOverrideV2` | **NONE** | Same — no manual override; 18+ / Unrated overrides do not apply |
| Korea age rating override | `koreaAgeRatingOverride` | **NONE** | Already `NONE`; no Korea-specific override needed |

**Expected resulting rating: 13+ on iOS/iPadOS 26 and later**, unchanged
by the newly answered fields. Under the 2025 tiers (4+/9+/13+/16+/18+)
each of the app's three non-`None` answers maps to 13+ on its own:
frequent cartoon or fantasy violence, frequent guns or other weapons, and
infrequent realistic violence are all 13+ descriptors. So answering
`gunsOrOtherWeapons` at Frequent/Intense — the honest answer for a
shooter — does **not** push the app above 13+, and the earlier "accept a
higher tier if it resolves there" hedge is no longer expected to be
needed (17+, which that note named, is not even a tier any more). If the
form still computes higher, accept it.

**13+ is not what every device shows.** Apple states that "age ratings
for an app may vary based on the OS version": the 4+/9+/13+/16+/18+
tiers apply on iOS/iPadOS 26 and later, while devices on earlier OS
versions are shown a *legacy* rating, listed in App Store Connect under
"Operating Systems Earlier than Version 26". Expect the legacy value to
be **12+** — that is what GenZD shows in the storefront today on the same
Frequent/Intense fantasy-violence profile (see the table below) — but
read the actual pair off ASC after submitting the questionnaire rather
than trusting that inference. Both values are ours; don't be surprised by
the 12+ when it appears.

The one answer that *would* move the result is `violenceRealistic`:
frequent realistic violence is an 18+ descriptor. Keep it at
Infrequent/Mild — the gun-shaped-weapons concern that originally
motivated that answer now has its own dedicated field.

### Shipped content vs. imported content

Users importing their own WADs does not raise the rating: rate the
content the app ships. Verified against comparable apps on 2026-07-30
via the iTunes lookup API (tier labels are the legacy ones the storefront
API still reports; 12+ maps to 13+ under the 2025 tiers):

| App | Ships game content? | Rating | Declared descriptors |
|---|---|---|---|
| Delta | No — user supplies all ROMs | **4+** | none |
| PPSSPP | No | **4+** | none |
| Provenance | No | **9+** | Infrequent/Mild Cartoon or Fantasy Violence |
| RetroArch | Some free/homebrew | **9+** | Infrequent/Mild Cartoon or Fantasy Violence, Infrequent/Mild Profanity |
| GenZD | No — "does not include content" | **12+** | **Frequent/Intense Cartoon or Fantasy Violence**, Infrequent/Mild Horror, Profanity, Mature/Suggestive |

Two things follow, and they matter more than the raw numbers:

- **The precedent is inconsistent, so don't lean on it.** Delta and GenZD
  are structurally identical — neither ships a single byte of game
  content, both run whatever the user side-loads — yet Delta is 4+ with
  no descriptors and GenZD declares Frequent/Intense fantasy violence.
  Both are approved and shipping. Apple is clearly not enforcing one line
  here, so "app X got away with Y" is not a defence for anything.
- **Waddle can't take Delta's route regardless.** Delta's 4+ is only
  available to an app that ships nothing. Waddle bundles Freedoom, so
  there *is* shipped content, and it has frequent fantasy violence and
  guns in it. 13+ is the floor for us on the shipped content alone,
  independent of what anyone imports.

GenZD is the closest comparable — same idTech 1 engine family, same
"import WADs via the Files app" model — and it lands at 12+ (≙ 13+)
while declaring Frequent/Intense fantasy violence. That is our exact
profile, which corroborates the 13+ expectation above.

Note that GenZD also declares infrequent horror, profanity, and
mature/suggestive themes despite shipping no content — i.e. it rates for
*anticipated* user content rather than shipped content. §8 does not
follow that posture, and it costs nothing either way: all three of those
descriptors top out at 13+, so adopting GenZD's answers wholesale would
not change our result. Only `violenceRealistic` at Frequent would.

### Nothing bundled (#505): the rating stays 13+

**Owner's decision, 2026-11-28: keep 13+.** From the release that removes
Freedoom from the bundle, the "Waddle can't take Delta's route" bullet above
no longer holds as written: the app ships no game content, so the 4+ an app
that ships nothing can claim is open to it. The reasons not to take it, and
to leave every answer in this section as it is:

- **The rating describes what the app puts in front of a new player.** The
  first thing on a new install's shelf is a tile with Freedoom's title
  screen and a Get button, and one tap later the player is in a game with
  frequent fantasy violence and guns. The app names that game, shows its
  art and fetches it itself; that it arrives by a 24 MB download and not in
  the bundle does not change what a parent choosing by the rating gets.
  Rating for it is the honest answer, and it is the same answer as before,
  so nothing a player sees on the store page moves.
- **It keeps Guideline 4.7.5 from attaching.** 4.7 covers apps that "offer
  to download games", and the Get Freedoom tile is one such offer (see the
  note below; it offers exactly one, freely licensed, game). 4.7.5 asks
  such an app to flag software that exceeds its age rating and gate it
  behind an age mechanism. Rated 13+ for Freedoom, the one game the app
  offers does not exceed the app's rating, so there is nothing to flag or
  gate, and `ageAssurance` and `parentalControls` stay No. Rated 4+, the
  same tile would be an offer of software above the app's rating.
- **Nothing in the questionnaire changes.** The answers above
  (`violenceCartoonOrFantasy` Frequent/Intense, `gunsOrOtherWeapons`,
  `violenceRealistic` Infrequent/Mild, `unrestrictedWebAccess` No) were
  written from Freedoom's content and still describe it. No answer is
  re-entered for this release, and the computed rating does not move.

What players import is still not rated for, as before.

**The Get Freedoom tile and 4.7 (#552, #505).** The paragraph below was
written before the tile existed and lists "an example download such as
Freedoom's" among the things that cross from "the player brings a file"
into "the app offers software". The tile is that, on purpose, and is kept
to the narrowest form of it: one named game, freely licensed, from its
project's own release, its size shown before the tap, checked against a
hash the app ships, with no list, no search and no web view. The age
rating is the part of 4.7 that bears on it, and the bullets above answer
it. A second offered game, a list of sources, or a browser would re-open
this.

**The one thing that would genuinely change this analysis** is adding an
in-app WAD browser or catalog. Guideline 4.7 covers emulator apps that
"offer to download games", and 4.7.5 then requires the app to flag
software exceeding its age rating *and* to gate it behind a verified or
declared-age mechanism — which would flip `ageAssurance` and
`parentalControls` from No to a feature we'd have to build. Import via
the system Files app is the user bringing their own file to the app, not
the app offering software, so 4.7 does not attach.

**Import from a link (#500) is read the same way, and the owner judges
that reading before submission.** Add → From a Link… is an empty field:
the player pastes or types an https link they found themselves, and the
app downloads that one file and hands it to the same importer Files uses.
The app names no site, lists no games, suggests no links, and shows no web
content (a link that returns a page is refused, not displayed). So the
player still brings their own file, only by link instead of through Files;
the app offers no software, and 4.7 does not attach. What would cross the
line is the app *offering* something: a browser or web view (#501), a
built-in or suggested list of sources (#502), or an example download such
as Freedoom's. Re-open this section, and `unrestrictedWebAccess` above,
before any of those ships.

## 9. Export compliance

The app implements no encryption. Its network connections are HTTPS
requests through `URLSession`: a download the player asks for (#500, #552)
and a crash report the player chooses to send (#750);
that is the operating system's encryption, which is exempt. The only
cryptography linked is Apple's OS frameworks (and a SHA-1 file hash for
deduplication, which is exempt hashing, not encryption).
`ITSAppUsesNonExemptEncryption = NO` stays correct.

- "Does your app use encryption?" → **Yes** (conservative: OS-provided
  HTTPS capability exists via frameworks) → "Does your app qualify for any
  of the exemptions?" → **Yes — only uses encryption within Apple's
  operating system / exempt purposes.**
- Algorithm question: **"None of the algorithms mentioned."**
- Recommend also setting `ITSAppUsesNonExemptEncryption = NO` in
  Info.plist so the question never blocks a build upload.

## 10. Copyright line

> © 2026 Tyler Vick; engine GPL-2.0

(Engine lineage: Woof! © its contributors, descending from Boom/MBF/id's
GPL release — all GPL-2.0; full attribution is in the app's About screen
and the repo's COPYING.)

## 11. App Review notes

**Canonical text: [`listing/review-notes.txt`](listing/review-notes.txt).**

**Revised 2026-09-23 for version 1.2:** "WAD library, import pipeline,
preset system" became "game library, import pipeline" — presets no longer
exist in the app, and a reviewer should not go looking for one.

**Rewritten 2026-08-28 after the Guideline 4.3(a) rejection.** The version
entered on 2026-08-13 opened by calling the app "a GPL source port of the
classic Doom engine (Woof!/Boom lineage)" and closed that paragraph with
"Comparable approved apps: GenZD, RetroArch." Both lines were written to
pre-empt Guideline 5.2 and 2.5.2 questions, and read to a reviewer weighing
4.3(a) as a declaration that the app duplicates apps already on the store.
See `docs/learnings/app-review-notes-argue-the-wrong-guideline.md`. The
notes now lead with the product and name no other app; every substantive
disclosure below is retained, because each still closes a gap a reviewer
would otherwise have to resolve by guessing:

- **Data, not code.** A source port that loads user files sits near
  Guidelines 4.7 and 2.5.2. Saying plainly that WADs and DeHackEd patches
  are interpreted data pre-empts the question rather than waiting for a
  rejection to raise it.
- **Import is not exercisable.** "Bring your own WADs" is a headline claim
  in §4, but a reviewer has no `.wad` on the device. The note makes clear
  the app is fully evaluable without one. If a sample is ever wanted,
  App Store Connect supports review attachments
  (`appStoreReviewAttachments`); none is attached today.
- **The cheat keyboard is invisible.** The four-finger tap is documented
  only in source comments — there is no in-app hint surface — so a
  reviewer who found it by accident would be looking at an undisclosed
  hidden gesture.

The diagnostics export deliberately gets no paragraph here: `AboutView`
already discloses it in-app ("Nothing leaves your device unless you share
this file"), which is stronger than a note. The app's one use of the
network, a download of a link the player pastes (#500), is disclosed in the
notes' licensing paragraph, because a reviewer who finds Add → From a Link…
should not have to guess whether the app fetches anything else.

**Added 2026-11-26 for the Get Freedoom tile (#552).** The app's second use
of the network is the shelf's Get Freedoom tile, there only while the
library has no Freedoom (so not on a build that still bundles it; #505
stops bundling it). A tap on **Get** downloads one file from github.com,
the Freedoom 0.13.0 release zip (GitHub answers with a redirect to its own
download server, `release-assets.githubusercontent.com`, which gets the same
request; the pin is checked on the bytes that arrive, so the redirect cannot
change the file), through the same `LinkDownloader` and so
with the same request headers (`LinkDownloader.requestHeaders`: User-Agent
`Waddle`, Accept-Language `*`, no cookies, no cache), and refuses it unless
its SHA-256 matches the one the app ships. The notes' licensing paragraph
says so, and that the tile shows the 24.1 MB size before the tap, which is
what Guideline 4.2.3(ii) asks of an app that downloads resources it needs.
How the notes' demo steps change once Freedoom is no longer bundled is
#505's question 3, not this note's.

**DRAFT 2026-11-28 for the release that stops bundling Freedoom (#505), for
the owner's approval before anything is uploaded.** Two paragraphs of the
notes change:

- **The demo steps.** "Tap the Freedoom Phase 1 tile" was true only while
  the game was in the bundle. A reviewer on a clean device now finds one
  tile, **Freedoom**, with **Get**; the notes say to tap it first, how much
  it downloads (about 24 MB, and that the tile shows the size before the
  tap, which is Guideline 4.2.3(ii)'s wording turned into an instruction),
  what appears afterwards, and what happens with no network: the tile
  looks the same until Get is tapped, then reads "You're offline" with a
  notice, and Get retries (the first draft said "the tile says so", which
  a reviewer would read as a state visible before any tap). The tile's
  subtitle is quoted as the app draws it, "Free · 24.1 MB". Guideline 2.1
  asks for "full access" and whatever "resources … might be needed to
  review": a reviewer who is not told about the download sees an app with
  nothing to play. No review attachment is added: the path is two taps and
  needs nothing the reviewer does not have. If a reviewer's network blocks
  github.com, the fallback is an attached screen recording
  (`appStoreReviewAttachments`); none is prepared.
- **The licensing paragraph** now opens "the app bundles no game data" in
  place of "only the freely licensed Freedoom game data is bundled", and
  says the tile is there "while the library lacks Freedoom" (it is also
  offered when one of the two games has been deleted).

Not in the notes, deliberately: what an updating player sees (their games
kept with no download, or, for one who skipped a release, their tiles
marked "Needs download · 24.1 MB" and a tap offering the same download). A
reviewer installs clean and cannot reach either, and the notes say only what
they will meet.

Kept as they were, deliberately: the opening product paragraph, and no
comparison to any other app
(`docs/learnings/app-review-notes-argue-the-wrong-guideline.md`). The notes
describe the download as what it is and do not argue a guideline. About
2,300 of 4,000 characters.

## 12. Screenshots

Captured by `Scripts/capture-screenshots.sh` into
`docs/app-store/screenshots/<device>/` (see the script header for how).

**Slot 3 (`02-library.png`) re-captured 2026-12-16 for version 1.7, in the
three sets that still showed "Bundled".** 1.7 stops bundling Freedoom (#505,
#565), so Settings › Files reads "28.8 MB · Imported" for both Freedoom files,
and the old shot showed a label the app no longer has. All three were captured
from `5210576` (the 1.7 freeze) with `Scripts/capture-screenshots.sh`, on
simulators made for the capture and deleted after it, and only
`02-library.png` was replaced in each:

- `iphone-6.9` and `ipad-13` (iOS 27.0). The new shots show Files as a column
  beside the shelf, which is how the app has drawn it on wide windows since 1.5.
- `iphone-duo-inner` (iOS 27.1, `capture duo-inner` with
  `WADDLE_DUO_POSE_HOOK=Scripts/duo-pose-device-hub.sh`), at the same
  2853x2007 and the same layout as the shot it replaces. The test took all
  seven host shots and then hung in `xcodebuild` without finishing; the
  run was stopped and the shots exported with `capture-screenshots.sh export
  duo-inner`.

The other slots were re-shot in the same runs and not committed: none shows a
Freedoom label, and slots 1 and 5 of the two required sets stay the 1.1 shots
on purpose (below). The closed Duo's (`iphone-duo/02-library.png`) was already
replaced on 2026-11-28 from #505's own capture run (workflow run 46218801091).

**Re-captured 2026-09-23 for version 1.2 — four slots of six.** The Games and
Files rework shipped after the 1.1 set was taken, and three of its shots
photographed screens that no longer exist: slot 3 was the Manage screen, slot 4
the New Preset editor, and slot 2 a shelf whose toolbar still had the Manage
door instead of Add. Slots 2, 3, 4 and 6 are new in both device sets.

**Slots 1 and 5 (in-game, automap) are still the 1.1 shots, on purpose.** On
the iOS 27 simulators the re-capture drew the engine into only part of the
screen, with the shelf showing through beside it, on both the iPhone and the
iPad. The 1.1 shots of the same flow on iOS 26 fill the screen, and the
in-game overlay has not changed since, so they still show the shipping UI.
Whether the partial render is a real iOS 27 bug or an artefact of the capture
forcing landscape under XCUITest is not yet known — check on a device before
the next re-capture replaces them.

Slot 4 no longer builds a modded game by duplicating a base and renaming it.
Importing SCYTHE.WAD already puts a SCYTHE game on the shelf, paired with
Freedoom Phase 2 (spec §2.1), and that is the story §4 tells, so the shot is
that game's page. The duplicate-and-rename path also stalled on iOS 27: the
tap on the copy's name never raised the Rename alert.

Two capture fixes came out of this. The iPhone simulator had to be recreated,
because an Xcode upgrade left only iOS 27 simulators and "iPhone 17 Pro Max"
was not among them, although its device type still was;
`capture-screenshots.sh` now creates it on demand, as
`ensure-ipad-simulator.sh` already did for the iPad. And the game page is
scrolled by dragging inside its own collection view: the shared `scrollTo`
swipes the whole app, and in forced landscape those swipes left the page at the
top. The WADs came from `/idgames` (`levels/doom2/megawads/scythe.zip`,
`levels/doom2/Ports/megawads/{sunlust,eviternityii}.zip`), unpacked into the
layout the script expects.

**Re-captured 2026-09-16 for version 1.1 (#127).** The 1.0 set photographed
the retired two-tab shell; every shot in both device sets was replaced with
the shelf UI that ships in build 247. Filenames are unchanged and now describe
their slot rather than their screen (`01-play-tab.png` is the shelf) — they are
upload identifiers, and renaming them would churn the pinned slot order for no
gain.

**A full 6-for-6 swap cannot upload before it deletes.** An
`appScreenshotSet` holds at most **10**, so committing six new shots into a set
that still holds six old ones fails the fifth with `409
STATE_ERROR.SCREENSHOT_TOO_MANY`. That inverts the usual rule of committing the
new asset before deleting the old one. It is safe here only because a new
version's sets are *copies*: version 1.1's sets (`d70a30ed`, `6a46bc10`) are
distinct ids from released 1.0's (`14c9f827`, `075b4a2b`), so deleting from the
former cannot touch the live listing. Confirm that id distinction before
deleting anything.

**Re-captured 2026-07-30** against the reworked UI (#8/#9/#10). The
original 2026-07-18 set photographed the retired loadout grid and the
pre-rework library and has been replaced wholesale; two files were renamed
to match what they now show (`01-loadout-grid.png` → `01-play-tab.png`,
`03-loadout-editor.png` → `03-preset-editor.png`).

**Re-captured 2026-07-31** for #31, which renamed the preset editor's
navigation title from "New Loadout" to "New Preset". Slot 4 photographs
that title, so both device sets were re-shot. Slot 4 is the only shot that
changed by design; the remaining deltas are the status-bar date (iPad, all
shots) and a ~130 px in-game HUD counter caught on a different frame
(slots 1 and 5).

One exception is worth an eye before the next App Store Connect upload:
iPhone slot 2 now renders the below-the-fold Base Games tiles washed out,
where the 2026-07-30 shot had them fully saturated (~16% of the frame, all
of it below y=986; the iPad slot 2 is unaffected because all three
sections fit above the fold there). It reproduced pixel-identically across
two independent capture runs, so it is deterministic under the current
build rather than a settle-time flake, and #31's diff is five string
literals with nothing in a rendering path — it does not originate there.
Cause not yet identified; most likely an OS/runtime difference against the
scroll edge effect under the floating tab bar.

| Slot | Shot | File |
|------|------|------|
| 1 | In-game (Freedoom Phase 1, touch overlay) | `05-ingame.png` |
| 2 | Shelf — Continue hero over the game grid, TITLEPIC tile art | `01-play-tab.png` |
| 3 | Files (Settings → Files) — grouped into Base games / Map sets / Add-ons | `02-library.png` |
| 4 | Game page — SCYTHE, a map set paired with Freedoom Phase 2 at import: its TITLEPIC beside the title and Play, the Base game section beneath | `03-preset-editor.png` |
| 5 | Automap | `06-automap.png` |
| 6 | Control Feel sheet | `04-control-feel.png` |

Slot 2 is shot at the top of the shelf — what a user sees on launch.

**EXIF orientation (fixed 2026-07-30 — do not reintroduce).** `sips
--rotate 270`, which the export step uses to right the portrait pixel
buffer XCUIScreen hands back, rewrites the raster *and* leaves an EXIF
Orientation tag of 8 ("rotate 90° CCW") behind. The pixels are already
upright, so anything that honours EXIF rotates them a second time. Git,
GitHub and Preview all ignore the chunk, so the files look correct
everywhere you would normally check — but **App Store Connect honours it**
and stored the first upload sideways, reporting the dimensions transposed
(1320×2868 for a 2868×1320 file) while still returning
`assetDeliveryState: COMPLETE` with no errors. The export step now strips
the chunk (lossless — IHDR and IDAT are untouched). When uploading, verify
by rendering the asset back from its `imageAsset.templateUrl`: `COMPLETE`
is not evidence the image is the right way up.

**Creative assets** (product page header and search-results image, iOS 27 and
later) are separate from the screenshots and live in
`docs/app-store/creative-assets/`: `product-page-header.png` (3840×1646) and
`search-results.png` (3840×2560), drawn by `Scripts/build-creative-assets.py`.
The header is the wordmark on Freedoom's BRICK9 wall over its NUKAGE1
liquid, read from the pinned `freedoom1.wad`; the search image is the automap
in `screenshots/ipad-13/06-automap.png`, traced into the script.
Re-capturing that screenshot does not change them. Not
uploaded as of 2026-12-14. The rules they are held to, and what is still
unchecked, are in
`docs/learnings/app-store-creative-assets-are-held-to-4-plus.md`.

Device classes:

- **iPhone 6.9" (required):** iPhone 17 Pro Max simulator — 2868×1320
  landscape.
- **iPad 13" (required for iPad):** iPad Pro 13-inch (M4) simulator —
  2752×2064 landscape. (The pre-existing "iPad (A16)" simulator is
  11-inch class and cannot produce 13-inch-class images, so the script
  creates the 13-inch device on demand.)
- **iPhone Duo (required from April 2027):** iPhone Duo simulator, closed —
  2034×1398 landscape, the outer display. Captured on CI, not on a
  developer's Mac; see "The Duo set" below.

**iPadOS 26 windowing (fix landed in Plan 4 Task 7b; re-verified
2026-07-30):** the owner decided at the gate to fix windowed-mode support
rather than ship it as a limitation. The app now supports portrait + both
landscapes on iPhone and all four orientations on iPad
(`UIRequiresFullScreen` removed), and in iPadOS 26's default Windowed Apps
mode it opens upright and playable in a resizable window; mid-session
rotation and live window resizing re-letterbox the game without crashing
(the engine-side half of the fix is an `SDL_HINT_ORIENTATIONS` hint in
`woof_ios.c`, without which SDL locked sessions to landscape). The App
Review notes state this support, and that statement still holds.

**The Settings workaround survives the fix, for a different reason.** The
2026-07-18 notes predicted that re-running the capture script would no
longer need the switch to Settings → "Full Screen Apps". That prediction
was tested on 2026-07-30 and is wrong. The fix does remove the old
failure — the app no longer lands sideways in a letterboxed portrait
window — but in Windowed Apps mode iPadOS draws a window-resize grabber
over the app's bottom-right corner, and it does not fade (still in frame
minutes after launch, on an otherwise clean full-screen Play tab). It has
no place in a marketing shot, so the script's
`test0_ConfigureIPadFullScreenMode` step still flips the simulator to
Full Screen Apps before capturing. Historical note, since it no longer
applies: at the original capture the app was landscape-only and
`UIRequiresFullScreen`, and Xcode warned that the latter "will soon be
ignored; support for all orientations will soon be required" — which is
what motivated fixing this properly.

### iPhone Duo screenshots and the product-page badge (#361)

**Read on 2026-11-20 from Apple's public pages and, read-only, from the App
Store Connect API. The web UI's media section has not been looked at.** On
that date Waddle had no Duo screenshot set, captured or uploaded. A set has
since been captured and an upload path written (#409, "The Duo set" at the end
of this section); **the listing still has none.**

**Apple documents an iPhone Duo screenshot set.**
[Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
lists "iPhone Duo" as the first entry under iPhone, with four accepted sizes:

| Display | Portrait | Landscape |
|---------|----------|-----------|
| Outer | 1398 × 2034 | 2034 × 1398 |
| Inner | 2007 × 2853 | 2853 × 2007 |

The page does not say whether a set needs both displays or either one, and
gives no count beyond the general "up to 10 screenshots per device size".

**It is not required today, and Apple says it will be from April 2027.** Two
Apple pages give that date and they differ on scope. The specifications entry
has no "Requirement" line. Its note reads:

> Starting in April 2027, screenshots will be required for any app using the
> iOS 27.1 SDK or later.

The same page's "Required device sizes" section does not list the Duo. It
names two: "At least one screenshot for iPhone with Dynamic Island (medium
display)" and, for an iPad app, "At least one screenshot for iPad 13-inch
display".

Apple's news post of 2026-10-05,
[Prepare and submit your apps for iPhone Duo](https://developer.apple.com/news/?id=kkphp5qo),
states it with no SDK condition:

> Starting April 2027, any apps or games submitted will need to include
> screenshots for iPhone Duo.

Plan on the broader reading: every submission from April 2027. The difference
does not matter for Waddle, which meets the narrower condition too: every
workflow that builds it, `testflight.yml` included, pins
`XCODE_VERSION: "27.1"`, so the store binary is built against the iOS 27.1
SDK. Neither page gives a day in April.

**Apple documents a badge, and submitting Duo screenshots is what earns it.**
Three Apple pages say so, in nearly the same sentence. The specifications page:

> When you submit iPhone Duo screenshots in App Store Connect, your App Store
> product page will display a badge to let people know your app is made for
> iPhone Duo.

[Three steps to make your app shine on iPhone Duo](https://developer.apple.com/iphone-duo/prepare/),
under "Go further: Stand out on the App Store", and the news post above,
under "Submit your app", end the sentence "…your app is optimized for iPhone
Duo" instead. No other condition is stated on any of the three: no review
step, no capability and no Info.plist key. None gives the badge's wording or
shows it, so the "Made for iPhone Duo" label that third-party guides quote is
not Apple's text as far as these pages go. The second and third also mention
a "new preview tool in App Store Connect" that shows how assets look on iPhone
Duo.

**The App Store Connect API documents no Duo display type.**
[`ScreenshotDisplayType`](https://developer.apple.com/documentation/appstoreconnectapi/screenshotdisplaytype)
lists 33 values and none names the Duo. The iPhone ones are `APP_IPHONE_67`,
`_65`, `_61`, `_58`, `_55`, `_47`, `_40` and `_35`. The page renders only with
JavaScript; the values were read from
[its JSON](https://developer.apple.com/tutorials/data/documentation/appstoreconnectapi/screenshotdisplaytype.json).
The read-back below agrees, and shows where the Duo slot lives instead.

**Pages checked that say nothing about Duo screenshots or a badge:**
[Creating Your Product Page](https://developer.apple.com/app-store/product-page/)
and the
[App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
(neither contains the word "Duo"), the Tech Talk
[Prepare your app for iPhone Duo](https://developer.apple.com/videos/play/tech-talks/111461),
and the forum summary of the
[iPhone Duo group lab](https://developer.apple.com/forums/thread/847644).
[Get ready for iPhone Duo](https://developer.apple.com/iphone-duo/) says
nothing itself and links four asset pages: the specifications page above;
[App Store asset best practices and resources](https://developer.apple.com/app-store/asset-best-practices/),
whose only mention is a banner pointing at the specifications;
[App preview specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications),
which gives the Duo no preview size of its own (it takes the standard iPhone
886 × 1920 and 1920 × 886); and
[Manage your App Store assets](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-your-app-store-assets),
which does not contain the word "Duo". None of the last three mentions a badge
or a Duo requirement.

**App Store Connect read-back, 2026-11-20 (API, GET requests only).** Version
1.5 was `WAITING_FOR_REVIEW`, so it is the version read; it has one
localization, en-US.

- `GET /v1/appStoreVersionLocalizations/{id}/appScreenshotSets` returns two
  sets, the same two as released 1.4: `APP_IPHONE_67` (six screenshots,
  2868×1320) and `APP_IPAD_PRO_3GEN_129` (six, 2752×2064). There is no Duo set,
  and this resource has no way to name one: `ScreenshotDisplayType` in Apple's
  OpenAPI specification (version 4.6.1, file dated 2026-11-18) has the same 33
  values as the reference page.
- **The Duo slot is offered through the asset library API, not through
  screenshot sets.** `GET /v1/appAssetLibraryRefData` lists a placement group
  `IPHONE_DUO_PROFILE` (platform `IPHONE_APP_STORE`, display class
  `IPHONE_DUO`, screen dimensions `2853x2007` and `2034x1398`), and four image
  specs for the `APP_SCREENSHOT` placement type: 1398×2034, 2034×1398,
  2007×2853 and 2853×2007, each an exact size. For the `APP_STORE_VERSIONS`
  feature the `APP_SCREENSHOT` policy allows up to 10 in that group, as in
  every other. An `IMESSAGE_IPHONE_DUO_PROFILE` exists too.
- **Nothing marks it required, and a submission without it was accepted.** The
  reference data carries a maximum per group and no minimum or required flag
  for any group, so the API cannot say "required". The evidence is 1.5 itself:
  built by a workflow pinned to Xcode 27.1, submitted with no Duo screenshot,
  and accepted into `WAITING_FOR_REVIEW`. That matches Apple's pages: not required until
  April 2027. Whether the web UI shows a required marker on the slot was
  not read.
- Waddle's own library (`GET /v1/appAssetLibraries/{appId}/images`) holds 44
  images, every one placed in `IPHONE_DYNAMIC_ISLAND_LARGE_PROFILE` or
  `IPAD_13_PROFILE`. None is in `IPHONE_DUO_PROFILE`.

**What this means for uploading.** A Duo set cannot go into an
`appScreenshotSet`, which has no Duo type. It goes through
`POST /v1/appAssetLibraryImages` and `POST /v1/appAssetLibraryPlacements` with
the `IPHONE_DUO_PROFILE` group, or through the web UI. Until a Duo set is
uploaded the listing earns no badge, and from April 2027 a submission needs
one. The captures in the Duo gallery (issue 357's sweep) carry the debug HUD
and are not store screenshots.

### The Duo set: captured, upload path built, not yet uploaded (#409)

**State on 2026-11-20: six outer-display screenshots are committed in
`docs/app-store/screenshots/iphone-duo/`; nothing has been written to App
Store Connect.** Version 1.5 was `WAITING_FOR_REVIEW` when the work started,
`IN_REVIEW` when the upload path was first dry-run and
`READY_FOR_DISTRIBUTION` by the end of the day, so at no point was there a
version the set could be placed on: `Scripts/upload-screenshots.sh` refuses
all three states. The upload, the read-back and the badge are still owed, on
the next version that reaches `PREPARE_FOR_SUBMISSION`. The inner-display
shots have since been captured (see "The inner display" below).

**What the outer-display shots are.** The same six slots as the other two
sets, under the same filenames, each 2034×1398: the **outer display, in
landscape**. Three of them are in the uploaded set, after the seven
inner-display shots ("The inner display" below has the list).

- *Outer display*, because it is the only one a script can reach. A simulator
  boots closed and nothing Apple ships opens it
  (`docs/learnings/iphone-duo-simulator-traps.md`). The inner display, open and
  half-open, is a second leg run on a Mac where an agent or a person can work
  Device Hub; see "The inner display" below.
- *Landscape*, because that is how the game is played and how the other two
  sets are shot. The app does run in portrait on the closed Duo; a portrait
  shot of it would show a letterboxed game.

**How it is captured.** `Scripts/capture-screenshots.sh capture duo`, which
rotates the closed device from the host with `devicectl device orientation
set` (XCUIDevice does not rotate a Duo), runs the same
`ScreenshotCaptureTests`, and refuses any exported file that is not one of the
four store sizes. It is not part of `all`: the Duo lives on the iOS 27.1
runtime, which runs no other device. Where that runtime is missing, the
**Capture iPhone Duo screenshots** workflow runs the leg on the `xcode-27`
image and uploads the six files as an artifact:

```sh
gh workflow run capture-duo-screenshots.yml --ref <branch>
gh run download <run-id> -n iphone-duo-screenshots -D docs/app-store/screenshots/iphone-duo
```

The workflow fetches the three map sets the shots show from `/idgames` for
that job, checked against pinned SHA-256 sums; they are not cached or
uploaded. Like the other two sets, the build is the Debug configuration with
no debug HUD, label or counter switched on.

The committed set is the artifact of run 44810299766 (2026-11-20, commit
`8d99ff6`), with the XMP packet removed as the script now does (below). Every
file was looked at with its metadata stripped. The in-game and automap shots
fill the display: the partial render that kept slots 1 and 5 of the other two
sets on their iOS 26 captures did not appear on the Duo. The in-game shot
shows the weapon ring's "Weapons" hint over the status bar, which the older
in-game shots predate. No status bar is drawn in landscape on the closed Duo,
so the 9:41 override shows in none of them.

Three things went wrong on the way, and each is now a check rather than a
memory:

- **The first run failed** at "Settings Done missing": on the closed Duo the
  Files back button has no label and is not in the navigation bar.
  `closeSettings` now falls back to the `BackButton` identifier.
- **The second run passed and was wrong.** The same rotate commands left the
  interface portrait; the six shots were upright portrait buffers, and the
  export turned each a quarter turn as it would a landscape one. A green run
  uploaded six sideways images at exactly 2034×1398. The test now asserts the
  interface is landscape after every launch, on every device, and on the Duo
  asks the script to rotate again while the app is frontmost.
- **Removing `eXIf` was not removing the orientation.** XCUIScreen's PNG also
  carries an XMP packet (an `iTXt` chunk) with `tiff:Orientation`, and after
  `sips --rotate` that says 8 as well. `sips` honours it on every later
  conversion, and so did the viewer used to check the shots, which is why
  correct files looked sideways. The export now drops that chunk too. **The
  committed 6.9" iPhone and 13" iPad files still carry it** (they were not
  re-captured here); App Store Connect has stored them the right way up
  through the screenshot-set path, as each upload's rendition check showed.

**How it will be uploaded.** `Scripts/upload-screenshots.sh --device duo`, dry
run by default, or the **App Store screenshots** workflow with `device=duo`.
**Only by name, and only alone.** `--device all`, the script's default and
the workflow's, still means the two required sets and makes no asset-library
call at all; there is no way to ask for the Duo set together with them. That
is the rule until this section records a first successful Duo upload: the
writes are untried, the script runs every Duo check before its first write,
and in a shared run a Duo refusal would have stopped the iPhone and iPad
upload, or a Duo failure would have turned a run red after both required
sets were replaced. Per file it creates an
`appAssetLibraryImage` (category `APP_SCREENSHOTS_AND_PREVIEWS`) in the app's
library, uploads the bytes through the returned `uploadOperations`, commits
with `uploaded: true`, waits for the image to leave `AWAITING_UPLOAD` /
`UPLOAD_COMPLETE`, checks the stored size and a rendition from `templateUrl`,
and then creates an `appAssetLibraryPlacement` (`APP_SCREENSHOT`,
`IPHONE_DUO_PROFILE`) on the version's en-US localization. It pins the order
with `POST /v1/appAssetLibraryPlacementOrderingRequests` and prints the group
as read back.

**None of those writes has been sent to Apple.** The request bodies follow
Apple's OpenAPI specification 4.6.1 and the test suite holds the script to
them, but a schema is not an answer. Expect the first `--apply` to teach
something, run it as `--device duo` on its own against an editable version,
and write what Apple said here. Things the schema leaves open: whether an
image must reach `COMPLETE` before it can be placed, whether the ordering
request is needed at all, and what an image's `fileName` must be unique
against (the script uploads `iphone-duo-<slot>.png`).

**Known gap: library images accumulate.** The script deletes a version's old
Duo *placements* and never an *image*, since an image may be placed on
another version. So each `--apply` adds ten images under the same ten file
names, and a run that fails between an upload and its placement leaves an
image nothing points to. No cleanup was written, on purpose: it would be one
more write never sent to Apple, and the right rule depends on what the first
upload shows — whether an image that was once placed can be deleted or has
to be archived (`AppAssetLibraryImageUpdateRequest` has an `archived`
attribute, and the library already holds twelve `ARCHIVED` images), and
whether a repeated `fileName` is refused, which would make reuse mandatory
rather than tidy. Tracked on issue 409.

**What the reads did establish** (2026-11-20, GET requests only, against
version 1.5; the script's own dry-run path was run against the live API in a
scratch copy with the version-state refusal removed, and it resolved the
library, parsed the reference data and listed the group):

- The app's asset library has the app's id. `GET /v1/apps/{id}/assetLibrary`
  says so, and the script asks instead of assuming.
- **A placement belongs to one version localization; an image can be shared
  by several.** Images on 1.5 carry up to three placements, one
  per version that used them. So replacing a version's Duo set deletes that
  version's *placements* and never an image, which is the opposite of the
  screenshot-set path, where the screenshots themselves are deleted.
- `GET /v1/appStoreVersionLocalizations/{id}/placements` lists a version's
  placements; `filter[placementGroup]`, `include=image` and
  `sort=placementGroupPosition` all work. For 1.5 the Duo group is empty.
- A placement's `state` came back `ACTIVE` or `INACTIVE`. Neither is in the
  specification's `AppAssetLibraryPlacementState` enum, so the script reports
  the state and fails only on `FAILED`.
- `appAssetLibraryImages` has no `sourceFileChecksum`; the commit is
  `uploaded: true` alone.

**Is a set with only the outer display accepted? Not established; nothing
read says it is refused.** Apple's three pages were read again on 2026-11-20
and none says whether a Duo set must cover both displays, or whether
orientations may be mixed. The specifications page gives the general rule
only: at least one screenshot, at most ten, per device size. The reference
data models the Duo as one group, `IPHONE_DUO_PROFILE`, with four
interchangeable image specs, a maximum of 10 and no minimum, no per-spec
count and no "required" flag. That is the same shape as
`IPHONE_DYNAMIC_ISLAND_LARGE_PROFILE`, which lists six specs (three screen
sizes, two orientations each); Waddle fills it with one spec, 2868×1320, and
has shipped that way in five versions (1.0 to 1.4). So the API has no way to say "one of
each display", and a group filled from a single spec is ordinary. Whether
review or the badge asks for more is something only an upload will show.

### The inner display: captured and in the upload set, not yet uploaded (#409)

**State on 2026-11-20: seven inner-display screenshots are committed in
`docs/app-store/screenshots/iphone-duo-inner/`,** and all seven are in the
set `Scripts/upload-screenshots.sh --device duo` uploads, ahead of three
outer-display shots (the owner's choice; the list is at the end of this
subsection). Nothing has been uploaded.

| File | Pose | Size |
|------|------|------|
| the six slots, under the same names as every other set | open flat, held upright, so the window is wide (951×669 pt) | 2853×2007 |
| `07-ingame-half-open.png` | turned a quarter turn and standing half open: the game above the fold, the controls below it (#373; what `listing/whats-new.txt` advertises) | 2007×2853 |

Every file was looked at. Both in-game shots and the automap fill the
display; the partial render that kept slots 1 and 5 of the 6.9" and 13" sets
on their iOS 26 captures did not appear. On the wide window the Files screen
and the game page are a column beside the shelf, not a pushed page, so
`02-library.png` and `03-preset-editor.png` (slots 3 and 4 in the table
above) show the shelf and the column together; that is the app's real layout
there. The status column shows the 9:41 override. Same build as the other
sets: Debug configuration, no debug HUD, label or counter.

**How it is captured.** On a Mac with Xcode 27.1, the iOS 27.1 runtime, Orca
and an unlocked screen:

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.1.0.app/Contents/Developer   # if 27.1 is not the selected Xcode
export WADDLE_DUO_SIMULATOR="<a simulator name of your own>"
mise run bootstrap
Scripts/capture-screenshots.sh prepare duo
WADDLE_DUO_POSE_HOOK=Scripts/duo-pose-device-hub.sh Scripts/capture-screenshots.sh capture duo-inner
```

It took about seven minutes and ran with Device Hub in the background. It
cannot run on CI: the hinge exists only in Device Hub's window.

- **The hinge.** The script asks for a pose by name (`open` before the test,
  `half-open` and `open` again on request from the test, `closed` at the end)
  and runs `WADDLE_DUO_POSE_HOOK` with it. `Scripts/duo-pose-device-hub.sh`
  is that hook: it presses Device Hub's `Open`, `Partially Open`, `Closed`
  and `Rotate Right` buttons by name through `orca computer`, and reads the
  turn back from `devicectl device orientation get`. Device Hub shows a
  simulator's name and never its UDID, and its buttons fold whichever row is
  selected, so the hook presses nothing unless `simctl` knows exactly one
  device by that name, it is the UDID asked for, and exactly one sidebar row
  reads `<name> <iOS version> Simulator` in full
  (`Scripts/test-duo-pose-device-hub.sh`). Give the simulator a name no
  other has. Without a hook the script prints the request and a person
  presses the buttons.
- **The shots come from the host.** The test writes each shot's name to a
  request file and the script answers with `simctl io screenshot
  --display=LCD-1 --mask=ignored`. `XCUIScreen` would return the outer
  display, switched off, at a valid store size.
- **A host shot is RGBA, always.** The store takes no alpha channel and
  `sips` cannot remove one from a PNG without going through JPEG, so
  `Scripts/opaque-png.swift` redraws each shot into an opaque bitmap. Its
  output was compared with its input pixel by pixel: identical. That holds
  only for a shot whose alpha is 255 throughout, as every host shot's was;
  the helper refuses one that is not instead of blending it onto black.
- **The export refuses** a shot that is missing, of the wrong size, still
  carrying alpha, or one flat colour (the inner display of a closed device
  photographs as 2007×2853 px of black). The exact size is also the check on
  the pose: a wide window gives 2853×2007 and a tall one 2007×2853. It is all
  or nothing: shots are rewritten in a staging directory and moved into the
  set only when all seven pass, so a refused export leaves the committed
  files as they were (`Scripts/test-capture-export.sh`).

**What the first runs taught** (four runs; the fourth passed):

- `simctl io screenshot` does **not** follow the active display. With no
  `--display` it takes the outer one even while the device is open.
- A host shot of the *open inner* display comes back upright in both poses,
  so the export turns nothing. (One of the closed outer display is the
  panel's own way up, on its side when the device is in landscape.)
- **XCUITest misreports the open Duo's window.** `app.frame` read 669×951
  while the host photographed the same window 2853×2007 px, wide. The
  capture test's landscape assertion therefore failed on a correctly posed
  device; on this leg the script checks the pose from the host instead.
- On the wide window a game's page is a column closed by `Done`, with no back
  button; `returnToShelf` now handles both.
- The half-open test has to run before the menu test, which seeds a save and
  so replaces the Freedoom Phase 1 tile it taps with the Continue hero.
- None of the test's scrolling steps was needed on the 951×669 pt window.

**Which ten go in the set: chosen by the owner on 2026-11-20.** The group
holds 10 and the two displays give 13. `DUO_SET` in
`Scripts/upload-screenshots.sh` is the list, in store order:

| # | File | Shows |
|---|------|-------|
| 1 | `iphone-duo-inner/05-ingame.png` | In-game, open |
| 2 | `iphone-duo-inner/07-ingame-half-open.png` | In-game, half open (2007×2853, the one portrait file) |
| 3 | `iphone-duo-inner/01-play-tab.png` | Shelf, open |
| 4 | `iphone-duo-inner/03-preset-editor.png` | Game page beside the shelf |
| 5 | `iphone-duo-inner/02-library.png` | Files beside the shelf |
| 6 | `iphone-duo-inner/06-automap.png` | Automap, open |
| 7 | `iphone-duo-inner/04-control-feel.png` | Control Feel |
| 8 | `iphone-duo/05-ingame.png` | In-game, closed |
| 9 | `iphone-duo/01-play-tab.png` | Shelf, closed |
| 10 | `iphone-duo/06-automap.png` | Automap, closed |

Every inner-display shot, the game first and the half-open layout second,
then the closed device's game, shelf and automap. The outer Files, game-page
and Control Feel shots (`iphone-duo/02-library.png`, `03-preset-editor.png`,
`04-control-feel.png`) stay committed and are not uploaded; they repeat inner
ones. The set is exactly at the group's limit, so adding a shot means
removing one. A library image is named for its directory and slot
(`iphone-duo-05-ingame.png` as before, `iphone-duo-inner-05-ingame.png` for
an inner shot). The set mixes both displays and both orientations in one
group; **whether App Store Connect accepts that is not known** and is one of
the things the first `--device duo --apply` records here. It is still
uploaded only by name and alone.

## 13. Decisions log (filled at the user gate)

| Decision | Choice | Date |
|----------|--------|------|
| Final app name | ~~BoomBox: WAD Player~~ → ~~Waddle~~ → **Waddle: WAD Player** — plain "Waddle" is taken on the App Store by another account (§1) | 2026-07-18 → 2026-07-20 → 2026-07-30 |
| Subtitle wording | Approved as drafted ("Play classic Doom WADs") | 2026-07-18 |
| Description tone | Approved as drafted (incl. promotional text and keywords) | 2026-07-18 |
| Age-rating answers confirmed | Approved as drafted (§8 table, 13 items, older questionnaire) | 2026-07-18 |
| Age-rating answers re-confirmed for the 2025 questionnaire | Approved as drafted — full 29-field `ageRatingDeclaration` (§8), incl. `gunsOrOtherWeapons` = Frequent/Intense; target 13+, no override | 2026-07-30 |
| Export compliance answers | Approved as drafted (§9) | 2026-07-18 |
| Privacy policy URL approach | `PRIVACY.md` in repo root (GitHub URL once public) | 2026-07-18 |
| iPadOS windowing | Fix before shipping (support all orientations/windowed mode), not ship-as-limitation | 2026-07-18 |
| License agreement (EULA) | **Apple's standard EULA, by decision** — both ASC license fields deliberately left empty (§14) | 2026-08-15 |

## 14. License agreement (EULA) — decision and basis

**Decision: version 1.0 ships under Apple's standard EULA.** Both App Store
Connect license fields — `betaLicenseAgreement.agreementText` and the
`endUserLicenseAgreement` relationship — are deliberately left empty. Empty is
the setting; it is not an unfilled field.

That distinction is the whole point of recording this. Before 2026-08-15 both
fields were empty because nobody had decided anything, which is
indistinguishable from nobody having gotten to them.

### The question

Apple's standard EULA limits use to devices the user owns or controls and
restricts redistribution. GPL-2.0 §6 says a distributor "may not impose any
further restrictions on the recipients' exercise of the rights granted herein."
That tension is real, and it is not one this repo can engineer around: the
engine is Woof! master (`1462fadc` since 2026-10-03), GPL-2.0 held by its own
contributors, so
relicensing is not an option available to us.

### Why the standard EULA anyway

**Every comparable shipped app uses it.** Checked 2026-08-15 on the live App
Store listings — neither carries a custom licence agreement link, which means
Apple's standard EULA applies to both:

| App | Licence agreement | Price | Engine |
|---|---|---|---|
| [GenZD](https://apps.apple.com/us/app/genzd/id6503916449) | none — standard EULA | **$2.99** | GZDoom (GPL) |
| [RetroArch](https://apps.apple.com/us/app/retroarch/id6499539433) | none — standard EULA | free | libretro (GPL) |

GenZD is the more demanding precedent: GPL engine code sold as a **paid** app.
Waddle is free, so it is strictly less exposed on the point GPL §6 raises.

**A custom EULA would address the wrong layer.** The usual cited precedent is
VLC's 2011 removal, and its resolution is widely misremembered. VideoLAN did
not fix it with a custom agreement — Jean-Baptiste Kempf tracked down 230+
individual developers for personal authorisation and relicensed
libVLC/libVLCcore from GPLv2+ to **LGPLv2.1**, then rebuilt the iOS app on
that; VLC media player itself stayed GPLv2+. The objection was to App Store
distribution *itself* — device binding and DRM — which no EULA text alters. So
a custom EULA buys little here, and the move that actually resolved VLC
(weakening the copyleft) is precisely the one unavailable to us.

### What this decision does not resolve, stated plainly

VLC was removed on a complaint from **one of its own contributors**, not on
Apple's initiative. That failure mode is unaffected by which EULA field is set,
and it is unaffected for GenZD and RetroArch today as well. Shipping accepts a
small, real, non-zero risk that a Woof! copyright holder objects. It is
accepted knowingly rather than papered over, and no EULA choice available to
this repo would remove it.

App Store *review* is not the risk — that question is settled by the two
listings above.

### Verification

Both fields must remain empty. Re-read them before submission:

```bash
export ASC_KEY_ID=... ASC_ISSUER_ID=... ASC_KEY_PATH=...
JWT=$(Scripts/asc-jwt.sh)
for rel in betaLicenseAgreement endUserLicenseAgreement; do
  curl -sS -H "Authorization: Bearer $JWT" \
    "https://api.appstoreconnect.apple.com/v1/apps/6792905089/$rel"
done
```

Expected: `agreementText: None` on the beta agreement, and an empty
`endUserLicenseAgreement` relationship. A non-empty value means someone set a
custom agreement without updating this section — reconcile before submitting.

**Sources** (checked 2026-08-15): [FSF on the VLC
enforcement](https://www.fsf.org/blogs/licensing/vlc-enforcement) ·
[LWN, Relicensing VLC from GPL to LGPL](https://lwn.net/Articles/525718/) ·
[VideoLAN's libVLC relicensing press
release](https://www.videolan.org/press/lgpl-libvlc.html) ·
[Bradley Kuhn on the relicensing](https://ebb.org/bkuhn/blog/2012/11/22/vlc-lgpl.html) ·
[Denis-Courmont's own account](https://www.remlab.net/op/vlc-lgpl.shtml) — he
is both the strongest "copyleft and the App Store cannot be reconciled" voice
and the person who filed the 2011 complaint, which is worth knowing when
weighing it.

## 15. What's New in This Version (4000 chars max)

Required on every update. The current version's text is `listing/whats-new.txt`;
replace it for each release. Older versions are recorded below.

### 1.6

Shipped 2026-12-07 (build 355, the store's date as recorded by the 1.7 version cut, #640).
The text as submitted, moved here when 1.7 replaced it in `listing/whats-new.txt`:

```
Add games from a link, and a library that keeps your games on the right base.

- Add › From a Link… downloads a WAD, zip or DeHackEd patch from an https link, with progress and Cancel. You can also drop game files or a web link straight onto your library.
- Import your own Doom or Doom II and the map sets that were playing on Freedoom move to it. A library that already has both is sorted out once after this update. Waddle tells you which games moved, and a game with saves stays where it is.
- Changing a game's base or files now says plainly what that can do to its saves.
- In SIGIL and other add-on episodes, New Game lists the add-on's own episode first, so the first choice starts the game you opened.
- New to the touch controls? After a few seconds without a touch, hints show where to open the weapon selector, and Move and Aim in the Modern scheme. Turn them off in Settings › Show Control Hints. New installs now start on the Modern scheme; yours stays as it is.
- Touching a save slot or an Options setting that sits under an on-screen button now works that row. A stray touch can no longer rebind your on-screen buttons on the Key Bindings screen, or reset a whole Options screen.
- iPhone Duo standing half open: your library on the upper half and the game's page or Settings on the lower.
- On iPad and iPhone Duo, a game's page and Settings stay open, or stay closed, as you left them through folds, turns and window resizes.
- Words stay whole at the largest text sizes, across the library, game pages, Files and Settings.
- Report a bug or send feedback from About.
- Fixes: a crash loading a save after changing a game's base, a crash with WADs that carry a large disk icon, and a white screen at launch on an open iPhone Duo at the largest text size.
```

### 1.5

Shipped 2026-11-20 (build 295, the store's date as recorded by the 1.6 version cut, `6572c539`).
The text as submitted, moved here when 1.6 replaced it in `listing/whats-new.txt`:

```
A weapon ring, and room to spread out on bigger screens.

- Pick weapons from a ring: tap the middle of the status bar to open it, or press there, slide up and lift over the weapon you want. The fist and chainsaw share a slot, and so do the two shotguns; pick the slot again to swap. Prefer a grid? Settings > Weapon Selector.
- On iPad and other wide windows, a game's page and Settings open beside your library instead of covering it.
- iPhone Duo: Waddle fills the inner display, and with the phone standing half open the game sits on the upper half with the touch controls below the fold.
- The on-screen buttons stay clear of the status bar when the picture does not fill the screen, as on an iPad held upright.
```

### 1.4

Shipped 2026-11-10 (build 282). The text as submitted, moved here when 1.5
replaced it in `listing/whats-new.txt`:

```
Tap the menus, and a newer engine underneath.

- The in-game menus answer to touch: tap an item to choose it, drag a slider to set it, and answer a yes/no prompt with on-screen buttons. Tap the title screen to open the menu.
- Woof! engine updated to 16.0.0, with its latest fixes and compatibility work. Maps built with compressed nodes now load.
- Saves made with earlier versions of Waddle still load.
- Updated audio and platform libraries.
```

### 1.3

Shipped 2026-10-03 (build 277). The text as submitted, moved here when 1.4
replaced it in `listing/whats-new.txt`:

```
A new look, and more ways to play.

- Fresh design throughout: the shelf and every game page are built around each game's own title art, and lay out properly in landscape on iPhone and iPad.
- Move the on-screen buttons where your thumbs want them: Settings › Control Feel › Edit Layout.
- Walk into doors and switches to use them. Auto-use is on for touch play and steps aside when a controller or keyboard is connected.
- Pan the automap with a drag and zoom it with a pinch.
- Swipe home mid-level and the game pauses and saves itself, so the shelf can offer to continue it later.
- VoiceOver can operate the game controls directly.
- Fixes: cheats no longer carry into the next game, Quit Game works every time, and an error after a failed launch can be dismissed.
```

### 1.2

**Canonical text: [`listing/whats-new.txt`](listing/whats-new.txt).** Written 2026-09-23; build 264 added the session-state engine fix (#272), so the main-menu bullet became "Starting another game in the same session now starts clean", which covers the menu fix and the silent-music and stray-wipe ones with it.

Deliberately not listed: the virtual-pad selection and controller hand-off
fixes (`e13fd2a`, `0244905`). The first only bit under automation's phantom
controller, and the second fixed a regression the first introduced within this
same release, so neither was ever broken for a player on 1.1.

## 16. Accessibility Nutrition Label — PUBLISHED 2026-11-10, no feature claimed

**Published 2026-11-10 (issue #217), through the API, exactly as drafted below.**
Two declarations, one per device family, every `supports*` attribute `false`:
`IPHONE` `b64a83ed-b99e-4b2c-8388-5b933304f4b3` and `IPAD`
`0c275ae9-26a6-45c8-8d0e-00d627f26fae`, each created with
`POST /v1/accessibilityDeclarations` and published with
`PATCH … {"publish": true}`; the read-back of
`GET /v1/apps/6792905089/accessibilityDeclarations` afterwards showed both
`PUBLISHED` with all nine attributes `false`. Apple now shows the section as
"supports none of these features" rather than "not indicated". Re-run that
read-back before changing any answer; what follows is the basis, unchanged.

**Drafted answer (2026-10-05, issue #217): claim none of the nine features, on
either device family.** Not yet through the user gate, and nothing has been
entered in App Store Connect: `GET /v1/apps/6792905089/accessibilityDeclarations`
returned an empty `data` array when measured 2026-08-28 and again on
2026-10-05, and this section does not change that. Whether to publish an explicit "supports none" declaration or
leave the label undeclared is the owner's call; Apple shows the section on the
product page either way ("If you don't provide this information for a device,
the section will still appear on your product page and show that you haven't
indicated support yet. This section will also indicate if your app supports
none of these accessibility features.").

Zero claims is the measured answer, not a placeholder. The shell has real,
tested accessibility work behind it (#216, #215, the contrast tests), and it is
recorded below so it is not re-derived. It is not enough, because of the one
rule every feature is judged by.

### The rule, and why the game surface decides it

Apple's overview: "To indicate support for an accessibility feature in the
Accessibility Nutrition Labels, users must be able to complete all of the
common tasks of your app using that feature." And: "Common tasks consist of the
primary functionality that you expect users to perform in your app, plus
functionality that's fundamental to using an app in general: first launch
experience, login, purchase, and settings." And: "Pay extra attention to custom
elements, since they are less likely than standard elements to have
accommodations for accessible experiences."

Waddle's common tasks are: first launch and the shelf, importing a WAD, the
game page, Settings (Control Feel, the touch layout editor), and **playing the
game**. The first four are SwiftUI. The last is the app's primary
functionality, and its menus, HUD messages, status bar, automap and
intermission screens are pixels the engine draws into an SDL surface, under a
UIKit touch overlay. No system accessibility setting reaches that surface:
`App/Sources` and `Engine/woof/src` contain no read of Reduce Motion,
Differentiate Without Colour, Increase Contrast or the content size category
on the engine's behalf (grep at `afc80e5`, 2026-10-05; neither
`EngineSession.swift` nor anything under `App/Sources/Touch` reads a text
size). So a feature the shell supports is still not a feature the app supports
until the game supports it too.

Bundled Freedoom is shipped content, not "third-party or user-generated
content" in Apple's sense (same split as §8, "Shipped content vs. imported
content"), so the third-party exclusions do not excuse the game surface.

### Answers

Three verdicts, per #217 ("An answer with no corresponding observation ... is
not verified and must not be submitted"). **Claim** needs an observation: a
test that pins the behaviour, or a recorded simulator or device run.
**Do not claim — not supported** names what shows it. **Do not claim —
unobserved** means plausibly supported in part, with nothing in the repo
observing it. Attribute names are the App Store Connect API's
`accessibilityDeclarations` attributes; the same answers apply to `IPHONE` and
`IPAD` (`TARGETED_DEVICE_FAMILY` is `1,2`).

| Feature (attribute) | Verdict | Apple's criterion applied | What the answer rests on |
|---|---|---|---|
| VoiceOver (`supportsVoiceover`) | **Do not claim — not supported** | "Make sure users can complete all of the common tasks of your app using only VoiceOver, without sighted assistance." "VoiceOver should be able to speak all visible text in your app, and all text entry methods should be operable by VoiceOver users." "proficient testing of your app using VoiceOver is necessary on all devices your app supports." | Engine-drawn text (menus, HUD messages, status bar) has no accessibility representation: the only `accessibilityLabel`s in `App/Sources` are on shell views and `OverlayButton`. The overlay half is real but unobserved: `OverlayButtonAccessibilityTraitTests` pins `[.button, .allowsDirectInteraction]` (#215, PR #302, merged 2026-10-01), yet `docs/learnings/voiceover-direct-interaction-for-game-controls.md` still ends at "What the device run must record" with nothing appended, and the three VoiceOver boxes in `docs/manual-testing.md` are unticked. The trait was decided from Apple's documentation; no device has confirmed it. |
| Voice Control (`supportsVoiceControl`) | **Do not claim — not supported** | "Users should be able to complete all of the common tasks, actions, and functions of your app using only Voice Control, without touching the display." "Using only their voice, users should be able to activate all tappable or clickable elements on the screen." | The stick and turn areas are not accessibility elements (same learning file, last paragraph), so "Show names" and "Show numbers" have nothing to offer for movement, and play needs held and simultaneous input. Engine menus are pixels. No Voice Control run of any screen, shell included, is recorded anywhere in the repo. |
| Larger Text (`supportsLargerText`) | **Do not claim — not supported** | "You can indicate that your app supports Larger Text if users can enlarge text to at least 200% or the maximum font size for the system." "Body text in the primary iPhone, iPad, and Mac views should increase in size without affecting readability through overlapping layouts or severe truncation." "Don't rely on system-provided assistive technology like Zoom or Hover Text to claim support for Larger Text." | The primary view is the game, and its text does not follow the setting: nothing passes the content size category to the engine, and overlay button labels are sized from the button (`.systemFont(ofSize: diameter * 0.28)`, `TouchOverlayView.swift`). The shell half **is** observed (#216, PR #221, merged 2026-09-17): `AccessibilityTextSizeLayoutTests` (e.g. `testWelcomeCardLeavesTheTileRowTappableAtEveryAccessibilitySize`, `testSideBySideKeepsTheFirstRowTappableAtEveryAccessibilitySize`, `testDetailControlsStayReachableAtEveryAccessibilitySize`) and `ShelfHeroLayoutTests.testAccessibilitySizesKeepOneColumnOnEverySupportedPhone`, via `Theme.gridMinimumTileWidth(for:)`. Two measured trades from the #217 comment of 2026-09-16 would have to be weighed against "severe truncation" before any future claim: the welcome card drops its description, and landscape at accessibility sizes spends the grid's peek to keep the art's 96 pt floor. |
| Dark Interface (`supportsDarkInterface`) | **Do not claim — unobserved** | "You may indicate support if your app is dark by default for all common tasks, excluding any third-party or user-generated content." "the goal isn't only to make the interface dark, but to keep it that way. Even temporary flashes of bright content may cause discomfort or a difficult user experience." | The shell is dark-only and pinned: `ContentView` applies `.preferredColorScheme(.dark)`, and `ThemeContrastTests`' colorset loader fails any token that gains a second (light) appearance. The game surface has never been evaluated, and the source argues against assuming: full-screen pain/pickup/powerup palette flashes default to on (`palette_changes = PAL_CHANGE_ON`, `st_stuff.c`) and the invulnerability colormap defaults to `INVUL_MBF` (`r_main.c`). Nobody has recorded what those, or a bright map, put on screen. |
| Differentiate Without Color Alone (`supportsDifferentiateWithoutColorAlone`) | **Do not claim — unobserved** | "You may indicate your app supports Differentiate Without Color Alone if the common tasks of your app don't rely on color as the only way to convey information." | Never audited, shell or game. Doom's keys and locked doors are red/blue/yellow and the automap colours lines by type; whether Freedoom's sprites, the status bar's key slots and the engine's text messages give a second cue in every case has not been looked at. Nothing reads the system setting. |
| Sufficient Contrast (`supportsSufficientContrast`) | **Do not claim — unobserved** | "You may indicate your app supports Sufficient Contrast if the user interface for your common tasks, including text, buttons, and other controls, meets general contrast guidelines by default — usually 4.5 to 1 for most text elements." For custom frameworks: "provide users with a choice of multiple color schemes that meet contrast minimums." | The shell's tokens are pinned at 4.5:1 by `ThemeContrastTests` (`testColouredTextClearsAAOnBothSurfaces`, `testBlackLabelClearsAAOnTheLightFills`, `testThemeOnAccentIsBlack`; PR #305, merged 2026-10-01). Nothing measures the in-game controls: overlay labels are white at 0.7 alpha on a white 0.12-alpha fill with a 0.35-alpha border, over whatever frame the game is drawing, so their ratio is a property of the scene, not a constant. Nothing measures the engine's own text either, and there is no alternative colour scheme and no Increase Contrast handling. |
| Reduced Motion (`supportsReducedMotion`) | **Do not claim — not supported** | "Once your app no longer displays problematic motion triggers to users whose setting indicates a need or preference for reduced motion, you may indicate that it supports Reduced Motion." Triggers named include "multi-axis motion, multi-speed motion, spinning, or vortex effects" and "any other ongoing motion". | Nothing reads the setting (grep above). The engine's defaults are the melt wipe (`screen_melt` → `wipe_Melt`, `d_main.c`) and 100% view bob (`view_bobbing_pct` = 4, `g_game.c`) over a first-person view. Woof has the switches ("Screen wipe effect", "View Bob", "Pain/Pickup/Powerup flashes" in `mn_setup.c`), but the player has to find them in the engine's own menu; the system preference changes nothing. |
| Captions (`supportsCaptions`) | **Do not claim — not supported** | "You may say that your app supports Captions if it provides captions for video played through your app, including game interstitials and audible dialogue. You may also indicate support for Captions if your app provides text transcripts of audio-only content, such as music lyrics or spoken dialogue in podcasts." | The app provides no captions or transcripts of anything: no captioning facility in `App/Sources` or `Engine/woof/src` (grep for subtitle/caption, 2026-10-05), and game sound carries information (monsters, doors, pickups) with no text equivalent. The criterion is permissive, and nothing here meets it. |
| Audio Descriptions (`supportsAudioDescriptions`) | **Do not claim — not supported** | "You may say that your app supports Audio Descriptions if it provides narrated descriptions of relevant on-screen content for video played in your app, including game interstitials and audible dialogue." "opening sequences, game interstitials, and cut scenes should be described, even if they're not delivered in a standard video player." | No narration exists anywhere in the app. The engine does present time-based visual content of the kind the criterion names (title and demo loop, intermission and finale screens, `f_finale.c`), all undescribed. |

Engine paths are relative to `Engine/woof/src` at the `1462fadc` pin; a
re-vendor can move the defaults, so re-read them rather than trusting this
table.

### What would change these answers

- **Dark Interface is the nearest.** It needs one recorded run of bundled
  Freedoom (simulator is enough) that captures the title screen, a pickup
  flash, a pain flash, an invulnerability pickup, an outdoor map and an
  intermission, written up under `docs/learnings/`, and then a judgement
  against "temporary flashes of bright content". If the flashes are the
  only failure, shipping `palette_changes` as Reduced or Off by default is an
  engine-config change, not a rewrite.
- **Sufficient Contrast** needs the overlay measured against a worst-case
  bright frame (3:1 is Apple's "commonly recommended" floor for non-text
  controls, 4.5:1 for the labels) and the engine's menu and status-bar text
  measured at all. An overlay that draws its own dark backing would make the
  ratio a constant that a test can pin, in the manner of `ThemeContrastTests`.
- **Differentiate Without Color Alone** needs a run with Settings →
  Accessibility → Display & Text Size → Color Filters → Grayscale: the shell
  end to end, then a Freedoom map with keyed doors and the automap open,
  recording each place colour is the only cue.
- **Reduced Motion** needs the app to read `UIAccessibility.isReduceMotionEnabled`
  and start the engine with the wipe off and view bob at zero, with a test
  pinning the mapping. That still leaves the first-person view itself, which
  is the judgement call to make then, not now.
- **Larger Text** needs the game's own text to scale, which the engine has no
  path for today. The shell evidence is already in place for that day.
- **VoiceOver** has two gates, and the device run is the smaller one. Run the
  three checks the learning file lists on a physical device and append the
  result; that confirms the overlay. A claim additionally needs the engine's
  menus and HUD to be spoken, which is new engine-side work.
- **Voice Control** needs the same engine-surface work plus a recorded Voice
  Control pass of the shell, and an answer for held, simultaneous input.
- **Captions and Audio Descriptions** change only if the app grows a
  captioning or narration feature.
- **Any claim is per device family.** The #217 comment of 2026-09-16
  describes #216's height budgets as covering "every supported phone plus both
  landscape viewports"; before an `IPAD` record claims anything, check that
  the observation behind it was made at an iPad size.
- **Apple's criteria move.** They were read on 2026-10-05; re-read them before
  changing an answer.

### Verification

Before and after anything is entered, read the declaration back; per
`docs/learnings/`, a 201 is not proof the intended state landed:

```bash
export ASC_KEY_ID=... ASC_ISSUER_ID=... ASC_KEY_PATH=...
JWT=$(Scripts/asc-jwt.sh)
curl -sS -H "Authorization: Bearer $JWT" \
  "https://api.appstoreconnect.apple.com/v1/apps/6792905089/accessibilityDeclarations"
```

Expected today: an empty `data` array. If the owner publishes a declaration,
every `supports*` attribute on both the `IPHONE` and the `IPAD` record must
match the table above; a `true` with no observation behind it in this section
is the metadata violation #217 exists to prevent.

**Sources** (fetched 2026-10-05; every quotation above was checked verbatim
against the served page): [Overview of Accessibility Nutrition
Labels](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/overview-of-accessibility-nutrition-labels) ·
[VoiceOver](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/voiceover-evaluation-criteria) ·
[Voice Control](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/voice-control-evaluation-criteria) ·
[Larger Text](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/larger-text-evaluation-criteria) ·
[Dark Interface](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/dark-interface-evaluation-criteria) ·
[Differentiate Without Color Alone](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/differentiate-without-color-alone-evaluation-criteria) ·
[Sufficient Contrast](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/sufficient-contrast-evaluation-criteria) ·
[Reduced Motion](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/reduced-motion-evaluation-criteria) ·
[Captions](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/captions-evaluation-criteria) ·
[Audio Descriptions](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/audio-descriptions-evaluation-criteria) ·
[`AccessibilityDeclaration`](https://developer.apple.com/documentation/appstoreconnectapi/accessibilitydeclaration)
(attribute and `deviceFamily` names).
