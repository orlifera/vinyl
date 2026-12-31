import AppKit
import VinylCore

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
        let snap = PlayerSnapshot.notification(note.userInfo ?? [:], from: source)
        // Notification data is enough to update immediately; AppleScript then adds
        // the artwork URL and an exact position.
        onSnapshot?(snap)
        if snap.state != .stopped { refresh() }
    }

    func refresh() {
        AppleScriptRunner.shared.run(Self.refreshScript, ifRunning: source) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let d):
                self.onSnapshot?(PlayerSnapshot.script(d, from: self.source))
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

    /// The ~2000 px variant of Spotify's cover when its CDN has one; fall back to the 640 px one if unavailable.
    private func download(_ url: URL, _ done: @escaping (NSImage?) -> Void) {
        let hiRes = Artwork.spotifyHiRes(url)
        ArtworkCache.download(hiRes ?? url) { image in
            if let image { done(image); return }
            if hiRes != nil { ArtworkCache.download(url, done) } else { done(nil) }
        }
    }
}
