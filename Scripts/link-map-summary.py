#!/usr/bin/env python3
"""Bytes per linked library, read from an Apple linker map (issue #780).

The app is one Mach-O: the engine, SDL and every other dependency are linked
into it statically, so `ls -l` on the binary says nothing about which library
the bytes belong to. The linker's map does: every symbol with its size and
the object file it came from, and, in a second table, every symbol the linker
dead-stripped. Scripts/archive.sh makes the Release archive write one, and
testflight.yml keeps it as an artifact.

    Scripts/link-map-summary.py MAP [--members TSV] [--objects LIBRARY]
    Scripts/link-map-summary.py --write-members [NAME=]PATH ... > TSV

Three numbers per library, because they answer different questions:

  kept      bytes of the linked binary (code, constants, initialised data).
  zero-fill kept symbols in __bss/__common: address space at run time, not a
            byte of the download. Woof's static tables live here.
  stripped  what the linker removed as unreachable. A library whose encoder
            is here is not paying for it.

WHY --members. Scripts/build-engine.sh merges Woof, SDL, OpenAL Soft and the
rest into a single libWoofEngine.a, so the map names every one of their
objects `libWoofEngine.a(name.o)` and the path no longer says which library
an object is from. `--write-members` records that at archive time, from the
separate archives the merge was made of: one `library<TAB>member` line per
object. Six member names occur in more than one library (lpc.c.o is in
libsndfile, libFLAC and libvorbis); those lines carry the member's external
symbols too, and the object is given to the library whose symbols it has.
An object that cannot be placed is counted on its own row, never dropped and
never guessed. Without --members the whole merged archive is one row.

Exits 2 on a file that is not a link map, or bad arguments.
"""
import argparse
import os
import re
import subprocess
import sys

# Archive basename -> the row it is counted in. An archive not named here is
# a row under its own file name, so a library added to the engine build shows
# up as itself, and is not folded into a neighbour.
DISPLAY = {
    "libSDL3.a": "SDL3",
    "libopenal.a": "OpenAL Soft",
    "libsonivox.a": "SONiVOX",
    "libfluidsynth.a": "FluidSynth",
    "libsndfile.a": "libsndfile",
    "libogg.a": "libogg",
    "libvorbis.a": "libvorbis",
    "libvorbisenc.a": "libvorbisenc",
    "libvorbisfile.a": "libvorbisfile",
    "libFLAC.a": "libFLAC",
    "libopus.a": "libopus",
}
# Printed even when empty, in this order: a library that linked nothing is an
# answer too ("the encoder is not in the binary"), and a missing row would
# read as "not measured".
ALWAYS = ["Waddle (app)", "ZIPFoundation", "Woof", "SDL3", "OpenAL Soft",
          "SONiVOX", "FluidSynth", "libsndfile", "libogg", "libvorbis",
          "libvorbisenc", "libFLAC", "libopus"]
APP = "Waddle (app)"
ELSE = "everything else"
LINKER = "linker synthesized"
MERGED = "libWoofEngine.a"
ZEROFILL = {"__bss", "__common", "__thread_bss"}

OBJECT_RE = re.compile(r"^\[\s*(\d+)\]\s(.*)$")
SYMBOL_RE = re.compile(r"^(0x[0-9A-Fa-f]+|<<dead>>)\s+0x([0-9A-Fa-f]+)\s+\[\s*(\d+)\]\s(.*)$")
SECTION_RE = re.compile(r"^0x([0-9A-Fa-f]+)\s+0x([0-9A-Fa-f]+)\s+(\S+)\s+(\S+)$")
# `lib.a(member.o)`, and the `lib.a[12](member.o)` spelling some linkers use.
MEMBER_RE = re.compile(r"^(.*?)(?:\[[^\]]*\])*\(([^()]+)\)$")


def die(message):
    print("error: " + message, file=sys.stderr)
    sys.exit(2)


def read_members(path):
    """{member: {library: set(symbols)}} from a --write-members file."""
    members = {}
    try:
        handle = open(path, encoding="latin-1")
    except OSError as err:
        die("cannot read the members file: %s" % err)
    with handle:
        for number, line in enumerate(handle, 1):
            line = line.rstrip("\n")
            if not line or line.startswith("#"):
                continue
            fields = line.split("\t")
            if len(fields) not in (2, 3) or not fields[0] or not fields[1]:
                die("%s:%d: expected library<TAB>member[<TAB>symbols]" % (path, number))
            symbols = members.setdefault(fields[1], {}).setdefault(fields[0], set())
            if len(fields) == 3:
                symbols.update(fields[2].split())
    return members


