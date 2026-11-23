import AppKit

/// Spotify: distributed notification for changes, AppleScript for artwork URL + position.
final class SpotifyBridge: NSObject, PlayerBridge {
    let source = PlayerSource.spotify
    var onSnapshot: ((PlayerSnapshot) -> Void)?
    var onScriptFailure: ((ScriptFailure) -> Void)?

    private static let refreshScript = """
    if application id "com.spotify.client" is not running then return {"stopped"}
    tell application id "com.spotify.client"
        if player state is stopped then return {"stopped"}
        set t to current track
        return {(player state as string), name of t, artist of t, album of t, duration of t, player position, artwork url of t}
    end tell
    """

    private static let positionScript = """
    if application id "com.spotify.client" is not running then return 0
    tell application id "com.spotify.client" to return player position
    """

    private static let artworkURLScript = """
    if application id "com.spotify.client" is not running then return ""
    tell application id "com.spotify.client" to return artwork url of current track
    """

    func start() {
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(playbackChanged(_:)),
            name: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil, suspensionBehavior: .deliverImmediately)
        refresh()
    }

    @objc private func playbackChanged(_ note: Notification) {
        let info = note.userInfo ?? [:]
        let state = PlayerSnapshot.state(from: info["Player State"] as? String)
        guard state != .stopped else { onSnapshot?(.stopped); return }
        // Notification data is enough to update immediately; AppleScript then adds
        // the artwork URL and an exact position.
        let track = TrackInfo(title: info["Name"] as? String ?? "",
                              artist: info["Artist"] as? String ?? "",
                              album: info["Album"] as? String ?? "",
                              duration: ((info["Duration"] as? NSNumber)?.doubleValue ?? 0) / 1000)
        let position = (info["Playback Position"] as? NSNumber)?.doubleValue
        onSnapshot?(PlayerSnapshot(state: state, track: track, position: position))
        refresh()
    }

    func refresh() {
        AppleScriptRunner.shared.run(Self.refreshScript, ifRunning: source) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let d):
                let state = PlayerSnapshot.state(from: d.item(1)?.string)
                guard state != .stopped else {
                    var s = PlayerSnapshot.stopped; s.fromScript = true
                    self.onSnapshot?(s); return
                }
                let track = TrackInfo(title: d.item(2)?.string ?? "", artist: d.item(3)?.string ?? "",
                                      album: d.item(4)?.string ?? "",
                                      duration: (d.item(5)?.number ?? 0) / 1000)
                let url = d.item(7)?.string.flatMap(URL.init(string:))
                self.onSnapshot?(PlayerSnapshot(state: state, track: track, position: d.item(6)?.number,
                                                artworkURL: url, fromScript: true))
            case .failure(let f):
                self.onScriptFailure?(f)
            }
        }
    }

    func pollPosition(_ done: @escaping (Double?) -> Void) {
        AppleScriptRunner.shared.run(Self.positionScript, ifRunning: source) { result in
            done(try? result.get().number)
        }
    }

    func loadArtwork(for track: TrackInfo, hint: URL?, _ done: @escaping (NSImage?) -> Void) {
        if let hint { download(hint, done); return }
        AppleScriptRunner.shared.run(Self.artworkURLScript, ifRunning: source) { [weak self] result in
            guard let url = (try? result.get())?.string.flatMap(URL.init(string:)) else { done(nil); return }
            self?.download(url, done)
        }
    }

    /// Spotify hands out 640 px art. Its CDN also serves a ~2000 px variant of the same
    /// image id, which the sleeve on a 5K plate needs; fall back to 640 if unavailable.
    private func download(_ url: URL, _ done: @escaping (NSImage?) -> Void) {
        let s = url.absoluteString
        let hiRes = s.contains("ab67616d0000b273")
            ? URL(string: s.replacingOccurrences(of: "ab67616d0000b273", with: "ab67616d000082c1")) : nil
        ArtworkCache.download(hiRes ?? url) { image in
            if let image { done(image); return }
            if hiRes != nil { ArtworkCache.download(url, done) } else { done(nil) }
        }
    }
}
