# App Store creative assets are held to 4+, whatever the app's rating

The product page header and the search-results image (App Store Connect's
"creative assets", iOS 27 and iPadOS 27) follow stricter content rules than
this app's own rating. `05-ingame.png`, a fine frame of a 13+ game, cannot be
used in one: a corpse lies in front of the player, in a pool of blood.

Read on 2026-12-14 from Apple's public pages, linked at the end.

## Sizes

| Asset | Pixels | Art safe area | Files |
| --- | --- | --- | --- |
| Product page header | 3840×1646 | 1646×661 at (1097, 493) | PNG |
| Search results | 1920×1280 to 3840×2560 | 2168×1030 at (836, 765), at the largest size | PNG, JPEG |
| Universal, for both | 5244×2950 | 1402×962 at (1921, 660) | PNG |

No alpha channel in any of them. Video is possible too: 5 to 30 s, 30 or
60 fps, looping, muted by default. The header and search safe areas are the
same in Apple's Photoshop templates. The universal one sits above the centre.

## Rules that decided the artwork

- "Assets displayed on the App Store must meet a 4+ age rating, even if your
  app's rating is higher." No gore, and no "weapons that are pointed directly
  at a person or the audience".
- No prices, web addresses, copyright symbols, other platforms' logos, or
  Apple's own awards. Freedoom's title picture carries a copyright line, so
  the shelf's hero is out.
- Text is a short phrase, localized for every language the app supports. The
  header has only the wordmark, so it needs no translation; the search
  image's caption is English.
- In Apple's example layouts the icon, name and Get button sit **below** the
  header. Only the status, Back and Share controls float over it.

This project adds two. The committed shelf shots show other people's map sets
(Eviternity II, SCYTHE, sunlust), so they are not source material here. And
the word Freedoom stays out of the artwork
([freedoom-fonts-are-uppercase-fon2.md](freedoom-fonts-are-uppercase-fon2.md)).

## What the images are made of

The header is the wordmark on Freedoom's BRICK9 wall over a pool of its
NUKAGE1 liquid, one texel to an 18 px pixel. `Scripts/build-creative-assets.py`
reads both from the pinned Freedoom 0.13.0 `freedoom1.wad` that
`mise run fetch-freedoom` stages, checksum checked, and refuses any other
SHA-1. The colours are the WAD's own PLAYPAL, and the wall darkens in whole
brick courses through its COLORMAP, the way sector light steps. The pool is
laid in perspective, the way the engine draws a floor. Brick and liquid are
scenery, so the header meets the 4+ rule.

The search image is the automap of Freedoom's E1M1, traced by hand from
`docs/app-store/screenshots/ipad-13/06-automap.png`; the points are in the
script. The grid and the larger player arrow are drawn. An automap has no
figures, weapons or blood, so it meets the 4+ rule too.

The wordmark and the caption are inside the safe area. The wall, the pool,
the outer lines of the map and the player arrow are outside it, and a crop
may lose them.

Freedoom is under the BSD 3-clause licence. Its notice belongs where
[freedoom-fonts-are-uppercase-fon2.md](freedoom-fonts-are-uppercase-fon2.md)
puts it: `FREEDOOM-BSD.txt` and the Freedoom entry in the app's `NOTICES.md`,
which the app already ships. Clause 3 keeps the Freedoom name out of the
artwork and out of the listing's selling points, so neither image shows it.

`Scripts/test-build-creative-assets.sh` is the check that the committed files
are the script's output, opaque and the right size, that lettering outside
the safe area is refused, and that a WAD other than the pinned one is refused.
It fetches the WAD when it is not staged, so CI draws the header too.

## Open questions

- How the images are cropped on an ordinary iPhone and on iPad. Apple's public
  header examples show only the iPhone Duo. App Store Connect's preview tool answers
  it; nothing has been looked at there yet.
- Whether a separate image for the dark appearance can be given. No page
  mentions one, so one image has to serve both.
- Colour space and file-size limits: not stated for these assets.

## Sources

- [Creative assets specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications)
- [Asset best practices](https://developer.apple.com/app-store/asset-best-practices/), also the source of the templates
- [Manage your App Store assets](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-your-app-store-assets)
- [News, 2026-10-05](https://developer.apple.com/news/?id=ljpl7kyn) and [WWDC26 session 205](https://developer.apple.com/videos/play/wwdc2026/205/)