def write_members(specs):
    """Print library<TAB>member[<TAB>symbols] for every object in the given
    archives. `nm -g -U` lists each member with its external, defined
    symbols, which is both halves of what the reader needs."""
    found = []  # (library, member, [symbols])
    for spec in specs:
        name, sep, path = spec.partition("=")
        if not sep:
            name, path = "", spec
        if os.path.isdir(path):
            archives = sorted(
                os.path.join(base, entry)
                for base, _, entries in os.walk(path)
                for entry in entries if entry.endswith(".a"))
        elif os.path.isfile(path):
            archives = [path]
        else:
            die("no such archive or directory: %s" % path)
        if not archives:
            die("no .a archive under %s" % path)
        for archive in archives:
            library = name or os.path.basename(archive)
            try:
                listing = subprocess.run(
                    ["nm", "-g", "-U", archive], check=True,
                    stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                ).stdout.decode("latin-1")
            except (OSError, subprocess.CalledProcessError) as err:
                detail = getattr(err, "stderr", b"") or b""
                die("nm failed on %s: %s %s" % (archive, err, detail.decode("latin-1").strip()))
            before = len(found)
            for line in listing.splitlines():
                # A member is announced as `name.o:`, or as `lib.a(name.o):`
                # when nm was given several files; a symbol is
                # `address type name`.
                if line.endswith(":") and " " not in line:
                    header = MEMBER_RE.match(line[:-1])
                    found.append((library, header.group(2) if header else line[:-1], []))
                elif line.strip() and len(found) > before:
                    found[-1][2].append(line.split()[-1])
            if len(found) == before:
                die("nm listed no members in %s" % archive)
    owners = {}
    for library, member, _ in found:
        owners.setdefault(member, set()).add(library)
    print("# library<TAB>member[<TAB>external symbols, where the member name is in more than one library]")
    print("# Written by Scripts/link-map-summary.py --write-members; read by its --members.")
    for library, member, symbols in found:
        if len(owners[member]) > 1:
            print("%s\t%s\t%s" % (library, member, " ".join(symbols)))
        else:
            print("%s\t%s" % (library, member))


def parse_map(path):
    try:
        handle = open(path, encoding="latin-1")
    except OSError as err:
        die("cannot read %s: %s" % (path, err))
    objects = {}    # index -> path
    sections = []   # (start, end, name)
    symbols = []    # (address or None when dead, size, index, name)
    part = None
    seen = set()
    with handle:
        first = handle.readline()
        if not first.startswith("# Path:"):
            die("%s is not a link map: it does not begin with '# Path:'" % path)
        for line in handle:
            line = line.rstrip("\n")
            if line.startswith("# Object files:"):
                part = "objects"
            elif line.startswith("# Sections:"):
                part = "sections"
            elif line.startswith("# Symbols:"):
                part = "symbols"
            elif line.startswith("# Dead Stripped Symbols:"):
                part = "dead"
            elif line.startswith("#"):
                continue
            elif part == "objects":
                match = OBJECT_RE.match(line)
                if match:
                    objects[int(match.group(1))] = match.group(2)
            elif part == "sections":
                match = SECTION_RE.match(line)
                if match:
                    start, size = int(match.group(1), 16), int(match.group(2), 16)
                    sections.append((start, start + size, match.group(4)))
            elif part in ("symbols", "dead"):
                match = SYMBOL_RE.match(line)
                # A symbol name can hold a newline (a string literal's text),
                # which leaves a continuation line that is no record.
                if not match:
                    continue
                dead = match.group(1) == "<<dead>>"
                if dead != (part == "dead"):
                    die("%s: a %s symbol in the wrong table: %s" % (
                        path, "dead" if dead else "kept", line))
                symbols.append((None if dead else int(match.group(1), 16),
                                int(match.group(2), 16), int(match.group(3)),
                                match.group(4)))
            if part:
                seen.add(part)
    for needed, title in (("objects", "# Object files:"), ("symbols", "# Symbols:")):
        if needed not in seen:
            die("%s is not a link map: it has no '%s' table" % (path, title))
    return objects, sections, symbols, "dead" in seen


