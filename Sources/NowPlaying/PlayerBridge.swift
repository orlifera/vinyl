import AppKit

enum PlayerSource: String, CaseIterable, Identifiable {
    case spotify, music

    var id: String { rawValue }

    var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .music: return "com.apple.Music"
        }
    }

    var displayName: String {
        switch self {
        case .spotify: return "Spotify"
        case .music: return "Music"
        }
    }

    var isRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
    }

    var appIcon: NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}

struct TrackInfo: Equatable {
    var title: String
    var artist: String
    var album: String
    var duration: Double   // seconds

    var trackKey: String { "\(title)|\(artist)|\(album)" }
    /// Tracks from the same album share art.
    var artworkKey: String { album.isEmpty ? "\(artist)|\(title)" : "\(artist)|\(album)" }
}

struct PlayerSnapshot {
    enum State { case playing, paused, stopped }
    var state: State
    var track: TrackInfo?
    var position: Double?
    /// Spotify only: artwork URL from AppleScript.
    var artworkURL: URL?
    /// True when the snapshot came from a successful AppleScript query.
    var fromScript = false

    static let stopped = PlayerSnapshot(state: .stopped)

    static func state(from s: String?) -> State {
        switch s?.lowercased() {
        case "playing": return .playing
        case "paused": return .paused
        default: return .stopped
        }
    }
}

protocol PlayerBridge: AnyObject {
    var source: PlayerSource { get }
    var onSnapshot: ((PlayerSnapshot) -> Void)? { get set }
    var onScriptFailure: ((ScriptFailure) -> Void)? { get set }
    func start()
    /// Full state query via AppleScript (only if the app is running).
    func refresh()
    func pollPosition(_ done: @escaping (Double?) -> Void)
    func loadArtwork(for track: TrackInfo, hint: URL?, _ done: @escaping (NSImage?) -> Void)
}

enum ScriptFailure: Error, Equatable {
    case notRunning
    case notAuthorized
    case failed(Int)
}

/// Runs NSAppleScript on one serial background queue (NSAppleScript isn't thread-safe,
/// and Apple Events can block while the user answers the permission prompt).
/// Never launches a player: callers pass the bundle ID that must already be running,
/// and every script also checks `application id … is running` itself.
final class AppleScriptRunner {
    static let shared = AppleScriptRunner()
    private let queue = DispatchQueue(label: "vinyl.applescript", qos: .userInitiated)
    private var compiled: [String: NSAppleScript] = [:]

    func run(_ source: String, ifRunning app: PlayerSource,
             _ done: @escaping (Result<NSAppleEventDescriptor, ScriptFailure>) -> Void) {
        queue.async {
            let result: Result<NSAppleEventDescriptor, ScriptFailure>
            if !app.isRunning {
                result = .failure(.notRunning)
            } else {
                let script: NSAppleScript
                if let s = self.compiled[source] {
                    script = s
                } else {
                    script = NSAppleScript(source: source)!
                    self.compiled[source] = script
                }
                var error: NSDictionary?
                let d = script.executeAndReturnError(&error)
                if let error {
                    let code = error[NSAppleScript.errorNumber] as? Int ?? 0
                    switch code {
                    case -1743: result = .failure(.notAuthorized)   // errAEEventNotPermitted
                    case -600: result = .failure(.notRunning)
                    default: result = .failure(.failed(code))
                    }
                } else {
                    result = .success(d)
                }
            }
            DispatchQueue.main.async { done(result) }
        }
    }
}

extension NSAppleEventDescriptor {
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
