import AppKit
import Combine

struct NowPlayingState {
    var source: PlayerSource?
    var title = ""
    var artist = ""
    var album = ""
    var artwork: NSImage?
    /// Changes whenever `artwork` changes; cheap to compare.
    var artworkID = 0
    var duration: Double = 0
    var position: Double = 0
    var positionDate = Date()
    var isPlaying = false

    /// Position extrapolated to `date` (progress keeps moving between polls).
    func elapsed(at date: Date = Date()) -> Double {
        let p = position + (isPlaying ? date.timeIntervalSince(positionDate) : 0)
        return duration > 0 ? min(max(0, p), duration) : max(0, p)
    }
}

/// Detects what Spotify or Apple Music is playing. No login, no API keys.
final class NowPlayingService: ObservableObject {
    static let shared = NowPlayingService()

    @Published private(set) var state = NowPlayingState()
    #if DEBUG
    /// An invented song, for the pictures of the tests.
    func sample(_ s: NowPlayingState) { state = s }
    #endif
    /// Previously shown album covers, most recent first (After Hours' stack).
    @Published private(set) var history: [NSImage] = []
    private var historyKeys: [String] = []
    private var shownArtworkKey: String?
    static let historyLimit = 4

    /// Players that refused Automation access (System Settings → Privacy → Automation).
    @Published private(set) var deniedSources: [PlayerSource] = []

    /// While the menu is open, poll the position every second.
    var menuVisible = false { didSet { schedulePolling() } }

    /// While lyrics show on the desktop, poll the position every 2 s so they stay in sync.
    var fastPolling = false { didSet { if fastPolling != oldValue { schedulePolling() } } }

    private struct Entry {
        var snap: PlayerSnapshot
        var playingSince: Date?
        var updated: Date
        var positionDate: Date

        func position(at date: Date) -> Double {
            let p = snap.position ?? 0
            return snap.state == .playing ? p + date.timeIntervalSince(positionDate) : p
        }
    }

