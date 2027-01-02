# App Store submission checklist — Waddle

Ordered owner checklist for the first submission. Everything below is a
human-only step (Apple ID sign-in, App Store Connect forms, review
submission). All referenced content is already in this repo:
`docs/app-store/metadata.md` (approved 2026-07-18) holds the exact text to
paste; `docs/app-store/screenshots/` holds the images;
`Scripts/archive.sh` produces the build.

## 0. Prerequisites (one-time)

- [ ] **Apple Developer Program membership** active for team `352UZEKYPP`
      (Tyler Vick). App Store distribution requires the paid program — a
      free "personal team" can device-sign but cannot create App Store
      provisioning or upload builds.
- [ ] **Xcode signed in** with the developer Apple ID **tylerjvick@gmail.com**
      (Xcode → Settings → Accounts) — this is the Apple ID that holds the
      Developer Program membership for team `352UZEKYPP`. An earlier attempt
      signed in as the wrong account (`kagi@tylervick.com`) and the export
      failed with `DVTDeveloperAccountManager: Failed to load credentials …
      missing Xcode-Token`. Make sure tylerjvick@gmail.com is added and
      shows team 352UZEKYPP with an Apple Distribution capability; remove
      the stale kagi@tylervick.com account if it lingers.
- [ ] **Repo public** (GPL compliance + the support/privacy URLs below
      must resolve): `gh repo edit tylervick/waddle --visibility public
      --accept-visibility-change-consequences`. Do this BEFORE submitting
      for review — App Review may open the links.

- [ ] **`RELEASE_TAG_TOKEN`** in the `app-store` environment. The release
      pushes its `build-<N>` tag with this, not with the job token, because
      the job token may not create a tag on a commit whose workflow files
      differ from `main`'s head, and an on-merge release tags a commit `main`
      moves past while the archive runs (build 277 was uploaded and could not
      be tagged). Mint it at GitHub → Settings → Developer settings →
      Fine-grained personal access tokens: repository access **only this
      repository**; permissions **Contents: Read and write** and
      **Workflows: Read and write** (Metadata read is implied); the longest
      expiry offered. Then:

      ```sh
      gh secret set RELEASE_TAG_TOKEN --env app-store
      ```

      The release checks the token before archiving and warns in the run
      log when it is within 30 days of expiry; GitHub also emails before
      expiry. A release that fails at "Check the tag-push token" uploaded
      nothing: mint a replacement, set it, and dispatch again.

## 1. Create the App Store Connect app record

- [ ] App Store Connect → My Apps → **+** → New App:
  - Platform: **iOS**
  - Name: **Waddle: WAD Player** (§1 of metadata.md — the bare "Waddle" is
    held by another account and is rejected with
    `409 ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE.DIFFERENT_ACCOUNT`; the
    suffix is forced, and alternative suffixes are recorded in the same section)
  - Primary language: **English (U.S.)**
  - Bundle ID: **com.tylervick.waddle** (register it under
    Certificates, Identifiers & Profiles first if it isn't offered in the
    dropdown; no special capabilities needed)
  - SKU: anything stable, e.g. `waddle-ios`
- [ ] Note: creating this record (plus program membership) is what
      unblocks `xcodebuild -exportArchive` / upload. This is done — builds
      have shipped since.

## 2. Build and upload

**Releases run from CI.** Do not archive by hand unless CI is unavailable.

**Builds ship on merge.** `ci.yml` calls the `TestFlight` workflow after its
build and unit tests pass on a push to `main`. A `gate` job asks
`Scripts/release-due.sh` whether anything that goes into the binary changed
since the newest `build-*` tag, and skips the whole release if not, so a
docs-only, test-only or workflow-only merge costs nothing and ships nothing
(the script's `NON_BINARY_PATHS` is the list; a change that lands under a
path not named there ships). Every uploaded build reaches the internal
TestFlight group through that group's **automatic distribution** setting in
App Store Connect; keep the external group's setting **off**, so an outside
tester gets a build only through the promotion below. Nothing in the workflow
adds a build to a group.

