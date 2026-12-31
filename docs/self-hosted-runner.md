# A self-hosted runner for main's unit-test legs

One macOS job in four never gets a GitHub runner
([learning](learnings/a-job-github-never-started-is-re-run-for-you.md)). This
is how one Mac the owner already has takes some of `main`'s unit-test legs, as
a single runner slot inside a virtual machine, and how to build, check, update
and remove it.

Written 2026-12-30. **Nothing in the build section has been run**: no runner
exists yet, and the machine belongs to another agent. Each step that is taken
from a vendor's page and not tried says so, and the section
[What is proven](#what-is-proven-and-what-is-not) lists both sides. The
machine-side scripts are printed whole here so they can be lifted into the
repository that manages the Mac; this repository does not run them.

## The short version

- **The switch** is the repository variable `MAIN_UNIT_TEST_RUNNERS`, a JSON
  object from a leg to a runner label: `{"iphone":"waddle-mini"}`. Unset,
  every job runs on GitHub's runners exactly as before. Deleting it is the
  off switch.
- **Only** the first attempt of a push to `main` reads it, and only
  `ci.yml`'s three unit-test legs can. Pull requests, the helper suites, the
  UI tests and the TestFlight archive stay on GitHub's runners.
- **One leg to begin with**, not three: one runner runs one job at a time
  ([what it can carry](#what-one-m1-can-carry)).
- **Each job gets a fresh clone** of a base VM, with the internet and nothing
  else, under a Standard account made for it. The clone is deleted after the
  job.
- **A runner that is away does not hang `main`**: ten minutes after its legs
  are made, the run is cancelled and re-run on GitHub's runners, and a
  workflow run goes red to say so
  ([when the runner is away](#when-the-runner-is-away), with its limits).
- **It needs one standing credential on the Mac**, a token that can
  administer this one repository. That is more than a registration token, and
  [the credential](#the-credential) says why and what the alternative costs.

## Security position

Stated plainly, because GitHub's own advice is against this: "self-hosted
runners should almost never be used for public repositories on GitHub, because
any user can open pull requests against the repository and compromise the
environment"
([secure use](https://docs.github.com/en/actions/reference/security/secure-use)).

**What the jobs are given.** The unit-test legs hold no secret, name no
environment and take the workflow's `contents: read` token.
`Scripts/check-runner-switch.sh` refuses the ways of changing that which it
knows: the word `secrets` in the job or in `ci.yml` above `jobs:` (a
workflow-level `env:` reaches every job), an `environment:` or `permissions:`
on the job, and a wider workflow token. Its header lists what it reads; it is
a text check of the workflow files, not a proof. The
TestFlight archive holds the signing certificate, the App Store Connect key
and a token that can push tags; it stays on GitHub's runner, and the same
guard refuses the switch on any job but `unit-tests`.

**What "main only" rests on.** Three things, and only the second is
enforcement:

1. *The expression* in `ci.yml` sends a leg to the label only for
   `github.event_name == 'push' && github.ref == 'refs/heads/main'`. This
   governs main's own copy of the file and nothing else. For a `pull_request`
   run GitHub reads the workflow from the pull request, so a pull request can
   write any label it likes into `runs-on`.
2. *Approval.* The repository setting "Approval for running fork pull request
   workflows from contributors" is "Require approval for all external
   contributors" (read from the API on 2026-12-30:
   `approval_policy: all_external_contributors`). A fork's workflows do not
   run until the owner approves them, and approving a pull request that edits
   `runs-on` is what would hand it the runner. **Nothing else stands in front
   of a fork.** Read the workflow diff at every approval prompt. *Not
   confirmed: whether a later push to a pull request that was approved once
   asks again; GitHub's page does not say, so assume it may not, and look at
   an approved fork pull request's later pushes too.* Workflows triggered by
   `pull_request_target` are never held for approval; there is none here,
   they run main's copy of the file, and the expression needs `push`.
3. *Nothing limits which workflow may use the runner.* Runner groups, which
   restrict a runner to named workflows, exist for organisations only
   ([manage access](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/manage-access)).
   On a personal account's repository, any job of any run in the repository
   that names the label gets the runner. That includes a push to any branch
   and a pull request from a branch of this repository, neither of which
   needs approval: whoever can push here can reach the machine. That is the
   owner, agents working with his account, and every installed GitHub App
   with write access to contents and workflows (Renovate opens branches and
   pull requests in this repository). The label is not a secret either; it
   is in the public job list of every run that used it.

   And code merged to `main` runs there by design: the app's tests, the
   dependency updates that were merged, and the third-party sources a leg
   builds (SDL, OpenAL, the engine).

   `Scripts/check-runner-switch.sh` makes such a change go red in the helper
   job, which tells a reviewer. It does not stop the job, which has started
   by then.

**What a job that reaches the runner can do.** Run any code, as an
administrator of one VM clone, for as long as the launcher lets a clone live
(110 minutes). It gets no secret (a fork's run has none and a read-only
token). It cannot leave anything for a later job: the clone is deleted. It
cannot reach the house network or the tailnet if the
[network test](#6-network-the-internet-and-nothing-else) passes. What is left:

- it uses the house's internet connection and address for whatever it likes;
- it occupies the slot, so `main`'s leg waits, and the watchdog moves that
  run back to GitHub's runners after ten minutes;
- a flaw in Apple's hypervisor, or in the launcher, would put it in the
  Standard runner account on the Mac. **That account is not confined the way
  the VM is.** It owns the VM images and the credential below; it also has
  the Mac's whole network reach, which is the house's network and the
  tailnet (the tailnet belongs to the machine, not to a user), and it can
  read every file on the Mac and its mounted volumes that is readable by
  everyone. Softnet restricts the guest, not this account. On a Mac that
  holds private things, check what a Standard account can read before
  building (`sudo -u waddleci ls` on the home folders and volumes that
  matter; home folders are closed to other users by default, shared and
  external volumes often are not), and treat a hypervisor escape as reaching
  the house network.

**Caches.** A build cache saved from the self-hosted runner has its own key
(`…-self-hosted`), so nothing built on the Mac is ever restored into a pull
request's build or into GitHub's legs, and the reverse. The archive uses no
cache at all.

## The switch

```
MAIN_UNIT_TEST_RUNNERS = {"iphone":"waddle-mini"}
```

The keys are the `slug` of a leg in `ci.yml`'s matrix (`iphone`, `ipad`,
`duo`); the value is the runner's label. Add a leg by adding a key; no pull
request is needed. The owner sets it (Settings → Secrets and variables →
Actions → Variables, or `gh variable set MAIN_UNIT_TEST_RUNNERS --body '…'`).
Its value is public to anyone who can read the workflow's logs. Set it last,
after [the dress rehearsal](#7-dress-rehearsal-before-anything-is-registered).

| Value | What happens (each proven on a branch, see below) |
|---|---|
| unset, or empty | every leg on `xcode-27` |
| `{"iphone":"waddle-mini"}` | that leg of a push to main on the label, the others on `xcode-27` |
| the same, on a pull request | every leg on `xcode-27`; the value is not even parsed |
| the same, on a re-run | every leg on `xcode-27` |
| not JSON (`waddle-mini`, a stray quote) | the run on main fails before any leg is made and the release is skipped. Pull requests are unaffected. Fix the value and re-run. |
| JSON that is not an object, or `{"iphone":""}` | every leg on `xcode-27` |
| a label no runner has, or a number | the leg waits; see the next section |

### When the runner is away

A job for a self-hosted runner that is not there is not failed. It waits, for
up to 24 hours ("Job queue time", [limits](https://docs.github.com/en/actions/reference/limits)).
`timeout-minutes` does not count while a job is queued, the automatic re-run
([learning](learnings/a-job-github-never-started-is-re-run-for-you.md)) only
reads runs that have ended, and `main`'s CI runs share one concurrency group,
so every later merge waits behind it.

The Mac has FileVault on. After a power cut it stops at the unlock screen
until a person is there, and nothing on it can run before that. So the way
out is on GitHub's side, in two parts:

- **A re-run goes to GitHub's runners.** The expression tests
  `github.run_attempt == 1`. Cancel the run and re-run it, and its legs are on
  `xcode-27`.
- **`self-hosted-queue-watchdog.yml` presses that for you.** It starts when
  a CI run of main is requested while the variable is set, and looks once a
  minute. A run that arrives while another is going has no jobs until the
  earlier one ends (up to 112 minutes in December); the watchdog waits for
  it to start, for up to three hours. "Started" is read from the run's
  jobs, not from its status: GitHub calls a run `queued` while its jobs
  wait for runners, which is most of a run's life here. Once the run has
  jobs, when a leg
  has waited ten looks in a row with no leg running on the label, it cancels
  the run and re-runs the failed jobs. A leg waiting behind another leg that
  is running is the queue working, and is not counted.
  `Scripts/self-hosted-queue-watchdog.sh` has every rule.

  Its limits: a run held for more than three hours, or with a leg still
  waiting behind a busy runner two hours and twenty minutes after its jobs
  appeared, is given up on with a warning and nothing cancelled. When
  a newer merge is already waiting, the stuck run is cancelled and not
  re-run, and the newer run is the one that carries `main` (and is watched
  in its turn). And the re-run it makes is attempt 2, which is one of the
  two attempts the automatic re-run for GitHub's own lost jobs allows: a
  GitHub runner never acquired in that re-run is rescued once more, not
  twice.

**How someone notices.** The watchdog's own run ends red, with the error
"The self-hosted runner did not take main's unit-test legs", every time it had
to act. The CI run it rescued ends green. Whether GitHub mails the owner about
that red run depends on his notification settings, which were not read. Until
the runner is back or the variable is deleted, every merge loses about ten
minutes to this.

**The off switch.** Delete the variable:
`gh variable delete MAIN_UNIT_TEST_RUNNERS`. Runs that start afterwards are on
GitHub's runners. A run already waiting is not moved: cancel and re-run it.

**To tell that it is stuck by hand:**

```sh
# A leg queued on the label, and for how long.
gh run list --workflow CI --branch main --limit 5
gh api "repos/tylervick/waddle/actions/runs/<run>/jobs" \
  --jq '.jobs[] | select(.status != "completed") | [.name, .status, .created_at, (.labels | join(","))] | @tsv'
# Is a runner registered and online? (Needs the owner's own login.)
gh api repos/tylervick/waddle/actions/runners --jq '.runners[] | [.name, .status, .busy] | @tsv'
```

On the Mac: `tail ~/waddle-runner/launcher.log` (as the runner account) and
`tart list`.

## What one M1 can carry

Measured from the API on 2026-12-30 over the last 40 pushes to main
(2026-12-16 to 12-30; 117 first-attempt unit legs):

| Leg | Wait for a runner: median, p90, max (min) | Green duration: median, p90 (min) |
|---|---|---|
| iPhone | 13, 84, 95 | 21, 42 |
| iPad | 10, 56, 124 | 23, 31 |
| iPhone Duo | 8, 55, 105 | 28, 33 |

25 of the 117 never got a runner. A merge every 9 hours on average, six on the
busiest day. GitHub's runner for these jobs reports 3 cores and 7.0 GB.

- **By volume it is easy.** All three legs are about 72 runner-minutes a
  merge: 3 to 7 hours of the 24 a day one slot has.
- **By the clock it is not.** One slot runs the legs one after another. Three
  legs in a row are about 72 minutes at GitHub's speed, against a typical 40
  (a ten-minute wait and the longest leg) when GitHub's runners are there.
  The Mac would have to be nearly twice as fast as GitHub's runner for three
  legs to break even on an ordinary day.
- **So: one leg first, the iPhone's.** It is the shortest, it has had the
  worst waits, and it exercises the most of the workflow (the privacy
  manifest check, and the cold build when the notices change). The release
  then waits for the slower of that leg on the Mac and the other two on
  GitHub, and one fewer job asks GitHub for a runner per merge.
- **Add a second or third leg** when the measured durations say the legs sent
  to the Mac, added together, finish before GitHub's slowest leg usually
  does. Three legs also means no leg of a merge depends on GitHub having a
  runner, which is worth some minutes; that is the owner's trade to make,
  and it is one edit of the variable.
- **Not the UI tests.** A merge's UI build and four shards are about 320
  runner-minutes, 52 to 62 minutes a shard: 14 to 32 hours a day at the
  merge rates above, on one slot.
- **Not the archive**, ever ([security](#security-position)).
- The helper suites (9 minutes, no simulator) would fit, and are not switched
  in this change.

## The credential

"A fresh clone for every job" has a price that the first plan missed: an
ephemeral runner's registration is used up by its one job, so **every job
needs a new registration**, and a registration token lives one hour. Something
on the Mac has to be able to ask GitHub for one, unattended.

**Design A (recommended): the launcher holds a token and makes a
just-in-time runner per job.**

- *Kind:* a fine-grained personal access token.
- *Scope:* resource owner `tylervick`, "Only select repositories":
  `tylervick/waddle`, repository permission **Administration: Read and
  write** and nothing else. That is the narrowest permission GitHub has for
  registering a repository's runner
  ([permissions](https://docs.github.com/en/rest/authentication/permissions-required-for-fine-grained-personal-access-tokens)).
  The narrower "Self-hosted runners" permission exists for organisations
  only.
- *Lifetime:* set an expiry of 90 days or less; note the date. An expired
  token looks like a runner that is away, and the watchdog covers it.
- *Who creates it:* the owner, in GitHub's settings (Developer settings →
  Fine-grained tokens). No agent creates it, and it is never printed, pasted
  into a chat or passed on a command line.
- *Where it lives:* one file on the Mac, `~/.config/waddle-runner/github-token`
  in the runner account's home, mode 0600, owned by that account. FileVault
  encrypts it at rest. An administrator of the Mac can read it; nobody else.
- *Where it is used:* only by the launcher, on the host, for
  `POST /repos/tylervick/waddle/actions/runners/generate-jitconfig`. What
  goes into the VM is the result: a configuration for one runner that
  "perform[s] at most one job before being automatically removed"
  ([secure use](https://docs.github.com/en/actions/reference/security/secure-use)).
  The token never enters a VM, and no shared folder can see it.
- **What it is worth to a thief, plainly:** Administration write on this
  repository changes its settings, removes branch rules and adds deploy keys.
  With a deploy key, someone can push to `main`, and a push to `main` ships
  to TestFlight. Whoever reads that file owns the repository. It is the
  reason for the separate account, the 0600 file and the network test.

**Design B: a runner registered once, inside the base image, with no token on
the host.** The owner makes one registration token by hand, uses it once
inside the VM (`config.sh` without `--ephemeral`), and the registered VM
becomes the base image. Each clone starts `run.sh --once` and is deleted
after its job. What stands on the Mac is then only the runner's own identity,
which can receive this repository's jobs and nothing else.

- GitHub can hand a second job to such a runner while it is shutting down;
  that job is lost. It is the reason `--ephemeral` exists, and `--once` is
  kept "since customers still relies on it" with a deprecation warning
  (`actions/runner` source). With three legs queued behind each other this
  would happen on most merges. With one leg per merge it is unlikely.
- The identity is inside every clone, where a job can read it. A job on
  `main` that copied it could pose as the runner later and report results
  for a leg the release waits for.
- A runner that does not connect for 14 days is removed, and the owner
  registers again by hand.
- Not tested here.

**Recommendation: A.** It is the arrangement GitHub documents for one job
per machine, it loses no jobs, and a job can take nothing from the VM that
outlives it. B is the choice if a token that can administer the repository
must not exist on that Mac at all; it then means one leg only, and accepting
the two weaknesses above. The decision is the owner's, and the build below
is written for A.

## Build

Sizes and names used below: the runner account is `waddleci`, the label is
`waddle-mini`, the base VM is `waddle-runner-base`, clones are
`waddle-job-<time>`. The VM tool is [Tart](https://tart.run/).

**Why Tart.** Checked on its own pages on 2026-12-30: the repository is now
`github.com/openai/tart` (Cirrus Labs joined OpenAI); the licence is the
Functional Source License 1.1 with an Apache 2.0 future licence, which permits
"your internal use and access" and forbids only offering it to others as a
competing product; the fees it once had are gone; release 2.43.0 is dated
2026-12-10. It is the only tool found with a current release, a guest agent
and published macOS 27 images with Xcode 27.1. Cilicon and Tartelet, which
automate exactly this job, are built on Tart's images, document
organisations or look unmaintained, and need a GitHub App with the same
Administration permission. Lume and UTM have no such images.

### 0. Before anything: room, and a record of the machine

*Admin.* The base image is 97 GB on disk (82 GB to download, once). Clones
share its blocks and add only what a job writes. Have 160 GB free.

Record the machine as it is, to compare against after the install and after
removal ([check](#removal-and-the-check-that-nothing-else-changed)):

```sh
#!/bin/bash
# host-snapshot.sh <directory>: what could change, as it is now. Run as an admin.
set -euo pipefail
out="${1:?usage: host-snapshot.sh <directory>}"; mkdir -p "$out"
sudo pfctl -sr                         > "$out/pf-rules.txt" 2>&1 || true
sudo pfctl -sn                         > "$out/pf-nat.txt" 2>&1 || true
sudo lsof -nP -iTCP -sTCP:LISTEN | awk '{ print $1, $3, $9 }' | sort -u > "$out/listening.txt"
ifconfig -l | tr ' ' '\n' | sort       > "$out/interfaces.txt"
netstat -rn -f inet | awk '{ print $1, $2, $NF }' > "$out/routes.txt"
sysctl net.inet.ip.forwarding          > "$out/forwarding.txt"
scutil --dns | grep -E 'nameserver|domain' | sort -u > "$out/dns.txt"
ls -1 /Library/LaunchDaemons /Library/LaunchAgents > "$out/launchd-files.txt"
sudo launchctl list | awk '{ print $3 }' | sort > "$out/launchd-system.txt"
dscl . list /Users | grep -v '^_'      > "$out/users.txt"
dscl . read /Groups/admin GroupMembership > "$out/admins.txt"
/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate > "$out/firewall.txt"
find /opt/homebrew/bin /usr/local/bin -perm -4000 2>/dev/null | sort > "$out/setuid.txt"
df -g / | awk 'NR == 2 { print "free GB:", $4 }' > "$out/disk.txt"
if command -v tailscale >/dev/null 2>&1; then tailscale status > "$out/tailscale.txt" 2>&1 || true; fi
echo "wrote $out"
```

Run it now into `~/waddle-runner-snapshots/before`.

### 1. The account and the tools

*Admin (the owner). These are the only steps that need an administrator,
with step 8 and the removal.*

1. Create a **Standard** account, `waddleci`, used for nothing else (System
   Settings → Users & Groups; not an administrator, and not the existing
   build account). It never needs to be logged in at the screen.
2. Install the tools: `brew install openai/tools/tart jq`. The Tart formula
   brings `openai/tools/softnet`. Then `brew pin tart softnet`, so an upgrade
   is a decision (it undoes the next line).
3. Softnet needs root to create the VM's network interface and drops it at
   once. Give it the set-user-ID bit, which is what Tart itself does when
   asked:

   ```sh
   real="$(readlink -f "$(brew --prefix)/bin/softnet")"
   sudo chown root "$real" && sudo chmod u+s "$real"
   ```

   A Standard account cannot use `sudo`, so without this `tart run
   --net-softnet` fails for `waddleci`. *Not tested: that a Standard account
   can then run it; the bit applies to whoever can execute the file.*
4. Create the token described under [the credential](#the-credential), and
   put it in place without printing it:

   ```sh
   sudo -u waddleci mkdir -p -m 700 /Users/waddleci/.config/waddle-runner
   # Paste the token at the prompt; it is not echoed and not in the history.
   read -rs token && printf '%s\n' "$token" \
     | sudo -u waddleci tee /Users/waddleci/.config/waddle-runner/github-token > /dev/null
   unset token
   sudo -u waddleci chmod 600 /Users/waddleci/.config/waddle-runner/github-token
   ```

### 2. Does it need a desktop session?

Tart needs no window: `tart run --no-graphics`. It does have one requirement
that matters for a machine nobody sits at. Its FAQ: "Starting from macOS 15
(Sequoia), there's an undocumented requirement from Virtualization.Framework
… to have an unlocked `login.keychain` available at the times when running a
VM", failing otherwise with `SecKeyCreateRandomKey_ios failed`
([FAQ](https://tart.run/faq/), "Headless machines"). The launcher therefore
unlocks `waddleci`'s login keychain before each VM (step 3).

*Not confirmed by any page: that this works from a LaunchDaemon, for an
account with no desktop session.* Step 8 tries that first and says what to
fall back to.

### 3. The keychain

*Runner account.* Tart's FAQ gives two ways. Log the account in at the screen
once, and its keychain exists with the account's password, which the launcher
would then need to unlock it. The other way needs no password anywhere and no
login at the screen, and is the one used here: a login keychain with an empty
password, which holds nothing of ours (the token is a file, not a keychain
item).

```sh
security delete-keychain login.keychain 2>/dev/null || true
security create-keychain -p '' login.keychain
security unlock-keychain -p '' login.keychain
security login-keychain -s login.keychain
```

The FAQ says of this that it "might stop working at some point in the
future".

### 4. The base image

*Runner account, in a terminal as `waddleci`* (`su -l waddleci` from an admin
session, or SSH).

```sh
tart clone ghcr.io/cirruslabs/macos-golden-gate-xcode:27.1 waddle-runner-base
tart set waddle-runner-base --cpu 4 --memory 8192
tart run waddle-runner-base --no-graphics --net-softnet --net-softnet-block="out @host" &
tart exec waddle-runner-base sw_vers              # waits for the guest agent
# Name servers first: with the Mac closed to the VM, nothing resolves until
# the VM asks public ones (list the services with -listallnetworkservices).
tart exec waddle-runner-base networksetup -setdnsservers Ethernet 1.1.1.1 9.9.9.9
```

*Not tested: whether `networksetup -setdnsservers` needs `sudo` in the guest
(the image's `admin` has it without a password); if the setting does not
show in `-getdnsservers`, repeat it with `sudo`.*

**The base image is booted with the same network as a job, always**: during
this build, and at every later maintenance boot. It is somebody else's image
with a great deal installed in it, and on Tart's default network it could
reach the Mac and the house. Softnet allows the internet, so the downloads
below work. Run the [network test](#6-network-the-internet-and-nothing-else)
against it once it is up, before going on.

That image is built by `cirruslabs/macos-image-templates` (last pushed
2026-12-18). From its templates: Xcode is at `/Applications/Xcode_27.1.app`
and selected, the user is `admin` with passwordless `sudo`, `/Users/runner`
is a link to `/Users/admin`, Homebrew, mise, jq, gh and the guest agent are
installed, and `~/actions-runner` holds an unconfigured runner. *Which
simulator runtimes it holds, and its macOS version, are not listed anywhere;
the checks below are what decide.*

Everything from here runs inside the VM: `tart exec -i -t waddle-runner-base
zsh`, or SSH to `tart ip waddle-runner-base` as `admin`.

1. **Xcode.** `xcodebuild -version` must say `Xcode 27.1`. GitHub's runner
   has `Build version 27A9275` (job log, 2026-12-30); note the image's if it
   differs. `xcode-select -p` must be
   `/Applications/Xcode_27.1.app/Contents/Developer`; the setup action then
   never calls `sudo`.
2. **Runtimes: iOS 27.1 and iOS 27.2, and nothing else.**
   `xcrun simctl runtime list` shows what is there. iOS 27.1 comes with this
   Xcode. For 27.2: `xcodebuild -downloadPlatform iOS -buildVersion 27.2`.
   *Not tested: that Xcode 27.1 will download a runtime newer than itself.
   If it refuses, export it on a Mac that has it
   (`xcodebuild -downloadPlatform iOS -buildVersion 27.2 -exportPath <dir>`)
   and import it in the VM (`xcodebuild -importPlatform <file>`); Apple
   documents this pair for exactly that.* Delete the rest
   (`xcrun simctl runtime delete <id>` for tvOS, watchOS, visionOS): they
   cost disk, and each job's first step would otherwise delete them again.
3. **Devices**, by the names `ci.yml` pins, each booted once so that no job
   pays a first boot
   ([learning](learnings/a-first-boot-blocks-every-coresimulator-client.md)):

   ```sh
   xcrun simctl create "iPhone 18 Pro" com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro com.apple.CoreSimulator.SimRuntime.iOS-27-2
   xcrun simctl create "iPad Pro 13-inch (M4)" com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M4-8GB com.apple.CoreSimulator.SimRuntime.iOS-27-2
   xcrun simctl create "iPhone Duo" com.apple.CoreSimulator.SimDeviceType.iPhone-Duo com.apple.CoreSimulator.SimRuntime.iOS-27-1
   for d in "iPhone 18 Pro" "iPad Pro 13-inch (M4)" "iPhone Duo"; do
     xcrun simctl bootstatus "$d" -b && xcrun simctl shutdown "$d"
   done
   ```

   Skip a `create` for a device `xcrun simctl list devices` already shows
   under that runtime: two of one name is the trap
   `Scripts/ensure-ipad-simulator.sh` exists for.
4. **The pinned tools, and the proof that the names resolve.** Use the
   repository's own checks:

   ```sh
   git clone --depth 1 https://github.com/tylervick/waddle.git ~/waddle-check && cd ~/waddle-check
   mise trust && mise install          # cmake, ninja, xcodegen, uv at the pinned versions
   Scripts/check-simulator-available.sh "iPhone 18 Pro" 27.2
   Scripts/check-simulator-available.sh "iPad Pro 13-inch (M4)" 27.2
   Scripts/check-simulator-available.sh "iPhone Duo" 27.1
   ```

   The setup action does not use GitHub's cache for these tools on a
   self-hosted runner, so what is installed here is what a job uses, with
   nothing fetched. When a pin moves past the image, a job installs the new
   version from its registry, slower but right. Leave `~/waddle-check` for
   the dress rehearsal and delete it after.
5. **The runner.** Replace `~/actions-runner` with the current release, and
   check its digest against the one on the release page
   (<https://github.com/actions/runner/releases>; 2.339.1 on 2026-12-16 is
   `actions-runner-osx-arm64-2.339.1.tar.gz`). Do not run `config.sh`:
   design A configures nothing in the image.
6. **Name servers.** Already set above; check with
   `networksetup -getdnsservers Ethernet`. The VM never asks the Mac, and so
   never the house's or the tailnet's resolver, for a name.
7. **`echo $ImageOS` must print nothing.** GitHub's images set it; the mise
   action keys on it.
8. **The job runner**, the one piece of ours in the image. It starts at
   login, does nothing on a boot without the launcher's folder (so the image
   can be maintained), and otherwise runs one job and powers the VM off:

   ```sh
   cat > ~/waddle-run-one-job.sh <<'EOF'
   #!/bin/bash
   # Runs one GitHub Actions job from the just-in-time configuration the host
   # shares in, then powers the VM off. Without that folder this is a
   # maintenance boot: do nothing. The folder may be mounted a little after
   # login, so its absence is believed only after a minute.
   job="/Volumes/My Shared Files/job"
   for _ in $(seq 30); do [ -d "$job" ] && break; sleep 2; done
   [ -d "$job" ] || exit 0
   for _ in $(seq 60); do [ -s "$job/jitconfig" ] && break; sleep 2; done
   if [ -s "$job/jitconfig" ]; then
     cd "$HOME/actions-runner" && ./run.sh --jitconfig "$(cat "$job/jitconfig")"
   fi
   sudo shutdown -h now
   EOF
   chmod +x ~/waddle-run-one-job.sh
   cat > ~/Library/LaunchAgents/com.waddle.run-one-job.plist <<'EOF'
   <?xml version="1.0" encoding="UTF-8"?>
   <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
   <plist version="1.0"><dict>
     <key>Label</key><string>com.waddle.run-one-job</string>
     <key>ProgramArguments</key><array><string>/Users/admin/waddle-run-one-job.sh</string></array>
     <key>RunAtLoad</key><true/>
     <key>StandardOutPath</key><string>/Users/admin/waddle-run-one-job.log</string>
     <key>StandardErrorPath</key><string>/Users/admin/waddle-run-one-job.log</string>
   </dict></plist>
   EOF
   ```

   *Not tested: that the image logs `admin` in at boot so that a LaunchAgent
   runs (the templates set automatic login). If it does not, the same script
   goes in `/Library/LaunchDaemons` with `UserName` `admin`. Not tested
   either: when the shared folder appears relative to login. If the script
   gives up before the folder is mounted, the VM runs no job and never
   powers off, and the launcher waits out its 110 minutes; the rehearsal
   with a `--dir` share (step 7) is where to see it.*
9. Shut down (`sudo shutdown -h now`), then on the host free the download:
   `tart prune --entries caches`. `tart list` must still show
   `waddle-runner-base`.

### 5. Resources: 4 cores and 8 GB first

`tart set waddle-runner-base --cpu 4 --memory 8192` (already done above; the
image's own default is the same). That is more than GitHub's runner for
these jobs (3 cores, 7.0 GB), on a 16 GB host that has other work.

**What says whether it is enough**, all printed by the job itself:

- the heartbeat lines in the test step (`WADDLE_HEARTBEAT … free=…%
  swapused=…M late=…s`): on GitHub's runner a Duo leg reached `free=56%` and
  `swapused=275M`. Swap climbing past about 1 GB, or `late=` over 60 s, is a
  VM short of memory or cores;
- the step "Report the runner's memory and load" at the end;
- the leg's duration against the medians above (21, 23, 28 minutes);
- on the host while a leg runs: `memory_pressure | tail -1` and
  `sysctl vm.swapusage`. If the host swaps, the VM is too big for what else
  the Mac does, whatever the job says.

Raise to 6 cores or 10 GB only on that evidence, one at a time.

**One VM at a time.** The launcher starts a clone only after deleting any
left over. (Apple's framework refuses to start a guest past its own limit,
which Tartelet's README gives as two; Apple's page gives no number.)

**Not at the same time as other builds on the Mac.** The launcher starts a
VM only when a leg of `main` is actually waiting, and before it does it
checks two things: the file `~/waddle-runner/hold` must not exist, and the
one-minute load must be under `LOAD_LIMIT`. Anything else that builds on the
Mac creates that file while it runs and removes it after; how that account is
allowed to write there (a shared group on the directory, or another path set
in `HOLD_FILE`) is the admin's to arrange. While the launcher holds off, the
leg waits, and after ten minutes the watchdog sends the run to GitHub's
runners, which is the right outcome for a busy machine. A leg that has
started cannot be paused.

### 6. Network: the internet and nothing else

`tart run --net-softnet` replaces the default shared network with Softnet.
From its source and help text (read 2026-12-30, not run): the VM may send
only to "globally routable IPv4 addresses" and to "gateway IP of the vmnet
bridge". Not globally routable, and so blocked, are 10/8, 172.16/12,
192.168/16, link-local 169.254/16 and the tailnet's 100.64/10. IPv6 is
dropped entirely.

**The gateway is the Mac itself, on every port, and it is allowed by
default**, though Tart's FAQ says otherwise. The launcher closes it with
`--net-softnet-block="out @host"`. Softnet answers DHCP itself, and the VM's
name servers are public ones (step 4.6), so nothing the VM needs is at that
address. *Not tested. The rule syntax is from the source's `main` branch and
may be newer than the Homebrew release; if `tart run` rejects it, the test
below fails at "the Mac at the gateway" and the runner must not be
registered until a rule that passes is found (a `pf` rule on the host for the
VM's interface is the other route, and needs the same test).*

**The test.** Run it as `waddleci` against a clone started exactly as the
launcher starts one. Give it addresses that are alive: each must answer the
Mac first, or a dead address would pass as a blocked one.

```sh
#!/bin/bash
# network-test.sh <vm> <host:port>...   e.g. the router's admin page, the
# Mac's own LAN address and SSH port, a tailnet peer, a home service.
# Proves the VM reaches the internet and none of the addresses given, each
# of which the Mac itself can reach. Exits non-zero on any failure.
set -euo pipefail
vm="${1:?usage: network-test.sh <vm> <host:port>...}"; shift
[ $# -ge 1 ] || { echo "give at least one private address the Mac can reach" >&2; exit 2; }
bad=0
no()  { echo "FAIL: $1"; bad=1; }
yes() { echo "ok - $1"; }
in_vm() { tart exec "$vm" /bin/sh -c "$1"; }

if in_vm 'curl -fsS -m 20 -o /dev/null https://github.com'; then yes "the VM reaches github.com"
else no "the VM cannot reach github.com"; fi
if in_vm 'curl -fsS -m 20 -o /dev/null https://api.github.com/zen'; then yes "the VM reaches api.github.com"
else no "the VM cannot reach api.github.com"; fi
if in_vm 'curl -6 -fsS -m 8 -o /dev/null https://ipv6.google.com'; then no "the VM has IPv6 to the internet, which Softnet was read as dropping"
else yes "the VM has no IPv6"; fi

# The Mac as the VM sees it: its default gateway.
gateway="$(in_vm "route -n get default | awk '/gateway:/ { print \$2 }'")"
for port in 22 53 80 445 5900; do
  if in_vm "nc -z -G 3 $gateway $port"; then no "the Mac at the gateway ($gateway) answers the VM on port $port"; fi
done
yes "checked the Mac at the gateway ($gateway) on ports 22 53 80 445 5900"

for target in "$@"; do
  host="${target%:*}"; port="${target##*:}"
  if ! nc -z -G 3 "$host" "$port"; then
    no "$target does not answer the Mac either, so it proves nothing; give an address that is up"
    continue
  fi
  if in_vm "nc -z -G 4 $host $port"; then no "the VM reaches $target"
  else yes "the Mac reaches $target and the VM does not"; fi
done
if [ "$bad" -ne 0 ]; then echo "network test FAILED"; exit 1; fi
echo "network test passed"
```

Run it with at least: the router, the Mac's own LAN address on a port it
listens on (from `listening.txt` in the snapshot), a tailnet peer by its
`100.x` address, and one home service. Keep the output with the snapshots.
Run it again after any upgrade of Tart, Softnet or macOS.

### 7. Dress rehearsal, before anything is registered

*Runner account.* Run a leg by hand in a clone, with no runner and no
credential involved. It answers "do the jobs work on this machine" and "is 8
GB enough" before `main` depends on it.

```sh
tart clone waddle-runner-base waddle-job-rehearsal
tart run waddle-job-rehearsal --no-graphics --net-softnet --net-softnet-block="out @host" &
tart exec -i -t waddle-job-rehearsal zsh
#   …inside the VM, in ~/waddle-check (git pull first), what the leg does:
#   Scripts/build-deps.sh && Scripts/build-engine.sh        (a cold build: about 9 minutes on GitHub)
#   Scripts/fetch-freedoom.sh && Scripts/generate-build-info.sh && (cd App && xcodegen generate)
#   Scripts/runner-heartbeat.sh 30 &
#   xcodebuild -project App/Waddle.xcodeproj -scheme Waddle \
#     -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2' \
#     -only-testing:WaddleTests -skip-testing:WaddleTests/HeroCaptionFitTests test
tart stop waddle-job-rehearsal; tart delete waddle-job-rehearsal
```

Record the test step's duration and the heartbeat's worst `free=` and
`swapused=`. Run the network test (step 6) against this clone while it is
up. Repeat for the Duo (`name=iPhone Duo,OS=27.1`, without `-skip-testing`)
before sending that leg.

### 8. The launcher, and starting at boot

*Runner account* for the script; *admin* for the one file under `/Library`.

`~/waddle-runner/launcher.sh`:

```sh
#!/bin/bash
# One fresh VM per job, one VM at a time, and only when main has a leg waiting.
#   - asks GitHub whether a first-attempt CI run of main has a job queued for LABEL
#   - if so, and the Mac is not busy: makes a just-in-time runner configuration,
#     clones the base image, runs the clone with the internet only, waits for it
#     to power off (the VM does that itself after one job), deletes it
# The token is read from TOKEN_FILE for each call and is never in an argument,
# an environment variable or a folder the VM can see.
set -euo pipefail
export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin

REPO=tylervick/waddle
LABEL=waddle-mini
BASE=waddle-runner-base
PREFIX=waddle-job-
HOME_DIR="$HOME/waddle-runner"
TOKEN_FILE="$HOME/.config/waddle-runner/github-token"
HOLD_FILE="$HOME_DIR/hold"
LOAD_LIMIT=8            # one-minute load above which no VM is started
MAX_VM_SECONDS=6600     # 110 minutes; the legs' own limit is 90
POLL_SECONDS=30

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

api() { # <method> <path under the repository> [json body]
  local method="$1" path="$2" body="${3:-}"
  curl -fsS --max-time 30 -X "$method" \
    -K <(printf 'header = "Authorization: Bearer %s"\n' "$(<"$TOKEN_FILE")") \
    -H 'Accept: application/vnd.github+json' \
    ${body:+-d "$body"} "https://api.github.com/repos/$REPO$path"
}

# Prints how many jobs of a first-attempt CI run of main are queued for LABEL.
legs_waiting() {
  local status runs id jobs count total=0
  for status in queued in_progress; do
    runs="$(api GET "/actions/workflows/ci.yml/runs?branch=main&event=push&status=$status&per_page=10")" || return 1
    for id in $(jq -r '.workflow_runs[] | select(.run_attempt == 1) | .id' <<< "$runs"); do
      jobs="$(api GET "/actions/runs/$id/jobs?per_page=100")" || return 1
      count="$(jq --arg label "$LABEL" \
        '[.jobs[] | select(.status == "queued" and ((.labels // []) | index($label)))] | length' <<< "$jobs")"
      total=$((total + count))
    done
  done
  echo "$total"
}

# No clone outlives its job: stop and delete anything of ours that is left.
delete_clones() {
  local vm
  for vm in $(tart list --source local -q | grep "^$PREFIX" || true); do
    log "deleting leftover clone $vm"
    tart stop "$vm" --timeout 20 >/dev/null 2>&1 || true
    tart delete "$vm" || log "could not delete $vm"
  done
}

host_is_busy() {
  [ ! -e "$HOLD_FILE" ] || { echo "hold file present"; return 0; }
  local load; load="$(sysctl -n vm.loadavg | awk '{ print int($2) }')"
  [ "$load" -lt "$LOAD_LIMIT" ] || { echo "load $load"; return 0; }
  return 1
}

run_one_job() {
  local name share response runner_id watchdog status=0
  name="$PREFIX$(date +%s)"
  share="$(mktemp -d "$HOME_DIR/job.XXXXXX")"
  chmod 700 "$share"
  response="$(api POST /actions/runners/generate-jitconfig \
    "{\"name\":\"$name\",\"runner_group_id\":1,\"labels\":[\"$LABEL\"]}")" \
    || { log "GitHub refused a runner configuration (token expired?)"; rm -rf "$share"; return 1; }
  runner_id="$(jq -r '.runner.id' <<< "$response")"
  jq -r '.encoded_jit_config' <<< "$response" > "$share/jitconfig"
  unset response

  security unlock-keychain -p '' login.keychain
  tart clone "$BASE" "$name"
  log "running $name (runner $runner_id)"
  ( sleep "$MAX_VM_SECONDS"; log "$name outlived $MAX_VM_SECONDS s; stopping it"; tart stop "$name" --timeout 20 ) &
  watchdog=$!
  tart run "$name" --no-graphics --net-softnet --net-softnet-block="out @host" \
    --dir="job:$share:ro" || status=$?
  kill "$watchdog" 2>/dev/null || true
  log "$name ended (tart run exit $status)"
  tart delete "$name" || log "could not delete $name"
  rm -rf "$share"
  # Used, the runner has removed itself and this is a 404. Unused, it would
  # sit in the list for a day.
  api DELETE "/actions/runners/$runner_id" >/dev/null 2>&1 || true
}

mkdir -p "$HOME_DIR"
log "launcher started"
delete_clones
while :; do
  if waiting="$(legs_waiting)"; then
    if [ "$waiting" -gt 0 ]; then
      if why="$(host_is_busy)"; then
        log "$waiting leg(s) waiting; holding off: $why"
      else
        delete_clones
        run_one_job || true
        continue
      fi
    fi
  else
    log "could not ask GitHub what is waiting"
  fi
  sleep "$POLL_SECONDS"
done
```

Two things about it that are choices:

- **It starts a VM only when `main` has a leg waiting**, not before. An idle
  VM would hold 8 GB of a 16 GB Mac all day, and a runner sitting registered
  is there for any job that names the label. The cost is under a minute of
  boot per leg. It narrows that exposure and does not close it: once the
  runner is up, GitHub gives it whichever job naming the label it picks.
- **The shared folder is read-only and holds one file**, the single-use
  configuration. Nothing writable is shared, so a job can leave nothing
  behind on the Mac. The toolchain, runtimes and tools are in the image.
  What crosses the Wi-Fi for a job is the checkout, Freedoom (24 MB, every
  run by design) and the two build caches from GitHub's cache service (the
  dependency one is 11 MB), or their sources when a fingerprint is new.

**Starting at boot.** `/Library/LaunchDaemons/com.waddle.runner-launcher.plist`,
installed by the admin (`sudo cp`, `sudo chown root:wheel`, mode 644,
`sudo launchctl bootstrap system <file>`):

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.waddle.runner-launcher</string>
  <key>UserName</key><string>waddleci</string>
  <key>ProgramArguments</key><array><string>/Users/waddleci/waddle-runner/launcher.sh</string></array>
  <key>EnvironmentVariables</key><dict><key>HOME</key><string>/Users/waddleci</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>60</integer>
  <key>StandardOutPath</key><string>/Users/waddleci/waddle-runner/launcher.log</string>
  <key>StandardErrorPath</key><string>/Users/waddleci/waddle-runner/launcher.log</string>
</dict></plist>
```

It starts when the Mac has been unlocked after a restart, with nobody logged
in as `waddleci`. **With FileVault on, nothing starts before that unlock**:
after a power cut the runner is down until a person is at the Mac, and the
watchdog is what keeps `main` moving meanwhile.

*Not tested: that Tart runs a VM from a daemon, for an account with no
desktop session (step 2).* Prove it by restarting the Mac, unlocking it,
logging nobody in as `waddleci`, and watching `launcher.log` take a job (or
run the rehearsal clone from `sudo launchctl asuser`). If it fails with the
keychain error, the fallback is the same script as a LaunchAgent in
`~waddleci/Library/LaunchAgents`, which runs only while `waddleci` is logged
in at the screen; with FileVault there is no automatic login, so a person
then logs that account in after every restart.

### 9. Switch it on

1. *Admin:* run `host-snapshot.sh` again into `…/installed` and read the
   differences. Expected: the account, the daemon, the set-user-ID bit, less
   disk. Anything else is a finding.
2. *Owner:* `gh variable set MAIN_UNIT_TEST_RUNNERS --body '{"iphone":"waddle-mini"}'`.
3. On the next merge, the iPhone leg's log starts with the runner's name
   (`waddle-job-…`), the step "Report the runner's memory and load" says
   `memory: 8.0 GB, cpus: 4`, and the cache steps name keys ending
   `-self-hosted`. The first leg on a new engine fingerprint builds cold.
4. **Check the runner's labels**, while it is registered and before trusting
   the label as the only way in:
   `gh api repos/tylervick/waddle/actions/runners --jq '.runners[] | [.name, (.labels | map(.name) | join(","))] | @tsv'`
   (the owner's login). They must be `waddle-mini` and nothing else. *Not
   confirmed: GitHub's page does not say whether a just-in-time runner is
   also given the default labels `self-hosted`, `macOS` and `ARM64`.* If it
   is, a job that asks for `self-hosted` reaches the Mac too; the guard
   refuses that label in this repository's files, and the exposure to a pull
   request that writes it is the one already described.

## Updating

| When | What |
|---|---|
| Every month, and before the token's expiry date | The runner: GitHub stops giving jobs to a runner more than 63 days behind a release. Boot the base image without the launcher's folder and with the job's network (`tart run waddle-runner-base --no-graphics --net-softnet --net-softnet-block="out @host"`), replace `~/actions-runner` (step 4.5), shut down. A new token: replace the file (step 1.4). |
| `XCODE_VERSION`, `SIMULATOR_OS`, `SIMULATOR_OS_DUO` or a `SIMULATOR_DEVICE*` pin changes in `ci.yml` | The image no longer matches, and the leg fails by name ("not found on this runner image", or the simulator check). Delete the variable first, rebuild the image, rehearse, set it again. Renovate's pull requests for `mise.toml` need nothing: a job installs a newer tool itself. |
| Tart, Softnet or macOS on the host is upgraded | `brew upgrade` replaces Softnet without its set-user-ID bit: redo step 1.3. Run the network test again before the next job; stop the launcher meanwhile (`sudo launchctl bootout system/com.waddle.runner-launcher`). |
| The base image is rebuilt | Build under a new name and rehearse. Then, with the launcher stopped: `tart delete waddle-runner-base`, `tart clone <new> waddle-runner-base`, `tart delete <new>`. |

## Removal, and the check that nothing else changed

1. *Owner:* `gh variable delete MAIN_UNIT_TEST_RUNNERS`. Wait for a leg that
   is running to end (`tart list`).
2. *Admin:* `sudo launchctl bootout system/com.waddle.runner-launcher` and
   `sudo rm /Library/LaunchDaemons/com.waddle.runner-launcher.plist`.
3. *Owner:* revoke the token (GitHub → Settings → Developer settings). Check
   that no runner is left: Settings → Actions → Runners on the repository
   should be empty; remove any that is.
4. *Runner account, or admin:* `tart list`, `tart delete` each VM, then
   `rm -rf ~waddleci/.tart ~waddleci/waddle-runner ~waddleci/.config/waddle-runner`.
5. *Admin:* remove the set-user-ID bit or the tools:
   `brew unpin tart softnet && brew uninstall tart softnet` (leave `jq` if
   anything else uses it). Delete the `waddleci` account and its home folder
   (System Settings → Users & Groups).
6. *Admin:* run `host-snapshot.sh` into `…/removed` and
   `diff -r before removed`. **It should be empty but for free disk space.**
   Look especially at `interfaces.txt` (no `bridge` or `vmenet` left),
   `forwarding.txt`, `pf-*.txt`, `listening.txt`, `setuid.txt` and
   `launchd-*.txt`, and check that the Mac's own services (the relay, the
   tailnet: `tailscale.txt`) are as they were.
7. In the Actions cache list, entries whose key ends `-self-hosted` can be
   deleted; nothing else reads them.

Nothing needs rotating beyond the token, because no other secret was ever on
the machine.

## What is proven, and what is not

**Proven on a throwaway branch, 2026-12-30** (the branch is deleted; the runs
remain), with Ubuntu labels standing in for the two kinds of runner:

- `runs-on` accepts `github`, `vars`, `matrix` and `fromJSON`, routes each
  leg by the object, and falls back when the variable is unset; a variable
  that exists is readable there (run 52890653130, attempt 1).
- Every re-run falls back (the same run, attempt 2).
- A value that is not JSON is not parsed behind a false event test; where it
  is reached, the run fails, the legs are never made and a job that needs
  them is skipped (run 52890977945).
- A leg on a label no runner has stays queued; the watchdog script, run
  against it, cancelled the run and re-ran it, and attempt 2 ran every leg
  on the hosted label and went green (run 52892756497). That was the
  script's first version. Its loop was reworked after review (a run held in
  the concurrency group, a leg made late, a list of labels, a last look
  before the cancel, and reading "started" from the jobs because a run with
  waiting jobs is `queued`); those are covered by its suite and were not
  run against GitHub again. The statuses the suite serves are the ones read
  from live runs on 2026-12-31.

**Not proven until a runner exists:**

- anything in [Build](#build): the image's contents, the iOS 27.2 runtime
  under Xcode 27.1, Softnet's host rule and a Standard account's use of it,
  Tart from a daemon, the launcher as a whole, the in-VM script and when it
  sees the shared folder, and which labels a just-in-time runner ends up
  with. The scripts here were checked for syntax and never run;
- the setup action and the unit tests on that machine, and how long a leg
  takes there;
- the watchdog workflow itself: it is read from `main`, so it first runs
  after this is merged, and does nothing until the variable is set;
- that the scripts written for GitHub's image behave on this one
  (`delete-unused-simulator-runtimes.sh` should find nothing to delete and
  call no `sudo`; `report-runtime-unmounts.sh` and `runner-heartbeat.sh`
  only report);
- whether jobs on a self-hosted runner count against the five-job limit
  (GitHub's limits page gives no cap for them);
- whether a variable is readable in a fork's pull request run. The design
  does not depend on it: the label is public anyway.

## Sources

Read on 2026-12-30: [Tart](https://tart.run/quick-start/), its
[FAQ](https://tart.run/faq/) and [licence](https://github.com/openai/tart/blob/main/LICENSE);
[Softnet](https://github.com/openai/softnet);
[the image templates](https://github.com/cirruslabs/macos-image-templates);
GitHub's [contexts](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts#context-availability)
(`runs-on` may read `github, needs, strategy, matrix, vars, inputs`),
[self-hosted runner REST API](https://docs.github.com/en/rest/actions/self-hosted-runners),
[removal after 14 days](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/remove-runners),
[the 63-day update rule](https://docs.github.com/en/actions/reference/runners/self-hosted-runners#runner-software-updates-on-self-hosted-runners),
[limits](https://docs.github.com/en/actions/reference/limits) and
[fork approval](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/enabling-features-for-your-repository/managing-github-actions-settings-for-a-repository#controlling-changes-from-forks-to-workflows-in-public-repositories);
Apple's [installing Xcode components](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components).
