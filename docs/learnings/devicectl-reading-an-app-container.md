# Reading an app's container with `devicectl`: what the help does not say

Learned writing `Scripts/pull-feedback-reports.sh` (issue 692), which copies
the Debug build's feedback reports off a phone. Measured 2026-12-15 with
Xcode 27.1's `devicectl` 651.13.5, against no phone at all: the owner's phone is
theirs to connect. `Scripts/test-pull-feedback-reports.sh` pins what the script
does with each shape below. It runs against a stub, so a shape that turns out
different on the phone breaks the script, not the suite.

## Measured

- **A failed command still writes its `--json-output` file**, exit status 1,
  with `info.outcome` `"failed"` and the error under `error`: `code`, `domain`
  and `userInfo.NSLocalizedDescription.string`. So read the error from the
  JSON, not from the human output. The help says that output is not stable
  across releases, and it is the only place that says anything about errors.
- **The failure JSON also echoes the command back**: `info.arguments` (with
  the subcommand, such as `lockState`), `info.commandType`
  (`devicectl.device.info.lockState`) and, under `error.userInfo`, the
  `DeviceName`. Classify a failure from `error.code` and the error's
  localized descriptions only, with the device's name taken out. A substring
  search of the whole file reads every failure as "locked", and a phone
  named "Lockpick" the same way. The review of pull request 705 caught that.
- **A device name nobody has is `com.apple.dt.CoreDeviceError` 1000**, "The
  specified device was not found. (Name: …)". `devicectl` does not separate
  "no such device" from "not connected right now": both are absent to a
  script.
- **`plutil -extract <path> json` writes `/` as `\/`**, so `"Feedback/"` in
  `devicectl`'s JSON comes back as `"Feedback\/"`. A grep for `Feedback/"`
  then finds nothing and reads as "there is no folder". That is the first
  thing the script's suite caught. `plutil -extract <path> raw` is the way
  to read one value from JSON without Python or jq. On an array it prints
  the element count, and when the key is missing it exits 1.

## Not yet measured: needs the owner's phone

The script handles each of these without knowing the answer, and the first
real pull (issue 692's "Needs the owner" step) settles them. Write down here
what it shows.

- Whether `device copy from --source <dir> --destination <path>` creates
  `<path>` as the copy, or puts `<dir>`'s last component inside `<path>`. The
  script looks in both places.
- The JSON of `device info lockState`. The script treats
  `result.passcodeRequired == true` as locked, and goes on when that key is
  missing. A locked phone then fails at the copy, with `devicectl`'s own
  message.
- The error code and text for a phone that is unpaired, or locked while the
  container is read. The script matches the description for "pair" and
  "lock", and reports anything else as unavailable with `devicectl`'s own
  words.
- The shape of an entry in `device info files`. The script accepts any string
  in `result` that is, or ends in, a path component `Feedback`.
