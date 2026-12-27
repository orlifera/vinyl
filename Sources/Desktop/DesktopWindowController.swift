import AppKit
import Combine

/// One borderless window per screen at desktop level, under the icons and every app.
final class DesktopWindowController {
    private var windows: [NSWindow] = []
    /// Debug (VINYL_SNAPSHOT).
    var windowsForSnapshot: [NSWindow] { windows }
    var viewsForSnapshot: [SceneView] { views }
    private var views: [SceneView] = []
    private var cancellables = Set<AnyCancellable>()
    private var windowObservers: [NSObjectProtocol] = []
    private let settings: Settings
    private let nowPlaying: NowPlayingService
    private var artwork: CGImage?
    private var history: [CGImage] = []
    private var historyTop: ObjectIdentifier?
    private var isPlaying = false
    /// While playing, the tonearm follows the song (checked every few seconds).
    private var armTimer: Timer?
    // Text on the desktop.
    private var pausedAt: Date?
    private var captionTimer: Timer?
    private var lyricTimer: Timer?

    /// The current painting, framed (shared by every display).
    private var framedPainting: CGImage?
    private var lowPowerPause = false

    // System-wide reasons nothing is visible.
    private var screensAsleep = false
    private var screenLocked = false
    private var sessionInactive = false
    private var systemPaused: Bool { screensAsleep || screenLocked || sessionInactive }

