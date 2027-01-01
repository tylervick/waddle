# A project-level licence list misses the code vendored inside each project

`Scripts/check-bundled-notices.sh` refuses the shape; this file records why
it exists and what it does not cover.

`App/Resources/Licenses/NOTICES.md` listed every project Waddle links: Woof,
SDL 3, OpenAL Soft, SONiVOX, libsndfile and the Xiph codecs. It listed none of
the code those projects vendor in turn, which is compiled into the same
binary under licences of its own. Several of those licences (BSD, MIT, the
FFTPACK licence) require their notice in binary redistributions, so every
TestFlight and App Store build up to issue #614 shipped without notices it
owed.

## How it was found, and what the first audit still missed

The review of PR #613 asked for a licence re-audit. Issue #614 measured it
from the build: `ninja -t deps` lists every source and header each object was
compiled from, and grepping those files' heads for copyright lines found 17
components, from miniz and yyjson in `Engine/woof/third-party/` to ALAC,
GSM 06.10 and G.72x in `Vendor/src/libsndfile/src/`; PFFFT and Nuked OPL3
are among them.

That audit grouped files by directory, and the fix's own pass found nine
more that a directory view cannot see, because they sit next to the
project's own files:

- In Woof's `src/`: the DECORATE parser (BSD-3-Clause), the gyro and flick
  stick code, `nano_bsp` and Project Nayuki's sRGB transform (MIT).
- In libsndfile's `src/`: Xiph.Org code in `ogg.c`, `ogg_opus.c` and
  `ogg_vorbis.c` (BSD-3-Clause).
- In OpenAL Soft: the compressor and vocal morpher effects (BSD-3-Clause),
  and the MIT KEMAR HRTF data, which is not source at all but an input the
  build embeds (`ninja -t inputs` shows it; `-t deps` does not).
- In libvorbis's `lib/lpc.c`: a preserved GSM 06.10 notice.
- In libopus: files by Parrot, Vidyo, Google and Arm, holders its COPYING
  does not name.

The independent review of PR #619 then found what the first version of the
check still passed:

- **Woof's own non-GPL assets.** One `Engine/woof/` row filed everything
  under Woof as GPL, including what Woof's own README "Legalese" credits
  otherwise: woof.pk3's DMXOPL instrument bank (MIT) and CC BY 3.0 sprites,
  sounds and icons, the window icon compiled from `src/icon.c`, and the
  CC BY-SA 4.0 console font compiled from `textscreen/fonts/normal.h`. Binary
  assets have no licence text or copyright line to find, so only a per-file
  record can say what they are; Woof's README is that record.
- **A BSD-3-Clause block at line 723 of OpenAL Soft's `alc/alu.cpp`**, below
  the 60 lines the holder scan then read, naming its licence rather than
  quoting it, under OpenAL Soft's top-level `BSD-3Clause` file, which the
  licence-file glob did not match.

Fixing those turned up three more of the same kinds: a CC BY-SA 3.0 Stack
Overflow answer in Woof's `src/m_misc.c` (`M_strcasestr`), Sun's G.711 code
in SONiVOX's `pcm_aulaw.h`, and libspng's NEON holders.

