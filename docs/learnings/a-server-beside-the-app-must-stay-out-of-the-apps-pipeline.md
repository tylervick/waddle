# A server beside the app must be kept out of the app's pipeline, in four places

The crash report receiver (`Server/crash-report-receiver`, issue #753) is the
first thing in this repository that is not the app. Every default here assumes
a change is the app, so each of these had to be decided, and the next
directory like it will meet them again:

- **`Scripts/release-due.sh` ships what it does not name.** A new top-level
  directory makes a TestFlight build due. `Server/crash-report-receiver/` is
  excluded by its full path, so a sibling under `Server/` still ships until
  someone classifies it; cases 13 and 15 of `Scripts/test-release-due.sh` pin
  both halves.
- **A job in `ci.yml` is a job the release waits for.**
  `Scripts/check-release-gate.sh` refuses a job that is not in `testflight`'s
  `needs:`, and the Worker's tests start with `npm ci`, so as a `ci.yml` job
  an npm registry outage would have stopped the app's release. They run in
  their own workflow, `crash-report-receiver.yml`, filtered to the paths they
  cover. Because its tests read `deploy-crash-receiver.yml`, that file is in
  the path filter too.
- **Node is not a mise tool here.** `mise.toml` keys both build caches and is
  a release input, and `.config/mise.toml` is held to an allowlist
  (`Scripts/check-mise-tools-registry.sh`). The workflows use
  `actions/setup-node` with the directory's own `.node-version`, which
  touches neither file.
- **GitHub creates an environment the first time a workflow names it, with no
  protection rule.** "Only `main` may deploy to it" is true only after the
  owner has made the environment and set the rule, so the deploy workflow also
  refuses any other ref itself, and reads its Cloudflare credentials as
  environment secrets. A repository secret of the same name would be readable
  from any branch's dispatched copy of the file.

Three things about the Worker's own tools that the documentation of a year
earlier gets wrong:

- The Workers test pool is `@cloudflare/vitest-plugin` now; Cloudflare's
  documentation calls it the replacement for `@cloudflare/vitest-pool-workers`,
  whose newest release (0.23.0, read 2026-12-24) depends on a Wrangler fifty
  versions behind. The documentation sends outbound request mocking to a
  separate package, so the tests stub the global `fetch` instead of taking a
  dependency for it.
- The rate limiting binding's window is 10 or 60 seconds and nothing else, and
  its count is approximate and per location. A limit per day needs its own
  counter; here that is a Durable Object holding a date and a number.
- A test double that answered every status with a body failed for 204 before
  the code under test ran: a response with a null-body status cannot be
  constructed with one. Give 204 and the redirects `null`.
