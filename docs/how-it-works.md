# How the Mac app works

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

## Project layout

```
Sources/
  Core/           The logic, with no windows or drawing: motion of the record and tonearm, what the players say,
                  lyrics, paintings, settings, scene.json model. Its own target (VinylCore); the tests cover all of it
  App/            VinylApp.swift: menu bar UI, app delegate
  Desktop/        Desktop windows, sleep/lock/occlusion handling
  Scene/          SceneView, record/sleeve layers, drawn plates, asset loading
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

## Debug switches

Set these environment variables when launching `Vinyl.app/Contents/MacOS/Vinyl` from a terminal:

| Variable | Effect |
|---|---|
| `VINYL_TRACE_SPIN=1` | Logs spin ramps, now-playing changes, suspend/resume |
| `VINYL_SIMULATE_LOW_POWER=1` | Pretends Low Power Mode is on |
| `VINYL_DUMP_PLATES=<dir>` | Writes every scene's drawn plates as PNGs, then quits |
| `VINYL_CALIBRATE=1` | Opens the scene geometry window at launch |
| `VINYL_PREVIEW_MENU=1` | Shows the menu panel in a normal window |
