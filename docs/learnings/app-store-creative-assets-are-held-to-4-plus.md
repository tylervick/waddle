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
  header has only the wordmark, so it needs no translation.
- In Apple's example layouts the icon, name and Get button sit **below** the
  header. Only the status, Back and Share controls float over it.

This project adds two. The committed shelf shots show other people's map sets
(Eviternity II, SCYTHE, sunlust), so they are not source material here. And
the word Freedoom stays out of the artwork
([freedoom-fonts-are-uppercase-fon2.md](freedoom-fonts-are-uppercase-fon2.md)).

## Getting a clean frame without painting one

`Scripts/capture-creative-frame.sh` moves the player, not the pixels. It
writes a WAD holding one Freedoom map with only the player 1 start changed,
and the engine loads it through the existing `WADDLE_TEST_PWAD_1` seam. The
place was found by searching the map data for spots with no corpse and no
monster in view, then photographing twenty of them. A person still has to look
at the result: no script can tell that a frame is clean.

`Scripts/build-creative-assets.py` draws both images and refuses artwork
outside the safe area. `Scripts/test-build-creative-assets.sh` is the check
that the committed files are its output, opaque and the right size.

## Open questions

- How the header is cropped on an ordinary iPhone and on iPad. Apple's public
  examples show only the iPhone Duo. App Store Connect's preview tool answers
  it; nothing has been looked at there yet.
- Whether a separate image for the dark appearance can be given. No page
  mentions one, so one image has to serve both.
- Whether App Review accepts a first-person weapon aimed at an empty stairway.
  The rule as written allows it.
- Colour space and file-size limits: not stated for these assets.

## Sources

- [Creative assets specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications)
- [Asset best practices](https://developer.apple.com/app-store/asset-best-practices/), also the source of the templates
- [Manage your App Store assets](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-your-app-store-assets)
- [News, 2026-10-05](https://developer.apple.com/news/?id=ljpl7kyn) and [WWDC26 session 205](https://developer.apple.com/videos/play/wwdc2026/205/)
