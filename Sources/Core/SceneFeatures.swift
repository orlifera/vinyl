import Foundation
import CoreGraphics

/// Which scenes get the live deck parts (detailed deck, tonearm, fader, painting).
public enum SceneFeatures {
    /// Only the drawn room scenes with their background: the Turntable scene, photo plates and
    /// "Hide background" have no geometry for them.
    public static func deckExtrasAvailable(scene: SceneID, hideBackground: Bool, isPhoto: Bool) -> Bool {
        scene.isPerspective && !hideBackground && !isPhoto
    }

    /// The drawing style to use: the detailed deck and paintings only where their live parts
    /// (tonearm, fader, painting) can be shown, so no armless turntable with Hide background.
    public static func effectiveStyle(detailed: Bool, paintings: Bool, scene: SceneID, hideBackground: Bool,
                                      isPhoto: Bool) -> (detailed: Bool, paintings: Bool) {
        let ok = deckExtrasAvailable(scene: scene, hideBackground: hideBackground, isPhoto: isPhoto)
        return (detailed && ok, paintings && ok)
    }
}

/// How close the camera sits to the turntable.
public enum TurntableSize: String, CaseIterable, Identifiable {
    case normal, large, closeUp
    public var id: String { rawValue }
    public var zoom: CGFloat {
        switch self {
        case .normal: return 1.0
        case .large: return 1.3
        case .closeUp: return 1.6
        }
    }
    public var displayName: String {
        switch self {
        case .normal: return "Normal"
        case .large: return "Large"
        case .closeUp: return "Close-up"
        }
    }
}

/// Colour theme for the drawn scenes. Warm is the Mac default; the others are offered on the
/// TV (set by VINYL_THEME when exporting).
public enum SceneTheme: String, CaseIterable {
    case warm, green, wine, gray

    public static var current: SceneTheme = .warm

    /// Pick the value for the current theme.
    public static func pick<T>(_ warm: T, green: T, wine: T, gray: T) -> T {
        switch current {
        case .warm: return warm
        case .green: return green
        case .wine: return wine
        case .gray: return gray
        }
    }

    /// The light colour multiplied into album art, per scene (nil = keep the scene's own).
    public static func tint(_ id: SceneID) -> String? {
        switch (current, id) {
        case (.warm, _), (_, .turntable): return nil
        case (.green, .listeningRoom): return "#F1F9EB"
        case (.green, .afterHours): return "#E2F2CF"
        case (.wine, .listeningRoom): return "#FBEEEF"
        case (.wine, .afterHours): return "#FFD9D2"
        case (.gray, .listeningRoom): return "#F4F5F7"
        case (.gray, .afterHours): return "#F1EEE8"
        }
    }
}

/// Drawing style: `detailed` adds controls, strobe dots and a fuller tonearm to the room scenes'
/// turntable (the TV, where it's seen bigger). Set by VINYL_DETAILED when exporting.
public enum SceneStyle {
    public static var detailed = false
    /// Paintings hang on the wall (drawn live), so the baked wall picture is left out.
    public static var paintings = false

    /// Plates depend on the scene and on the drawing style.
    public static func cacheKey(_ id: SceneID) -> String {
        "\(id.rawValue)|\(SceneTheme.current.rawValue)|\(detailed)|\(paintings)"
    }
}
