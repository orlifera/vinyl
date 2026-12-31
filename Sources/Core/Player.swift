import Foundation

public enum PlayerSource: String, CaseIterable, Identifiable {
    case spotify, music

    public var id: String { rawValue }

    public var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .music: return "com.apple.Music"
        }
    }

    public var displayName: String {
        switch self {
        case .spotify: return "Spotify"
        case .music: return "Music"
        }
    }

    /// The player with this bundle identifier, if it is one Vinyl follows.
    public init?(bundleID: String?) {
        guard let source = Self.allCases.first(where: { $0.bundleID == bundleID }) else { return nil }
        self = source
    }
}

public struct TrackInfo: Equatable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: Double   // seconds

    public init(title: String, artist: String, album: String, duration: Double) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
    }

    public var trackKey: String { "\(title)|\(artist)|\(album)" }
    /// Tracks from the same album share art.
    public var artworkKey: String { album.isEmpty ? "\(artist)|\(title)" : "\(artist)|\(album)" }
}

public struct PlayerSnapshot: Equatable {
    public enum State { case playing, paused, stopped }
    public var state: State
    public var track: TrackInfo?
    public var position: Double?
    /// Spotify only: artwork URL from AppleScript.
    public var artworkURL: URL?
    /// True when the snapshot came from a successful AppleScript query.
    public var fromScript = false

    public init(state: State, track: TrackInfo? = nil, position: Double? = nil, artworkURL: URL? = nil, fromScript: Bool = false) {
        self.state = state
        self.track = track
        self.position = position
        self.artworkURL = artworkURL
        self.fromScript = fromScript
    }

    public static let stopped = PlayerSnapshot(state: .stopped)

    public static func state(from s: String?) -> State {
        switch s?.lowercased() {
        case "playing": return .playing
        case "paused": return .paused
        default: return .stopped
        }
    }

    /// What a player says in the notification it posts when the song or its state changes. Both give times in
    /// milliseconds; Music's has no position.
    public static func notification(_ info: [AnyHashable: Any], from source: PlayerSource) -> PlayerSnapshot {
        let state = state(from: info["Player State"] as? String)
        guard state != .stopped else { return .stopped }
        let track = TrackInfo(title: info["Name"] as? String ?? "",
                              artist: info["Artist"] as? String ?? "",
                              album: info["Album"] as? String ?? "",
                              duration: ((info[source == .spotify ? "Duration" : "Total Time"] as? NSNumber)?.doubleValue ?? 0) / 1000)
        let position = source == .spotify ? (info["Playback Position"] as? NSNumber)?.doubleValue : nil
        return PlayerSnapshot(state: state, track: track, position: position)
    }

    /// The answer to Vinyl's AppleScript: a list of state, name, artist, album, duration and position, and for
    /// Spotify the address of the cover. Spotify gives the duration in milliseconds, Music in seconds.
    public static func script(_ d: NSAppleEventDescriptor, from source: PlayerSource) -> PlayerSnapshot {
        let state = state(from: d.item(1)?.string)
        guard state != .stopped else { return PlayerSnapshot(state: .stopped, fromScript: true) }
        let track = TrackInfo(title: d.item(2)?.string ?? "", artist: d.item(3)?.string ?? "",
                              album: d.item(4)?.string ?? "",
                              duration: (d.item(5)?.number ?? 0) / (source == .spotify ? 1000 : 1))
        let url = source == .spotify ? d.item(7)?.string.flatMap(URL.init(string:)) : nil
        return PlayerSnapshot(state: state, track: track, position: d.item(6)?.number, artworkURL: url, fromScript: true)
    }
}

public enum ScriptFailure: Error, Equatable {
    case notRunning
    case notAuthorized
    case failed(Int)

    /// From AppleScript's error number.
    public init(code: Int) {
        switch code {
        case -1743: self = .notAuthorized   // errAEEventNotPermitted
        case -600: self = .notRunning
        default: self = .failed(code)
        }
    }
}

public extension NSAppleEventDescriptor {
    /// 1-based list access that tolerates non-list results.
    func item(_ i: Int) -> NSAppleEventDescriptor? {
        guard numberOfItems >= i else { return nil }
        return atIndex(i)
    }

    var string: String? {
        guard descriptorType != typeNull, descriptorType != typeType else { return nil }
        return stringValue
    }

    var number: Double? {
        if let s = stringValue, let d = Double(s.replacingOccurrences(of: ",", with: ".")) { return d }
        return descriptorType == typeNull ? nil : doubleValue
    }
}

