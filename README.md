<div align="center">

<img src="site/icon.png" width="112" alt="">

# Vinyl

**A turntable on your desktop that plays along with your music.**

The album you are listening to in Spotify or Apple Music appears on the sleeve and the record.<br>
Native Swift on the Mac, with versions for Windows and Fire TV.

[**Download**](https://github.com/orlifera/vinyl/releases/latest) · [Using it](#using-it) · [Windows](docs/windows.md) · [Fire TV](firetv/README.md) · [Privacy](#privacy) · [Build it](#build-it)

[![Tests](https://raw.githubusercontent.com/orlifera/vinyl/badges/tests.svg)](https://github.com/orlifera/vinyl/actions/workflows/tests.yml) [![Core coverage](https://raw.githubusercontent.com/orlifera/vinyl/badges/coverage.svg)](#tests) [![Version](https://raw.githubusercontent.com/orlifera/vinyl/badges/version.svg)](https://github.com/orlifera/vinyl/releases/latest)

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111?logo=apple) ![Swift](https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white) ![Universal](https://img.shields.io/badge/Apple%20silicon%20%26%20Intel-universal-3D7DFF) ![MIT license](https://img.shields.io/badge/license-MIT-3DA639)

<img src="site/day-green.webp" alt="The Listening Room scene in green: a turntable on a desk in daylight, with an album on a stand">

</div>

Vinyl replaces your wallpaper with an animated scene, under your icons and on every Space. The record spins while music plays and eases to a stop when you pause.

## Why you might like it

- **It just follows along.** Vinyl reads whichever player is running and never opens one itself.
- **Light on your Mac.** At full speed the spin uses about 0% app CPU. It pauses when the screen sleeps or locks, or when windows cover the desktop.
- **Out of the way.** A menu bar icon, no Dock icon.
- **Your own room.** Swap the drawn scenes for [your own photos](#your-own-photo-plates).
- **Yours.** No account, no API keys, no tracking.

## Scenes

| | |
|---|---|
| **Listening Room**<br>Daylight | <img src="site/day-warm.webp" alt="The Listening Room scene in daylight"> |
| **After Hours**<br>Night. Your recent albums pile up beside the turntable | <img src="site/night-wine.webp" alt="The After Hours scene at night, in wine red"> |
| **Turntable**<br>Seen from above | <img src="site/turntable.webp" alt="The Turntable scene from above"> |

## Install

1. Download [`Vinyl.zip`](https://github.com/orlifera/vinyl/releases/latest/download/Vinyl.zip), unzip it and drag Vinyl into Applications.
2. Open it. macOS will stop it, because the app is not notarized by Apple. Allow it in **System Settings > Privacy & Security > Open Anyway**.
3. When macOS asks whether Vinyl can control Spotify or Music, click **Allow**. If you clicked Don't Allow, the menu has an *Allow access to …* line that opens the right settings page.

This is the newest build from `main`. After an update macOS may ask about Spotify and Music again.

| Also for | |
|---|---|
| **Windows** 10 (2004+) and 11 | [x64](https://github.com/orlifera/vinyl/releases/latest/download/Vinyl-win-x64.zip) or [Arm64](https://github.com/orlifera/vinyl/releases/latest/download/Vinyl-win-arm64.zip). See [Vinyl for Windows](docs/windows.md). |
| **Fire TV and Android TV** | Build it yourself. It shows what a speaker on your network or a Spotify account is playing. See [Vinyl for Fire TV](firetv/README.md). |

## Using it

Click the record icon in the menu bar.

| Item | What it does |
|---|---|
| Now playing | Cover, title, artist, progress, and the source app |
| Scene | Listening Room / After Hours / Turntable |
| Look → Colours | Warm (the original), Green, Wine or Gray |
| Look → Size | Normal, Large or Close-up: the camera moves in on the sleeve and turntable |
| Detailed turntable | Buttons, strobe dots, a volume fader that follows your Mac's output volume, and a tonearm that lifts to its rest when you pause and swings back onto the record when you play. Listening Room and After Hours |
| Paintings on the wall | A public-domain painting by Van Gogh, Monet or Klimt, changing every 30 seconds. Listening Room and After Hours |
| Text on the desktop | Song and artist, a progress bar, and time-synced lyrics, at the bottom of the screen |
| Hide background | Shows only the turntable and sleeve; your own wallpaper shows through |
| Pause spinning in Low Power Mode | On by default. Applies to Listening Room and After Hours |
| Show on | All displays, or only the one with the menu bar |
| Launch at login | Uses macOS Login Items. macOS may ask you to approve it |
| Edit scene geometry… | Line the live layers up with your own photo plates (see below) |

Your settings are kept across launches. Everything under Look and Text starts off, so Vinyl
looks as it always has until you turn something on.

**Paintings** come from [Wikidata](https://www.wikidata.org) and
[Wikimedia Commons](https://commons.wikimedia.org): public-domain works by Van Gogh, Monet and
Klimt (paintings tagged as nudes are left out). Vinyl keeps up to 150 on disk
(`~/Library/Caches/Vinyl`), rotates through them every 30 seconds and downloads a new one at
most every 4 minutes.

**Lyrics** come from [LRCLIB](https://lrclib.net), a free public lyrics database. When Lyrics is
on, Vinyl sends the current song's title, artist, album and length there to look them up.
See [Privacy](#privacy).

The live parts animate only while they move (the tonearm swinging, a new painting fading in, a
lyric changing), so Vinyl stays at about 0% CPU between those.

<img src="site/lyrics.webp" alt="After Hours up close, with the song, its progress and the lyrics along the bottom of the desktop">

## Goes well with

Two more live wallpapers, for macOS 26 and later on Apple silicon:

- [Persiana](https://github.com/orlifera/persiana) lays the light of a window over Vinyl. It follows the real sun and the clouds.
- [Oblò](https://github.com/orlifera/oblo) is an underwater scene that follows the day. It covers Vinyl, so use one at a time.

## Your own photo plates

The scenes are drawn in code, with CC0 photo textures for the wood and plaster. To make them
photographic, generate your own room photos and drop them in. You don't need to rebuild:

1. **Edit scene geometry… → Open Scene Folder** opens
   `~/Library/Application Support/Vinyl/Scenes/<scene>/`.
2. Add `background.png` (16:9, ideally 5120×2880). Optional extras:
   - `foreground.png`: the tonearm, so it sits on top of the spinning record.
   - `lighting_overlay.png`: room light that falls on the album art.
   - `turntable_only.png`: the turntable cut out, used by Hide background.
3. Click **Reload Files**. Drag the handles onto the sleeve, record and stack, then **Save** (⌘S).

[`Assets/PROMPTS.md`](Assets/PROMPTS.md) has image-generation prompts for each scene and a
walkthrough for making the extra layers.

## Privacy

- Your settings and the album covers it has shown stay on your computer. Vinyl has no server.
- On the Mac, macOS asks before Vinyl reads what Spotify or Music is playing.
- Spotify covers are downloaded from Spotify. When a cover is missing, or too small on Windows, Vinyl sends the artist and album (or song) name to Apple's iTunes Search to find one.
- **Lyrics** sends the title, artist, album and length of each song to [LRCLIB](https://lrclib.net). **Paintings** downloads pictures from Wikidata and Wikimedia Commons, and tells them nothing about your music. On the Mac both are off until you turn them on. On the TV both are on, and you can turn them off in its settings.
- The Fire TV version can sign in to Spotify if you want it to. It can only see what is playing, and the sign-in stays on the TV.

## Build it

You need Xcode 15 or later, or the Command Line Tools with Swift 5.9.

```sh
./scripts/build-app.sh             # universal app in ./build
./scripts/build-app.sh --install   # build and install on this Mac
```

| Folder | What is in it |
|---|---|
| `Sources` | The Mac app. Its logic is in `Sources/Core`, which the tests cover. See [how it works](docs/how-it-works.md), with the debug switches. |
| `windows` | The Windows app, in C#. See [Vinyl for Windows](docs/windows.md#build-it-yourself). |
| `firetv` | The TV app, in Java. See [Vinyl for Fire TV](firetv/README.md#build-and-install). |
| `Assets` | Scene geometry and textures, shared by the Mac and Windows apps |
| `site` | The landing page |

**Release:** push a tag such as `v0.1.0`, matching the version in `Resources/Info.plist`, and GitHub builds the Mac and Windows apps and publishes them as a release. Every push to `main` also refreshes a pre-release tagged `latest`, the newest build, for trying a change before it is released.

### The landing page

<https://vinyl-desktop.netlify.app>, made from `site/`. `scripts/deploy-site.sh` takes the apps from the newest release (or the tag you give it, `latest` for the newest build), checks them against the checksums GitHub recorded, fills in the sizes and checksums, and publishes the page to Netlify. Run it with `DRY_RUN=1` to only build `site/dist`. `SITE_URL` sets the address the page gives to search engines.

The old address, `vinyl-for-friends.netlify.app`, redirects there. Keep it: the Fire TV app signs in to Spotify through its `spotify-callback.html`. `scripts/deploy-old-address.sh` publishes it.

## Tests

GitHub runs the Swift tests on every push. Core coverage is the share of lines in `Sources/Core`, the Mac app's logic, that they run: how the record and the tonearm move, what the players say, lyrics, paintings, settings. Windows, drawing and calls to macOS are left out of that number. The run fails if it drops below 100%.

For the drawing, GitHub draws the menu and the scenes with an invented song and compares them, pixel by pixel, with the pictures in `Tests/Screens`. After Hours may differ by a hair, 8 steps of 255, because graphics cards smooth the edges of its tilted sleeves differently. After a change you want, let GitHub draw the new ones, take them with `swift -O scripts/screens.swift accept`, look at them and commit them.

## License and credits

Vinyl is under the [MIT license](LICENSE).

- Wood and plaster textures: [Poly Haven](https://polyhaven.com), CC0. See [the list](Assets/Textures/CREDITS.md).
- The TV app's QR code comes from the [QR Code generator library](https://www.nayuki.io/page/qr-code-generator-library) by Project Nayuki, MIT.
- The landing page uses the font [Marcellus](https://fonts.google.com/specimen/Marcellus), SIL Open Font License. The paintings in its pictures are in the public domain, from Wikimedia Commons.
- The scenes and the icon are drawn in code for this project.

Vinyl is a personal project, not affiliated with Spotify or Apple.
