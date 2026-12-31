import Foundation
import Combine
import ServiceManagement
import VinylCore

/// App-wide user settings, persisted in UserDefaults.
final class Settings: ObservableObject {
    static let shared = Settings()

    private let stored = Preferences()

    @Published var scene: SceneID {
        didSet { stored.scene = scene }
    }

    /// Only the turntable and sleeve, over the user's own wallpaper.
    @Published var hideBackground: Bool {
        didSet { stored.hideBackground = hideBackground }
    }

    @Published var displayMode: DisplayMode {
        didSet { stored.displayMode = displayMode }
    }

    // MARK: Look and extras (from the TV app). Defaults keep the original look.

    @Published var theme: SceneTheme { didSet { stored.theme = theme } }
    @Published var detailedDeck: Bool { didSet { stored.detailedDeck = detailedDeck } }
    @Published var turntableSize: TurntableSize { didSet { stored.turntableSize = turntableSize } }
    /// Van Gogh / Monet / Klimt slideshow on the wall (room scenes).
    @Published var paintings: Bool { didSet { stored.paintings = paintings } }
    @Published var showSubtitle: Bool { didSet { stored.showSubtitle = showSubtitle } }
    @Published var showProgress: Bool { didSet { stored.showProgress = showProgress } }
    /// Time-synced lyrics from lrclib.net (sends the song's title and artist there).
    @Published var showLyrics: Bool { didSet { stored.showLyrics = showLyrics } }

    /// Listening Room / After Hours stop spinning while macOS Low Power Mode is on.
    @Published var pauseInLowPower: Bool {
        didSet { stored.pauseInLowPower = pauseInLowPower }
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
        scene = stored.scene
        hideBackground = stored.hideBackground
        displayMode = stored.displayMode
        pauseInLowPower = stored.pauseInLowPower
        theme = stored.theme
        detailedDeck = stored.detailedDeck
        turntableSize = stored.turntableSize
        paintings = stored.paintings
        showSubtitle = stored.showSubtitle
        showProgress = stored.showProgress
        showLyrics = stored.showLyrics
        powerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.isLowPowerMode = Settings.lowPowerNow
        }
    }
}
