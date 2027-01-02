#!/bin/bash
# Refuses a tree, or a built Release Waddle.app, in which any part of the
# Debug-only feedback capture could reach the App Store.
#
# Issue #689 bought it. The feedback capture (issues #687 to #693) takes
# pictures of the window and keeps them with notes and logs. PRIVACY.md and
# the App Store label, which declares crash data and nothing else, hold
# because the store binary has none of it, and until this script only a comment said so.
#
# Usage: Scripts/check-feedback-capture-debug-only.sh [--tree DIR] [Waddle.app]
#
#   --tree DIR   check that checkout instead of this one (the suite's hook)
#   Waddle.app   also check this built bundle. It must be a RELEASE build: a
#                Debug build contains the feature and is meant to.
#
# In the tree, where the app's Swift is everything under App/ except
# App/Tests and App/UITests, which never ship:
#   1. Every file in App/Sources/FeedbackCapture/ has all its code inside
#      `#if DEBUG`. That folder is where the whole feature lives.
#   2. Outside `#if DEBUG`, nothing names the screenshot notification,
#      PencilKit or a type the folder declares, and no string literal holds
#      one of the feature's user-visible strings. The types are read from the
#      folder, so a new one is covered without editing this script.
#   3. App/project.yml has no Photos, microphone or speech usage string and
#      does not link PencilKit.
# "Inside `#if DEBUG`" is strict: the branch's condition is `DEBUG` or
# `DEBUG && ...`. `#if DEBUG || X` is not (Release can set X), nor is the
# `#else` of anything. Comments never count, and a string's text is not code;
# a regex literal's is read as code, so a quote in it opens no string.
#
# In the bundle: the user-visible strings in any file, the folder's type
# names in any Mach-O file, and in what each Mach-O imports, the screenshot
# notification and PencilKit. The strings alone are not enough: Swift keeps a
# literal of 15 bytes or fewer inside the instructions of an optimised build,
# and "Add to Feedback" is 15, so it is not in a Release binary to be found.
# See docs/learnings/a-short-swift-string-is-not-in-a-release-binary.md.
#
# CI runs the tree half on every pull request; its app builds are Debug, so
# the bundle half runs in Scripts/archive.sh, on the archive before export.
#
# Exit 1: the feature could ship; each line names the place. Exit 2: the
# check could not look. It never skips: a missing folder, project.yml or
# bundle, an unbalanced #if and a failing nm or otool are all errors, because
# a guard that read nothing would pass.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

err() { echo "error: $*" >&2; exit 2; }

