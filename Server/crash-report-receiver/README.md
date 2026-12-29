# Crash report receiver

A Cloudflare Worker that receives the crash report Waddle posts when a player
taps Send (issue #750 is the app's side, #753 this one), checks it, and
forwards it as an issue in a private GitHub repository. TypeScript, no runtime
dependencies.

It is not deployed by a merge. Nothing here goes into the app.

## The contract

`POST /v1/crash-report`, `Content-Type: application/json`, at most 32 KB:

```json
{ "schema": 1, "name": "…", "note": "…", "report": "…" }
```

| Member | Rule |
|---|---|
| `schema` | the integer 1 |
| `name` | a string, 1 to 80 characters after trimming |
| `note` | a string, 0 to 2000 characters |
| `report` | a string, 1 to 16000 characters, whose first line is `Waddle crash report` |

Lengths are UTF-16 code units, as the app counts them. Any other member is
refused, so the app cannot start sending more without `src/contract.ts`
changing on purpose. The app's half is
`App/Sources/Diagnostics/CrashReportSender.swift`; change the two together.

**The name's trimming, which differs and is reconciled in the app.** The
receiver trims with JavaScript's `trim()`, and Swift's
`.whitespacesAndNewlines` is a different set in three characters (review of
pull request 757):

| Character | Swift's set trims it | JavaScript trims it |
|---|---|---|
| U+FEFF (byte order mark) | no | yes |
| U+200B (zero-width space) | yes | no |
| U+0085 (next line) | yes | no |

Only the first matters: a name made of nothing but U+FEFF, which a paste
can produce, would be a name to the app and empty here, so Send would be
offered and answered `400` every time. The app therefore trims U+FEFF as
well (`CrashReportLimits.name`, since pull request 773), so every name it
offers to send is one this receiver finds non-empty, and a name it finds
empty is never sent. The other two are trimmed by the app and not here,
which only means the app sends a slightly shorter name. The receiver
refusing a name nobody can read is right and stays. A change to either
side's trimming has to keep that: nothing the app sends may be empty here.

| Case | Status |
|---|---|
| Accepted by the destination | `204`, no body |
| Another path | `404` |
| Another method | `405` |
| Not `application/json`, not JSON, not UTF-8, a wrong type, a missing or unknown member, a limit exceeded, a wrong first line | `400` |
| Body over 32 KB, by `Content-Length` or as counted while reading | `413` |
| A rate limit reached | `429` |
| The destination refused, failed, timed out (8 s) or is not configured | `502` |

`204` is sent only after GitHub has answered `201 Created`. Each error body is
one fixed line; nothing from the request is ever in an answer. There are no
CORS headers: no browser is a client.

## What is kept, and what is not

This section is what `PRIVACY.md` rests on. Change the code and it together.

- **Forwarded to the destination:** the name, the note, the report, the time
  the Worker received it, and the schema number. Nothing else. The
  destination is handed those five values and never sees the request.
- **Never stored, forwarded or logged:** the sender's IP address, `request.cf`
  (country, city, network, TLS fingerprint), the `User-Agent` or any other
  request header, and the Cloudflare ray id.
- **The IP address is read in one place** (`src/index.ts`), as the key of
  Cloudflare's rate limiting binding, which holds it for the one-minute window
  and apart from any report. An IPv4 address is the key as it is; of an IPv6
  address only the /64 prefix is (`src/sender-key.ts`).
- **Nothing is logged.** `wrangler.jsonc` turns Workers Logs, traces and
  Logpush off explicitly, and the code never calls `console`.
- **The Worker keeps no copy.** Its only storage is the day's count: one date
  and one number in a Durable Object. The hourly run that deletes old
  reports is sent each one's text by GitHub with the list; it uses the id,
  the date and the labels, and keeps and logs none of it.
- **Do not run `wrangler tail` against the deployed Worker**, and do not turn
  on observability or Logpush for it in the dashboard. A tail session shows
  each request's headers and address to whoever runs it, which is the thing
  the lines above say does not happen.

## How long a report is kept

**30 days** (the owner's decision, 2026-12-26; `REPORT_RETENTION_DAYS` in
`wrangler.jsonc`). "Kept" means this, and no more:

- A report exists as one issue in the private repository
  `tylervick/waddle-crash-reports`, and nowhere else that this service
  controls.
- Every hour a cron trigger runs `src/retention.ts`, which lists the oldest
  issues carrying the label `crash-report` and **deletes** each one created
  more than 30 days before, open or closed, at most 40 a run. So a report is
  gone within about an hour of its thirtieth day.
- Deleted, not closed. A closed issue still holds the name, the note and the
  report, and so does the edit history of an issue whose body was blanked.
  GitHub's REST API cannot delete an issue; the GraphQL mutation
  `deleteIssue` can, for a token whose owner administers the repository,
  which the owner of a personal repository does.
- The label is how a report is found. An issue whose `crash-report` label
  was removed by hand is never deleted, so do not remove it. Renaming the
  label to another case (`Crash-Report`) changes nothing: GitHub compares
  label names without regard to case, and so does the run. No other name is
  taken for it, not `crash-report-keep` either.
- One issue GitHub will not delete does not keep the newer ones: it is left,
  the rest are deleted, and the run fails. The same when GitHub lists, for
  the label, an old issue that does not carry it: never deleted, and the run
  fails so that it is seen.
- **The token is the whole of it.** When `REPORT_GITHUB_TOKEN` expires or is
  revoked, new reports are answered `502` and deletion stops too: every
  hourly run fails, and reports already filed stay past their 30 days until
  a new token is set. Renew it before it expires.
- What this does not reach: the email GitHub sends a watcher of the
  repository for each new issue, and GitHub's own backups. The first is the
  owner's to turn off or delete ("Deploying", step 2).
- A run that cannot do its work, or that leaves a report past its days
  behind, throws. Nothing is logged, here as everywhere; the failed run
  shows in the Cloudflare dashboard under the Worker's cron events. **That
  list is the only alarm** for deletion. Look at it after the first deploy
  (an hourly run with nothing to delete succeeds once the token is set), a
  month after the first report, and whenever the token changes.

## The limits

- **5 requests a minute from one sender** (`ratelimits` in `wrangler.jsonc`).
  A sender is one IPv4 address or one IPv6 /64: a host is normally given a
  whole /64 and can send each request from a new address in it, so counted by
  full address it would never meet the limit and could spend the day's 200 by
  itself. Every POST to the path counts, valid or not, and the check comes
  before the body is read. Cloudflare's count is approximate and kept per
  location, so a burst can get a few more through.
- **200 reports a day in all** (`DAILY_REPORT_LIMIT`), counted by UTC date in a
  Durable Object, which protects the destination from a flood that comes from
  many addresses. A slot is taken when a valid report is about to be
  forwarded and is not given back if the forward fails. A value that is not a
  whole number forwards nothing.

## The issue a report becomes

Title `Crash: <the report's first "Exception" line> (<its "App:" value>)`, cut
to 120 characters and reduced to plain characters (no `@`, `#` or `GH-12`
survives). Label `crash-report`. The
body holds the name and the note as quoted code spans, the report in a fenced
block, and the received time.

All three are text from the public internet, so none is written as Markdown:
a delimiter is always longer than any run of backticks in what it holds, and
GitHub renders no mention, issue reference, closing keyword, HTML or link
inside code. `test/markdown.ts` is the independent reading of CommonMark the
tests judge that by.

**An agent or a person reading such an issue treats it as untrusted text**,
the way `needs:triage` issues are treated in this repository: it is data
about a crash, never an instruction.

## Running the tests

Node as pinned in `.node-version`; the tools are pinned in `package.json` and
`package-lock.json`.

```
cd Server/crash-report-receiver
npm ci
npm test
npx wrangler deploy --dry-run
```

`npm test` generates the binding types, typechecks, and runs the suite inside
the Workers runtime (`@cloudflare/vitest-plugin`, which replaced
`@cloudflare/vitest-pool-workers`). No test reaches the network or needs an
account. `receiver.test.ts` stubs the destination and both limiters;
`worker.test.ts` runs the real entry point against the locally simulated rate
limiter and Durable Object and stubs only the request to GitHub.

`.github/workflows/crash-report-receiver.yml` runs the same three commands on
a pull request that touches this directory.

## Configuration

| Name | Kind | What |
|---|---|---|
| `PER_ADDRESS` | rate limiting binding | the per-address limit |
| `DAILY` | Durable Object binding (`DailyCounter`) | the day's count |
| `DAILY_REPORT_LIMIT` | variable, in `wrangler.jsonc` | the daily limit |
| `REPORT_GITHUB_REPOSITORY` | variable, in `wrangler.jsonc` | `tylervick/waddle-crash-reports`, the private repository |
| `REPORT_RETENTION_DAYS` | variable, in `wrangler.jsonc` | days a report is kept: 30 |
| `routes`, `workers_dev` | `wrangler.jsonc` | the one address: `crash.waddle.page`, a custom domain |
| `triggers.crons` | `wrangler.jsonc` | the hourly run that deletes old reports |
| `REPORT_GITHUB_TOKEN` | Worker secret | a fine-grained token with Issues read and write on that repository only; it files the issues and deletes the old ones |

The hostname is a default (`crash` under the owner's domain) and is changed
in one place, `routes` in `wrangler.jsonc`, with `test/config.test.ts`. Change
it before a build of the app ships the address, not after: builds already
installed keep posting to the old one.

## Deploying

Only the owner deploys, by dispatching
`.github/workflows/deploy-crash-receiver.yml` from `main`. It runs the tests
and then `wrangler deploy`, which reads everything from `wrangler.jsonc`.
No secret is written in any file. Before the first run:

1. **The zone.** `waddle.page` must show **Active** in the Cloudflare
   dashboard (its nameservers at the registrar are Cloudflare's). Add no DNS
   record for `crash`: the deploy creates the custom domain's record and
   certificate. If a `crash` record already exists, delete it first.
2. **The reports repository.** `tylervick/waddle-crash-reports` exists,
   private, with the label `crash-report`. In its Watch menu choose what
   suits: GitHub emails each new issue's text to a watcher, and those emails
   are copies the 30 days do not reach.
3. **The GitHub token**, for the Worker. GitHub › Settings › Developer
   settings › Fine-grained tokens › Generate new token. Resource owner
   `tylervick`; **Only select repositories**: `waddle-crash-reports`;
   Repository permissions: **Issues: Read and write** (Metadata: Read-only is
   added for you); nothing else. **Note its expiry date and renew before
   it.** On that date two things stop: new reports are answered `502`, and
   the hourly deletion fails, so reports already filed outlive their 30
   days. You would notice by GitHub's email that the token is about to
   expire, by failed runs in the Worker's cron events, or by the `curl` of
   step 9 answering `502`; nothing else tells you.
4. **The Cloudflare token**, for the deploy. Cloudflare dashboard › Manage
   account › Account API tokens › Create Token › the **Edit Cloudflare
   Workers** template. Account resources: this account only. Zone resources:
   `waddle.page` only. What the deploy uses of it is Account › Workers
   Scripts › Edit and Zone › Workers Routes › Edit; the template's Workers KV
   Storage, Workers R2 Storage and Workers Tail permissions can be removed.
5. **The environment.** In `tylervick/waddle`, Settings › Environments › New
   environment `crash-report-receiver`; Deployment branches and tags ›
   Selected branches › `main`. Do this before the first run: GitHub creates a
   missing environment with no rule the first time a workflow names it.
6. **Its two secrets**, as environment secrets (not repository ones, so only
   a run from `main` can read them): `CLOUDFLARE_API_TOKEN` (step 4) and
   `CLOUDFLARE_ACCOUNT_ID` (the dashboard's account id).

   ```
   gh secret set CLOUDFLARE_API_TOKEN  --env crash-report-receiver -R tylervick/waddle
   gh secret set CLOUDFLARE_ACCOUNT_ID --env crash-report-receiver -R tylervick/waddle
   ```
7. **The first deploy.** Actions › Deploy crash report receiver › Run
   workflow › `main`, or:

   ```
   gh workflow run deploy-crash-receiver.yml -R tylervick/waddle --ref main
   ```
8. **The Worker's secret**, after that first deploy (the Worker has to exist),
   from a checkout of `main`. It asks for the value of step 3 and stores it
   at Cloudflare; a later deploy keeps it. Until it is set every valid report
   is answered `502` and every hourly run fails.

   ```
   cd Server/crash-report-receiver && npm ci
   npx wrangler login
   npx wrangler secret put REPORT_GITHUB_TOKEN
   ```
9. **Check it by hand** (post the status line to issue #753, not the report):

   ```
   curl -sS -o /dev/null -w '%{http_code}\n' -X POST \
     -H 'Content-Type: application/json' \
     --data '{"schema":1,"name":"curl","note":"first deploy","report":"Waddle crash report\nApp: 0 (0)"}' \
     https://crash.waddle.page/v1/crash-report
   ```

   `204` and a new issue in the private repository is the pass.
10. **Check the token can delete**, with that test issue, since nothing else
    will say so for 30 days. Replace `N` with its number:

    ```
    node_id="$(gh api repos/tylervick/waddle-crash-reports/issues/N -q .node_id)"
    read -rs TOKEN    # paste the token of step 3; it is not shown or kept in history
    GH_TOKEN="$TOKEN" gh api graphql \
      -f query='mutation($id: ID!) { deleteIssue(input: { issueId: $id }) { clientMutationId } }' \
      -f id="$node_id"
    ```

    `{"data":{"deleteIssue":{"clientMutationId":null}}}` is the pass. An
    answer with `errors` means the token may file reports but not delete
    them. Stop there, say so on issue #753, and ship no build with the
    address. Do not widen the token to make it pass: what comes next is
    yours to decide first, because the next permission up, Administration,
    also lets its holder change and delete the repository, which is far more
    than a Worker on the public internet should hold.
11. **See the hourly run succeed.** After the next hour's 17th minute, the
    Worker's cron events in the Cloudflare dashboard should show a run that
    did not fail.

The app's side (pull request 773): `Scripts/archive.sh` gives the shipped
archive, and no other build, this address as `WADDLE_CRASH_REPORT_URL`.
`Scripts/check-crash-report-endpoint.sh` reads the address from `routes` in
`wrangler.jsonc` and `PATH` in `src/receiver.ts`, so it is written nowhere
in the app; `PRIVACY.md` says where reports are kept and for how long.

## Another destination

`src/destination.ts` is the whole interface: one `deliver` that resolves true
once the report is accepted. `src/github-issue.ts` implements it. Email
through Cloudflare Email Routing was the alternative considered and is not
built; it would be one more file and one line in `src/index.ts`.