`M_strcasestr` could not simply be attributed: CC BY-SA 3.0 has no declared
compatibility with GPL-3.0, where 4.0 has. A `WOOF_IOS` patch replaces it
with the C library's `strcasestr_l(..., LC_C_LOCALE)` -- the C-locale form,
because plain `strcasestr`, like upstream's `tolower()` loop, folds Latin-1
bytes once `LC_CTYPE` is a Latin-1 locale (`Scripts/test-m-strcasestr.sh`
shows upstream's doing so). Upstream's body stays under `#else` for
re-vendoring, so the check reads Engine/woof/src as compiled with
`WOOF_IOS`, after confirming every woof object is. Searching every shipped
file for links to Stack Overflow found one more answer that is code, not a
reference: SDL's `float_to_half`, which SDL calls public domain but which is
njuffa's CC BY-SA 4.0 answer. 4.0 is GPLv3-compatible, so it is attributed
rather than replaced; the check now makes every such link's row say which
it is. (The answer's author, licence and its "derived from code that I
previously published under a BSD license" sentence were read again from the
Stack Exchange API on 2026-12-12, `/2.3/questions/76799117/answers` with
`filter=withbody`, for issue #626; stackoverflow.com itself refuses
scripted fetches.)

So neither a reviewed list of directories nor a scan of file heads is
enough. The check works per shipped file -- every file compiled into a
shipped library, and every entry of woof.pk3 mapped back to
`Engine/woof/base/` -- and requires that:

- a manifest row covers it;
- a directory carrying its own licence file has a row of its own (how a
  newly vendored library shows up);
- every copyright line anywhere in it names a holder the manifest knows for
  that path (how third-party code inside a listed directory shows up);
- every licence family it carries -- from licence text, a licence's name or
  an SPDX tag in it, or for Woof's files from Woof's README -- is provided by
  its row's covers. This is what stops one row blanketing a directory whose
  files differ: the odd file out fails until it has a row of its own.

## Traps the check itself hit

- **Some compiled inputs are binary.** woof.pk3's lumps and the HRTF data
  are inputs to the libraries. macOS awk in a UTF-8 locale aborts on them
  with `towc: multibyte conversion failure`, and under `set -e` that ended the
  script silently, before any verdict. The scan runs under `LC_ALL=C` and a
  failed scan is an error, not an empty answer.
- **Woof puts its holders on the next line.** `Copyright (C) 1999 by` is
  followed by `id Software, Chi Hoang, Lee Killough...`. A line ending in
  "by" is joined to the next before it is judged.
- **Code present is not code compiled.** SDL's `imKStoUCS.c` is in the
  dependency list with an X11 notice, but its body is inside
  `#if SDL_VIDEO_DRIVER_X11 || SDL_VIDEO_DRIVER_WAYLAND`. The manifest records
  such files as `none` with the reason, so the judgement is written down where
  the next pin move will see it. The Khronos Vulkan headers were the other
  way round: only declarations, but SDL's Vulkan support is compiled against
  them on iOS, so the notice ships anyway.

- **Woof's README globs can miss the files they mean.** It credits
  `base/all-all/sm*.png`, `base/all-all/dsdg*` and `base/all-all/sbardef.lmp`,
  but the files are in `graphics/` and `sounds/`, and the lump is now
  `sbardef.json`. A file's licence is read from the last stanza that matches
  it, so those files were read from the GPL default, only their manifest rows
  said otherwise, and deleting a row still passed (issue #626). The check now
  refuses a glob that matches no file under `Engine/woof/` until a `legalese`
  row says where its files are, and reads that row's globs in its place: the
  README's licence then binds the real files, and a re-vendor that brings
  another stale glob fails by name.
  A credit whose files upstream deleted gets a row saying `none`. The first
  version of the rule sorted its output and so reordered the stanzas, which
  made "the last stanza that matches wins" depend on how the globs sort
  (review of PR #664); the stanzas now stay in the README's order.
- **A licence the reader has no wording for is read as nothing.** The family
  reader knew MIT, BSD, zlib, Apache, the GPLs, libpng, CC and public-domain
  wording. A file under ISC, 0BSD, Boost or WTFPL inside a listed directory,
  by a holder already known there, would have passed (issue #626; no shipped
  file is under any of them). Two of the four overlap wording it already
  read: 0BSD's SPDX tag contains "BSD", and Boost's text opens with MIT's
  "Permission is hereby granted, free of charge". ISC and 0BSD share their
  grant and differ only in what follows it. Licence text wraps differently
  from file to file, so a grant is read joined with the lines after it, not
  line by line.
- **Telling two licences apart by elimination reads a third as the more
  permissive one.** "Has the ISC grant, lacks the ISC condition, so 0BSD"
  read the AT&T text in dtoa, which requires its notice, as 0BSD, and a
  `none:0bsd` row then passed it (review of PR #664). Each family is now
  named by its own wording, and a grant that opens like ISC and is neither
  fails as unread. The check runs before a release; it should stop on a
  licence it cannot name. A wording that opens some other way and matches no
  rule is still caught only by the holder check.
- **Joining lines only works if every comment leader is dropped.** The
  reader stripped the leaders of C, shell, Lisp and Fortran. Behind m4's
  `dnl` the joined text read "...this software for any dnl purpose", which
  matched not even the rule that reports an unread grant, so an ISC file
  passed as nothing (issue #665; no shipped file has one). A list of leaders
  is never complete, so the leader is now also learned from the grant's own
  line -- whatever stands before "Permission" there. It is dropped from a
  later line only as a whole word: the first version dropped it as a bare
  prefix, so an `o` bullet turned "obtaining" into "btaining" and Boost into
  MIT, and a `t` turned "this software" into a grant read as nothing, both
  texts the check had read correctly before (review of PR #667).
  A leader that cannot be learned (later lines starting `|`, `| |` or
  `|word`), a C string literal's `\n"` and an HTML `<br>` are met another
  way: whether a text *opens* like ISC is judged on its letters alone, with
  up to 12 stray ones allowed before each word, while the two licences are
  still matched exactly. Such a grant therefore fails as unread instead of
  passing. Still not seen at all: a text whose "Permission to use," is
  itself split across lines, or with more than 12 letters wedged at a break
  (12 keeps "and its documentation", which marks a different licence, out).
  The MIT and Boost reader has no such net: behind a leader it cannot learn,
  Boost reads as MIT, the stricter of the two.
- **A test text that differs in two places pins neither.** The case for the
  AT&T grant says "without fee" where ISC and 0BSD say "with or without
  fee", so it never reached the 0BSD rule, and that rule's full stop --
  the whole difference between "granted." and "granted, provided that..."
  -- could be deleted with the suite green (issue #665). Its own case now
  uses the "with or without fee" grant with a condition that is not ISC's.

## What it does not cover

- **The verdict has two inputs: what ships, and the manifest.** The cache
  keys hash only the first, so a pull request that changes only the manifest,
  the notices or the check hits both caches and has no build trees. ci.yml
  therefore builds the iPhone leg cold on exactly those pull requests and runs
  the check with `--require-build` (about nine minutes more there). On every
  other pull request woof.pk3 is checked (it comes with the engine cache) and
  the compiled half runs only where the engine or a dependency was rebuilt;
  the weekly cold build runs everything with `--require-build`.
- **A warm leg's `skip -` is not a verdict on the release.** Until issue #633
  the TestFlight job built every library from source and uploaded the result
  without running the check on those trees: on the 1.6 release commit all
  three CI legs printed `skip - no iphoneos build tree`, and the soonest full
  check was the next Monday's cold build, after the upload.
  `Scripts/archive.sh` now runs it with `--require-build` before it archives,
  so the release job and a local fallback release are both held to it
  (`Scripts/test-release-args.sh`, cases 7a to 7d).
- **A holder row is a prefix, not a file.** `holder Engine/woof/ ceski`
  passes a future file by ceski anywhere under Woof, though ceski also
  holds MIT code there. Only the family check would then catch a non-GPL
  licence, and only if the file states one. Keep holder rows as narrow as
  the holder's files.
- A file that states no licence and no holder -- a generated table, or
  `textscreen/fonts/normal.h`, generated from a CC BY-SA font -- is known only
  through its row.
- **A `legalese` row saying `none` is a reviewed claim.** It says upstream
  deleted the files a README glob credits. The check verifies only that the
  glob matches nothing; it cannot tell deleted from moved or renamed, so a
  wrong `none` together with a deleted path row leaves the real files to the
  GPL default and passes (issue #665). No rule on names closes this without
  refusing true rows: requiring that no file elsewhere under `Engine/woof/`
  has the glob's file name would have caught `base/all-all/sm*.png` (the
  files are in `graphics/`), but would also refuse `none` for that glob once
  those are gone, because `base/id1.wad/sm*.png` are different files with
  the same names; and it would not catch a rename such as `sbardef.lmp` to
  `sbardef.json` at all. The manifest has no `none` row today. A pull
  request that adds one must name the upstream commit that deleted the
  files in the row's note, and the reviewer checks it.
- Whether a notice is reproduced *correctly* is a reviewer's job: the check
  only knows a section exists.
- ZIPFoundation is a Swift package, not part of the engine, and is outside
  the check.
