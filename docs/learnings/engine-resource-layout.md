# Engine resource paths are load-bearing and non-obvious

Three placements the engine and Xcode both depend on:

- **`woof.pk3` sits at the app bundle root.** The engine finds it via
  `SDL_GetBasePath()` with no override, so it cannot be nested.
- **No folder reference may be named "Resources".** A top-level folder
  reference by that name triggers an Xcode codesign bug that breaks
  `simctl install`, which is why `Licenses/` is referenced as its own
  subdirectory. The bundled IWADs used to be the other such reference
  (`GameData/`); since issue #505 the app bundles no game data.
  `App/Resources/GameData/` is still where `Scripts/fetch-freedoom.sh` stages
  Freedoom, for the UI-test runner, the real-bytes unit tests and scripts
  only, and the app target must not reference it:
  `BundleInfoTests.testTheAppBundleCarriesNoGameData` is the check. The one
  exception (#707) is Freedoom's BRICK9 and NUKAGE textures, committed as
  images in `App/Assets.xcassets` by `Scripts/extract-freedoom-textures.py`,
  never read from a WAD at build time or at runtime.
- **The save flag is `-save <dir>`, not `-savedir`.** Saves are per-preset, at
  `Documents/Saves/<preset-id>/`.

`-complevel` accepts exactly `vanilla`, `boom`, `mbf`, `mbf21`.

**Provenance:** Plan 1 Tasks 8 and 9. The "Resources" naming trap cost a full
debugging cycle; the `-savedir` spelling shipped in the design spec and had to
be corrected in commit `b85aea6`.
