import AppKit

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
        let info = note.userInfo ?? [:]
        let state = PlayerSnapshot.state(from: info["Player State"] as? String)
        guard state != .stopped else { onSnapshot?(.stopped); return }
        let track = TrackInfo(title: info["Name"] as? String ?? "",
                              artist: info["Artist"] as? String ?? "",
                              album: info["Album"] as? String ?? "",
                              duration: ((info["Total Time"] as? NSNumber)?.doubleValue ?? 0) / 1000)
        // No position in this notification; the service carries it over and refresh() fixes it.
        onSnapshot?(PlayerSnapshot(state: state, track: track, position: nil))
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
                                      album: d.item(4)?.string ?? "", duration: d.item(5)?.number ?? 0)
                self.onSnapshot?(PlayerSnapshot(state: state, track: track, position: d.item(6)?.number,
                                                fromScript: true))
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
            if let embedded, ArtworkCache.pixelWidth(embedded) >= 1000 { done(embedded); return }
            // Missing (some streamed tracks) or too small for the sleeve: try the store.
            ArtworkCache.searchITunes(track: track) { found, matched in
                guard let found else { done(embedded); return }
                if embedded == nil {
                    done(found)                       // anything beats a blank sleeve
                } else if matched, ArtworkCache.pixelWidth(found) > ArtworkCache.pixelWidth(embedded) {
                    done(found)                       // same album, sharper
                } else {
                    done(embedded)                    // never swap real art for a guess
                }
            }
        }
    }
}
