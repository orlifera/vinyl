# Mac: TV features in the wallpaper app — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bring the Fire TV features to Vinyl for macOS as menu settings: colour themes, detailed turntable, turntable size (zoom), painting slideshow, animated 3D tonearm, volume fader showing the Mac's output volume, and song/artist subtitle, progress bar and lyrics on the wallpaper.

**Architecture:** The scene generator already supports themes and the detailed style (globals `SceneTheme.current`, `SceneStyle.detailed`, used by the TV export). The Mac switches them at runtime from `Settings` and invalidates plate caches. Live parts (arm, fader cap, painting, text) are Core Animation layers in `SceneView`, driven by shared services that sit next to `NowPlayingService` (one instance, many displays). Logic that can be tested without a screen (arm geometry, zoom framing, lyrics parsing, painting pool) lives in plain functions with an XCTest target.

**Tech Stack:** Swift 5.9, SwiftPM (executable target + new test target), AppKit / Core Animation / Core Graphics, CoreAudio (output volume), URLSession (Wikidata, Wikimedia Commons, LRCLIB). macOS 14+.

**Spec:** The user's requests in this session (TV features: themes, detailed deck, size, paintings every 30 s, 3D arm with rest animation, real volume, subtitle/progress/lyrics), plus the Fire TV implementation in `firetv/src/app/vinyl/tv/` as the reference behaviour.

## Global Constraints

- Defaults keep today's look exactly: theme Warm, simple deck, size Normal, paintings off, subtitle/progress/lyrics off. Verified by `VINYL_DUMP_PLATES` matching `main` byte for byte.
- Lyrics default off. They send title/artist to lrclib.net. The README says so.
- Idle CPU stays ~0%: no per-frame work at steady state. The arm and fader animate with a display link only while moving. Progress is checked on a timer of ≥ 2 s. Lyric lines are scheduled for their timestamps. Everything honours `setSuspended` and the Low Power pause.
- Network etiquette as on the TV: User-Agent `VinylMac/1.0 (personal app)`. Paintings: a pool on disk (≤ 150), new download at most every 4 min (immediately while < 8), 10 min back-off after failures. Wikidata list refreshed every 30 days. The 30 s rotation draws from the pool.
- One service instance per feature, shared by all displays.
- Arm, fader, painting and the detailed deck exist only in Listening Room and After Hours, and only with drawn plates (`!plates.isPhoto`) and the background shown. Their menu rows are disabled otherwise.
- Text layers stay inside the screen's `visibleFrame` (clear of the Dock and menu bar).
- The Fire TV export (`VINYL_EXPORT_TV`) must keep producing the same files.

## Review Focus

1. **Switching theme/style while running.** The whole scene must redraw in the new colours, including the After Hours blank sleeves (`stackPlaceholders` cache). Test: `PlaceholderPlates.cacheKey` differs per theme/style; `stackPlaceholder` cache reset on `setStyle`.
2. **Multiple displays.** There is one painting, lyric line and volume, the same on every screen, with no duplicate downloads. Test: `PaintingService` publishes one value and its fetch count doesn't scale with subscribers.
3. **Offline / throttled.** No network on launch, or HTTP 429. The wall shows the fallback picture and nothing spins on retries. Test: `PaintingPool.next` with a failing fetcher returns a cached item, or nil, and sets the back-off.
4. **Seek / skip in the player.** The arm and lyrics jump to the new position within one poll. Test: `ArmGeometry.angle(forProgress:)` is monotonic; `Lyrics.index(at:)` handles going backwards.
5. **Hide background / photo plates / Turntable scene.** No arm, fader or painting, and the menu rows are disabled. Test: `SceneFeatures.available(scene:hideBackground:isPhoto:)`.

---

### Task 1: Test target and runtime style switching

