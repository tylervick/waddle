# UI test fixtures

## `freedoom-e1m1-znod.wad`

Freedoom Phase 1's E1M1 (`App/Resources/GameData/freedoom1.wad`, Freedoom
0.13.0, BSD licence in `App/Resources/Licenses/FREEDOOM-BSD.txt`) as a
single-map PWAD whose nodes were rebuilt by ZDBSP in the **compressed
extended format** (`ZNOD`), with an empty REJECT. It exists so
`WaddleUITests/CompressedNodesTests` can drive `P_LoadNodes_ZDBSP`'s inflate
path (Woof upstream `cc1d13e9`, the buffer-reallocation fix issue #79 was
opened for) and, with its BLOCKMAP lump emptied in the test, the
blockmap-presence check (`42470994`) on a map that is free to redistribute.
Nothing in CI loads a modern PWAD otherwise.

Lumps: `E1M1 THINGS LINEDEFS SIDEDEFS VERTEXES SEGS(0) SSECTORS(0)
NODES(ZNOD, 25715 bytes) SECTORS REJECT(0) BLOCKMAP`.

Regenerate (ZDBSP 1.19, `rheit/zdbsp` `f324e34`, built with the repo's
cmake; its `getopt.c` needs `#include <stdlib.h>` added at the top on
current clang):

```sh
python3 - <<'PY'   # extract E1M1 from freedoom1.wad into freedoom-e1m1.wad
import struct
d=open('App/Resources/GameData/freedoom1.wad','rb').read()
_,n,off=struct.unpack('<4sii',d[:12])
L=[(struct.unpack('<ii',d[off+i*16:off+i*16+8]),d[off+i*16+8:off+i*16+16].rstrip(b'\0').decode()) for i in range(n)]
i=[l[1] for l in L].index('E1M1'); sel=[L[i]]; j=i+1
while L[j][1] in ('THINGS','LINEDEFS','SIDEDEFS','VERTEXES','SEGS','SSECTORS','NODES','SECTORS','REJECT','BLOCKMAP'): sel.append(L[j]); j+=1
out=bytearray(b'PWAD'+struct.pack('<ii',len(sel),0)); ents=[]
for (pos,size),name in sel: ents.append((len(out),size,name)); out+=d[pos:pos+size]
out[8:12]=struct.pack('<i',len(out))
for pos,size,name in ents: out+=struct.pack('<ii',pos,size)+name.encode().ljust(8,b'\0')
open('freedoom-e1m1.wad','wb').write(out)
PY
zdbsp -z -r -t -o App/UITests/Fixtures/freedoom-e1m1-znod.wad freedoom-e1m1.wad
```

## `suspend-waddle-1.3.dsg`

