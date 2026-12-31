import Foundation

/// Which screens get a scene window.
public enum DisplayMode: String, CaseIterable, Identifiable {
    case all
    case main
    public var id: String { rawValue }
    public var displayName: String { self == .all ? "All displays" : "Main display only" }
}

/// The user's choices as they are kept in UserDefaults. Anything missing or unreadable gives the default,
/// which keeps the original look.
public struct Preferences {
    private let defaults: UserDefaults
    private enum Key {
        static let scene = "scene"
        static let pauseInLowPower = "pauseInLowPower"
        static let hideBackground = "hideBackground"
        static let displayMode = "displayMode"
        static let theme = "theme"
        static let detailedDeck = "detailedDeck"
        static let turntableSize = "turntableSize"
        static let paintings = "paintings"
        static let showSubtitle = "showSubtitle"
        static let showProgress = "showProgress"
        static let showLyrics = "showLyrics"
    }

    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var scene: SceneID {
        get {
            let saved = SceneID(rawValue: defaults.string(forKey: Key.scene) ?? SceneID.turntable.rawValue) ?? .turntable
            return saved.isAvailable ? saved : .turntable
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.scene) }
    }

    /// Only the turntable and sleeve, over the user's own wallpaper.
    public var hideBackground: Bool {
        get { defaults.bool(forKey: Key.hideBackground) }
        nonmutating set { defaults.set(newValue, forKey: Key.hideBackground) }
    }

    public var displayMode: DisplayMode {
        get { DisplayMode(rawValue: defaults.string(forKey: Key.displayMode) ?? "") ?? .all }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.displayMode) }
    }

    /// Listening Room / After Hours stop spinning while macOS Low Power Mode is on. On unless turned off.
    public var pauseInLowPower: Bool {
        get { defaults.object(forKey: Key.pauseInLowPower) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Key.pauseInLowPower) }
    }

    public var theme: SceneTheme {
        get { SceneTheme(rawValue: defaults.string(forKey: Key.theme) ?? "") ?? .warm }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.theme) }
    }

    public var detailedDeck: Bool {
        get { defaults.bool(forKey: Key.detailedDeck) }
        nonmutating set { defaults.set(newValue, forKey: Key.detailedDeck) }
    }

    public var turntableSize: TurntableSize {
        get { TurntableSize(rawValue: defaults.string(forKey: Key.turntableSize) ?? "") ?? .normal }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.turntableSize) }
    }

    /// Van Gogh / Monet / Klimt slideshow on the wall (room scenes).
    public var paintings: Bool {
        get { defaults.bool(forKey: Key.paintings) }
        nonmutating set { defaults.set(newValue, forKey: Key.paintings) }
    }

    public var showSubtitle: Bool {
        get { defaults.bool(forKey: Key.showSubtitle) }
        nonmutating set { defaults.set(newValue, forKey: Key.showSubtitle) }
    }

    public var showProgress: Bool {
        get { defaults.bool(forKey: Key.showProgress) }
        nonmutating set { defaults.set(newValue, forKey: Key.showProgress) }
    }

    /// Time-synced lyrics from lrclib.net (sends the song's title and artist there).
    public var showLyrics: Bool {
        get { defaults.bool(forKey: Key.showLyrics) }
        nonmutating set { defaults.set(newValue, forKey: Key.showLyrics) }
    }
}
