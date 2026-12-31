#!/usr/bin/env -S uv run --quiet --script
# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Replay upstream Woof's regression demos through the engine as the app
compiles it, and fail on any difference in what the game did.

Scripts/demo-differential.sh builds the binaries and calls this; start there.

What is compared. Woof's own CI (Engine/woof/demotest) plays each demo in
config.toml with -levelstat or -statdump and diffs the text against
expected/: per level, the exit time, kills, items and secrets. A demo is a
list of inputs, so any change to the simulation walks the player somewhere
else and those numbers move, or the run never reaches an exit. The same
table and the same expected files are used here, read from the vendored
tree, so they move with the pin.

Each demo is played through woof-host (Scripts/demo-host):

  alone     one process, one session: does the patched engine simulate as
            upstream does? Compared with expected/.

and, with --sessions:

  forward   every demo as a successive session of ONE process, in table
  reverse   order and then in reverse: does a session leave anything behind
            that changes the next one? That is the app's own shape (a game,
            the launcher, another game) and the patch set's largest risk;
            upstream runs D_DoomMain once per process and never meets it.
            Every session here writes -levelstat, and is compared with the
            levelstat the same demo wrote alone. Not -statdump: statdump.c
            keeps its captured levels in a static array for the life of the
            process, so a later session's dump would begin with an earlier
            session's levels whatever the simulation did.

With --reference, each demo is also played alone through an unpatched
upstream build, and that output must equal expected/ too: it shows the
expected files are what this pin produces, on this machine.

