# Vinyl for Windows

A port of the Mac app for Windows 10 (2004+) and 11, x64 and Arm64. Same scenes, the same
scene.json files and textures (`Assets/` is shared), the same menu, and the same calibration window.

## Install

1. Get `Vinyl-win-x64.zip` (or `-arm64`) from [Releases](https://github.com/orlifera/vinyl/releases/tag/latest), unzip it anywhere you
   like (for example `%LOCALAPPDATA%\Programs\Vinyl`) and run `Vinyl.exe`.
2. The build isn't signed, so SmartScreen may warn: **More info → Run anyway**.
3. Click the record icon in the notification area (you may have to drag it out of the `^`
   overflow). **Launch at login** is in the menu.

## Build it yourself

Needs the .NET 10 SDK. The app is code-only WPF, so it also cross-builds from macOS or Linux.

```powershell
scripts/build-windows.ps1                     # → build/windows/Vinyl-win-x64.zip (self-contained)
scripts/build-windows.ps1 -Runtime win-arm64
scripts/build-windows.ps1 -Install            # also copies to %LOCALAPPDATA%\Programs\Vinyl and runs it
```

```sh
scripts/build-windows.sh                       # the same from macOS/Linux
dotnet test windows/tests/Vinyl.Core.Tests     # scene model, plates, spin, now-playing merge
```

## How it differs from the Mac app

| Mac | Windows |
|---|---|
| Spotify / Music via notifications + AppleScript; asks for Automation access | The system media sessions (what the volume flyout shows), filtered to Spotify and Apple Music. No permission prompt, so there's no "Allow access to …" row |
| Spotify artwork URL (~2000 px) | The session thumbnail, upgraded to 1000 px from the iTunes Search API when it's the same album, as the Mac app does for Music |
| Window at desktop level | A window per monitor parented to Explorer's WorkerW (under the icons). On Windows 11 24H2 and later the desktop has no surface to draw on, so the scene sits in a layered window of its own between the icons and the wallpaper. If no WorkerW is found it falls back to a bottom-most window |
| Hide background: a transparent window | Draws your own wallpaper (per monitor, same fit) behind the turntable |
| Low Power Mode | Energy Saver (battery saver) |
| Core Animation: homography, multiply blends, endless rotation | Skia bakes the sleeve warp, tint and lighting into static layers. Only the spin is live (a WPF animation). Over the spinning record the lighting blend becomes a grey shade, which is exact for grey light |
| Occlusion notifications | Approximation: a maximised or full-screen window on that monitor pauses spinning |
| Login Items (`SMAppService`) | `HKCU\…\Run`. If you turn it off in Settings → Apps → Startup, the menu says so |

Files live in `%APPDATA%\Vinyl\` (settings, `Scenes\<scene>\` for your photo plates) and
`%LOCALAPPDATA%\Vinyl\` (artwork cache, `vinyl.log`). The [debug switches](how-it-works.md#debug-switches) work the same way.
`VINYL_TRACE_SPIN` writes to `vinyl.log`.

## Layout

```
windows/
  src/Vinyl.Core/       platform-neutral: scene.json model, drawn plates (SkiaSharp), layer baking,
                        spin state machine, now-playing merge + artwork cache. Runs on macOS too.
  src/Vinyl.Windows/    WPF shell: desktop windows, tray panel, calibration, media sessions, settings
  tests/                xunit tests for Vinyl.Core (noise/RNG checked against the Swift code)
  tools/Vinyl.Tools/    dump plates/frames, diff against the Mac app's VINYL_DUMP_PLATES output
```
