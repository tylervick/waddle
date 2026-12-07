#!/bin/bash
# Picks the UI tests a pull request's UI Tests run adds to its smoke subset:
# every WaddleUITests class whose code the pull request changed, directly or
# through a helper it uses (issue #617).
#
# Why: a pull request ran a fixed smoke subset of five classes, so a class it
# added or edited outside the five ran for the first time on main. Twice in two
# days that turned main red: SaveSurfaceNumberTests from #601 and #604 (fixed
# by #605, issue #602), and the BackgroundSuspendTests case #606 added, which
# conflicted with #605's change to provideFreedoom() (fixed by #616).
#
#   Scripts/ui-test-selection.sh select <changes> <products> <enumeration.json> <tests-out>
#
#       <changes>       `git diff --name-status -M <merge base> <head>` output,
#                       limited to App/UITests (the workflow's plan job makes it)
#       <products>      the -derivedDataPath the UI tests were built into; the
#                       objects and WaddleUITests-OutputFileMap.json are found
#                       under it
#       <enumeration>   `xcodebuild test-without-building -enumerate-tests
#                       -test-enumeration-format json` of that build, the
#                       listing Scripts/check-ui-test-shards.sh --built reads
#       <tests-out>     written: one Class/testMethod per selected test
#
#     Prints one -only-testing:WaddleUITests/<Class> argument per selected
#     class on stdout, and on stderr which changed file selected what.
#
#   Scripts/ui-test-selection.sh skipped <tests-file> <tests.json>
#
#       <tests.json>    `xcrun xcresulttool get test-results tests` of the
#                       phone run
#
#     Prints one -only-testing:WaddleUITests/<Class>/<method> argument per test
#     in <tests-file> that the phone run SKIPPED, for the iPad run: a test that
#     skips on a phone (the iPad panel tests) proves nothing until an iPad runs
#     it. Nothing printed means no iPad run is needed.
#
# How files become tests, all from the BUILT objects, not the Swift text (a
# class declared in a form a line parser misses still counts; PR #600's review
# found several):
#
#   - A file DECLARES a class when its object defines the class's nominal type
#     descriptor: every test of that class is selected (its setUp, its stored
#     properties and its superclass link live there).
#   - A file DEFINES a test when its object defines WaddleUITests.<Class>.<test>
#     for an enumerated test: an `extension PlayTabTests` file selects its own
#     tests, which puts PlayTabTests in the phone's run.
#   - A file USES another when its object refers to a symbol the other defines
#     (an external definition nm does not mark weak; weak ones are per-file
#     copies of library code) or sends a selector the other adds in a category (the helpers in
#     `extension XCTestCase` / `extension XCUIApplication` are @objc, and
#     calls to them are objc_msgSend$<selector>, not symbol references).
#     Debug builds inline nothing across files, so these are every use the
#     compiler resolved. A changed file selects what it declares and defines,
#     and everything that uses it, transitively: a change to
#     XCTestCase+UIHelpers.swift selects nearly every class.
#
# THE RULE: a change the script cannot map to classes WIDENS the selection,
# to every test when nothing narrower is sound; it never narrows it. Failing
# closed costs a full leg in one job; failing open is the gap this script
# exists to close (two ways it did, found in PR #618's review, are cases 3b
# and 5b/5c of its suite). So:
#   - a Swift file of the build (added, modified, renamed to, copied to):
#     itself and everything that uses it, as above;
#   - a Swift file that is not in the build, a DELETED Swift file, or one
#     renamed to a name that is not Swift (Helpers.swift.disabled): every
#     test. Each leaves the build with no edge to follow, and its callers can
#     still build by binding to another overload or a protocol's default;
#   - a fixture (a file under App/UITests/Fixtures), added, modified or
#     deleted: the Swift files whose text names it by its full file name, as
#     a whole token, as uses; if none does, every test. Fixtures are read at
#     run time (Bundle(for:).url(forResource:)), and the project takes the
#     whole folder, so deleting one still builds and fails its readers. A
#     renamed fixture is a change to its new name and a deletion of its old
#     one. Its bare name is not enough: "Info" is inside "ProcessInfo";
#   - any other file under App/UITests (an Info.plist, entitlements, an
#     xcconfig, a test plan): every test, since it affects the whole bundle;
#   - a Markdown file: nothing, the one stated exception. Fixtures/README.md
#     documents the fixtures and no test loads a .md file;
#   - a line of the change list it cannot read (an unknown status), or a path
#     git quoted (it quotes names with unusual characters): every test.
#
# Modified Swift files keep one gap this cannot see: a declaration REMOVED
# from a changed file whose callers, in unchanged files, now build against
# another overload or default. The new build has no edge from them to the
# changed file. Deleting the whole file selects everything; editing one
# declaration out does not.
#
# Known gaps, none used by WaddleUITests today: a call resolved at run time from
# a string (NSClassFromString, a selector built from text), and @_transparent
# functions, which the compiler inlines across files even in a debug build.
#
# Runs on the macOS runners only: it needs nm, otool and swift-demangle.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# The checkout the changes are relative to. Overridable for the suite.
SOURCE_ROOT="${UI_TEST_SELECTION_SOURCE_ROOT:-$ROOT}"