A background-suspend save written by Waddle 1.3 (commit `d943691`, App Store
build 277) on Freedoom Phase 1 E1M1, skill 1, a few seconds into the level.
It is the save format every release through 1.3 wrote: binary, stamped
`Woof 16.0.0` at offset 24, with the body in the keyframe layout of the
development snapshot those releases vendored (Woof master `798acebd`). Woof
16.0.0 final, vendored since PR #328, writes JSON instead and its legacy
loader recognises nothing newer than `Woof 15.0.0`, so this file is what an
upgrading player's save looks like to the current engine. `LegacySaveLoadTests`
installs it as Freedoom Phase 1's suspend save through the
`WADDLE_TEST_SUSPEND_SAVE` seam and resumes it through Continue; the engine
reads it as `saveg_waddle13` (`Engine/woof/src/kf_legacy.c`, issue #339).

SHA-256 `2025093b9f8699435c103a005c08fd8e265061c960d58dcce119bcda16386d9f`,
171481 bytes. The only path it embeds is the string `freedoom1.wad`.

Regenerate (needs an engine build matching `d943691`; the engine inputs are
unchanged between `d943691` and any pre-#328 commit, so a `Vendor/out` built
there passes `Scripts/check-engine-fresh.sh`):

```sh
git worktree add --detach ../waddle-1.3 d943691 && cd ../waddle-1.3
# provide Vendor/out, App/Resources/GameData and woof.pk3, then:
(cd App && xcodegen generate)
# Any iPhone simulator the machine has will do. d943691 itself pinned Xcode
# 26.2 and iPhone 17 Pro; whether it builds under a newer Xcode is untested.
xcodebuild -project App/Waddle.xcodeproj -scheme Waddle \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -only-testing:WaddleUITests/BackgroundSuspendTests/testBackgroundingALiveLevelOpensTheMenuAndWritesASave test
# the save is left in the app's data container:
find ~/Library/Developer/CoreSimulator/Devices/<udid>/data/Containers/Data/Application \
  -name suspend.dsg
```

## `suspend-current.dsg`

A background-suspend save in the format the engine writes today (Woof 16.0.0
final: a 24-byte description, a `uint32` length, the JSON document as a zlib
stream, then `WOOF_SNAPSHOT` and the 320x200 menu snapshot), made on Freedoom
Phase 1 E1M1, skill 1, 161 tics into the level, by the commit that added it.
`SaveSurfaceNumberTests` (issue #594) inflates it, writes a number past the
end of every table over each wall texture or each flat in the JSON, packs it
again in the same layout and resumes it through Continue. It is a fixture
rather than a save the test makes because the test cannot reach into the
app's container to edit one.

SHA-256 `9b3d7a8bdd92bb20b69f6b85ff774a70b457c1ded27530e4eca77d8c29e2629d`,
113647 bytes; the JSON is 485190 bytes. The only path it embeds is the string
`freedoom1.wad`. It depends on Freedoom's E1M1 only through `G_Signature` (the
lengths of the map's lumps), as the 1.3 save above does.

Regenerate on any commit whose engine writes this format:

```sh
xcodebuild -project App/Waddle.xcodeproj -scheme Waddle \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -only-testing:WaddleUITests/BackgroundSuspendTests/testBackgroundingALiveLevelOpensTheMenuAndWritesASave test
find ~/Library/Developer/CoreSimulator/Devices/<udid>/data/Containers/Data/Application \
  -name suspend.dsg
```

## `audio-*`

The nine files `WaddleUITests/AudioFormatDecodeTests` (issue #779) plays to
check that each audio format a WAD can carry still decodes to sound. All of
them are made by `Scripts/make-audio-test-fixtures.py` from a generated sine
tone, or from notes it writes out byte by byte. Nothing in them comes from a
game or from anyone else's recording, so there is no licence to carry; they
are part of this repository under its own.

| File | What it is | Played as |
|---|---|---|
| `audio-music.ogg` | 1 s of 440 Hz at half scale, mono 22,050 Hz, Ogg Vorbis | MAP01's music, through libsndfile |
| `audio-music.flac` | the same tone, FLAC 16 bit | the same |
| `audio-music.opus` | the same tone at 48,000 Hz (Opus has no 22,050 Hz mode), Ogg Opus | the same |
| `audio-music.wav` | the same tone, WAV 16-bit PCM | the same |
| `audio-music.mp3` | the same tone, MPEG-2 Layer III | MAP01's music, through minimp3 |
| `audio-music.mid` | MIDI format 0: program 0, one A4 for a second | MAP01's music, through SONiVOX, and through the SoundFont below |
| `audio-music.mus` | DMX MUS: instrument 0, one A4 for a second | MAP01's music, through SONiVOX |
| `audio-sfx.wav` | 0.25 s of 880 Hz at half scale, mono 11,025 Hz, WAV 16-bit PCM | the pistol's sound effect, through libsndfile |
| `audio-soundfont.sf3` | SoundFont 3: one preset (bank 0, program 0) whose one sample is the 440 Hz tone as an Ogg Vorbis stream | the music device, FluidSynth |

Regenerate (needs `uv`, which fetches `numpy` and `soundfile`; `soundfile`
carries its own libsndfile with every encoder used):

```sh
uv run Scripts/make-audio-test-fixtures.py
```

The encoders are not bit-reproducible across versions, so a regenerated file
can differ in bytes and still be right; the suite is the check.

To prove a case discriminates, write the same names holding silence (every
sample zero, every note removed), copy one over its namesake, and run the
suite: that format's case must fail and the others pass.

```sh
uv run Scripts/make-audio-test-fixtures.py --silent /tmp/silent-audio
cp /tmp/silent-audio/audio-music.flac App/UITests/Fixtures/   # then git checkout it back
```