**Build numbers** are the newest `build-*` tag plus one, whichever path runs,
so the merge path and the dispatch path count on one sequence. Two merges in
quick succession release one after the other on a shared concurrency group.
The tag is pushed with `RELEASE_TAG_TOKEN` (section 0), which the release
proves present and unexpired before it archives.

**Manual dispatch** (Actions › TestFlight › Run workflow on `main`) is still
how you release *on demand*, and it is never gated: it ships whether or not
`main` moved, which is what makes it the way to re-release after a failed
notes attach or to ship an engine rebuild that changes the binary with no new
commits behind it. Tick `validate_only` for a dry run (no build number
consumed). Leave `build_number` empty unless App Store Connect already holds
a number that no `build-*` tag records, such as an upload made outside CI. A
CI upload whose tag failed to push is repaired by pushing that tag by hand at
the commit that shipped, exactly as the run's error says, never by overriding:
an override uploads a second build, and the next merge still derives the
missing number from the old tag and is rejected.

**The What to Test preamble** (`docs/app-store/whats-to-test.md`) heads the
notes only if it changed since the previous build's tag: it is written for the
next build, and the same text must not go out with every build after. Write
it in the pull request that ships the change it describes; merged on its own
it ships nothing and then heads the next code change's build. Preview with
`Scripts/whats-to-test.sh --print`.