**Files:**
- Modify: `Package.swift` (add `.testTarget(name: "VinylTests", dependencies: ["Vinyl"], path: "Tests/VinylTests")`)
- Modify: `Sources/Scene/PlaceholderPlates.swift` (cache key, `setStyle`, `SceneStyle.paintings`)
- Modify: `Sources/Scene/DeskPlates.swift` (bake the old wall art when `!SceneStyle.paintings`; today it's skipped whenever `detailed`)
- Modify: `Sources/App/VinylApp.swift` (TV export sets `SceneStyle.paintings = true`)
- Test: `Tests/VinylTests/StyleTests.swift`

**Interfaces:**
- Produces: `enum SceneStyle { static var detailed: Bool; static var paintings: Bool }`; `PlaceholderPlates.setStyle(theme: SceneTheme, detailed: Bool, paintings: Bool)` sets the globals and invalidates the plate cache and the `stackPlaceholders` cache; `PlaceholderPlates.cacheKey(_ id: SceneID) -> String` (id + theme + detailed + paintings).

- [ ] Step 1: Write `testCacheKeyChangesWithStyle` (keys differ for warm/green and detailed true/false) and `testStackPlaceholdersFollowTheme` (pixel at 128,128 of `stackPlaceholder(0)` differs between warm and green after `setStyle`).
- [ ] Step 2: `swift test`. Expected: FAIL (no test target / symbols).
- [ ] Step 3: Implement. The plate cache stores `(key, plates)`. `stackPlaceholders` is emptied in `setStyle`.
- [ ] Step 4: `swift test`. Expected: PASS. Then `scripts/build-app.sh`, `VINYL_DUMP_PLATES` → identical to `main` (the procedure from this session: worktree build of `main`, `cmp` each PNG). `scripts/build-firetv.sh` → `assets/scenes-green/listening-room/plates.json` still has `arm`, `volume`, `wallArt`, `wallFallback`.
- [ ] Step 5: Commit `Mac: runtime scene style switching, test target`.

### Task 2: Typed TV geometry shared by exporter and Mac

**Files:**
- Create: `Sources/Scene/DeckGeometry.swift`
- Modify: `Sources/Scene/DeskPlates.swift` (build `DeckGeometry` instead of the `tvInfo` dictionary)
- Modify: `Sources/Scene/PlaceholderPlates.swift` (`ScenePlates.deck: DeckGeometry?` replaces `tvInfo`; exporter encodes it into plates.json with the same keys as now)
- Test: `Tests/VinylTests/DeckGeometryTests.swift`

**Interfaces:**
- Produces:
  ```swift
  struct DeckGeometry: Codable, Equatable {
      struct Arm: Codable, Equatable { var ground: CGPoint; var pivotHeight, recordHeight, squash, length, angle0, rest: CGFloat }
      var arm: Arm
      var volumeFrom, volumeTo: CGPoint          // plate points, y down
      var wallArt: CGRect                        // plate points
  }
  extension DeckGeometry.Arm {
      /// Deck-plane angle putting the stylus `d` plate points from the record centre (TV: Scene.armAngleAt).
      func angle(stylusDistance d: CGFloat, recordCenter: CGPoint) -> CGFloat
      /// Playing angle for song progress 0…1 (stylus from 0.93 R to 0.38 R), or 0.25 when unknown.
      func angle(forProgress p: Double?, recordCenter: CGPoint, recordRadius r: CGFloat) -> CGFloat
      /// Screen point and height for a spot u along / v across the arm at `angle`.
      func project(angle: CGFloat, u: CGFloat, v: CGFloat, height: CGFloat) -> CGPoint
  }
  ```
  Plates JSON stays normalized: the encoder divides by 1920 × 1080, as now.

- [ ] Step 1: Tests: `testAngleAtDrawnPoseMatchesAngle0` (stylus distance of the drawn head (978, 652) gives `angle0` ± 0.001); `testProgressIsMonotonic` (angle at p = 0, 0.5, 1 strictly increases toward the label); `testExportedJSONUnchanged` (encode → keys `arm.ground`, `arm.pivotHeight`, `volume.from`, `wallArt.box` present, values equal today's export).
- [ ] Step 2: `swift test` → FAIL.
- [ ] Step 3: Implement, porting `Scene.armAngleAt` from `firetv/src/app/vinyl/tv/Scene.java`.
- [ ] Step 4: `swift test` → PASS; `scripts/build-firetv.sh` and `diff` old vs new `plates.json` for all 4 themes → no differences.
- [ ] Step 5: Commit `Scene: typed deck geometry`.

### Task 3: Settings and menu

**Files:**
- Modify: `Sources/Settings/Settings.swift`
- Modify: `Sources/App/VinylApp.swift` (`MenuContent`)
- Create: `Sources/Scene/SceneFeatures.swift`
- Test: `Tests/VinylTests/SceneFeaturesTests.swift`

**Interfaces:**
- Produces on `Settings` (all `@Published`, persisted; keys in parentheses): `theme: SceneTheme` (`theme`, default `.warm`), `detailedDeck: Bool` (`detailedDeck`, false), `turntableSize: TurntableSize` (`turntableSize`, `.normal`), `paintings: Bool` (false), `showSubtitle: Bool` (false), `showProgress: Bool` (false), `showLyrics: Bool` (false).
- `enum TurntableSize: String, CaseIterable { case normal, large, closeUp; var zoom: CGFloat }` with 1.0 / 1.3 / 1.6; display names "Normal", "Large", "Close-up".
- `enum SceneFeatures { static func deckExtrasAvailable(scene: SceneID, hideBackground: Bool, isPhoto: Bool) -> Bool }`: true only for listeningRoom/afterHours with drawn plates and the background shown.
- Menu (below Scene): header "Look" → Colours (Warm, Green, Wine, Gray, checkmarks), "Detailed turntable", Size (Normal / Large / Close-up); header "On the wall" → "Paintings (Van Gogh, Monet, Klimt)"; header "Text" → "Song and artist", "Progress bar", "Lyrics". The detailed/paintings rows are disabled when `deckExtrasAvailable` is false.

- [ ] Step 1: Test `testFeaturesOnlyInRoomScenes` (turntable → false; hideBackground → false; isPhoto → false; listeningRoom drawn → true).
- [ ] Step 2: `swift test` → FAIL. Step 3: implement. Step 4: `swift test` → PASS. Run `VINYL_PREVIEW_MENU=1 build/Vinyl.app/Contents/MacOS/Vinyl`, screenshot the menu window, check that every row shows and it fits on a 900 px tall screen.
- [ ] Step 5: Commit `Mac: settings and menu for TV features`.

### Task 4: Themes, detailed deck and zoom on the wallpaper

**Files:**
- Modify: `Sources/Desktop/DesktopWindowController.swift` (on theme/detailed/paintings change: `PlaceholderPlates.setStyle`, then `load(scene:)` on every view; on size: `setZoom`)
- Modify: `Sources/Scene/SceneView.swift` (`setZoom(_:)`; `layoutPlate` frames like the TV: content box = sleeve ∪ deck (record centre −1.1 r … +2 r, −0.9 r … +1.05 r) ∪ lower 80% of `wallArt`; zoom capped so it fits; focus blends to the content centre +0.06 down)
- Create: `Sources/Scene/Framing.swift`
- Test: `Tests/VinylTests/FramingTests.swift`

**Interfaces:**
- Produces: `struct Framing { static func layout(plate: CGSize, view: CGSize, focal: CGPoint, content: CGRect, zoom: CGFloat) -> (scale: CGFloat, origin: CGPoint) }` (focal and content normalized, y down). `SceneView.setZoom(_ zoom: CGFloat)`.

- [ ] Step 1: Tests: `testZoomOneMatchesTodaysLayout` (same result as the current `layoutPlate` math for a 16:10 and a 21:9 view); `testZoomKeepsContentInView` (zoom 1.6, content corners map inside the view); `testZoomCappedWhenContentTooBig`.
- [ ] Step 2: FAIL → Step 3: implement (port `SceneView.onDraw` framing from `firetv/.../SceneView.java`) → Step 4: PASS.
- [ ] Step 5: Manual: switch each theme × detailed × size from the menu. Each change redraws within ~1 s on every display, After Hours blank sleeves recolour, and `top -pid` shows ~0% CPU at rest afterwards.
- [ ] Step 6: Commit `Mac: themes, detailed deck and turntable size`.

### Task 5: Animated 3D tonearm

**Files:**
- Create: `Sources/Scene/ArmLayer.swift`
- Modify: `Sources/Scene/SceneView.swift` (add `ArmLayer` above the record and stack, below foregrounds and lighting; `setArm(playing:progress:)`)
- Modify: `Sources/Desktop/DesktopWindowController.swift` (pass `isPlaying` and `elapsed / duration`, checked every 3 s while playing)
- Test: `Tests/VinylTests/ArmMotionTests.swift`

**Interfaces:**
- Consumes: `DeckGeometry.Arm` (Task 2).
- Produces: `final class ArmLayer: CALayer { init(arm: DeckGeometry.Arm, recordCenter: CGPoint, recordRadius: CGFloat); func setTarget(playing: Bool, progress: Double?, animated: Bool); func setSuspended(_ s: Bool) }`; `struct ArmMotion { static func state(from: CGFloat, to: CGFloat, t: Double) -> (angle: CGFloat, lift: CGFloat) }` (lift 0→12→0 over 18% / 64% / 18%, smoothstep swing, 1.7 s; the TV's `drawArm`).

- [ ] Step 1: Tests: `testMotionEndpoints` (t = 0 → from, lift 0; t = 1 → to, lift 0; t = 0.5 → lift 12); `testSmallChangesDontLift` (Δ < 0.08 rad → no lift).
- [ ] Step 2: FAIL → Step 3: implement. Drawing ports the TV's arm (shadow, counterweight drum, S-tube via `armBend`, gimbal, headshell, cartridge, finger lift) into the layer's contents with Core Graphics, redrawn only when the angle or lift changes. The display link runs only during a move (`SpinController` pattern); when suspended, jump to the target without animating.
- [ ] Step 4: PASS. Manual: pause/play in Music → the arm lifts, swings and sets down in ~1.7 s each way; while playing it creeps inward; `top` shows ~0% between moves.
- [ ] Step 5: Commit `Mac: animated 3D tonearm`.

### Task 6: Volume fader (Mac output volume)

**Files:**
- Create: `Sources/Services/SystemVolume.swift`
- Modify: `Sources/Scene/SceneView.swift` (fader cap layer at `volumeFrom` → `volumeTo`, animated with a 0.25 s CA animation)
- Modify: `Sources/Desktop/DesktopWindowController.swift`

**Interfaces:**
- Produces: `final class SystemVolume: ObservableObject { static let shared; @Published private(set) var level: Double? }` (0…1 for the default output device's virtual main volume; nil if unavailable; updates through `AudioObjectAddPropertyListenerBlock` on the volume and on default-device changes, no polling). `SceneView.setVolume(_ level: Double?)`.

- [ ] Step 1: Manual check (CoreAudio isn't unit-testable here): change the volume with the keyboard → the cap moves within 0.3 s; switch output to AirPods → it follows that device; on a device with no volume control → cap at middle, dimmed.
- [ ] Step 2: Commit `Mac: volume fader follows output volume`.

### Task 7: Painting slideshow

**Files:**
- Create: `Sources/Services/PaintingService.swift` (list, pool, rotation; port of `firetv/.../Paintings.java`)
- Create: `Sources/Scene/PaintingLayer.swift` (frame, gold lip, sheen and plaque rendering, port of `SceneView.drawPainting`; crossfade 1.2 s; falls back to the `wallFallback` plate)
- Modify: `Sources/Scene/DeskPlates.swift` (also produce `wallFallback` for the Mac when `paintings` is on)
- Modify: `SceneView.swift`, `DesktopWindowController.swift`
- Test: `Tests/VinylTests/PaintingPoolTests.swift`

**Interfaces:**
- Produces: `struct PaintingPool { init(dir: URL, now: () -> Date, fetch: (Painting) throws -> Data); mutating func next(list: [Painting]) -> (Painting, CGImage)? }` (pure rules: download if pool < 8 or ≥ 4 min since the last download and not backing off; 10 min back-off on failure; otherwise a cached image not among the last min(20, pool/2) shown). `final class PaintingService: ObservableObject { static let shared; @Published private(set) var current: (painting: Painting, image: CGImage)?; var enabled: Bool }` (30 s timer, own queue). `struct Painting: Codable, Equatable { var title, artist, file: String; var caption: String }`.

- [ ] Step 1: Tests: `testDownloadsUntilPoolHasEight`, `testThrottlesToOnePerFourMinutes`, `testBacksOffAfterFailure`, `testRotationAvoidsRecent` (injected clock and fetcher, temp dir).
- [ ] Step 2: FAIL → Step 3: implement. Wikidata query and caption format are exactly as in `Paintings.java`.
- [ ] Step 4: PASS. Manual: paintings on → a framed painting appears within ~10 s and changes every 30 s on every display at once; off or offline → the original map print / floral is shown.
- [ ] Step 5: Commit `Mac: painting slideshow`.

### Task 8: Subtitle, progress bar and lyrics

**Files:**
- Create: `Sources/Services/LyricsService.swift` (port of `Lyrics.java`, same LRCLIB queries, regex with capped digits)
- Create: `Sources/Scene/CaptionLayer.swift` (title/artist bottom-left, progress line, lyrics bottom-right; the TV's sizes scaled by screen height / 1080; inside `visibleFrame`; slow drift ±10 pt over 2 min)
- Modify: `Sources/NowPlaying/NowPlayingService.swift` (poll position every 2 s while lyrics are on and playing)
- Modify: `SceneView.swift`, `DesktopWindowController.swift`
- Test: `Tests/VinylTests/LyricsTests.swift`

**Interfaces:**
- Produces: `enum LRC { static func parse(_ s: String) -> [LyricLine]; static func index(at seconds: Double, in lines: [LyricLine]) -> Int? }`; `struct LyricLine { var time: Double; var text: String }`; `final class LyricsService: ObservableObject { static let shared; @Published private(set) var lines: [LyricLine]; var enabled: Bool }`; `SceneView.setCaption(title:artist:progress:lyric:next:)`.

- [ ] Step 1: Tests: `testParsesTimestamps` ("[01:02.50] x" → 62.5); `testRejectsHugeTimestamps` ("[99999999:00.00]" skipped, no crash); `testIndexBackwardsAfterSeek`.
- [ ] Step 2: FAIL → Step 3: implement. Schedule the next lyric change with a timer at the next line's time (no per-frame work).
- [ ] Step 4: PASS. Manual: each text toggle shows/hides; text clears the Dock; a long title wraps to 2 lines and stays clear of the lyrics.
- [ ] Step 5: Commit `Mac: subtitle, progress and lyrics on the wallpaper`.

### Task 9: Docs and final check

**Files:** `README.md` (Mac section: the new menu items; lyrics privacy note; paintings source and licence; idle CPU note).

- [ ] Step 1: Full manual pass on 2 displays: every setting, sleep/lock/occlusion suspend everything, Low Power pause, `top` ~0% at rest with all features on.
- [ ] Step 2: Defaults byte-identical to `main` (Task 1, Step 4 procedure).
- [ ] Step 3: Commit `Docs: Mac TV features`.
