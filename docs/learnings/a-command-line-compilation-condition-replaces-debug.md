# A compilation condition passed on the `xcodebuild` command line replaces `DEBUG`

`SWIFT_ACTIVE_COMPILATION_CONDITIONS` given as an `xcodebuild` argument
**replaces** the configuration's value; it does not add to it. Debug's value
is `DEBUG`, so:

```
SWIFT_ACTIVE_COMPILATION_CONDITIONS=SOME_FLAG                  # DEBUG is gone
SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) SOME_FLAG'   # DEBUG SOME_FLAG
```

The first still compiles, links, installs and defines the flag. It just
quietly stops being a Debug build, and every `#if DEBUG` seam in the app goes
with it: `WADDLE_FORCE_TOUCH_OVERLAY`, `WADDLE_RESET_STORE` and
`WADDLE_TOUCH_SCHEME` among them, which is what the UI tests drive the app
through. Nothing fails at build time.

Two things make the second form work, and both are needed:

- **`$(inherited)`.** A command-line override does honour it. Checked with
  `-showBuildSettings`, which resolved the second line to `DEBUG SOME_FLAG`.
- **The single quotes.** Unquoted, the shell expands `$(inherited)` as command
  substitution before `xcodebuild` sees it.

So a build that needs one more condition than its configuration has passes
the quoted form, and anything that checks for the setting should match the
whole string, quotes included. `Scripts/profile-session.sh` is the script
here that compiles a seam in this way.

**Provenance:** found 2026-09-19 with Xcode 26.2, while giving a build made
for a device-testing service a flag of its own. The service was removed on
2026-12-30 (issue 785) with the flag's guard; this is the part of that
learning that does not depend on it.
