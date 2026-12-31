import AppKit
import VinylCore

extension PlayerSource {
    var isRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
    }

    var appIcon: NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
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
                    result = .failure(ScriptFailure(code: error[NSAppleScript.errorNumber] as? Int ?? 0))
                } else {
                    result = .success(d)
                }
            }
            DispatchQueue.main.async { done(result) }
        }
    }
}