usage() {
    echo "usage: $0 select <changes> <products> <enumeration.json> <tests-out>" >&2
    echo "       $0 skipped <tests-file> <tests.json>" >&2
    exit 2
}

[ $# -ge 1 ] || usage
mode="$1"
shift

case "$mode" in
    select)
        [ $# -eq 4 ] || usage
        changes="$1"; products="$2"; enumeration="$3"; tests_out="$4"
        for f in "$changes" "$enumeration"; do
            [ -r "$f" ] || { echo "error: cannot read $f" >&2; exit 1; }
        done
        [ -d "$products" ] || { echo "error: no directory $products" >&2; exit 1; }
        # Exactly one map, or the objects could be another build's.
        maps=()
        while IFS= read -r m; do maps+=("$m"); done < <(find "$products" -name 'WaddleUITests-OutputFileMap.json' -path '*/Objects-normal/*' -type f)
        if [ "${#maps[@]}" -ne 1 ]; then
            echo "error: expected one WaddleUITests-OutputFileMap.json under $products, found ${#maps[@]}" >&2
            exit 1
        fi
        exec python3 -I - select "$SOURCE_ROOT" "$changes" "${maps[0]}" "$enumeration" "$tests_out" <<'PY'
import json, os, re, subprocess, sys

_, _, source_root, changes_path, map_path, enum_path, tests_out = sys.argv
source_root = os.path.realpath(source_root)

def die(msg):
    sys.exit("error: " + msg)

def run(cmd, data=None):
    p = subprocess.run(cmd, input=data, capture_output=True, text=True, errors="replace")
    if p.returncode != 0:
        die("%s failed (%d): %s" % (" ".join(cmd[:3]), p.returncode, p.stderr.strip()))
    return p.stdout

# The tests the build contains, as -only-testing names them.
with open(enum_path) as f:
    doc = json.load(f)
if doc.get("errors"):
    die("the enumeration reports errors: %s" % json.dumps(doc["errors"]))
tests = set()
for value in doc.get("values") or []:
    for key in ("enabledTests", "disabledTests"):
        for t in value.get(key) or []:
            parts = t["identifier"].split("/")
            if len(parts) == 3 and parts[0] == "WaddleUITests":
                tests.add((parts[1], parts[2].removesuffix("()")))
if not tests:
    die("%s lists no WaddleUITests test; enumerating the wrong products, or nothing, selects nothing" % enum_path)
classes = {c for c, _ in tests}

# Source file -> object file, from the compiler's own map.
with open(map_path) as f:
    ofm = json.load(f)
objects = {}
for src, outs in ofm.items():
    if src and src.endswith(".swift") and outs.get("object"):
        objects[os.path.realpath(src)] = outs["object"]
if not objects:
    die("%s maps no Swift file to an object" % map_path)

defined, undefined, category_sels, sent_sels, demangled = {}, {}, {}, {}, {}
for src, obj in objects.items():
    if not os.path.isfile(obj):
        die("%s is in the map but not built (%s)" % (src, obj))
    d, u, sent, local = set(), set(), set(), []
    for line in run(["xcrun", "nm", "-m", obj]).splitlines():
        # `nm -m`: [address] (segment,section) attributes... name, the name
        # last. Decide from the attribute FIELDS, never from text that may be
        # part of the name: a helper called tweakLaunchArguments contains
        # "weak", and a substring test on the whole line dropped it as an edge.
        fields = line.split()
        if len(fields) < 2:
            continue
        sym, attrs = fields[-1], fields[:-1]
        where = next((a for a in attrs if a.startswith("(")), "")
        if where == "(undefined)":
            u.add(sym)
            if sym.startswith("_objc_msgSend$"):
                sent.add(sym[len("_objc_msgSend$"):])
            continue
        local.append(sym)
        if "external" in attrs and "weak" not in attrs:
            d.add(sym)
    # Selectors the object names (sends through a selector reference, or defines).
    out = run(["xcrun", "otool", "-v", "-s", "__TEXT", "__objc_methname", obj])
    for line in out.splitlines():
        m = re.match(r"^[0-9a-f]+\s+(\S+)$", line)
        if m:
            sent.add(m.group(1))
    # Selectors the object adds to another class in a category.
    cats, in_cat = set(), False
    for line in run(["xcrun", "otool", "-oV", obj]).splitlines():
        header = re.match(r"^Contents of \(([^,]*),([^)]*)\) section", line)
        if header:
            in_cat = header.group(2) == "__objc_catlist"
        elif in_cat:
            m = re.match(r"^\s+name\s+0x[0-9a-f]+\s+L_selector_data\(([^)]*)\)(\s|$)", line)
            if m:
                cats.add(m.group(1))
    defined[src], undefined[src], sent_sels[src], category_sels[src] = d, u, sent, cats
    demangled[src] = run(["xcrun", "swift-demangle"], "\n".join(local) + "\n").splitlines()

declares, defines = {}, {}
test_re = re.compile(r"^(?:@objc )?WaddleUITests\.([A-Za-z_][A-Za-z0-9_]*)\.([A-Za-z_][A-Za-z0-9_]*)\(")
for src, names in demangled.items():
    dc, df = set(), set()
    for n in names:
        if n.startswith("nominal type descriptor for WaddleUITests."):
            c = n[len("nominal type descriptor for WaddleUITests."):]
            if c in classes:
                dc.add(c)
        m = test_re.match(n)
        if m and (m.group(1), m.group(2)) in tests:
            df.add((m.group(1), m.group(2)))
    declares[src], defines[src] = dc, df

users = {s: set() for s in objects}
for f in objects:
    for g in objects:
        if g != f and (undefined[g] & defined[f] or sent_sels[g] & category_sels[f]):
            users[f].add(g)

def rel(p):
    return os.path.relpath(p, source_root)

swift_sources = sorted(objects)
seeds, select_all, notes = {}, [], []

def readers(path):
    """The Swift files whose text names a fixture by its full file name, as a
    whole token: not inside a longer name, though a sentence's full stop may
    follow it."""
    token = re.compile(r"(?<![\w.+-])" + re.escape(os.path.basename(path)) + r"(?![\w+-]|\.\w)")
    named = []
    for s in swift_sources:
        with open(s, encoding="utf-8", errors="replace") as fh:
            if token.search(fh.read()):
                named.append(s)
    return named

def non_swift(path, how):
    if path.endswith(".md"):
        notes.append("%s: Markdown (%s), selects nothing" % (path, how))
        return
    if path.split("/")[:3] != ["App", "UITests", "Fixtures"]:
        select_all.append("%s is not a fixture and can affect the whole test bundle (%s)" % (path, how))
        return
    named = readers(path)
    if not named:
        select_all.append("no Swift file of WaddleUITests names %s (%s)" % (path, how))
        return
    for s in named:
        seeds.setdefault(s, path)
    notes.append("%s (%s): named by %s" % (path, how, ", ".join(rel(s) for s in named)))

HOW = {"A": "added", "M": "modified", "T": "type changed", "R": "renamed", "C": "copied"}
with open(changes_path) as f:
    for line in f:
        line = line.rstrip("\n")
        if not line.strip():
            continue
        # `git diff --name-status`: STATUS<TAB>path, or for a rename or copy
        # STATUS<TAB>old<TAB>new. Anything else is a line this cannot read.
        fields = line.split("\t")
        kind = fields[0][:1]
        if kind in ("R", "C") and len(fields) == 3:
            old, path = fields[1], fields[2]
        elif kind in ("A", "M", "T", "D") and len(fields) == 2:
            old, path = None, fields[1]
        else:
            select_all.append("cannot read the change line %r" % line)
            continue
        if any(p.startswith('"') for p in (old, path) if p):
            select_all.append("%s is a path git quoted, which this does not map" % path)
            continue
        if kind == "D":
            if path.endswith(".swift"):
                select_all.append("%s is deleted: its callers can rebind to another overload and leave no edge" % path)
            else:
                non_swift(path, "deleted")
            continue
        if kind == "R" and old.endswith(".swift") and not path.endswith(".swift"):
            select_all.append("%s is renamed to %s, out of the build: as a deletion, its callers can rebind" % (old, path))
            continue
        if kind == "R" and not old.endswith(".swift"):
            non_swift(old, "renamed away")
        full = os.path.realpath(os.path.join(source_root, path))
        if path.endswith(".swift"):
            if full in objects:
                seeds.setdefault(full, path)
            else:
                select_all.append("%s is not a Swift file of the built WaddleUITests" % path)
            continue
        non_swift(path, HOW[kind])

selected = set()
if select_all:
    selected = set(tests)
    for r in select_all:
        print("every test: " + r, file=sys.stderr)
else:
    affected, queue = {}, list(seeds)
    for s in seeds:
        affected[s] = seeds[s]
    while queue:
        f = queue.pop()
        for g in sorted(users[f]):
            if g not in affected:
                affected[g] = affected[f]
                queue.append(g)
    by_cause = {}
    for f, cause in affected.items():
        picked = {t for t in tests if t[0] in declares[f]} | defines[f]
        selected |= picked
        if picked:
            by_cause.setdefault(cause, set()).update(c for c, _ in picked)
    for cause in sorted(set(affected.values())):
        cs = sorted(by_cause.get(cause, ()))
        print("%s selects %s" % (cause, ", ".join(cs) if cs else "no test"), file=sys.stderr)
for n in notes:
    print(n, file=sys.stderr)

with open(tests_out, "w") as f:
    for c, m in sorted(selected):
        f.write("%s/%s\n" % (c, m))
for c in sorted({c for c, _ in selected}):
    print("-only-testing:WaddleUITests/" + c)
PY
        ;;
    skipped)
        [ $# -eq 2 ] || usage
        for f in "$1" "$2"; do
            [ -r "$f" ] || { echo "error: cannot read $f" >&2; exit 1; }
        done
        exec python3 -I - "$1" "$2" <<'PY'
import json, sys
tests_file, results = sys.argv[1], sys.argv[2]
with open(tests_file) as f:
    wanted = {l.strip() for l in f if l.strip()}
with open(results) as f:
    doc = json.load(f)
if "testNodes" not in doc:
    sys.exit("error: %s has no testNodes; not xcresulttool's test-results output" % results)
skipped = set()
def walk(n):
    if n.get("nodeType") == "Test Case" and n.get("result") == "Skipped":
        # test://com.apple.xcode/<project>/<bundle>/<class>/<method>: read
        # the bundle, class and method fields, not a substring of the URL.
        parts = (n.get("nodeIdentifierURL") or "").split("/")
        if len(parts) >= 3 and parts[-3] == "WaddleUITests":
            skipped.add(parts[-2] + "/" + parts[-1].removesuffix("()"))
    for c in n.get("children") or []:
        walk(c)
for n in doc["testNodes"]:
    walk(n)
for t in sorted(wanted & skipped):
    print("-only-testing:WaddleUITests/" + t)
PY
        ;;
    *)
        usage
        ;;
esac