/// What one player last said, and when.
public struct PlayerEntry: Equatable {
    public var snap: PlayerSnapshot
    public var playingSince: Date?
    public var updated: Date
    public var positionDate: Date

    public init(snap: PlayerSnapshot, playingSince: Date?, updated: Date, positionDate: Date) {
        self.snap = snap
        self.playingSince = playingSince
        self.updated = updated
        self.positionDate = positionDate
    }

    public func position(at date: Date) -> Double {
        let p = snap.position ?? 0
        return snap.state == .playing ? p + date.timeIntervalSince(positionDate) : p
    }

    /// The entry after `snap` arrives at `now`; nil when the player stopped. A snapshot of the same song keeps
    /// what it doesn't say itself: the cover's address, the position (moved on to now) and the duration.
    public static func merging(_ snap: PlayerSnapshot, into old: PlayerEntry?, now: Date) -> PlayerEntry? {
        guard snap.state != .stopped, var track = snap.track else { return nil }
        var merged = snap
        if let old, let before = old.snap.track, before.trackKey == track.trackKey {
            if merged.artworkURL == nil { merged.artworkURL = old.snap.artworkURL }
            if merged.position == nil { merged.position = old.position(at: now) }
            if track.duration == 0 { track.duration = before.duration }
        }
        merged.track = track
        if merged.position == nil { merged.position = 0 }
        let wasPlaying = old?.snap.state == .playing
        let since: Date? = snap.state == .playing ? (wasPlaying ? old?.playingSince : now) : nil
        return PlayerEntry(snap: merged, playingSince: since, updated: now, positionDate: now)
    }
}

public enum Playback {
    /// Position extrapolated to `date` (progress keeps moving between polls), kept inside the song.
    public static func elapsed(position: Double, since positionDate: Date, isPlaying: Bool, duration: Double, at date: Date) -> Double {
        let p = position + (isPlaying ? date.timeIntervalSince(positionDate) : 0)
        return duration > 0 ? min(max(0, p), duration) : max(0, p)
    }

    /// Prefer the player that most recently started playing; otherwise the most
    /// recently updated paused one.
    public static func activeSource(_ entries: [PlayerSource: PlayerEntry]) -> PlayerSource? {
        let playing = entries.filter { $0.value.snap.state == .playing }
        if let p = playing.max(by: { ($0.value.playingSince ?? .distantPast) < ($1.value.playingSince ?? .distantPast) }) {
            return p.key
        }
        return entries.max(by: { $0.value.updated < $1.value.updated })?.key
    }

    /// How often to ask the player for its position. Progress is extrapolated locally; polling just corrects
    /// drift: every second while the menu is open, every 2 s for lyrics, otherwise rarely to keep idle CPU low.
    public static func pollInterval(anyPlaying: Bool, menuVisible: Bool, fastPolling: Bool) -> TimeInterval? {
        anyPlaying ? (menuVisible ? 1 : fastPolling ? 2 : 15) : nil
    }

    /// The line under the song's title in the menu.
    public static func subtitle(hasSource: Bool, isPlaying: Bool, artist: String, album: String) -> String {
        guard hasSource else { return "Play something in Spotify or Music" }
        let who = artist.isEmpty ? album : artist
        return isPlaying ? who : "Paused · \(who)"
    }

    /// 3:05, or 1:02:03 from an hour on.
    public static func time(_ t: Double) -> String {
        let s = Int(t.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The text Vinyl writes on the desktop.
public enum Captions {
    /// Seconds the title stays after pausing.
    public static let linger: TimeInterval = 60

    /// The song is playing, or stopped playing less than a minute ago.
    public static func recent(isPlaying: Bool, pausedAt: Date?, now: Date) -> Bool {
        isPlaying || (pausedAt.map { now.timeIntervalSince($0) < linger } ?? false)
    }

    /// Title and the line under it: the artist, or the album when there is none.
    public static func song(shown: Bool, title: String, artist: String, album: String) -> (title: String?, artist: String?) {
        shown ? (title, artist.isEmpty ? album : artist) : (nil, nil)
    }

    /// The progress line: how far the song is, and how fast the line moves (0 when it stands still).
    public static func progress(shown: Bool, elapsed: Double, duration: Double, moving: Bool) -> (fraction: Double, perSecond: Double)? {
        shown && duration > 0 ? (elapsed / duration, moving ? 1 / duration : 0) : nil
    }
}
