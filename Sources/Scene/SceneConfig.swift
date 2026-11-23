import Foundation
import CoreGraphics

enum SceneID: String, CaseIterable, Identifiable, Codable {
    case listeningRoom = "listening-room"
    case afterHours = "after-hours"
    case turntable = "turntable"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .listeningRoom: return "Listening Room"
        case .afterHours: return "After Hours"
        case .turntable: return "Turntable"
        }
    }

    var isAvailable: Bool { true }

    /// Perspective (3/4 front) scenes vs. the overhead Turntable.
    var isPerspective: Bool { self != .turntable }
}

/// A quad given as four normalized plate points, top-left origin (y down),
/// in order TL, TR, BR, BL.
struct QuadConfig: Codable {
    var corners: [[Double]]
    var shadow: Bool?
    var gloss: Double?
    /// Strength of the left-to-right light falloff across the sleeve (0 = none).
    var falloff: Double?
}

struct RecordConfig: Codable {
    /// Normalized plate point (y down).
    var center: [Double]
    /// Normalized by plate width.
    var radiusX: Double
    /// Normalized by plate height.
    var radiusY: Double
    var tiltDeg: Double?
    var labelRatio: Double?
}

struct TintConfig: Codable {
    var color: String
    var amount: Double
}

/// Geometry for the live layers, loaded from Assets/Scenes/<id>/scene.json.
struct SceneConfig: Codable {
    var sleeve: QuadConfig?
    var record: RecordConfig
    var stack: [QuadConfig]?
    var pausesInLowPower: Bool?
    var tint: TintConfig?
    /// Normalized point kept on screen when aspect-filling (y down).
    var focalPoint: [Double]?
    /// Plate width / height. Defaults to 16:9.
    var aspect: Double?
    /// Screen-space darkening toward the corners (0–1). Default 0.2.
    var vignette: Double?
    /// Film grain strength (0–1). Default 0.5.
    var grain: Double?
    /// How lighting_overlay.png is applied: "multiply" (default for photo plates),
    /// "softLight", "screen" or "normal".
    var lightingBlend: String?

    static func load(_ id: SceneID) -> SceneConfig {
        if let url = SceneAssets.url(id, "scene.json"), let data = try? Data(contentsOf: url) {
            do { return try JSONDecoder().decode(SceneConfig.self, from: data) }
            catch { NSLog("Vinyl: bad scene.json at \(url.path): \(error)") }
        }
        return builtin(id)
    }

    static func builtin(_ id: SceneID) -> SceneConfig {
        // Last resort if the bundled scene.json is missing: Turntable geometry.
        SceneConfig(
            sleeve: QuadConfig(corners: [[0.0778, 0.2781], [0.4060, 0.1753],
                                         [0.4639, 0.7589], [0.1356, 0.8618]],
                               shadow: true, gloss: 0),
            record: RecordConfig(center: [0.5349, 0.5], radiusX: 0.1771, radiusY: 0.3148,
                                 tiltDeg: 0, labelRatio: 0.33),
            stack: nil, pausesInLowPower: false, tint: nil,
            focalPoint: [0.55, 0.5], aspect: 16.0 / 9.0,
            vignette: nil, grain: nil, lightingBlend: nil)
    }
}

/// Plate coordinate space. Layers live in a container whose bounds are `size`
/// (Core Animation, y up). Configs are normalized with y down; convert here.
struct PlateSpace {
    let size: CGSize

    init(aspect: Double) {
        size = CGSize(width: 1920, height: (1920 / aspect).rounded())
    }

    /// Normalized (y-down) -> CA plate point (y-up).
    func point(_ p: [Double]) -> CGPoint {
        CGPoint(x: p[0] * size.width, y: (1 - p[1]) * size.height)
    }

    /// Normalized (y-down) rect -> CA plate rect (y-up).
    func rect(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height,
               width: r.width * size.width, height: r.height * size.height)
    }
}
