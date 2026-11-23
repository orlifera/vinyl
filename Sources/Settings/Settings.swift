import Foundation
import Combine
import ServiceManagement

/// Which screens get a scene window.
enum DisplayMode: String, CaseIterable, Identifiable {
    case all
    case main
    var id: String { rawValue }
    var displayName: String { self == .all ? "All displays" : "Main display only" }
}

/// App-wide user settings, persisted in UserDefaults.
final class Settings: ObservableObject {
    static let shared = Settings()

    private let defaults = UserDefaults.standard
    private enum Key {
        static let scene = "scene"
        static let pauseInLowPower = "pauseInLowPower"
        static let hideBackground = "hideBackground"
        static let displayMode = "displayMode"
    }

    @Published var scene: SceneID {
        didSet { defaults.set(scene.rawValue, forKey: Key.scene) }
    }

    /// Only the turntable and sleeve, over the user's own wallpaper.
    @Published var hideBackground: Bool {
        didSet { defaults.set(hideBackground, forKey: Key.hideBackground) }
    }

    @Published var displayMode: DisplayMode {
        didSet { defaults.set(displayMode.rawValue, forKey: Key.displayMode) }
    }

    /// Listening Room / After Hours stop spinning while macOS Low Power Mode is on.
    @Published var pauseInLowPower: Bool {
        didSet { defaults.set(pauseInLowPower, forKey: Key.pauseInLowPower) }
    }

    /// Mirrors ProcessInfo.isLowPowerModeEnabled.
    @Published private(set) var isLowPowerMode = Settings.lowPowerNow

    /// `VINYL_SIMULATE_LOW_POWER=1` forces Low Power Mode on (debug).
    private static var lowPowerNow: Bool {
        ProcessInfo.processInfo.environment["VINYL_SIMULATE_LOW_POWER"] != nil
            || ProcessInfo.processInfo.isLowPowerModeEnabled
    }
    private var powerObserver: NSObjectProtocol?

    // MARK: Launch at login (the system is the source of truth, not UserDefaults)

    @Published private(set) var loginItemStatus = SMAppService.mainApp.status

    var launchAtLogin: Bool { loginItemStatus == .enabled }
    var loginItemNeedsApproval: Bool { loginItemStatus == .requiresApproval }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Vinyl: launch at login \(on ? "register" : "unregister") failed: \(error)")
        }
        refreshLoginItem()
        if loginItemNeedsApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func refreshLoginItem() {
        let s = SMAppService.mainApp.status
        if s != loginItemStatus { loginItemStatus = s }
    }

    private init() {
        let raw = defaults.string(forKey: Key.scene) ?? SceneID.turntable.rawValue
        let saved = SceneID(rawValue: raw) ?? .turntable
        scene = saved.isAvailable ? saved : .turntable
        hideBackground = defaults.bool(forKey: Key.hideBackground)
        displayMode = DisplayMode(rawValue: defaults.string(forKey: Key.displayMode) ?? "") ?? .all
        pauseInLowPower = defaults.object(forKey: Key.pauseInLowPower) as? Bool ?? true
        powerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.isLowPowerMode = Settings.lowPowerNow
        }
    }
}
