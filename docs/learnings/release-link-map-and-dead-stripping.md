# What each library costs in the Release binary, and how to measure it

Written 2026-12-30 for issue #780. Until then nobody could say how large any
dependency is in the build players get, or whether Release dead-strips:
nothing in the repo set `DEAD_CODE_STRIPPING`, and no link map was made or
kept.

`Scripts/archive.sh` now makes the archive write a link map, and
`testflight.yml` keeps it as the artifact `Waddle-<build>-linkmap`, with the
list that splits it by library. Read them with:

```
Scripts/link-map-summary.py Waddle-LinkMap.txt --members WoofEngine-members.tsv
```

`Scripts/test-link-map-summary.sh` holds the reader, and
`Scripts/test-release-args.sh` (cases 2b, 7b, 7h, 7i) holds the archive's
half. The numbers below are one measurement and will drift; make new ones
from a build's artifact, not from this file.

## Where the numbers below come from

Not a shipped archive. An unsigned Release device build of `main` at
`12e9a101`, Xcode 27.1 (27A9275), with the two settings `archive.sh` passes:

```
xcodebuild -project App/Waddle.xcodeproj -scheme Waddle -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath /tmp/issue780-dd \
  CODE_SIGNING_ALLOWED=NO LD_GENERATE_MAP_FILE=YES \
  'LD_MAP_FILE_PATH=/tmp/issue780-out/$(TARGET_NAME)-LinkMap.txt' build
Scripts/link-map-summary.py --write-members \
  Woof=Vendor/build/woof-iphoneos Vendor/out/iphoneos/lib > /tmp/issue780-out/WoofEngine-members.tsv
```

`build`, not `archive`, so the binary is as linked: 16,197,912 bytes, of
which 6,356,992 are `__LINKEDIT` (the symbol table an archive strips). The
map describes the link, which the two share.

## Release does dead-strip

From the resolved settings:

```console
$ xcodebuild -project App/Waddle.xcodeproj -scheme Waddle -configuration Release \
    -destination 'generic/platform=iOS' -showBuildSettings | grep DEAD_CODE
    DEAD_CODE_STRIPPING = YES
```

It is Xcode's value for this target, not one the project sets; the link line
in the build log carries `-dead_strip`. And from the map itself:

```console
$ LC_ALL=C grep -a -c '^<<dead>>' /tmp/issue780-out/Waddle-LinkMap.txt
25341
```

25,341 symbols, 1,113,596 bytes, under `# Dead Stripped Symbols:`.

Dead-stripping is only half of why unused code is absent. A static archive
member nothing refers to is never loaded, and is in neither table: the map
lists 787 of `libWoofEngine.a`'s 916 objects.

## Bytes per library

`kept` is in the binary. `zero-fill` is `__bss`/`__common`: address space at
run time, no byte of the download. `stripped` is what the linker removed.

```console
$ Scripts/link-map-summary.py /tmp/issue780-out/Waddle-LinkMap.txt \
    --members /tmp/issue780-out/WoofEngine-members.tsv
library                                                      kept    zero-fill     stripped
Waddle (app)                                              2437306        49384       195433
ZIPFoundation                                              186565         4432        10085
Woof                                                      1851001      2511853       190124
SDL3                                                      1649514         8562       268827
OpenAL Soft                                               1119634       895985       223267
SONiVOX                                                    292901           12        20629
FluidSynth                                                 368010       384725        99742
libsndfile                                                 449744         8672        22728
libogg                                                      16228            0         2697
libvorbis                                                  162506            0        20931
libvorbisenc                                               567616            0         2104
libFLAC                                                    147796            0        37177
libopus                                                    363925            0        16544
libclang_rt.ios.a                                            1550           40          211
libswiftCompatibility56.a                                    4335          116         2592
linker synthesized                                         117833            0          505
everything else                                             40772            0            0
total                                                     9777236      3863781      1113596

dead-stripped symbols: 25341
```

The engine and its libraries keep 6,988,875 bytes of 9,777,236. "Woof" is
every archive under `Vendor/build/woof-iphoneos`, so it includes the code
Woof vendors (yyjson alone is 136,965). Woof's zero-fill is mostly
`r_bmaps.c.o` (1,572,956) and OpenAL Soft's is `bsinc_tables.cpp.o`
(892,928).

## The Vorbis, FLAC and Opus encoders are in the binary