    private let bridges: [PlayerBridge] = [SpotifyBridge(), MusicBridge()]
    private var entries: [PlayerSource: Entry] = [:]
    private var artworkKey: String?
    private var timer: Timer?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        for bridge in bridges {
            let source = bridge.source
            bridge.onSnapshot = { [weak self] snap in self?.apply(snap, from: source) }
            bridge.onScriptFailure = { [weak self] failure in self?.scriptFailed(failure, source: source) }
            bridge.start()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let source = PlayerSource.allCases.first(where: { $0.bundleID == app.bundleIdentifier })
            else { return }
            self?.apply(.stopped, from: source)
        }
    }

    // MARK: - State merging

    private func apply(_ snap: PlayerSnapshot, from source: PlayerSource) {
        SpinController.trace("now playing: \(source.rawValue) \(snap.state) '\(snap.track?.title ?? "-")' script=\(snap.fromScript)")
        if snap.fromScript, let i = deniedSources.firstIndex(of: source) { deniedSources.remove(at: i) }
        let now = Date()
        let old = entries[source]

        if snap.state == .stopped || snap.track == nil {
            entries[source] = nil
        } else {
            var merged = snap
            if let old, old.snap.track?.trackKey == snap.track?.trackKey {
                if merged.artworkURL == nil { merged.artworkURL = old.snap.artworkURL }
                if merged.position == nil { merged.position = old.position(at: now) }
                if (merged.track?.duration ?? 0) == 0 { merged.track?.duration = old.snap.track?.duration ?? 0 }
            }
            if merged.position == nil { merged.position = 0 }
            let wasPlaying = old?.snap.state == .playing
            let since: Date? = snap.state == .playing ? (wasPlaying ? old?.playingSince : now) : nil
            entries[source] = Entry(snap: merged, playingSince: since, updated: now, positionDate: now)
        }
        recompute()
    }

    private func scriptFailed(_ failure: ScriptFailure, source: PlayerSource) {
        SpinController.trace("script failure: \(source.rawValue) \(failure)")
        if failure == .notAuthorized, !deniedSources.contains(source) {
            deniedSources.append(source)
        }
    }

    /// Prefer the player that most recently started playing; otherwise the most
    /// recently updated paused one.
    private var activeSource: PlayerSource? {
        let playing = entries.filter { $0.value.snap.state == .playing }
        if let p = playing.max(by: { ($0.value.playingSince ?? .distantPast) < ($1.value.playingSince ?? .distantPast) }) {
            return p.key
        }
        return entries.max(by: { $0.value.updated < $1.value.updated })?.key
    }

    private func recompute() {
        var s = state
        guard let source = activeSource, let e = entries[source], let track = e.snap.track else {
            if state.source != nil || state.artwork != nil {
                artworkKey = nil
                pushHistory(replacingWith: nil)
                state = NowPlayingState(artworkID: state.artworkID + 1)
            }
            schedulePolling()
            return
        }
        s.source = source
        s.title = track.title
        s.artist = track.artist
        s.album = track.album
        s.duration = track.duration
        s.position = e.snap.position ?? 0
        s.positionDate = e.positionDate
        s.isPlaying = e.snap.state == .playing
        state = s
        SpinController.trace("active: \(source.rawValue) '\(track.title)' playing=\(s.isPlaying)")

        let key = "\(source.rawValue)|\(track.artworkKey)"
        if key != artworkKey {
            artworkKey = key
            loadArtwork(key: key, source: source, track: track, hint: e.snap.artworkURL)
        }
        schedulePolling()
    }

    // MARK: - Artwork

    private func loadArtwork(key: String, source: PlayerSource, track: TrackInfo, hint: URL?) {
        ArtworkCache.shared.image(for: key) { [weak self] cached in
            guard let self, self.artworkKey == key else { return }
            if let cached { self.setArtwork(cached, key: key); return }
            guard let bridge = self.bridges.first(where: { $0.source == source }) else { return }
            bridge.loadArtwork(for: track, hint: hint) { [weak self] image in
                guard let self, self.artworkKey == key else { return }
                if let image { ArtworkCache.shared.store(image, for: key) }
                self.setArtwork(image, key: key)
            }
        }
    }

    private func setArtwork(_ image: NSImage?, key: String) {
        pushHistory(replacingWith: image == nil ? nil : key)
        state.artwork = image
        state.artworkID += 1
    }

    /// The cover being replaced goes on top of the history stack.
    private func pushHistory(replacingWith newKey: String?) {
        if let oldKey = shownArtworkKey, oldKey != newKey, let old = state.artwork {
            if let i = historyKeys.firstIndex(of: oldKey) { historyKeys.remove(at: i); history.remove(at: i) }
            historyKeys.insert(oldKey, at: 0)
            history.insert(old, at: 0)
        }
        // The album now showing shouldn't also sit in the stack.
        if let newKey, let i = historyKeys.firstIndex(of: newKey) { historyKeys.remove(at: i); history.remove(at: i) }
        if history.count > Self.historyLimit {
            history.removeLast(history.count - Self.historyLimit)
            historyKeys.removeLast(historyKeys.count - Self.historyLimit)
        }
        shownArtworkKey = newKey
    }

    // MARK: - Position polling

    private func schedulePolling() {
        let anyPlaying = entries.values.contains { $0.snap.state == .playing }
        // Progress is extrapolated locally; polling just corrects drift. Every second
        // while the menu is open, otherwise rarely to keep idle CPU low.
        let interval: TimeInterval? = anyPlaying ? (menuVisible ? 1 : fastPolling ? 2 : 15) : nil
        if timer?.timeInterval == interval { return }
        timer?.invalidate()
        timer = nil
        guard let interval else { return }
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.poll() }
        t.tolerance = interval * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if menuVisible || fastPolling { poll() }
    }

    private func poll() {
        guard let source = activeSource, entries[source]?.snap.state == .playing,
              let bridge = bridges.first(where: { $0.source == source }) else { return }
        bridge.pollPosition { [weak self] pos in
            guard let self, let pos, var e = self.entries[source] else { return }
            e.snap.position = pos
            e.positionDate = Date()
            self.entries[source] = e
            if self.activeSource == source {
                self.state.position = pos
                self.state.positionDate = e.positionDate
            }
        }
    }
}