def classify(objects, symbols, members):
    """index -> row name."""
    rows = {}
    undecided = {}  # index -> (member, candidates)
    for index, path in objects.items():
        match = MEMBER_RE.match(path)
        archive = os.path.basename(match.group(1)) if match else None
        member = match.group(2) if match else None
        if path == "linker synthesized":
            rows[index] = LINKER
        elif archive == MERGED:
            if members is None:
                rows[index] = MERGED + " (not split: no --members)"
            elif member not in members:
                rows[index] = MERGED + " (object in no listed library)"
            elif len(members[member]) == 1:
                rows[index] = next(iter(members[member]))
            else:
                undecided[index] = (member, members[member])
        elif archive:
            rows[index] = archive
        elif re.search(r"/Waddle\.build/.*/[^/]+\.o$", path):
            rows[index] = APP
        elif os.path.basename(path) == "ZIPFoundation.o":
            rows[index] = "ZIPFoundation"
        else:
            rows[index] = ELSE
    if undecided:
        names = {}
        for _, _, index, name in symbols:
            if index in undecided:
                names.setdefault(index, set()).add(name)
        for index, (member, candidates) in undecided.items():
            score = sorted(((len(names.get(index, set()) & syms), library)
                            for library, syms in candidates.items()), reverse=True)
            if score[0][0] > 0 and score[0][0] > score[1][0]:
                rows[index] = score[0][1]
            else:
                rows[index] = MERGED + " (member name in several libraries)"
    return {index: DISPLAY.get(row, row) for index, row in rows.items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("map", nargs="?")
    parser.add_argument("--members", metavar="TSV")
    parser.add_argument("--objects", metavar="LIBRARY",
                        help="also list every object of this row, largest first")
    parser.add_argument("--write-members", nargs="+", metavar="[NAME=]PATH")
    args = parser.parse_args()
    if args.write_members:
        if args.map or args.members or args.objects:
            die("--write-members takes archives only")
        write_members(args.write_members)
        return
    if not args.map:
        die("give a link map to read")

    objects, sections, symbols, has_dead_table = parse_map(args.map)
    members = read_members(args.members) if args.members else None
    rows = classify(objects, symbols, members)
    sections.sort()
    chosen = [index for index, row in rows.items() if row == args.objects]
    if args.objects and not chosen:
        # Before anything is printed: a misspelt row is not an empty answer.
        die("no object is counted under '%s'" % args.objects)

    def zero_fill(address):
        for start, end, name in sections:
            if start <= address < end:
                return name in ZEROFILL
        return False

    totals = {}      # row -> [kept, zerofill, stripped]
    per_object = {}  # index -> [kept, zerofill, stripped]
    for address, size, index, _ in symbols:
        # A symbol whose object is not in the table is still bytes: count it.
        row = rows.get(index, ELSE)
        column = 2 if address is None else (1 if zero_fill(address) else 0)
        totals.setdefault(row, [0, 0, 0])[column] += size
        per_object.setdefault(index, [0, 0, 0])[column] += size

    for row in ALWAYS + [ELSE]:
        totals.setdefault(row, [0, 0, 0])
    tail = [LINKER, ELSE]
    extra = sorted(row for row in totals if row not in ALWAYS and row not in tail)
    order = ALWAYS + extra + [row for row in tail if row in totals]
    stripped_symbols = sum(1 for address, _, _, _ in symbols if address is None)

    print("%-52s %12s %12s %12s" % ("library", "kept", "zero-fill", "stripped"))
    for row in order:
        print("%-52s %12d %12d %12d" % ((row,) + tuple(totals[row])))
    print("%-52s %12d %12d %12d" % (("total",) + tuple(
        sum(totals[row][column] for row in order) for column in range(3))))
    print()
    if has_dead_table:
        print("dead-stripped symbols: %d" % stripped_symbols)
    else:
        print("dead-stripped symbols: none (the map has no 'Dead Stripped Symbols' table)")

    if args.objects:
        print()
        print("%-52s %12s %12s %12s" % ("object in " + args.objects, "kept", "zero-fill", "stripped"))
        listed = {}
        for index in chosen:
            match = MEMBER_RE.match(objects[index])
            name = match.group(2) if match else os.path.basename(objects[index])
            sizes = per_object.get(index, [0, 0, 0])
            entry = listed.setdefault(name, [0, 0, 0])
            for column in range(3):
                entry[column] += sizes[column]
        for name, sizes in sorted(listed.items(), key=lambda item: (-item[1][0], item[0])):
            print("%-52s %12d %12d %12d" % ((name,) + tuple(sizes)))


if __name__ == "__main__":
    main()
