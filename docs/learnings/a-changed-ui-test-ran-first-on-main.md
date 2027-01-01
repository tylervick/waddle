# A UI test a pull request changed ran for the first time on `main`

A pull request's UI Tests run used to execute a fixed smoke subset of five
classes. A class the pull request added or edited outside the five ran first
on `main`, after the merge, and twice in two days that turned `main` red:

- #601 and #604 edited `SaveSurfaceNumberTests`; their pull-request runs were
  green (smoke only) and `main`'s run 47452419588 was red on both devices
  (fixed by #605, issue #602).
- #606 added a `BackgroundSuspendTests` case. #605, merged first, changed
  `provideFreedoom()` underneath it; `main`'s run 47506147692 failed it on both
  devices (`tile game-Freedoom Phase 1 copy missing`; fix in #616).

Their authors and reviewers had run the classes locally, some before a rebase.
A local run before a rebase is not a run of what merges.

**The check is `Scripts/ui-test-selection.sh`** (issue #617). On a pull
request that changes `App/UITests`, `ui-tests.yml` builds for testing, enumerates
the built bundle, and adds to the smoke subset every class the changed files
reach; a selected test the phone skips runs again on the iPad simulator in the
same job. Its header says how files become classes and when it selects
everything. Two things in it were not obvious:

- **Some shared helpers are `@objc`, so a symbol table misses their callers.**
  Methods in `extension XCTestCase` such as `clearAndType` are category
  methods on an Objective-C class; `GamePageTests.o` reaches it through
  `objc_msgSend$clearAndType::`, with no Swift symbol of it to match, while
  `provideFreedoom()` is called by symbol. Today every class also uses some
  symbol of `XCTestCase+UIHelpers.swift`, so the miss would hide behind it,
  but a class whose only use of a helper file is such a call would be left
  out. The script adds category selectors as edges; the suite's case 3 fails
  without them.
- **An extension file is not a class.** Eight files are `extension
  PlayTabTests`, and their tests are defined there, so the file maps to
  `PlayTabTests` through the symbols it defines
  (`WaddleUITests.PlayTabTests.testX()`), not by its name. A class's own file
  (the one defining its nominal type descriptor) selects all of the class,
  including tests it inherits and tests in other files: its `setUp` is there.

Two more, from the pull request's review, both fail-open misses that today's
tree did not hit:

- **Read `nm`'s fields, not its line.** The first version dropped weak
  definitions with `"weak" not in line`, which also dropped any helper whose
  name contains "weak" (`tweakLaunchArguments`), so its callers were never
  selected and the log said nothing. The suite's case 3b is the probe.
- **A deletion maps to nothing, so it must select everything it could
  affect.** A deleted fixture still builds (the project takes the whole
  folder) and fails the tests that read it at run time; a deleted Swift helper
  can leave its callers building against another overload. The script now
  selects the readers of a deleted fixture, and every test for a deleted Swift
  file. Its header states the rule: a change it cannot map widens the
  selection, never narrows it.

What it does not cover: the selection starts from files under `App/UITests`.
A change to an app-side test seam under `App/Sources` (the
`WADDLE_TEST_FREEDOOM_DIR` import, say), to the `WaddleUITests` target in
`App/project.yml`, or to the Freedoom IWADs the test bundle copies from
`App/Resources/GameData` still runs the smoke subset alone. A green pull
request says nothing about the other classes for those.

What it costs, measured from `main`'s full run of 2026-12-05 (jobs
145621514957 and 145621515163): a one-class change adds that class (2.2 min for
`BackgroundSuspendTests`, 7.8 for `SaveSurfaceNumberTests`) plus about a minute
of enumeration. A change to an `extension PlayTabTests` panel test adds the
iPad's settle (4.5 to 17.7 min) and its skipped tests (about 8 min for all
nine). A change to `XCTestCase+UIHelpers.swift` selects the whole suite in the
one job, about 88 minutes of phone tests, which is why a selecting job's
ceiling is 180; its test steps get budgets from the size of the selection.

## A changed-file list names paths that are gone

How git reports a rename decides what a rule over the list sees, and each
form has a blind side:

- `git diff --name-only` detects renames by default and prints only the
  destination. The old path is not in the list at all, so a rule keyed on it
  (revert this file, find the readers of this fixture) never fires.
- `--no-renames` prints both, as a delete and an add. Every list then carries
  paths that do not exist at `HEAD`, and a renamed file's old path looks
  exactly like a plain deletion.
- `--name-status -M`, which `Scripts/ui-test-selection.sh` reads, keeps the
  pair on one line (`R100<TAB>old<TAB>new`), so the old path can be handled as
  a departure and the new one as a file.

Whichever form is used, a rule that asks something *of* each path (it must
have a suite, an owner, a mapping) can only ask it of a path that still exists
at `HEAD`. Asked of a departed path it is unsatisfiable, and the result is a
finding with no evidence behind it. A departed path is a fact about the diff:
widen for it, as the deletion rule above does, or skip it, but do not demand
anything from it.

**Provenance:** issue #617, 2026-12-05. The rename section was measured on git
2.54 for issue #787.
