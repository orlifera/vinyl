import Foundation

/// Which scenes get the live deck parts (detailed deck, tonearm, fader, painting).
enum SceneFeatures {
    /// Only the drawn room scenes with their background: the Turntable scene, photo plates and
    /// "Hide background" have no geometry for them.
    static func deckExtrasAvailable(scene: SceneID, hideBackground: Bool, isPhoto: Bool) -> Bool {
        scene.isPerspective && !hideBackground && !isPhoto
    }

    /// The drawing style to use: the detailed deck and paintings only where their live parts
    /// (tonearm, fader, painting) can be shown, so no armless turntable with Hide background.
    static func effectiveStyle(detailed: Bool, paintings: Bool, scene: SceneID, hideBackground: Bool,
                               isPhoto: Bool) -> (detailed: Bool, paintings: Bool) {
        let ok = deckExtrasAvailable(scene: scene, hideBackground: hideBackground, isPhoto: isPhoto)
        return (detailed && ok, paintings && ok)
    }

    /// The user supplied photo plates for this scene.
    static func hasPhotoPlates(_ id: SceneID) -> Bool {
        SceneAssets.url(id, "background.png") != nil
    }
}

/// How close the camera sits to the turntable.
enum TurntableSize: String, CaseIterable, Identifiable {
    case normal, large, closeUp
    var id: String { rawValue }
    var zoom: CGFloat {
        switch self {
        case .normal: return 1.0
        case .large: return 1.3
        case .closeUp: return 1.6
        }
    }
    var displayName: String {
        switch self {
        case .normal: return "Normal"
        case .large: return "Large"
        case .closeUp: return "Close-up"
        }
    }
}
