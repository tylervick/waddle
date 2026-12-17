# Third-party notices

Waddle is free software under the GNU GPL v3 (see APP-LICENSE-GPL3.txt).
Complete corresponding source: https://github.com/tylervick/waddle

- Woof! (Doom engine) — GPL-2.0, © Fabian Greffrath and contributors.
  Vendored with iOS patches; see Engine/WOOF_UPSTREAM.md in the source repo.
- Freedoom (the title art on the Get Freedoom tile, the font artwork the app
  mark is drawn from, the BRICK9 wall and NUKAGE liquid textures behind the
  menus, and the still of a Freedoom Phase 1 map behind the touch layout
  editor) — BSD-style license (FREEDOOM-BSD.txt), © 2001-2024 Contributors to
  the Freedoom project. The app bundles no Freedoom game data; it offers the
  games as a download from the Freedoom project's own release. The two
  textures and the still are the exception: they ship as images in the app's
  asset catalogue, not as a WAD.
- SDL 3 — zlib license (SDL3-ZLIB.txt).
- OpenAL Soft — LGPL-2.0 (OPENALSOFT-LGPL.txt). Statically linked and
  conveyed as part of this GPL-3.0 application per LGPL §3, which permits
  conversion to GPL version 2 "or any later version", with complete source
  available at the repository above.
- SONiVOX EAS (wavetable MIDI synthesis) — Apache-2.0 (SONIVOX-APACHE2.txt),
  Copyright (c) 2004-2006 Sonic Network Inc. The upstream attribution notice is
  reproduced verbatim in SONIVOX-NOTICE.txt, to satisfy Apache-2.0 §4(d),
  which requires a readable copy of the attribution notices. This
  is the synth the predecessor per-game apps used, which is why Waddle's music
  sounds like theirs. Apache-2.0 is incompatible with GPL-2.0 and compatible
  with GPL-3.0; Woof is GPL-2.0-or-later, and exercising that "or later" grant
  is what makes this combination lawful and why this app is GPL-3.0.
- libsndfile (streamed music: OGG, FLAC, WAV) — LGPL-2.1
  (LIBSNDFILE-LGPL.txt), © 1999-2018 Erik de Castro Lopo and contributors.
  Statically linked and conveyed as part of this GPL-3.0 application per LGPL §3, which permits conversion to GPL version 2 "or any
  later version", with complete source available at the repository above.
- libogg — BSD-3-Clause (LIBOGG-BSD.txt), © 2002 Xiph.org Foundation.
- libvorbis — BSD-3-Clause (LIBVORBIS-BSD.txt), © 2002-2020 Xiph.Org Foundation.
- libFLAC — BSD-3-Clause (LIBFLAC-BSD.txt), © 2000-2009 Josh Coalson,
  © 2011-2025 Xiph.Org Foundation. Only the library is built and linked; FLAC's
  command-line tools, which are GPL-2.0, are not built (BUILD_PROGRAMS=OFF).
- libopus — BSD-3-Clause (LIBOPUS-BSD.txt), © 2001-2023 Xiph.Org, Skype
  Limited, Octasic, Jean-Marc Valin, Timothy B. Terriberry and others.
  Required because libsndfile gates Ogg, Vorbis, FLAC and Opus behind a single
  build flag; it is linked whether or not any WAD uses Opus.
- FluidSynth (optional MIDI synth for SoundFonts the player imports) —
  LGPL-2.1-or-later (FLUIDSYNTH-LGPL.txt), © 2003 Peter Hanappe and others.
  Statically linked and conveyed as part of this GPL-3.0 application per LGPL
  §3, which permits conversion to GPL version 2 "or any later version", with
  complete source available at the repository above. No SoundFont is shipped
  with the app.
- GCE-Math (gcem), used by FluidSynth's build to compute its synthesis tables —
  Apache-2.0 (GCEM-APACHE2.txt), © 2016-2024 Keith O'Hara. Its NOTICE file is
  reproduced verbatim in GCEM-NOTICE.txt, to satisfy Apache-2.0 §4(d).
- ZIPFoundation — MIT (ZIPFOUNDATION-MIT.txt).

Code and assets inside those projects — the projects above vendor
third-party material of their own: code compiled into the same binary, and
artwork, sounds and an instrument bank in woof.pk3, which ships in the app.
Each notice is reproduced in BUNDLED-COMPONENTS.txt, copied from the
component's licence file at the version Waddle builds:

- In Woof!'s code: miniz, yyjson, libebur128 (MIT); libspng (BSD-2-Clause,
  with libpng-derived code under the PNG Reference Library License 2); PFFFT
  (FFTPACK licence); base64 from wpa_supplicant (BSD-3-Clause); the DECORATE
  parser (BSD-3-Clause); gyro and flick stick, nano_bsp and Project Nayuki's
  sRGB transform (MIT); and Nuked OPL3 (LGPL-2.1-or-later). Nuked OPL3 is
  statically linked and conveyed as part of this GPL-3.0 application per
  LGPL §3, which permits conversion to GPL version 2 "or any later version",
  with complete source available at the repository above.
- In Woof!'s assets: the DMXOPL instrument bank by Shannon Freeman (MIT);
  the helper dog's sprites and sounds (Nash Muhandes, apolloaiello,
  TobiasKosmos), bonus sprites (Amaruq Wulfe), weapon icons and the window
  icon (Julia Nechaevskaya) and id1.wad weapon icons (DragonKnightKX), all
  CC BY 3.0; and the Hauge 8x18 console font by Zokum (CC BY-SA 4.0),
  converted to a C array without altering its glyphs. Freedoom's plasma
  sprites are covered by FREEDOOM-BSD.txt.
- In SDL 3: yuv2rgb (BSD-3-Clause), fdlibm (Sun Microsystems), the Khronos
  Vulkan headers (Apache-2.0), and float_to_half, a Stack Overflow answer by
  njuffa (CC BY-SA 4.0).
- In OpenAL Soft: PFFFT (FFTPACK licence); bs2b, ghc::filesystem and
  Microsoft GSL (MIT); the compressor and vocal morpher effects and the
  ambisonic rotation adapted from Archontis Politis (BSD-3-Clause); the MIT
  KEMAR HRTF data set, whose authors are cited there; and {fmt} (MIT).
  {fmt}'s licence has an exception that lets object code embedding it omit
  its notice; Waddle relies on that exception and reproduces the notice
  anyway.
- In libsndfile: Apple Lossless (Apache-2.0), GSM 06.10 (Degener and Bormann,
  TU Berlin; libvorbis preserves the same notice), CCITT G.72x (Sun
  Microsystems) and Xiph.Org code (BSD-3-Clause).
- In SONiVOX EAS: CCITT G.711 code (Sun Microsystems).
- In libopus: files by Parrot, Vidyo, Google and Arm, under the same BSD terms
  as LIBOPUS-BSD.txt.
