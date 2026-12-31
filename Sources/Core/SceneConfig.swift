import Foundation
import CoreGraphics

public enum SceneID: String, CaseIterable, Identifiable, Codable {
    case listeningRoom = "listening-room"
    case afterHours = "after-hours"
    case turntable = "turntable"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .listeningRoom: return "Listening Room"
        case .afterHours: return "After Hours"
        case .turntable: return "Turntable"
        }
    }

    public var isAvailable: Bool { true }

    /// Perspective (3/4 front) scenes vs. the overhead Turntable.
    public var isPerspective: Bool { self != .turntable }
}

/// A quad given as four normalized plate points, top-left origin (y down),
/// in order TL, TR, BR, BL.
public struct QuadConfig: Codable, Equatable {
    public var corners: [[Double]]
    public var shadow: Bool?
    public var gloss: Double?
    /// Strength of the left-to-right light falloff across the sleeve (0 = none).
    public var falloff: Double?

    public init(corners: [[Double]], shadow: Bool? = nil, gloss: Double? = nil, falloff: Double? = nil) {
        self.corners = corners
        self.shadow = shadow
        self.gloss = gloss
        self.falloff = falloff
    }
}

public struct RecordConfig: Codable, Equatable {
    /// Normalized plate point (y down).
    public var center: [Double]
    /// Normalized by plate width.
    public var radiusX: Double
    /// Normalized by plate height.
    public var radiusY: Double
    public var tiltDeg: Double?
    public var labelRatio: Double?

    public init(center: [Double], radiusX: Double, radiusY: Double, tiltDeg: Double? = nil, labelRatio: Double? = nil) {
        self.center = center
        self.radiusX = radiusX
        self.radiusY = radiusY
        self.tiltDeg = tiltDeg
        self.labelRatio = labelRatio
    }
}

public struct TintConfig: Codable, Equatable {
    public var color: String
    public var amount: Double

    public init(color: String, amount: Double) {
        self.color = color
        self.amount = amount
    }
}

/// Geometry for the live layers, loaded from Assets/Scenes/<id>/scene.json.
public struct SceneConfig: Codable, Equatable {
    public var sleeve: QuadConfig?
    public var record: RecordConfig
    public var stack: [QuadConfig]?
    public var pausesInLowPower: Bool?
    public var tint: TintConfig?
    /// Normalized point kept on screen when aspect-filling (y down).
    public var focalPoint: [Double]?
    /// Plate width / height. Defaults to 16:9.
    public var aspect: Double?
    /// Screen-space darkening toward the corners (0–1). Default 0.2.
    public var vignette: Double?
    /// Film grain strength (0–1). Default 0.5.
    public var grain: Double?
    /// How lighting_overlay.png is applied: "multiply" (default for photo plates),
    /// "softLight", "screen" or "normal".
    public var lightingBlend: String?

    public init(sleeve: QuadConfig?, record: RecordConfig, stack: [QuadConfig]?, pausesInLowPower: Bool?, tint: TintConfig?,
                focalPoint: [Double]?, aspect: Double?, vignette: Double?, grain: Double?, lightingBlend: String?) {
        self.sleeve = sleeve
        self.record = record
        self.stack = stack
        self.pausesInLowPower = pausesInLowPower
        self.tint = tint
        self.focalPoint = focalPoint
        self.aspect = aspect
        self.vignette = vignette
        self.grain = grain
        self.lightingBlend = lightingBlend
    }

    public static func builtin(_ id: SceneID) -> SceneConfig {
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

    /// 4 decimals is ~0.2 px on a 5K plate; keeps scene.json readable.
    public func rounded() -> SceneConfig {
        func r(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }
        func rq(_ q: QuadConfig) -> QuadConfig {
            var q = q; q.corners = q.corners.map { $0.map(r) }; return q
        }
        var c = self
        c.sleeve = sleeve.map(rq)
        c.stack = stack?.map(rq)
        c.record.center = record.center.map(r)
        c.record.radiusX = r(record.radiusX)
        c.record.radiusY = r(record.radiusY)
        c.focalPoint = focalPoint?.map(r)
        return c
    }
}

/// Plate coordinate space. Layers live in a container whose bounds are `size`
/// (Core Animation, y up). Configs are normalized with y down; convert here.
public struct PlateSpace {
    public let size: CGSize

    public init(aspect: Double) {
        size = CGSize(width: 1920, height: (1920 / aspect).rounded())
    }

    /// Normalized (y-down) -> CA plate point (y-up).
    public func point(_ p: [Double]) -> CGPoint {
        CGPoint(x: p[0] * size.width, y: (1 - p[1]) * size.height)
    }

    /// Normalized (y-down) rect -> CA plate rect (y-up).
    public func rect(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height,
               width: r.width * size.width, height: r.height * size.height)
    }
}
