# Vinyl

A turntable on your Mac desktop. Vinyl replaces the wallpaper with an animated scene. The album
that's playing in **Spotify** or **Apple Music** shows up on the record sleeve and the record
label. The record spins while music plays and eases to a stop when you pause.

- Three scenes: **Listening Room** (day), **After Hours** (night; your recent albums pile up
  beside the turntable) and **Turntable** (overhead).
- No login and no API keys. It reads whichever player is running and never launches one itself.
- A menu bar app with no Dock icon. The menu shows now playing, the scene switcher, Hide
  background, Low Power Mode pause, Show on (all or main display), Launch at login, Edit scene
  geometry… and Quit.
- Light on resources. Spinning runs as a Core Animation animation, with ~0% app CPU at speed.
  Spinning pauses when the screen sleeps or locks, or when the desktop is covered.

Requires macOS 14 Sonoma or later. Universal binary (Apple Silicon + Intel).

## Install

### Download

1. Get `Vinyl.zip` from the [Releases](../../releases) page. `latest` is the newest build from
   `main`; tagged versions are listed too.
2. Unzip it and drag **Vinyl.app** into **Applications**.
3. **First launch:** the app isn't notarized, so **right-click → Open**, then click **Open**.
   On macOS 15+, if there's no Open button: try opening it once, then go to **System Settings →
   Privacy & Security** and click **Open Anyway**. Alternatively, run:
   `xattr -dr com.apple.quarantine /Applications/Vinyl.app`
4. When macOS asks whether **Vinyl can control Spotify / Music**, click **Allow**. If you
   clicked Don't Allow, the menu shows *Allow access to …*, which opens the right settings page.
5. Optional: turn on **Launch at login** in the menu.

### Build it yourself

Needs Xcode 15+ (or the Command Line Tools with Swift 5.9+).

```sh
scripts/build-app.sh            # → build/Vinyl.app (release, universal, ad-hoc signed)
scripts/build-app.sh --install  # also copies it to /Applications and launches it
```

After that, open Vinyl from Applications, Launchpad or Spotlight like any app.

> **Ad-hoc signing:** every rebuild counts as a new app to macOS's privacy system, so the
> "control Spotify/Music" prompt can come back after updates. Click Allow again.

## Using it

Click the record icon in the menu bar.

| Item | What it does |
|---|---|
| Now playing | Cover, title, artist, progress, and the source app |
| Scene | Listening Room / After Hours / Turntable |
| Hide background | Shows only the turntable and sleeve; your own wallpaper shows through |
| Pause spinning in Low Power Mode | On by default. Applies to Listening Room and After Hours |
| Show on | All displays, or only the one with the menu bar |
| Launch at login | Uses macOS Login Items. macOS may ask you to approve it |
| Edit scene geometry… | Line the live layers up with your own photo plates (see below) |

Your settings are kept across launches.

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

## How it works

- **Desktop:** one borderless window per screen at the desktop window level (under your icons),
  on all Spaces. Each scene is a stack of Core Animation layers: background → sleeve (warped to
  four corners with a homography) → turntable → record (tilted into an ellipse; it spins, and a
  fixed sheen layer stays still above it) → stack → foreground → lighting (multiply) →
  vignette and grain.
- **Spin:** a display link eases the record up to 33⅓ rpm over 0.8 s, or down over 1.2 s. At
  full speed it hands off to an endless Core Animation rotation, so the app does no per-frame
  work.
- **Now playing:**
  - Spotify: `com.spotify.client.PlaybackStateChanged` notifications. Artwork comes from
    Spotify's artwork URL (the highest resolution available).
  - Music: `com.apple.Music.playerInfo` notifications. Artwork is the track's embedded art,
    or the iTunes Search API at 1000 px if there's none.
  - Position is checked with AppleScript, only while an app is already running.
  - When both apps are playing, the one that started most recently wins.
  - Artwork is cached in `~/Library/Caches/local.vinyl.desktop/`.

### Project layout

```
Sources/
  App/            VinylApp.swift: menu bar UI, app delegate
  Desktop/        Desktop windows, sleep/lock/occlusion handling
  Scene/          SceneView, record/sleeve layers, scene.json model, drawn plates, asset loading
  Calibration/    "Edit scene geometry…" window
  NowPlaying/     Spotify + Music bridges, artwork cache, NowPlayingService
  Settings/       UserDefaults-backed settings, launch at login
Assets/
  Scenes/<scene>/scene.json   live-layer geometry for each built-in scene
  Textures/                   CC0 wood/plaster photo textures (Poly Haven)
  PROMPTS.md                  prompts + workflow for photo plates
Resources/        Info.plist, entitlements, AppIcon.icns
scripts/          build-app.sh, make-icon.swift
.github/workflows/build.yml   CI: build, zip, artifact, release
```

### Debug switches

Set these environment variables when launching `Vinyl.app/Contents/MacOS/Vinyl` from a terminal:

| Variable | Effect |
|---|---|
| `VINYL_TRACE_SPIN=1` | Logs spin ramps, now-playing changes, suspend/resume |
| `VINYL_SIMULATE_LOW_POWER=1` | Pretends Low Power Mode is on |
| `VINYL_DUMP_PLATES=<dir>` | Writes every scene's drawn plates as PNGs, then quits |
| `VINYL_CALIBRATE=1` | Opens the scene geometry window at launch |
| `VINYL_PREVIEW_MENU=1` | Shows the menu panel in a normal window |

## Releases

GitHub Actions (`.github/workflows/build.yml`) builds on `macos-15` for every push and pull
request:

- **Every build:** the zipped app is uploaded as a workflow artifact.
- **Pushes to `main`:** the rolling `latest` pre-release is refreshed.
- **Tags like `v1.0.0`:** a versioned release is published.

```sh
git tag v1.0.0 && git push origin v1.0.0
```

The repo is private, so friends download from the landing page instead:
<https://vinyl-for-friends.netlify.app> (source in `site/`). To publish a newer build there, run
`scripts/deploy-site.sh` (or `scripts/deploy-site.sh v1.0.0` for a tag). It needs `gh` and the
Netlify CLI signed in to the personal account.

## Credits

- Wood and plaster textures: [Poly Haven](https://polyhaven.com), CC0. See
  `Assets/Textures/CREDITS.md`.
- All scene art and the icon are drawn in code for this project. No images from other apps are
  used.
- Personal project, not affiliated with Spotify or Apple.