TREE="$ROOT"
if [ "${1:-}" = "--tree" ]; then
    [ $# -ge 2 ] || err "--tree needs a directory"
    TREE="$2"
    shift 2
fi
[ $# -le 1 ] || err "usage: $0 [--tree DIR] [path/to/Waddle.app]"
# An argument that is there but empty is a caller whose lookup failed.
if [ $# -eq 1 ]; then
    [ -n "$1" ] && [ -d "$1" ] || err "no app bundle at '$1'"
fi

python3 - "$TREE" "$@" <<'PY'
import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path

tree = Path(sys.argv[1])
app = Path(sys.argv[2]) if len(sys.argv) > 2 else None

FEATURE = Path("App/Sources/FeedbackCapture")
NOT_SHIPPED = (Path("App/Tests"), Path("App/UITests"))
UI_STRINGS = ("Feedback Capture", "Feedback Reports", "Add to Feedback")
# The Swift member and the Objective-C constant it is imported from.
NOTIFICATION = ("userDidTakeScreenshotNotification",
                "UIApplicationUserDidTakeScreenshotNotification")
USAGE = re.compile(r"NS(?:PhotoLibrary|Microphone|SpeechRecognition)\w*UsageDescription")


def die(message):
    print(f"error: {message}", file=sys.stderr)
    sys.exit(2)


problems = []


def read(path):
    try:
        return path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        die(f"cannot read {path}: {exc}")


# Keywords after which a `/` begins an operand, not a division. None can
# name a variable, so none can be divided.
BEFORE_OPERAND = {"return", "case", "in", "try", "await", "throw", "where",
                  "if", "guard", "while", "else"}


def regex_end(name, text, i, code):
    """The index just past a regex literal starting at text[i], or None.

    `#/.../#` (any number of #) is always one, and spans lines when the
    opening is followed by a newline. A bare `/.../` is one where an operand
    is expected and it closes on the same line, as Swift decides (SE-0354);
    otherwise `/` is division.
    `code` is what has been read so far, to look back at.
    """
    extended = re.compile(r"(#+)/").match(text, i)
    if extended:
        close = "/" + extended[1]
        j = extended.end()
        multiline = text[j:j + 1] == "\n"
        while j < len(text):
            if text[j] == "\\":
                j += 2
            elif text.startswith(close, j):
                return j + len(close)
            elif text[j] == "\n" and not multiline:
                break
            else:
                j += 1
        die(f"{name}: a regex literal {extended[0]}... is never closed")
    if text[i] != "/":
        return None
    # The token before, on this line or an earlier one.
    before = "".join(code[-64:]).rstrip()
    word = re.search(r"\w+\Z", before)
    if word and word[0] not in BEFORE_OPERAND:
        return None  # `a / b`, `a/b`, `2/3`
    if before[-1:] in (")", "]", "}", '"', "!", "?", ">"):
        return None  # `f(x) / 2`, `"s".count/2`, `a! / b`
    j = i + 1
    while j < len(text) and text[j] != "\n":
        if text[j] == "\\":
            j += 2
        elif text[j] == "/":
            return j + 1
        else:
            j += 1
    return None


def lex(name, text):
    """Split Swift into (code, literals).

    `code` is the source with comments and the text of string literals
    blanked, line for line; an interpolation's contents stay, being code.
    `literals` is [(line number, text)], one entry per line of a literal.
    """
    code, literals = [], []
    i, line, n = 0, 1, len(text)
    # One entry per open string: [hashes, quote, text so far, paren depth].
    # Depth 0 is the string itself; above 0, inside one of its \( ).
    strings = []

    def flush(entry):
        if entry[2]:
            literals.append((line, entry[2]))
        entry[2] = ""

    while i < n:
        top = strings[-1] if strings else None
        c = text[i]
        if top and top[3] == 0:
            hashes, quote = top[0], top[1]
            if text.startswith(quote + hashes, i):
                flush(top)
                strings.pop()
                code.append('"')
                i += len(quote + hashes)
            elif text.startswith("\\" + hashes + "(", i):
                top[3] = 1
                code.append("(")
                i += len(hashes) + 2
            elif text.startswith("\\" + hashes, i) and text[i + 1 + len(hashes):][:1] not in ("", "\n"):
                top[2] += text[i:i + len(hashes) + 2]
                i += len(hashes) + 2
            elif c == "\n":
                flush(top)
                # A one-line string cannot cross a newline: whatever opened
                # this was not a string (a quote in a regex literal, say).
                if quote == '"':
                    strings.pop()
                code.append("\n")
                line += 1
                i += 1
            else:
                top[2] += c
                i += 1
            continue
        if text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end < 0 else end
            continue
        if text.startswith("/*", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if text.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif text.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    if text[i] == "\n":
                        code.append("\n")
                        line += 1
                    i += 1
            if depth:
                die(f"{name}: a /* comment is never closed")
            code.append(" ")
            continue
        # A regex literal holds no string: a quote inside it opens nothing.
        # Its text stays code, as a name in it is worth refusing.
        end = regex_end(name, text, i, code)
        if end:
            code.append(text[i:end])
            line += text.count("\n", i, end)
            i = end
            continue
        opening = re.compile(r'(#*)("""|")').match(text, i)
        if opening:
            strings.append([opening[1], opening[2], "", 0])
            code.append('"')
            i = opening.end()
            continue
        if top:
            if c == "(":
                top[3] += 1
            elif c == ")":
                top[3] -= 1
        if c == "\n":
            line += 1
        code.append(c)
        i += 1
    # Swift would not compile either; here the rest of the file went unread.
    if any(entry[1] == '"""' for entry in strings):
        die(f"{name}: a string literal is never closed")
    return "".join(code).split("\n"), literals


def is_debug(condition):
    condition = condition.strip()
    return condition == "DEBUG" or (
        re.match(r"DEBUG\s*&&", condition) is not None and "||" not in condition)


class Source:
    def __init__(self, path):
        self.name = path.relative_to(tree).as_posix()
        self.code, self.literals = lex(self.name, read(path))
        # shipped[i]: line i + 1 can be compiled into a Release build.
        self.shipped, self.directive = [], []
        stack = []
        for number, text in enumerate(self.code, 1):
            found = re.match(r"\s*#(if|elseif|else|endif)\b(.*)", text)
            if found:
                word, condition = found[1], found[2]
                if word == "if":
                    stack.append(is_debug(condition))
                elif not stack:
                    die(f"{self.name}:{number}: #{word} without an #if")
                elif word == "endif":
                    stack.pop()
                else:
                    stack[-1] = word == "elseif" and is_debug(condition)
            self.directive.append(found is not None)
            self.shipped.append(not any(stack))
        if stack:
            die(f"{self.name}: an #if is never closed")

    def shipped_code(self):
        for number, text in enumerate(self.code, 1):
            if self.shipped[number - 1] and not self.directive[number - 1] and text.strip():
                yield number, text


# --- the tree ---------------------------------------------------------------

if not (tree / FEATURE).is_dir():
    die(f"no {FEATURE} in {tree}: if the feature moved or was removed, change this check with it")


def walk_failed(exc):
    die(f"cannot list {exc.filename}: {exc.strerror}")


sources = []
for folder, _, names in os.walk(tree / "App", onerror=walk_failed):
    for name in sorted(names):
        path = Path(folder) / name
        inside = path.relative_to(tree)
        if name.endswith(".swift") and not any(p in inside.parents for p in NOT_SHIPPED):
            sources.append(Source(path))
feature = [s for s in sources if FEATURE in Path(s.name).parents]
if not feature:
    die(f"no Swift file in {FEATURE}")

# The types the folder declares at the top level. Nested ones are reached
# through these, and private ones cannot be named from another file.
DECLARATION = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+|(?:public|package|internal|open|final|indirect|nonisolated|distributed)\s+)*"
    r"(?:struct|class|enum|actor|protocol|typealias)\s+(\w+)")
types = set()
for source in feature:
    depth = 0
    for text in source.code:
        found = DECLARATION.match(text) if depth == 0 else None
        if found:
            types.add(found[1])
        depth += text.count("{") - text.count("}")
if not types:
    die(f"found no type declared in {FEATURE}; the check would not know what to look for")

# 1. The feature's own files.
for source in feature:
    for number, text in source.shipped_code():
        problems.append(f"{source.name}:{number}: code outside #if DEBUG in a feedback capture file: {text.strip()}")
        break  # one line per file says it

# 2. What the rest of the app says about the feature.
words = re.compile(r"\b(?:%s)\b" % "|".join(
    map(re.escape, sorted(types) + ["PencilKit", *NOTIFICATION])))
for source in sources:
    if source not in feature:
        for number, text in source.shipped_code():
            for word in sorted(set(words.findall(text))):
                problems.append(f"{source.name}:{number}: {word} outside #if DEBUG")
    for number, text in source.literals:
        if source.shipped[number - 1]:
            for wanted in (*UI_STRINGS, NOTIFICATION[1]):
                if wanted in text:
                    problems.append(f'{source.name}:{number}: the string "{wanted}" outside #if DEBUG')

# 3. The project: usage strings and linked frameworks apply to every
#    configuration. Whole-line comments may name them.
project = tree / "App/project.yml"
for number, text in enumerate(read(project).splitlines(), 1):
    if text.lstrip().startswith("#"):
        continue
    for key in USAGE.findall(text):
        problems.append(f"App/project.yml:{number}: {key}: the feedback capture may not ask for a permission")
    if "PencilKit" in text:
        problems.append(f"App/project.yml:{number}: PencilKit is linked into every configuration")


# --- the built bundle -------------------------------------------------------

def tool(*args):
    try:
        done = subprocess.run(["xcrun", *args], capture_output=True, text=True)
    except OSError as exc:
        die(f"cannot run xcrun: {exc}")
    if done.returncode != 0:
        die(f"{args[0]} failed on {args[-1]}: {done.stderr.strip()}")
    return done.stdout


MACHO = {bytes.fromhex(m) for m in
         ("cffaedfe", "cefaedfe", "feedfacf", "feedface", "cafebabe", "bebafeca")}

if app:
    try:
        executable = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleExecutable"]
    except Exception as exc:  # expat raises its own type
        die(f"{app}/Info.plist names no executable: {exc!r}")
    machos = 0
    for folder, _, names in os.walk(app, onerror=walk_failed):
        for name in sorted(names):
            path = Path(folder) / name
            inside = path.relative_to(app).as_posix()
            try:
                data = path.read_bytes()
            except OSError as exc:
                die(f"cannot read {path}: {exc}")
            for wanted in UI_STRINGS:
                if wanted.encode() in data:
                    problems.append(f'{app.name}/{inside}: contains "{wanted}"')
            if data[:4] not in MACHO:
                if inside == executable:
                    die(f"{path} is not a Mach-O file")
                continue
            machos += 1
            for word in sorted(types):
                # A type's name in the Swift metadata ends in a NUL; a longer
                # name that contains this one is another type.
                if re.search(rb"(?<![A-Za-z0-9_])" + word.encode() + rb"\0", data):
                    problems.append(f"{app.name}/{inside}: contains the type {word}")
            imports = tool("nm", "-u", "-j", str(path)).split()
            if inside == executable and not imports:
                die(f"nm found no imports in {path}; refusing to read that as a clean binary")
            if "_" + NOTIFICATION[1] in imports:
                problems.append(f"{app.name}/{inside}: imports {NOTIFICATION[1]}")
            if "/PencilKit.framework/" in tool("otool", "-L", str(path)):
                problems.append(f"{app.name}/{inside}: links PencilKit")
    if not (app / executable).is_file():
        die(f"{app} has no executable {executable}")

if problems:
    for problem in problems:
        print(f"FAIL - {problem}", file=sys.stderr)
    print(f"check-feedback-capture-debug-only: {len(problems)} problem(s). The feedback capture is "
          "Debug-only: put the code inside `#if DEBUG`" +
          (", and check that the bundle is a Release build." if app else "."), file=sys.stderr)
    sys.exit(1)
print(f"ok - the feedback capture is Debug-only in {len(sources)} Swift files and App/project.yml"
      f" (types: {', '.join(sorted(types))})")
if app:
    print(f"ok - none of it is in {app} ({machos} Mach-O file(s))")
PY