The fixtures are WADs and demos from dsdarchive.com, fetched on first use
into --cache and checked against Scripts/fixtures/demo-differential.sha256.
"""
import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import time
import tomllib
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

# Upstream's CMD_BASE (Engine/woof/demotest/demotest), minus -iwad, which is
# given with a path here.
BASE_ARGS = ["-noautoload", "-nodraw", "-noblit", "-nosound", "-nogui"]
# The longest demo takes about 20 s alone and a whole chain about 70 s on an
# M-series Mac, and a GitHub runner was about 2.5 times slower. A run still
# going after its limit is hung, not slow. Kept short enough that every run
# hanging (four at a time: 4 x 180 s, then the chains) still ends, with its
# list of failures printed, inside demo-differential.yml's 30-minute job.
ALONE_TIMEOUT_SECONDS = 180
CHAIN_TIMEOUT_SECONDS = 420


class Failure(Exception):
    pass


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def read_pins(path):
    pins = {}
    for number, line in enumerate(path.read_text().splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if len(parts) != 2 or len(parts[0]) != 64:
            raise Failure(f"{path}:{number}: want '<sha256>  <url>', got: {line}")
        pins[parts[1]] = parts[0]
    return pins


def download(url, dest, pins):
    last = None
    for attempt in range(1, 6):
        try:
            with urllib.request.urlopen(url, timeout=60) as response, open(dest, "wb") as out:
                shutil.copyfileobj(response, out)
            break
        except OSError as error:
            last = error
            print(f"fetch of {url} failed (attempt {attempt} of 5): {error}", file=sys.stderr)
            time.sleep(3 * attempt)
    else:
        raise Failure(f"could not fetch {url}: {last}")
    got = sha256(dest)
    want = pins.get(url)
    if want is None:
        raise Failure(
            f"{url} has no entry in the pin file. If Engine/woof/demotest/config.toml "
            f"gained it at a pin move, review the archive and add:\n{got}  {url}"
        )
    if got != want:
        raise Failure(f"{url}: sha256 is {got}, the pin file says {want}")
    print(f"fetched {url}")


def digest_file(path):
    return path.with_name(path.name + ".sha256")


def extract(archive, member, dest_dir):
    # The member is read by the exact name the table gives and written under
    # its base name, so nothing in an archive chooses where it lands.
    dest = dest_dir / Path(member).name
    digest_file(dest).unlink(missing_ok=True)
    with zipfile.ZipFile(archive) as bundle, bundle.open(member) as source:
        with open(dest, "wb") as out:
            shutil.copyfileobj(source, out)
    # Written last, from the file as it left an archive whose own hash is
    # pinned: cached() trusts a file only while it still matches this.
    digest_file(dest).write_text(sha256(dest) + "\n")


def cached(path):
    """Whether a fixture is in the cache whole. One cut short by an
    interrupted run, or changed since, is fetched again."""
    try:
        return digest_file(path).read_text().strip() == sha256(path)
    except OSError:
        return False


def provision(records, demotest, cache, pins):
    cache.mkdir(parents=True, exist_ok=True)
    extract(demotest / "miniwad.zip", "miniwad.wad", cache)
    tmp = cache / "download.tmp"
    for record in records:
        wanted_from_wad = [record["wad"]] + ([record["deh"]] if "deh" in record else [])
        if not all(cached(cache / name) for name in wanted_from_wad):
            if "wad_url" not in record:
                raise Failure(f"{record['wad']} is not cached and its record names no wad_url")
            download(record["wad_url"], tmp, pins)
            for name in wanted_from_wad:
                extract(tmp, name, cache)
            tmp.unlink()
        if not cached(cache / record["demo"]):
            download(record["demo_url"], tmp, pins)
            extract(tmp, record["demo"], cache)
            tmp.unlink()


def output_name(record):
    return record["levelstat"] if "levelstat" in record else record["statdump"]


def engine_args(record, cache, session_dir, statdump=True):
    """The engine arguments for one demo, and the file upstream's expected
    output is compared with. -levelstat is always given, and writes
    levelstat.txt in the working directory."""
    args = ["-iwad", str(cache / "miniwad.wad")] + BASE_ARGS
    args += ["-file", str(cache / record["wad"])]
    if "deh" in record:
        args += ["-deh", str(cache / record["deh"])]
    if "gameversion" in record:
        args += ["-complevel", "vanilla", "-gameversion", record["gameversion"]]
    args += ["-timedemo", str(cache / record["demo"]), "-levelstat"]
    if "levelstat" in record or not statdump:
        return args, session_dir / "levelstat.txt"
    result = session_dir / "statdump.txt"
    return args + ["-statdump", str(result)], result


def run(command, cwd, env, log, timeout):
    with open(log, "wb") as stream:
        try:
            status = subprocess.run(
                command, cwd=cwd, env=env, stdout=stream, stderr=subprocess.STDOUT,
                timeout=timeout,
            ).returncode
        except subprocess.TimeoutExpired:
            return f"still running after {timeout} s (log: {log})"
    return None if status == 0 else f"exited {status} (log: {log})"


def normalized(path):
    # Whitespace is ignored, as upstream's harness ignores it (diff -w).
    return ["".join(line.split()) for line in path.read_text().splitlines()]


def compare(label, result, expected):
    if not result.exists():
        return [f"{label}: wrote no result ({result.name}); the demo did not finish a level"]
    got, want = normalized(result), normalized(expected)
    if got == want:
        return []
    for number, (g, w) in enumerate(zip(got, want), 1):
        if g != w:
            where = f"line {number}: expected '{w}', got '{g}'"
            break
    else:
        where = f"expected {len(want)} lines, got {len(got)}"
    return [f"{label}: differs from {expected.name} at {where}"]


def alone_dir(work, tag, record):
    return work / tag / Path(output_name(record)).stem


def play_alone(port, hosted, record, cache, expected_dir, work, env, tag):
    name = output_name(record)
    session = alone_dir(work, tag, record)
    session.mkdir(parents=True)
    args, result = engine_args(record, cache, session)
    command = [str(port)] + (["--session", str(session)] if hosted else []) + args
    label = f"{tag}: {record['demo']}"
    error = run(command, session, env, session / "engine.log", ALONE_TIMEOUT_SECONDS)
    if error:
        return [f"{label}: {error}"]
    return compare(label, result, expected_dir / name)


def play_chain(port, records, trusted, cache, work, env, tag):
    """`trusted` holds the demos whose run alone matched upstream: only their
    levelstat is something to compare a later session with."""
    chain = work / tag
    chain.mkdir(parents=True)
    command, results = [str(port)], []
    for index, record in enumerate(records, 1):
        session = chain / f"{index:02d}-{Path(output_name(record)).stem}"
        session.mkdir()
        args, result = engine_args(record, cache, session, statdump=False)
        command += ["--session", str(session)] + args
        results.append((record, f"{tag}: session {index}, {record['demo']}", result))
    failures = []
    error = run(command, chain, env, chain / "engine.log", CHAIN_TIMEOUT_SECONDS)
    if error:
        failures.append(f"{tag}: {error}")
    for record, label, result in results:
        if record["demo"] not in trusted:
            failures.append(f"{label}: not compared, its run alone did not match")
            continue
        alone = alone_dir(work, "alone", record) / "levelstat.txt"
        after = f" (after {', '.join(r['wad'] for r in records[:results.index((record, label, result))])})" \
            if results.index((record, label, result)) else ""
        for line in compare(label, result, alone):
            failures.append(line.replace(f"differs from {alone.name}",
                                         f"differs from the same demo alone{after}"))
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--port", required=True, type=Path, help="woof-host, the engine as the app compiles it")
    parser.add_argument("--reference", type=Path, help="an unpatched upstream woof at the same pin")
    parser.add_argument("--sessions", action="store_true",
                        help="also play every demo as successive sessions of one process")
    parser.add_argument("--demotest", required=True, type=Path, help="Engine/woof/demotest")
    parser.add_argument("--pins", required=True, type=Path, help="sha256 pins of the fetched archives")
    parser.add_argument("--cache", required=True, type=Path, help="where fetched fixtures are kept")
    parser.add_argument("--work", required=True, type=Path, help="scratch directory; emptied first")
    parser.add_argument("--jobs", type=int, default=4)
    args = parser.parse_args()

    for binary in filter(None, [args.port, args.reference]):
        if not binary.is_file():
            raise Failure(f"no engine binary at {binary}")
    demotest, cache, work = args.demotest.resolve(), args.cache.resolve(), args.work.resolve()
    records = tomllib.loads((demotest / "config.toml").read_text()).get("demo", [])
    expected_dir = demotest / "expected"

    # A table that lost its entries, or an expected file that says nothing,
    # would pass every comparison below.
    if not records:
        raise Failure(f"{demotest / 'config.toml'} lists no demos")
    for record in records:
        if ("levelstat" in record) == ("statdump" in record):
            raise Failure(f"{record.get('demo')}: want exactly one of levelstat and statdump")
        expected = expected_dir / output_name(record)
        if not expected.is_file() or not any(normalized(expected)):
            raise Failure(f"{expected} is missing or empty")

    provision(records, demotest, cache, read_pins(args.pins))

    if work.exists():
        shutil.rmtree(work)
    home = work / "home"
    home.mkdir(parents=True)
    env = dict(os.environ)
    # No window, and no file of the user's: the engine keeps its config,
    # saves and translucency cache under the home directory, and Foundation
    # takes that from CFFIXED_USER_HOME.
    env.update(SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy",
               HOME=str(home), CFFIXED_USER_HOME=str(home))
    for name in ("DOOMWADDIR", "DOOMWADPATH"):
        env.pop(name, None)

    port = args.port.resolve()
    started = time.monotonic()
    failures = []
    with ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        alone = [pool.submit(play_alone, port, True, record, cache, expected_dir, work, env, "alone")
                 for record in records]
        upstream = []
        if args.reference:
            reference = args.reference.resolve()
            upstream = [pool.submit(play_alone, reference, False, record, cache, expected_dir,
                                    work, env, "upstream") for record in records]
        trusted = {record["demo"] for record, future in zip(records, alone) if not future.result()}
        chains = []
        if args.sessions:
            chains = [pool.submit(play_chain, port, order, trusted, cache, work, env, tag)
                      for tag, order in (("forward", records), ("reverse", records[::-1]))]
        for future in alone + upstream + chains:
            failures += future.result()
    elapsed = time.monotonic() - started

    ways = "alone"
    if args.reference:
        ways += ", alone through upstream"
    if args.sessions:
        ways += ", chained forward and chained in reverse"
    if failures:
        print(f"demo differential: {len(failures)} difference(s) over {len(records)} demos "
              f"played {ways}:", file=sys.stderr)
        for failure in failures:
            print(f"  {failure}", file=sys.stderr)
        print(f"engine logs and results are under {work}", file=sys.stderr)
        return 1
    print(f"demo differential: {len(records)} demos played {ways}; "
          f"every result matches ({elapsed:.0f} s)")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Failure as failure:
        print(f"error: {failure}", file=sys.stderr)
        sys.exit(2)
    except (OSError, KeyError, tomllib.TOMLDecodeError, zipfile.BadZipFile) as error:
        # A missing pin file, a table without a field, an archive without the
        # member it should hold: the tool could not do its job, which is 2.
        # 1 is kept for a demo that came out different.
        print(f"error: {type(error).__name__}: {error}", file=sys.stderr)
        sys.exit(2)