The app never encodes audio. The encoders are kept anyway, because
dead-stripping removes only what nothing kept refers to, and libsndfile's
readers and writers for each format are in the same objects
(`ogg_vorbis.c.o`, `flac.c.o`, `ogg_opus.c.o`, all kept). That last clause is
the reading of it, not something measured here; what is measured:

```console
$ LC_ALL=C grep -a -c '^0x.*\] _vorbis_encode_init_vbr$' /tmp/issue780-out/Waddle-LinkMap.txt
1
```

and the same `1` for `_vorbis_analysis`, `_FLAC__stream_encoder_new`,
`_FLAC__stream_encoder_process_interleaved`,
`_opus_multistream_encoder_create`, `_opus_multistream_encode_float`,
`_celt_encode_with_ec` and `_silk_Encode`. (`_opus_encode` and
`_opus_encoder_create` are stripped: libsndfile uses the multistream API.)
By object, from `--objects libvorbisenc`, `--objects libFLAC` and
`--objects libopus`:

| Encoder | Objects | kept |
|---|---|---|
| Vorbis | `vorbisenc.c.o`, the whole of libvorbisenc | 567,616 |
| FLAC | `stream_encoder.c.o`, `bitwriter.c.o`, `stream_encoder_framing.c.o`, `ogg_encoder_aspect.c.o` | 51,273 |
| Opus | the 11 objects with `enc` in their name (`celt_encoder.c.o`, `opus_encoder.c.o`, `opus_multistream_encoder.c.o`, SILK's) | 94,464 |

These are floors: code only an encoder uses in a shared object (libvorbis's
`psy.c.o`, 51,788) is not in them.

## SDL's GPU and Vulkan code

For the deferred decision on building SDL without `SDL_GPU` and
`SDL_VULKAN`. From `--objects SDL3`, of SDL's 1,649,514 kept bytes:

| Objects | kept |
|---|---|
| GPU API: `SDL_gpu.c.o`, `SDL_gpu_vulkan.c.o`, `SDL_gpu_metal.m.o`, `SDL_shaders_gpu.c.o`, `SDL_render_gpu.c.o`, `SDL_pipeline_gpu.c.o` | 302,684 |
| of which `SDL_gpu_vulkan.c.o` | 140,709 |
| Vulkan outside the GPU API: `SDL_render_vulkan.c.o`, `SDL_shaders_vulkan.c.o`, `SDL_vulkan_utils.c.o`, `SDL_uikitvulkan.m.o`, `SDL_offscreenvulkan.c.o` | 92,544 |
| Both | 395,228 |

That is the most the two options could remove, 24% of SDL; what a build
without them really saves has to be measured from that build's map.

## Traps

- **One fixed `LD_MAP_FILE_PATH` on the command line fails the build.** A
  command-line setting reaches every target, and the ZIPFoundation package
  target links too (a relocatable `ZIPFoundation.o`): "Multiple commands
  produce '…/Waddle-LinkMap.txt'". The path must contain `$(TARGET_NAME)`.
- **The map does not say which library an engine object is from.**
  `Scripts/build-engine.sh` merges everything into `libWoofEngine.a`, and six
  member names are in more than one library (`lpc.c.o` is in libsndfile,
  libFLAC and libvorbis). Hence `WoofEngine-members.tsv`.
- **A map that cannot be written is a warning, not a failed link.** Given a
  path in a directory that does not exist, `ld` prints "could not write map
  file" and exits 0. Through `xcodebuild` the directory is made first (the
  map is a declared output of the link; measured with a path under a
  directory that did not exist), so the archive is safe on a clean runner,
  but `archive.sh` checks for the file all the same.
- **The map holds bytes that are not text** (a symbol can be named for a
  string literal's contents). `awk` and `sed` stop at them with "illegal byte
  sequence", silently short; use `LC_ALL=C` and `grep -a`.

## A map does not change the binary, and the link is not reproducible anyway

Checked by replaying the app's link command from the build log to one output
path, twelve times with `-Xlinker -map -Xlinker <file>` and twelve without,
and hashing the result. It is not one hash. The same two binaries come out
either way (with the map 7 and 5 times, without it 4 and 8), and the twelve
maps are byte-identical. The two differ in `LC_UUID` and in 912 bytes of
`__TEXT,__stubs` (1) and `__objc_stubs` (911), and nowhere else. So the map adds no
third outcome; but two links of the same inputs can differ, map or no map,
despite the `-reproducible` Xcode passes, which is worth knowing before
anyone compares two builds by hash.
