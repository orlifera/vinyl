import AppKit
import VinylCore

/// Apple Music: distributed notification for changes, AppleScript for position and
/// embedded artwork, iTunes Search API when there's no (or only small) embedded art.
final class MusicBridge: NSObject, PlayerBridge {
    let source = PlayerSource.music
    var onSnapshot: ((PlayerSnapshot) -> Void)?
    var onScriptFailure: ((ScriptFailure) -> Void)?

    private static let refreshScript = """
    if application id "com.apple.Music" is not running then return {"stopped"}
    tell application id "com.apple.Music"
        if player state is stopped then return {"stopped"}
        try
            set t to current track
            return {(player state as string), name of t, artist of t, album of t, duration of t, player position}
        on error
            return {(player state as string), current stream title, "", "", 0, player position}
        end try
    end tell
    """

    private static let positionScript = """
    if application id "com.apple.Music" is not running then return 0
    tell application id "com.apple.Music" to return player position
    """

    private static let artworkScript = """
    if application id "com.apple.Music" is not running then return ""
    tell application id "com.apple.Music"
        try
            return raw data of artwork 1 of current track
        end try
    end tell
    return ""
    """

    func start() {
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(playerInfo(_:)),
            name: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil, suspensionBehavior: .deliverImmediately)
        refresh()
    }

    @objc private func playerInfo(_ note: Notification) {
        let snap = PlayerSnapshot.notification(note.userInfo ?? [:], from: source)
        // No position in this notification; the service carries it over and refresh() fixes it.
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
        AppleScriptRunner.shared.run(Self.artworkScript, ifRunning: source) { result in
            let embedded = (try? result.get()).flatMap { d -> NSImage? in
                d.descriptorType == typeUnicodeText ? nil : NSImage(data: d.data)
            }
            let width = embedded.map { ArtworkCache.pixelWidth($0) }
            if !Artwork.needsStore(embeddedWidth: width) { done(embedded); return }
            // Missing (some streamed tracks) or too small for the sleeve: try the store.
            ArtworkCache.searchITunes(track: track) { found, matched in
                guard let found else { done(embedded); return }
                // Anything beats a blank sleeve; the same album, sharper, replaces it; real art is never swapped for a guess.
                let store = Artwork.prefersStore(embeddedWidth: width, storeWidth: ArtworkCache.pixelWidth(found), matched: matched)
                done(store ? found : embedded)
            }
        }
    }
}