**Promoting a shipped build to external testers** is a tag, not a build
(issue #165): `CFBundleShortVersionString` cannot carry "rc", and rebuilding
would ship bits nobody tested. Pick the internal build that passed its smoke
test and tag its commit:

```
git tag rc-1.1.0 build-231 && git push origin rc-1.1.0
```

`promote-build.yml` resolves the `build-<N>` tag on that commit (exactly one,
or it fails loudly: an `rc-*` tag on a commit that never shipped is the
mistake it exists to catch) and runs `Scripts/promote-build.sh <N> <group>`,
which assigns the existing build to the group named by the repository
variable `TESTFLIGHT_EXTERNAL_GROUP` (set it once, to the group's exact name
in App Store Connect). The script consumes no build number, refuses a build
that does not exist (exit 3), is not `VALID` yet (exit 4) or a group that does
not exist (exit 5), reads the assignment back rather than trusting the 2xx
(exit 6), and treats "already in the group" as success so a tag pushed twice
is harmless. The first time, run it by hand against an internal group, where
a wrong result costs nothing:

```
ASC_KEY_ID=… ASC_ISSUER_ID=… ASC_KEY_PATH=… Scripts/promote-build.sh 231 "Internal"
```

or dispatch the workflow with a build number and group. The version's Beta
App Review is already passed, so a build promoted under the current
`MARKETING_VERSION` reaches external testers without re-review; the first
build of a *new* version string re-enters review, which is the cost of a
version cut, not a defect.

Build numbers below 276 have gaps: in the nightly era a declined night still
consumed a `run_number`. Since builds became the newest tag plus one, a run
that fails before its upload leaves no gap and one that fails after it leaves
one. A missing number is not a lost release; check the Actions run list before
assuming one went wrong.

- [ ] **Preflight** (do this first whenever signing, certificates or profiles
      have changed). Builds, signs, exports and validates against App Store
      Connect **without consuming a build number**:

      ```sh
      gh workflow run testflight.yml --ref main -f validate_only=true
      ```

      It catches a signing failure for free — it caught three distinct ones
      before the first real upload ever worked.

- [ ] **Release.** This uploads for real and consumes a build number. Note
      `validate_only` defaults to `false`, so the bare command *is* the real
      upload — there is no safety net here beyond having run the preflight:

      ```sh
      gh workflow run testflight.yml --ref main
      ```

      Or from the UI: Actions → **TestFlight** → Run workflow, ticking
      **validate_only** for a preflight.

- [ ] `build_number` (either mode) overrides the derived number. Only needed
      when App Store Connect holds a number no `build-*` tag records (an
      upload made outside CI). A CI upload that landed but was not tagged is
      fixed by pushing its tag by hand, not by overriding — see "Manual
      dispatch" above.
- [ ] The build number is derived automatically as the newest `build-*` tag
      plus one (`200 + run_number` only for a repository with no tag at all);
      there is nothing to bump in `App/project.yml` any more. It is validated
      (numeric, above the consumed 1–6, and above the newest tag, override
      included) *before* the build starts, and the number used is written to
      the run summary.
- [ ] **Confirm the build appears in App Store Connect.** A green run is not
      proof of delivery: Xcode 26's `altool` has been observed reporting
      "Successfully uploaded" for an upload that did not happen.
      `Scripts/upload.sh` greps the output for `ERROR ITMS-` markers rather
      than trusting the exit code, which narrows that window but does not
      close it. The run also records a Delivery UUID — check for that.
      The reverse also happens: a red "Upload to TestFlight" step whose log
      shows `UPLOAD SUCCEEDED` may have delivered the build. The step says
      so when it refuses such a transcript. If the build is in App Store
      Connect, push its `build-N` tag by hand (see "A CI upload whose tag
      failed to push" above) before the next merge.
- [ ] The signed `.ipa` is attached to the run as an artifact (7-day
      retention) if you need to inspect exactly what shipped.

**Signing assets and their expiry.** Both lapse on **2027-05-02** — the
provisioning profile is bound to the certificate and cannot outlive it.
Neither failure announces itself as an expiry; both surface as opaque signing
errors.

| Asset | Secret | Note |
|---|---|---|
| Apple Distribution certificate | `BUILD_CERTIFICATE_BASE64` + `P12_PASSWORD` | |
| The App Store CI profile (exact portal name in `App/ExportOptions-ci.plist`) | `PROVISIONING_PROFILE_BASE64` | **Manually managed.** Xcode refuses an Xcode-managed profile under manual signing, so this cannot be the "iOS Team Store Provisioning Profile" Xcode maintains. The profile still carries the old wordmark spelling in Apple's portal; rename it there first, at the next regeneration. |
| App Store Connect API key | `ASC_PRIVATE_KEY` + `ASC_KEY_ID` + `ASC_ISSUER_ID` | |

The profile name appears in **two** places that must agree —
`App/project.yml`'s Release `PROVISIONING_PROFILE_SPECIFIER` and
`App/ExportOptions-ci.plist` — because the archive and the export resolve it
independently. Drift between them fails at *export*, after a full archive has
already been paid for.

**Falling back to a manual release** (CI unavailable): `Scripts/archive.sh`
still works locally and is unchanged by CI — with no environment set it
produces exactly the command lines it always did, using the automatic-signing
`App/ExportOptions.plist`. Then `Scripts/upload.sh`. Note `App/project.yml`
no longer tracks the build number, so set `CURRENT_PROJECT_VERSION` yourself
and pick a value above the highest already in App Store Connect. It needs
the engine's build trees under `Vendor/build` (`mise run bootstrap` leaves
them): it runs `Scripts/check-bundled-notices.sh --require-build` before
archiving and refuses a tree it cannot check.
- [ ] Export compliance never prompts at upload:
      `ITSAppUsesNonExemptEncryption = NO` is baked into the Info.plist
      via `App/project.yml`. (Rationale in §9 of metadata.md: the one
      network use is an OS-provided HTTPS download of a link the player
      gives, which is exempt; no non-exempt crypto — SHA-1 dedupe hashing
      is exempt.)
- [ ] Wait for the build to finish processing (email from App Store
      Connect), then select it on the version page.
- [ ] Tester feedback needs no pulling: `testflight-feedback.yml` posts new
      TestFlight screenshot and crash submissions to the digest issue in the
      private `tylervick/waddle-crash-reports` daily, once each
      (`Scripts/testflight-feedback-digest.sh`). Run
      `Scripts/fetch-testflight-feedback.sh --download DIR` for a listed
      submission's screenshots and crash log.

## 3. Version page

The per-version text — description, What's New, promotional text, keywords,
App Review notes — lives in `docs/app-store/listing/` and is written by the
**App Store listing** workflow, which can also select the build. Dry run
first: it prints a diff of App Store Connect against the repo and changes
nothing. Then apply, from `main`:

```sh
gh workflow run app-store-listing.yml --ref main -f build=<N>
gh workflow run app-store-listing.yml --ref main -f build=<N> -f apply=true
```

A version that does not exist yet on App Store Connect is created by the
same workflow with `-f create=true`: the version, its en-US localization and
its App Review detail with the reviewer contact copied from the newest
existing version. The dry run only says what it would create; with
`apply=true` it creates and then writes the listing in the same run.

- [ ] **Listing text + build:** the two runs above. Update
      `listing/whats-new.txt` for the release first.

- [ ] **Name / Subtitle:** §1–2 ("Waddle: WAD Player" / "Play classic
      Doom WADs")
- [ ] **Support URL:** https://github.com/tylervick/waddle
- [ ] **Privacy Policy URL:**
      https://github.com/tylervick/waddle/blob/main/PRIVACY.md
   (verify this URL resolves (HTTP 200) after PR #4 merges to main, before entering it in App Store Connect)
- [ ] **Category:** Games → Action (§7)
- [ ] **Copyright:** `© 2026 Tyler Vick; engine GPL-2.0` (§10)
- [ ] **Screenshots:** run the **App Store screenshots** workflow, which
      replaces both required sets (6.9" iPhone, 13" iPad, six each) with
      `docs/app-store/screenshots/` in the slot order of §12. Dry run first —
      it changes nothing and proves no target set is shared with the live
      listing — then again with `apply`, from `main`:

      ```sh
      gh workflow run app-store-screenshots.yml --ref main
      gh workflow run app-store-screenshots.yml --ref main -f apply=true
      ```

      It deletes each set's old shots before uploading (a set holds at most
      10), verifies every upload landed landscape, and pins the slot order.
      Locally, `Scripts/upload-screenshots.sh [--apply]` does the same with
      `ASC_KEY_ID`/`ASC_ISSUER_ID`/`ASC_KEY_PATH` set.

- [ ] **iPhone Duo screenshots** (required from April 2027; §12, "The Duo
      set"). A separate run of the same workflow, never part of the one
      above: the Duo set is uploaded only when asked for by name, and alone.

      ```sh
      gh workflow run app-store-screenshots.yml --ref main -f device=duo
      gh workflow run app-store-screenshots.yml --ref main -f device=duo -f apply=true
      ```

      The dry run lists the ten files (seven of the inner display, then
      three of the outer; §12 has the list) and the placement group they go to
      (`IPHONE_DUO_PROFILE`, asset-library images placed on the version, not
      a screenshot set). **Until §12 records a first successful Duo upload,
      the `apply` run is an experiment**: its writes have never been sent to
      Apple. Do it after the two required sets are in, on a version in
      `PREPARE_FOR_SUBMISSION`, and before the version is submitted, so that
      whatever it leaves can still be looked at and put right. A run that
      fails part-way can leave the Duo group empty or part-filled and images
      in the library that nothing points to; **what a part-filled Duo group
      does to a submission is not known**, so read the group back
      (`GET /v1/appStoreVersionLocalizations/{id}/placements?filter[placementGroup]=IPHONE_DUO_PROFILE`)
      and decide before submitting. Paste the read-back a successful run
      prints into §12. Re-capturing the set is the **Capture iPhone Duo
      screenshots** workflow, not a local run, unless the Mac has the
      iOS 27.1 runtime. That workflow covers the outer display only. The
      inner display (`Scripts/capture-screenshots.sh capture duo-inner`)
      needs Device Hub's hinge, so an unlocked Mac with Orca, not CI; its
      seven shots are in `docs/app-store/screenshots/iphone-duo-inner/`
      (§12, "The inner display"). **Which shots the Duo set uploads is the
      list `DUO_SET` in `Scripts/upload-screenshots.sh`**, ten chosen by the
      owner from the thirteen; read the dry run's file list before applying.

## 4. App Privacy + age rating + content rights

- [ ] **Content rights — a hard submission gate.** Submission is blocked
      until `contentRightsDeclaration` is answered; it starts `null` and
      nothing prompts for it until the submit flow refuses with *"Apps that
      contain, show, or access third-party content must have all the
      necessary rights to that content…"*. The API accepts exactly
      `DOES_NOT_USE_THIRD_PARTY_CONTENT` or `USES_THIRD_PARTY_CONTENT`.

      **Answer: `USES_THIRD_PARTY_CONTENT`** (set 2026-08-13). Three
      counts, all with rights in hand — declaring otherwise would be false
      for an app that offers Freedoom and is a GPL source port:

      | Content | Rights basis |
      |---|---|
      | Freedoom Phase 1 + 2 (downloaded by the Get Freedoom tile from the project's release, not bundled since #505), and its title art and glyphs, which are in the app | BSD, redistribution permitted; the licence text is in the About screen (`Licenses/FREEDOOM-BSD.txt`) |
      | Woof! engine (Boom/MBF lineage) | GPL-2.0, redistribution permitted; `COPYING` at repo root, source public |
      | User-imported WADs | Accessed, never distributed — user-supplied, stays on device |

      This is an attestation that the *owner* holds those rights, so it is
      the owner's to make, not an agent's.

- [ ] **App Privacy:** one data type, **Crash Data, not linked to the
      player, not used for tracking** (the owner's decision of 2026-12-29;
      until then the label was "Data Not Collected"). The app collects
      nothing on its own, and its one transmission to the developer is the
      anonymous crash report a player chooses to send (#750, below). In the
      questionnaire: "Yes, we collect data from this app"; Diagnostics ›
      Crash Data; purpose App Functionality (Apple's definition includes
      minimising crashes); linked to the user's identity: No; used for
      tracking: No. Every other type stays unselected. This matches
      `App/PrivacyInfo.xcprivacy`: `NSPrivacyCollectedDataTypes` holds that
      one entry (`NSPrivacyCollectedDataTypeCrashData`, not linked, not
      tracking, purpose App Functionality), `NSPrivacyTracking` false,
      UserDefaults reason CA92.1, FileTimestamp C617.1, DiskSpace E174.1
      and SystemBootTime 35F9.1 only (DiskSpace since #562, SystemBootTime
      since #564, and `Scripts/check-required-reason-apis.sh` refuses a
      build whose binary and manifest disagree on the reason APIs). The
      questionnaire must be **completed and published** with the first
      build that can send a report, by the owner: App Privacy is Web UI
      only and absent from the REST API entirely (`appDataUsages` and
      friends 404 at the resource level), so it cannot be scripted or even
      inspected from a tool.

      The on-device diagnostics export adds nothing to the label. Nothing
      is transmitted, and `AboutView` discloses the behaviour in-app.

      Nor does the feedback capture, which is Debug-only:
      `Scripts/check-feedback-capture-debug-only.sh` refuses an archive that
      contains any of it (#689).

      Downloading from a link (#500, shipping in 1.6) adds nothing
      either. The app connects only when the player asks: to the link the
      player gave it (pasted under Add › From a Link…, or dropped on the
      shelf), or to Freedoom's release on github.com from the Get Freedoom
      tile. Nothing about the player is sent to the developer or any
      partner of the developer's, which is what Apple's "collect" means
      (**confirmed by the owner on 2026-12-05** for 1.6). The
      About screen's Report a bug and Send feedback (#484) add nothing:
      the player sends them, to GitHub or by mail, only when they
      choose to.

      The crash report sheet (#750) is the one thing the app sends to the
      developer, and it is what the label declares. "Not linked" is true
      because a report is anonymous: the sheet asks for no name and no
      note and has nothing to type in, the body holds only the report shown
      on the sheet (its `name` member is the fixed word "anonymous" and its
      `note` member is empty, both of which the receiver's schema still
      requires), and no identifier of the player,
      the device or the install is sent or kept; the receiver uses the IP
      address for about a minute to limit requests and never saves it. It
      is not used for tracking, nor for advertising, marketing or any
      purpose but fixing the crash, and it is sent only by a tap on Send,
      each time. Crash Data is the whole of it: with no note there is no
      text of the player's own, so no Other User Content (the owner's
      decision of 2026-12-29). What would make the label untrue: an
      identifier, a name, note or contact field, a retry the player did not start, an "always send"
      setting, anything sent that the sheet did not show. A change to that
      sheet or to `CrashReportSender` is a change to this answer. The
      shipped archive, and no other build, carries the receiver's address
      (`Scripts/archive.sh` passes `WADDLE_CRASH_REPORT_URL`, held by
      `Scripts/check-crash-report-endpoint.sh`); the receiver keeps a
      report 30 days in a private repository, which `PRIVACY.md` says.
- [ ] **Age rating:** answer the questionnaire exactly per the §8 table,
      which covers all 29 `ageRatingDeclaration` fields. Three answers are
      non-None — Cartoon/Fantasy Violence: Frequent/Intense; **Guns or
      Other Weapons: Frequent/Intense**; Realistic Violence:
      Infrequent/Mild — and everything else is None/No. Expected result
      **13+** under the 2025 tiers (each of those three is independently a
      13+ descriptor). Leave all override fields at `NONE`; if the form
      resolves higher anyway, accept it rather than walking an answer back.

## 5. Review notes + submit

- [ ] App Review notes: written with the listing in §3, from
      `listing/review-notes.txt` (GPL source port, no game data bundled, a
      network request only for a download the player asks for; demo path:
      tap Get on the Freedoom tile, about 24 MB, then "Freedoom Phase 1").
      Reasoning: metadata.md §11.
- [ ] **GPL posture check (must all be true before tapping Submit):**
  - Repo is public and the complete corresponding source for the
    submitted build is on `main` (the About screen links to it).
  - `COPYING` (GPL-2.0) at the repo root; Freedoom's BSD license ships in
    the app bundle (`Licenses/FREEDOOM-BSD.txt`) and the About screen
    surfaces all licenses.
  - No game data in the bundle at all (#505;
    `BundleInfoTests.testTheAppBundleCarriesNoGameData`), and no
    copyrighted commercial game content in the repo.
  - **Licence agreement is Apple's standard EULA, by decision** — both
    `betaLicenseAgreement.agreementText` and the `endUserLicenseAgreement`
    relationship are deliberately empty. Confirm they are still empty with
    the `curl` check in `metadata.md` §14; a non-empty value means someone
    set a custom agreement without updating that section. This bullet exists
    because the EULA is the one GPL question this gate used to omit, and an
    empty field left by decision has to be distinguishable from one nobody
    got to. Basis, comparables, and the accepted residual risk: §14.
- [ ] Submit for review — the **App Store submit** workflow. Dry run first:
      it re-reads the build, the content-rights answer, both licence fields
      (the §14 check above, scripted) and whether an open submission already
      exists, and prints what it would submit. Then apply:

      ```sh
      gh workflow run app-store-submit.yml --ref main
      gh workflow run app-store-submit.yml --ref main -f apply=true
      ```

      It creates the review submission, adds the version, marks it submitted,
      and reads the state back (`WAITING_FOR_REVIEW`). What it cannot check
      stays above: the corresponding source on `main`, and App Privacy.

## Known limitations (for the record, no action needed)

- A corrupted app container at cold start hits a `fatalError` rather than
  a recovery flow (container-init recovery needs design; risk is
  cold-start-only). Documented as a carried item in the Plan 4 review
  notes.
- Corrupt-entry-only zips inside an otherwise-valid archive import the
  valid entries and quarantine the rest to `Documents/Import Failed/` —
  documented behavior, not a bug.