    init(settings: Settings, nowPlaying: NowPlayingService) {
        self.settings = settings
        self.nowPlaying = nowPlaying

        applyStyle()
        settings.$paintings.combineLatest(settings.$scene, settings.$hideBackground)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.applyWork() } }
            .store(in: &cancellables)
        PaintingService.shared.$current
            .receive(on: DispatchQueue.global(qos: .utility))
            .map { cur in cur.map { PaintingFrame.render($0.image, caption: $0.painting.artist.isEmpty ? nil : $0.painting.caption,
                                                         box: PlaceholderPlates.deskDeckGeometry.wallArt) } }
            .receive(on: RunLoop.main)
            .sink { [weak self] framed in
                self?.framedPainting = framed
                self?.views.forEach { $0.setPainting(framed) }
            }
            .store(in: &cancellables)
        settings.$showSubtitle.merge(with: settings.$showProgress, settings.$showLyrics)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateCaptions() } }
            .store(in: &cancellables)
        nowPlaying.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateCaptions() }
            .store(in: &cancellables)
        LyricsService.shared.$lines
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.applyWork(); self?.updateLyric() } }
            .store(in: &cancellables)
        SystemVolume.shared.start()
        SystemVolume.shared.$level
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] level in self?.views.forEach { $0.setVolume(level) } }
            .store(in: &cancellables)
        // Colours / detailed deck / paintings change the drawn plates: redraw every scene.
        settings.$theme.removeDuplicates().dropFirst().map { _ in () }
            .merge(with: settings.$detailedDeck.removeDuplicates().dropFirst().map { _ in () },
                   settings.$paintings.removeDuplicates().dropFirst().map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                guard let self else { return }
                self.applyStyle()
                self.views.forEach { $0.load(scene: self.settings.scene) }
                self.applyWork()
            }
            .store(in: &cancellables)
        settings.$turntableSize.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] size in self?.views.forEach { $0.setZoom(size.zoom) } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &cancellables)

        settings.$scene
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] id in
                self?.applyStyle()
                self?.views.forEach { $0.load(scene: id) }
                self?.applyWork()
            }
            .store(in: &cancellables)

        // Window opacity changes with these, so rebuild the windows.
        settings.$hideBackground.removeDuplicates().dropFirst().map { _ in () }
            .merge(with: settings.$displayMode.removeDuplicates().dropFirst().map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                self?.applyStyle()
                self?.rebuild()
                self?.applyWork()
            }
            .store(in: &cancellables)

        // Photo plates or scene.json changed (calibration window).
        NotificationCenter.default.publisher(for: SceneAssets.changed)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.views.forEach { $0.load(scene: self.settings.scene) }
            }
            .store(in: &cancellables)

        nowPlaying.$state
            .map(\.isPlaying)
            .removeDuplicates()
            .sink { [weak self] on in
                self?.isPlaying = on
                self?.views.forEach { $0.setSpinning(on) }
                self?.applyWork()
            }
            .store(in: &cancellables)
        nowPlaying.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateArm() }
            .store(in: &cancellables)

        nowPlaying.$state
            .removeDuplicates { $0.artworkID == $1.artworkID }
            .sink { [weak self] state in
                guard let self else { return }
                self.artwork = state.artwork?
                    .cgImage(forProposedRect: nil, context: nil, hints: nil)
                self.views.forEach { $0.setArtwork(self.artwork) }
            }
            .store(in: &cancellables)

        nowPlaying.$history
            .sink { [weak self] images in
                guard let self else { return }
                let top = images.first.map(ObjectIdentifier.init)
                let pushed = top != nil && top != self.historyTop
                self.historyTop = top
                self.history = images.compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
                self.views.forEach { $0.setHistory(self.history, pushed: pushed) }
            }
            .store(in: &cancellables)

        settings.$isLowPowerMode.combineLatest(settings.$pauseInLowPower)
            .map { $0 && $1 }
            .removeDuplicates()
            .sink { [weak self] pause in
                self?.lowPowerPause = pause
                self?.applyWork()
                self?.views.forEach { $0.setLowPowerPause(pause) }
            }
            .store(in: &cancellables)

        observeSystem()
        rebuild()
    }

    // MARK: Text on the desktop

    /// Song, artist and progress from now playing; the title stays a minute after pausing.
    private func updateCaptions() {
        let s = nowPlaying.state
        let active = s.source != nil
        if s.isPlaying { pausedAt = nil } else if active, pausedAt == nil { pausedAt = Date() }
        let recent = s.isPlaying || (pausedAt.map { Date().timeIntervalSince($0) < 60 } ?? false)
        captionTimer?.invalidate()
        captionTimer = nil
        if active, !s.isPlaying, recent, let p = pausedAt {
            let t = Timer(fireAt: p.addingTimeInterval(60.5), interval: 0, target: self,
                          selector: #selector(captionTimerFired), userInfo: nil, repeats: false)
            RunLoop.main.add(t, forMode: .common)
            captionTimer = t
        }
        let show = active && recent
        let title = settings.showSubtitle && show ? s.title : nil
        let artist = settings.showSubtitle && show ? (s.artist.isEmpty ? s.album : s.artist) : nil
        let progress: (Double, Double)? = settings.showProgress && show && s.duration > 0
            ? (s.elapsed() / s.duration, s.isPlaying && work.progressAnimated ? 1 / s.duration : 0) : nil
        views.forEach {
            $0.captions.setSong(title: title, artist: artist)
            $0.captions.setProgress(progress.map { (fraction: $0.0, perSecond: $0.1) })
        }
        LyricsService.shared.enabled = settings.showLyrics
        if settings.showLyrics, active {
            LyricsService.shared.load(title: s.title, artist: s.artist, album: s.album, duration: s.duration)
        }
        updateLyric()
    }

    @objc private func captionTimerFired() { updateCaptions() }

    /// The lyric line at the song's position; the next change is scheduled for its timestamp.
    private func updateLyric() {
        lyricTimer?.invalidate()
        lyricTimer = nil
        let s = nowPlaying.state
        let lines = LyricsService.shared.lines
        let key = "\(s.title)|\(s.artist)|\(s.album)"
        guard settings.showLyrics, s.isPlaying, LyricsService.shared.trackKey == key, !lines.isEmpty, !allSuspended else {
            views.forEach { $0.captions.setLyric(now: nil, next: nil) }
            return
        }
        let t = s.elapsed()
        let i = LRC.index(at: t, in: lines)
        let now = i.map { lines[$0].text }
        let nextIndex = (i ?? -1) + 1
        let next = nextIndex < lines.count ? lines[nextIndex].text : nil
        views.forEach { $0.captions.setLyric(now: now ?? (next == nil ? nil : "♪"), next: next) }
        if nextIndex < lines.count {
            let wait = max(0.05, lines[nextIndex].time - t)
            let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in self?.updateLyric() }
            RunLoop.main.add(timer, forMode: .common)
            lyricTimer = timer
        }
    }

    // MARK: Periodic work

    /// Nothing of Vinyl can be seen on any display.
    private var allSuspended: Bool {
        systemPaused || windows.allSatisfy { !$0.occlusionState.contains(.visible) }
    }
    private var work = BackgroundWork.Plan(armTimer: false, fastPolling: false, progressAnimated: true, paintings: false)

    private var effectiveStyle: (detailed: Bool, paintings: Bool) {
        SceneFeatures.effectiveStyle(detailed: settings.detailedDeck, paintings: settings.paintings, scene: settings.scene,
                                     hideBackground: settings.hideBackground,
                                     isPhoto: SceneFeatures.hasPhotoPlates(settings.scene))
    }

    /// Starts and stops the periodic work (arm, position polling, progress, paintings) for what's
    /// visible: nothing runs while the desktop can't be seen.
    private func applyWork() {
        let s = nowPlaying.state, style = effectiveStyle
        let lyricsShowing = settings.showLyrics && !LyricsService.shared.lines.isEmpty
        let plan = BackgroundWork.plan(suspended: allSuspended, lowPower: lowPowerPause, playing: s.isPlaying,
                                       armShown: style.detailed, lyricsShowing: lyricsShowing, paintingsShown: style.paintings)
        let changed = plan != work
        work = plan
        setArmTimer(plan.armTimer)
        nowPlaying.fastPolling = plan.fastPolling
        PaintingService.shared.enabled = style.paintings
        PaintingService.shared.paused = !plan.paintings
        if changed { updateCaptions() }
    }

    private func updateArm() {
        let s = nowPlaying.state
        let progress = s.duration > 0 ? s.elapsed() / s.duration : nil
        views.forEach { $0.setArm(playing: s.isPlaying, progress: progress) }
    }

    private func setArmTimer(_ on: Bool) {
        guard on != (armTimer != nil) else { return }
        armTimer?.invalidate()
        armTimer = nil
        guard on else { return }
        updateArm()
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.updateArm() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        armTimer = t
    }

    /// The scene generator's style, from settings (read when plates are next drawn).
    private func applyStyle() {
        let style = effectiveStyle
        PlaceholderPlates.setStyle(theme: settings.theme, detailed: style.detailed, paintings: style.paintings)
    }

    // MARK: Sleep / lock / occlusion

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        let on: [(NSNotification.Name, (DesktopWindowController) -> Void)] = [
            (NSWorkspace.screensDidSleepNotification, { $0.screensAsleep = true }),
            (NSWorkspace.screensDidWakeNotification, { $0.screensAsleep = false }),
            (NSWorkspace.willSleepNotification, { $0.screensAsleep = true }),
            (NSWorkspace.didWakeNotification, { $0.screensAsleep = false }),
            (NSWorkspace.sessionDidResignActiveNotification, { $0.sessionInactive = true }),
            (NSWorkspace.sessionDidBecomeActiveNotification, { $0.sessionInactive = false }),
        ]
        for (name, apply) in on {
            ws.publisher(for: name)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    guard let self else { return }
                    apply(self)
                    SpinController.trace("system: \(name.rawValue)")
                    self.updateSuspension()
                }
                .store(in: &cancellables)
        }
        let dnc = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            dnc.publisher(for: Notification.Name(name))
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.screenLocked = locked
                    SpinController.trace("system: \(name)")
                    self?.updateSuspension()
                }
                .store(in: &cancellables)
        }
    }

    private func updateSuspension() {
        for (window, view) in zip(windows, views) {
            let visible = window.occlusionState.contains(.visible)
            view.setSuspended(systemPaused || !visible)
        }
        applyWork()
    }

    // MARK: Windows

    private var targetScreens: [NSScreen] {
        let all = NSScreen.screens
        // screens[0] is the one with the menu bar.
        return settings.displayMode == .main ? Array(all.prefix(1)) : all
    }

    func rebuild() {
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        windowObservers = []
        views.forEach { $0.teardown() }
        windows.forEach { $0.orderOut(nil); $0.close() }
        windows = []
        views = []

        let hide = settings.hideBackground
        for screen in targetScreens {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            window.ignoresMouseEvents = true
            window.hasShadow = false
            window.isOpaque = !hide
            window.backgroundColor = hide ? .clear : .black
            window.setFrame(screen.frame, display: false)

            let view = SceneView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.autoresizingMask = [.width, .height]
            window.contentView = view
            view.setHideBackground(hide)
            view.setSpinning(isPlaying)
            view.setArtwork(artwork, animated: false)
            view.setHistory(history, animated: false)
            view.setLowPowerPause(lowPowerPause)
            view.setZoom(settings.turntableSize.zoom)
            view.setVolume(SystemVolume.shared.level)
            view.setPainting(framedPainting)
            let st = nowPlaying.state
            view.setArm(playing: st.isPlaying, progress: st.duration > 0 ? st.elapsed() / st.duration : nil)
            view.load(scene: settings.scene)

            window.orderFront(nil)
            windows.append(window)
            views.append(view)

            windowObservers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                SpinController.trace("occlusion: \(window.occlusionState.contains(.visible) ? "visible" : "hidden")")
                self?.updateSuspension()
            })
        }
        updateSuspension()
    }
}
