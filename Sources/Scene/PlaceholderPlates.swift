import AppKit
import CoreGraphics
import CoreImage

/// A plate image plus where it sits on the plate (normalized, y down).
struct PlateImage {
    let image: CGImage
    let frame: CGRect
}

/// Everything a scene needs to render. Built procedurally until real photo plates exist.
struct ScenePlates {
    let background: CGImage
    let plinth: PlateImage?
    let foregrounds: [PlateImage]
    let lighting: PlateImage?
    let recordTexture: CGImage
    let placeholderLabel: CGImage
    let placeholderSleeve: CGImage
    /// Turntable cut-out used instead of `plinth` when the background is hidden.
    var cutout: PlateImage? = nil
    /// Compositing filter name for `lighting`, nil = normal alpha.
    var lightingFilter: String? = nil
    /// True when built from the user's photo plates.
    var isPhoto = false
    /// TV export: extra geometry for plates.json (arm pivot/length/angles, volume fader, wall art box).
    var tvInfo: [String: Any] = [:]
    /// TV export: the original wall picture, shown when there's no painting.
    var wallFallback: PlateImage? = nil
}

/// Colour theme for the drawn scenes. Warm is the Mac default; the others are offered on the
/// TV (set by VINYL_THEME when exporting).
enum SceneTheme: String, CaseIterable {
    case warm, green, wine, gray

    static var current: SceneTheme = .warm

    /// Pick the value for the current theme.
    static func pick<T>(_ warm: T, green: T, wine: T, gray: T) -> T {
        switch current {
        case .warm: return warm
        case .green: return green
        case .wine: return wine
        case .gray: return gray
        }
    }

    /// The light colour multiplied into album art, per scene (nil = keep the scene's own).
    static func tint(_ id: SceneID) -> String? {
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
enum SceneStyle {
    static var detailed = false
    /// Paintings hang on the wall (drawn live), so the baked wall picture is left out.
    static var paintings = false
}

enum PlaceholderPlates {
    /// Only the current scene's plates are kept (they're large).
    private static var cache: (key: String, plates: ScenePlates)?

    static func plates(for id: SceneID, config: SceneConfig) -> ScenePlates {
        let key = cacheKey(id)
        if let c = cache, c.key == key { return c.plates }
        cache = nil
        let p = photoPlates(id, config) ?? placeholder(id, config)
        cache = (key, p)
        return p
    }

    /// Plates depend on the scene and on the drawing style.
    static func cacheKey(_ id: SceneID) -> String {
        "\(id.rawValue)|\(SceneTheme.current.rawValue)|\(SceneStyle.detailed)|\(SceneStyle.paintings)"
    }

    /// Switches the drawing style; cached plates and blank sleeves are redrawn on next use.
    static func setStyle(theme: SceneTheme, detailed: Bool, paintings: Bool) {
        SceneTheme.current = theme
        SceneStyle.detailed = detailed
        SceneStyle.paintings = paintings
        cache = nil
        stackPlaceholders = []
    }

    /// Forget cached plates (files were added or replaced).
    static func invalidate() { cache = nil }

    private static func placeholder(_ id: SceneID, _ config: SceneConfig) -> ScenePlates {
        switch id {
        case .turntable: return turntable(config)
        case .listeningRoom: return desk(config, night: false)
        case .afterHours: return desk(config, night: true)
        }
    }

    /// Real plates from the scene folder, if there's a background.png.
    private static func photoPlates(_ id: SceneID, _ config: SceneConfig) -> ScenePlates? {
        guard let bg = SceneAssets.image(id, "background.png") else { return nil }
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let fg = SceneAssets.image(id, "foreground.png").map { PlateImage(image: $0, frame: full) }
        let light = SceneAssets.image(id, "lighting_overlay.png").map { PlateImage(image: $0, frame: full) }
        let cut = SceneAssets.image(id, "turntable_only.png").map { PlateImage(image: $0, frame: full) }
        let filter: String?
        switch config.lightingBlend ?? "multiply" {
        case "softLight": filter = "CISoftLightBlendMode"
        case "screen": filter = "CIScreenBlendMode"
        case "normal": filter = nil
        default: filter = "CIMultiplyBlendMode"
        }
        return ScenePlates(background: bg, plinth: nil, foregrounds: fg.map { [$0] } ?? [],
                           lighting: light, recordTexture: sharedRecordTexture,
                           placeholderLabel: sharedLabel, placeholderSleeve: sharedSleeve,
                           cutout: cut, lightingFilter: filter, isPhoto: true)
    }

    static let sharedRecordTexture: CGImage = recordTexture(labelRatio: 0.33)
    static let sharedLabel: CGImage = placeholderLabel()
    static let sharedSleeve: CGImage = placeholderSleeve()

    /// Darker blank sleeves for the After Hours stack while history is empty.
    private static var stackPlaceholders: [CGImage] = []
    static func stackPlaceholder(_ i: Int) -> CGImage {
        if stackPlaceholders.isEmpty {
            let tones: [(Float, Float, Float)] = SceneTheme.pick(
                [(0.62, 0.50, 0.36), (0.20, 0.24, 0.30), (0.74, 0.70, 0.62), (0.45, 0.20, 0.14)],
                green: [(0.44, 0.56, 0.42), (0.16, 0.26, 0.22), (0.70, 0.76, 0.66), (0.26, 0.40, 0.30)],
                wine: [(0.48, 0.14, 0.20), (0.74, 0.58, 0.60), (0.26, 0.08, 0.13), (0.86, 0.78, 0.76)],
                gray: [(0.46, 0.47, 0.50), (0.20, 0.21, 0.23), (0.76, 0.77, 0.78), (0.34, 0.36, 0.40)])
            stackPlaceholders = tones.map { t in
                Raster.pixels(width: 256, height: 256) { x, y in
                    let g = Noise.value(Float(x) * 0.5, Float(y) * 0.5) * 0.03
                    let edge = min(min(x, 255 - x), min(y, 255 - y)) < 2 ? Float(0.04) : 0
                    return (t.0 + g + edge, t.1 + g + edge, t.2 + g + edge, 1)
                }
            }
        }
        return stackPlaceholders[i % stackPlaceholders.count]
    }

    // MARK: - Turntable (top-down)

    static let plateW: CGFloat = 1920
    static let plateH: CGFloat = 1080

    private static func turntable(_ config: SceneConfig) -> ScenePlates {
        let rc = config.record
        let recordCenter = CGPoint(x: rc.center[0] * plateW, y: rc.center[1] * plateH)
        let recordR = rc.radiusX * plateW

        // Plinth geometry, plate points, y down.
        let plinthRect = CGRect(x: 634, y: 119, width: 902, height: 842)
        let shadowPad: CGFloat = 80
        let plinthFrame = plinthRect.insetBy(dx: -shadowPad, dy: -shadowPad)

        let background = woodTable()
        let plinth = PlateImage(
            image: drawPlinth(rect: plinthRect, frame: plinthFrame,
                              platterCenter: recordCenter, platterR: recordR),
            frame: normalized(plinthFrame))

        let armFrame = CGRect(x: 1080, y: 70, width: 500, height: 800)
        let foreground = PlateImage(image: drawTonearm(frame: armFrame), frame: normalized(armFrame))

        let lighting = PlateImage(image: blindsLighting(), frame: CGRect(x: 0, y: 0, width: 1, height: 1))

        return ScenePlates(background: background, plinth: plinth, foregrounds: [foreground],
                           lighting: lighting, recordTexture: sharedRecordTexture,
                           placeholderLabel: sharedLabel, placeholderSleeve: sharedSleeve)
    }

    static func normalized(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX / plateW, y: r.minY / plateH, width: r.width / plateW, height: r.height / plateH)
    }

    /// Honey-colored wood planks, per-pixel.
    private static func woodTable() -> CGImage {
        let w = 2560, h = 1440
        let s = Float(plateW) / Float(w)          // pixel -> plate points
        let plankH: Float = 230
        return Raster.pixels(width: w, height: h) { x, y in
            let px = Float(x) * s, py = Float(y) * s
            let plank = Int32(floor((py + 40) / plankH))
            let seed = Noise.hash(plank, 17)
            let local = (py + 40) - Float(plank) * plankH
            // Boards are staggered, so each plank has its own grain origin.
            let warp = 9 * sinf(px * 0.0019 + seed * 6.3) + 4 * sinf(px * 0.0061 + seed * 2.1)
                + 6 * Noise.value(px * 0.004, py * 0.02 + seed * 50)
            let v = local + warp
            let fine = powf(0.5 + 0.5 * sinf(v * 0.55 + seed * 10), 8)
            let broad = 0.5 + 0.5 * sinf(v * 0.07 + seed * 3)
            let streak = Noise.value(px * 0.012, py * 0.9 + seed * 9)
            let pore = Noise.value(px * 0.25, py * 2.5)
            var shade = 1 - (fine * 0.10 + broad * 0.07 + streak * 0.08 + pore * 0.035)
            shade *= 0.94 + 0.12 * seed
            if local < 1.6 { shade *= 0.55 } else if local < 3.2 { shade *= 0.82 }
            // Big soft falloff so the table isn't flat.
            let nx = px / Float(plateW) - 0.55, ny = py / Float(plateH) - 0.45
            shade *= 1 - 0.25 * (nx * nx + ny * ny)
            // Honey wood, or painted / stained planks per theme.
            let c: (Float, Float, Float) = SceneTheme.pick((0.80, 0.56, 0.31), green: (0.44, 0.58, 0.45),
                                                           wine: (0.56, 0.24, 0.29), gray: (0.57, 0.58, 0.60))
            return (c.0 * shade, c.1 * shade, c.2 * shade, 1)
        }
    }

    private static func drawPlinth(rect: CGRect, frame: CGRect, platterCenter: CGPoint, platterR: CGFloat) -> CGImage {
        let scale: CGFloat = 2
        let linen = Raster.pixels(width: Int(rect.width * scale), height: Int(rect.height * scale)) { x, y in
            let fx = Float(x), fy = Float(y)
            let warp = Noise.value(fx * 0.9, fy * 0.06), weft = Noise.value(fx * 0.06, fy * 0.9)
            let fine = Noise.value(fx * 0.5, fy * 0.5)
            let v = 0.93 + 0.05 * warp + 0.05 * weft - 0.03 * fine
            return (0.90 * v, 0.87 * v, 0.81 * v, 1)
        }
        return Raster.image(size: frame.size, scale: scale) { ctx in
            ctx.translateBy(x: -frame.minX, y: -frame.minY)
            let body = CGPath(roundedRect: rect, cornerWidth: 30, cornerHeight: 30, transform: nil)

            // Soft drop shadow (light from top-left).
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 22, height: 30), blur: 50,
                          color: NSColor(white: 0, alpha: 0.55).cgColor)
            ctx.addPath(body); ctx.setFillColor(NSColor(white: 0.85, alpha: 1).cgColor); ctx.fillPath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(body); ctx.clip()
            ctx.draw(linen, in: rect)
            // Edge bevel: lighter top-left, darker bottom-right.
            Raster.linearGradient(ctx, from: rect.origin, to: CGPoint(x: rect.maxX, y: rect.maxY),
                                  colors: [NSColor(white: 1, alpha: 0.10), NSColor(white: 0, alpha: 0.0),
                                           NSColor(white: 0, alpha: 0.10)])
            ctx.restoreGState()
            ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerWidth: 29, cornerHeight: 29, transform: nil))
            ctx.setStrokeColor(NSColor(white: 1, alpha: 0.35).cgColor); ctx.setLineWidth(2); ctx.strokePath()

            // Platter: brushed aluminum rim peeking out from under the record.
            func circle(_ r: CGFloat) -> CGRect {
                CGRect(x: platterCenter.x - r, y: platterCenter.y - r, width: 2 * r, height: 2 * r)
            }
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 6, height: 10), blur: 18, color: NSColor(white: 0, alpha: 0.45).cgColor)
            ctx.setFillColor(NSColor(white: 0.62, alpha: 1).cgColor); ctx.fillEllipse(in: circle(platterR + 14))
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addEllipse(in: circle(platterR + 14)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: circle(platterR + 14).minX, y: circle(platterR + 14).minY),
                                  to: CGPoint(x: circle(platterR + 14).maxX, y: circle(platterR + 14).maxY),
                                  colors: [NSColor(white: 0.93, alpha: 1), NSColor(white: 0.66, alpha: 1),
                                           NSColor(white: 0.85, alpha: 1), NSColor(white: 0.55, alpha: 1)])
            ctx.restoreGState()
            ctx.setFillColor(NSColor(white: 0.30, alpha: 1).cgColor); ctx.fillEllipse(in: circle(platterR + 5))

            // Engraved badge, bottom-left.
            let badge = CGRect(x: rect.minX + 64, y: rect.maxY - 70, width: 132, height: 34)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 1, height: 2), blur: 3, color: NSColor(white: 0, alpha: 0.4).cgColor)
            ctx.addPath(CGPath(roundedRect: badge, cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.setFillColor(NSColor(calibratedRed: 0.72, green: 0.58, blue: 0.34, alpha: 1).cgColor); ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: badge, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: badge.minX, y: badge.minY), to: CGPoint(x: badge.maxX, y: badge.maxY),
                                  colors: [NSColor(white: 1, alpha: 0.35), NSColor(white: 1, alpha: 0), NSColor(white: 0, alpha: 0.2)])
            ctx.restoreGState()
            Raster.engrave("VINYL", in: badge, size: 17, kern: 6)

            // Speed knob, bottom-right: wood collar + brass cap.
            let knob = CGPoint(x: rect.maxX - 78, y: rect.maxY - 80)
            func knobCircle(_ r: CGFloat) -> CGRect { CGRect(x: knob.x - r, y: knob.y - r, width: 2 * r, height: 2 * r) }
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 5, height: 8), blur: 10, color: NSColor(white: 0, alpha: 0.5).cgColor)
            ctx.setFillColor(NSColor(calibratedRed: 0.42, green: 0.26, blue: 0.14, alpha: 1).cgColor)
            ctx.fillEllipse(in: knobCircle(36))
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addEllipse(in: knobCircle(25)); ctx.clip()
            Raster.radialGradient(ctx, center: CGPoint(x: knob.x - 8, y: knob.y - 9), radius: 34,
                                  colors: [NSColor(calibratedRed: 0.98, green: 0.88, blue: 0.62, alpha: 1),
                                           NSColor(calibratedRed: 0.70, green: 0.53, blue: 0.27, alpha: 1)])
            ctx.restoreGState()
            ctx.setStrokeColor(NSColor(white: 0.15, alpha: 0.7).cgColor); ctx.setLineWidth(3)
            ctx.move(to: CGPoint(x: knob.x, y: knob.y - 6)); ctx.addLine(to: CGPoint(x: knob.x - 12, y: knob.y - 20)); ctx.strokePath()
            Raster.engrave("33", at: CGPoint(x: knob.x - 64, y: knob.y - 44), size: 12)
            Raster.engrave("45", at: CGPoint(x: knob.x + 36, y: knob.y - 44), size: 12)

            // Arm rest post.
            let rest = CGPoint(x: rect.maxX - 70, y: platterCenter.y + 40)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 4, height: 6), blur: 6, color: NSColor(white: 0, alpha: 0.5).cgColor)
            ctx.setFillColor(NSColor(white: 0.25, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: rest.x - 12, y: rest.y - 12, width: 24, height: 24))
            ctx.restoreGState()
        }
    }

    /// Silver S-shaped tonearm. Drawn in plate points (y down) offset by `frame`.
    private static func drawTonearm(frame: CGRect) -> CGImage {
        Raster.image(size: frame.size, scale: 2) { ctx in
            ctx.translateBy(x: -frame.minX, y: -frame.minY)
            let pivot = CGPoint(x: 1440, y: 250)
            let head = CGPoint(x: 1236, y: 728)

            let arm = CGMutablePath()
            arm.move(to: CGPoint(x: 1448, y: 200))
            arm.addLine(to: pivot)
            arm.addCurve(to: CGPoint(x: 1385, y: 600), control1: CGPoint(x: 1462, y: 400), control2: CGPoint(x: 1428, y: 520))
            arm.addCurve(to: head, control1: CGPoint(x: 1345, y: 675), control2: CGPoint(x: 1290, y: 706))

            func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }

            // Pivot base.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 10, height: 14), blur: 14, color: NSColor(white: 0, alpha: 0.45).cgColor)
            ctx.setFillColor(NSColor(white: 0.70, alpha: 1).cgColor); ctx.fillEllipse(in: circle(pivot, 50))
            ctx.restoreGState()
            ctx.saveGState(); ctx.addEllipse(in: circle(pivot, 50)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: pivot.x - 50, y: pivot.y - 50), to: CGPoint(x: pivot.x + 50, y: pivot.y + 50),
                                  colors: [NSColor(white: 0.97, alpha: 1), NSColor(white: 0.62, alpha: 1)])
            ctx.restoreGState()
            ctx.setFillColor(NSColor(white: 0.35, alpha: 1).cgColor); ctx.fillEllipse(in: circle(pivot, 30))
            ctx.saveGState(); ctx.addEllipse(in: circle(pivot, 26)); ctx.clip()
            Raster.radialGradient(ctx, center: CGPoint(x: pivot.x - 8, y: pivot.y - 8), radius: 34,
                                  colors: [NSColor(white: 1, alpha: 1), NSColor(white: 0.58, alpha: 1)])
            ctx.restoreGState()

            // Counterweight behind the pivot.
            let cw = CGRect(x: 1418, y: 112, width: 58, height: 76)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 10, height: 14), blur: 12, color: NSColor(white: 0, alpha: 0.45).cgColor)
            ctx.addPath(CGPath(roundedRect: cw, cornerWidth: 10, cornerHeight: 10, transform: nil))
            ctx.setFillColor(NSColor(white: 0.6, alpha: 1).cgColor); ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState(); ctx.addPath(CGPath(roundedRect: cw, cornerWidth: 10, cornerHeight: 10, transform: nil)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: cw.minX, y: cw.midY), to: CGPoint(x: cw.maxX, y: cw.midY),
                                  colors: [NSColor(white: 0.55, alpha: 1), NSColor(white: 0.98, alpha: 1),
                                           NSColor(white: 0.75, alpha: 1), NSColor(white: 0.45, alpha: 1)])
            ctx.restoreGState()
            for gy in stride(from: cw.minY + 14, to: cw.maxY - 8, by: 9) {
                ctx.setStrokeColor(NSColor(white: 0.3, alpha: 0.35).cgColor); ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: cw.minX + 2, y: gy)); ctx.addLine(to: CGPoint(x: cw.maxX - 2, y: gy)); ctx.strokePath()
            }

            // Arm tube: shadow, body, highlight.
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 16, height: 22), blur: 14, color: NSColor(white: 0, alpha: 0.42).cgColor)
            ctx.addPath(arm); ctx.setLineWidth(14); ctx.setStrokeColor(NSColor(white: 0.55, alpha: 1).cgColor); ctx.strokePath()
            ctx.restoreGState()
            ctx.addPath(arm); ctx.setLineWidth(10); ctx.setStrokeColor(NSColor(white: 0.80, alpha: 1).cgColor); ctx.strokePath()
            ctx.saveGState(); ctx.translateBy(x: -2, y: -2)
            ctx.addPath(arm); ctx.setLineWidth(3); ctx.setStrokeColor(NSColor(white: 1, alpha: 0.95).cgColor); ctx.strokePath()
            ctx.restoreGState()

            // Headshell, aligned to the arm's final tangent.
            let angle = atan2(head.y - 706, head.x - 1290)
            ctx.saveGState()
            ctx.translateBy(x: head.x, y: head.y); ctx.rotate(by: angle)
            ctx.setShadow(offset: CGSize(width: 12, height: 18), blur: 10, color: NSColor(white: 0, alpha: 0.45).cgColor)
            let shell = CGRect(x: -6, y: -20, width: 64, height: 40)
            ctx.addPath(CGPath(roundedRect: shell, cornerWidth: 6, cornerHeight: 6, transform: nil))
            ctx.setFillColor(NSColor(white: 0.14, alpha: 1).cgColor); ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            // Finger lift.
            ctx.setStrokeColor(NSColor(white: 0.85, alpha: 1).cgColor); ctx.setLineWidth(5)
            ctx.move(to: CGPoint(x: 20, y: -20)); ctx.addLine(to: CGPoint(x: 26, y: -46)); ctx.strokePath()
            ctx.setFillColor(NSColor(white: 0.3, alpha: 1).cgColor); ctx.fill(CGRect(x: 4, y: -12, width: 44, height: 4))
            ctx.restoreGState()
        }
    }

    /// Sun through blinds: diagonal light/shadow bands plus a soft vignette.
    /// Low-res on purpose; the upscale softens the edges.
    private static func blindsLighting() -> CGImage {
        let w = 960, h = 540
        let a: Float = 0.62  // band angle (radians)
        let ca = cosf(a), sa = sinf(a)
        return Raster.pixels(width: w, height: h) { x, y in
            let px = Float(x) * 2, py = Float(y) * 2   // plate points
            let d = px * ca - py * sa
            let t = (d / 190).truncatingRemainder(dividingBy: 1)
            let tt = t < 0 ? t + 1 : t
            func smooth(_ e0: Float, _ e1: Float, _ v: Float) -> Float {
                let k = max(0, min(1, (v - e0) / (e1 - e0))); return k * k * (3 - 2 * k)
            }
            let light = smooth(0.0, 0.16, tt) * (1 - smooth(0.50, 0.70, tt))
            // Window-shaped envelope: bands strongest through the middle.
            let ex = px / 1920 - 0.45, ey = py / 1080 - 0.45
            let env = max(0, 1 - 1.4 * (ex * ex + ey * ey))
            let vignette = min(1, 0.9 * (ex * ex * 1.2 + ey * ey * 1.6))
            // Shadow (black) where not lit; warm glow where lit.
            let shadowA = (1 - light) * 0.20 * env + vignette * 0.30
            let glowA = light * 0.12 * env
            let aOut = min(1, shadowA + glowA)
            guard aOut > 0.0005 else { return (0, 0, 0, 0) }
            // Premultiplied: glow color warm white; shadow black.
            return (1.0 * glowA, 0.92 * glowA, 0.78 * glowA, aOut)
        }
    }

    /// Flat black vinyl with concentric grooves. Rotated as a whole; never redrawn.
    static func recordTexture(labelRatio: Double) -> CGImage {
        let n = 1800
        let c = Float(n) / 2
        let label = Float(labelRatio)
        let gaps: [Float] = [0.52, 0.63, 0.74, 0.85]
        return Raster.pixels(width: n, height: n) { x, y in
            let dx = Float(x) + 0.5 - c, dy = Float(y) + 0.5 - c
            let r = sqrtf(dx * dx + dy * dy) / c
            if r > 1 { return (0, 0, 0, 0) }
            let edgeA = min(1, (1 - r) * c / 1.2)
            var v: Float = 0.055
            if r > 0.985 {
                v = 0.09                                   // rolled edge
            } else if r > 0.955 {
                v = 0.065                                  // lead-in, smooth
            } else if r > label + 0.035 {
                let ring = Int32(r * 700)
                v = 0.048 + 0.022 * Noise.hash(ring, 3) + 0.006 * sinf(r * 2600)
                for g in gaps where abs(r - g) < 0.0045 { v = 0.035 }
            } else {
                v = 0.04                                   // lead-out area, smooth
            }
            // Tiny dust specks break the rotational symmetry a little.
            if Noise.hash(Int32(x), Int32(y) &* 7) > 0.99985 { v += 0.25 }
            v *= edgeA
            return (v, v, v, edgeA)
        }
    }

    /// Stand-in record label until album art arrives.
    static func placeholderLabel() -> CGImage {
        let size = CGSize(width: 500, height: 500)
        return Raster.image(size: size, scale: 2) { ctx in
            let r = CGRect(origin: .zero, size: size)
            ctx.addEllipse(in: r); ctx.clip()
            ctx.setFillColor(NSColor(calibratedRed: 0.62, green: 0.16, blue: 0.12, alpha: 1).cgColor); ctx.fill(r)
            Raster.radialGradient(ctx, center: CGPoint(x: 200, y: 180), radius: 330,
                                  colors: [NSColor(white: 1, alpha: 0.10), NSColor(white: 0, alpha: 0.18)])
            ctx.setStrokeColor(NSColor(calibratedRed: 0.95, green: 0.86, blue: 0.68, alpha: 0.85).cgColor)
            ctx.setLineWidth(3); ctx.strokeEllipse(in: r.insetBy(dx: 22, dy: 22))
            ctx.setLineWidth(1.5); ctx.strokeEllipse(in: r.insetBy(dx: 34, dy: 34))
            let cream = NSColor(calibratedRed: 0.97, green: 0.90, blue: 0.74, alpha: 1)
            Raster.text("VINYL", center: CGPoint(x: 250, y: 140), size: 54, weight: .bold, color: cream, kern: 10)
            Raster.text("33⅓ RPM", center: CGPoint(x: 250, y: 360), size: 26, weight: .medium, color: cream, kern: 4)
            Raster.text("SIDE A", center: CGPoint(x: 110, y: 252), size: 18, weight: .semibold, color: cream, kern: 3)
        }
    }

    /// Plain dark sleeve shown when nothing is playing.
    static func placeholderSleeve() -> CGImage {
        let n = 1024
        return Raster.pixels(width: n, height: n) { x, y in
            let fx = Float(x) / Float(n), fy = Float(y) / Float(n)
            let grain = Noise.value(Float(x) * 0.6, Float(y) * 0.6) * 0.025
            let edge = min(min(fx, 1 - fx), min(fy, 1 - fy))
            let wear: Float = edge < 0.006 ? 0.05 : 0
            let light = 0.03 * (1 - fx) * (1 - fy)
            let v = 0.11 + grain + wear + light
            return (v, v * 0.97, v * 0.95, 1)
        }
    }
}

// MARK: - Raster helpers

enum Raster {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Per-pixel image. `body` returns premultiplied RGBA in 0...1. Rows are top-down.
    static func pixels(width: Int, height: Int,
                       _ body: (Int, Int) -> (Float, Float, Float, Float)) -> CGImage {
        let bytesPerRow = width * 4
        var data = [UInt8](repeating: 0, count: bytesPerRow * height)
        data.withUnsafeMutableBufferPointer { buf in
            for y in 0..<height {
                var i = y * bytesPerRow
                for x in 0..<width {
                    let (r, g, b, a) = body(x, y)
                    buf[i] = UInt8(max(0, min(255, r * 255)))
                    buf[i + 1] = UInt8(max(0, min(255, g * 255)))
                    buf[i + 2] = UInt8(max(0, min(255, b * 255)))
                    buf[i + 3] = UInt8(max(0, min(255, a * 255)))
                    i += 4
                }
            }
        }
        let provider = CGDataProvider(data: Data(data) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: sRGB,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    /// Vector drawing in a top-left-origin (y down) context measured in points.
    static func image(size: CGSize, scale: CGFloat, _ body: (CGContext) -> Void) -> CGImage {
        let w = Int(ceil(size.width * scale)), h = Int(ceil(size.height * scale))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        body(ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    /// Draw a CGImage right side up inside a y-down `Raster.image` context.
    static func drawUpright(_ ctx: CGContext, _ image: CGImage, in rect: CGRect) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Gaussian blur that keeps the image size (edges clamped).
    static func blur(_ image: CGImage, radius: Double) -> CGImage {
        let input = CIImage(cgImage: image)
        let out = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: input.extent)
        return ciContext.createCGImage(out, from: input.extent, format: .RGBA8, colorSpace: sRGB) ?? image
    }

    static func linearGradient(_ ctx: CGContext, from: CGPoint, to: CGPoint, colors: [NSColor]) {
        let g = CGGradient(colorsSpace: sRGB, colors: colors.map(\.cgColor) as CFArray, locations: nil)!
        ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    static func radialGradient(_ ctx: CGContext, center: CGPoint, radius: CGFloat, colors: [NSColor]) {
        let g = CGGradient(colorsSpace: sRGB, colors: colors.map(\.cgColor) as CFArray, locations: nil)!
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius,
                               options: [.drawsAfterEndLocation])
    }

    static func text(_ s: String, center: CGPoint, size: CGFloat, weight: NSFont.Weight, color: NSColor, kern: CGFloat = 0) {
        let attr = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: kern])
        let b = attr.size()
        attr.draw(at: CGPoint(x: center.x - b.width / 2 + kern / 2, y: center.y - b.height / 2))
    }

    /// Stamped text: dark letters with a light lower edge.
    static func engrave(_ s: String, in rect: CGRect, size: CGFloat, kern: CGFloat = 0) {
        engrave(s, at: CGPoint(x: rect.midX, y: rect.midY), size: size, kern: kern, centered: true)
    }

    static func engrave(_ s: String, at p: CGPoint, size: CGFloat, kern: CGFloat = 0, centered: Bool = false) {
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        let light = NSAttributedString(string: s, attributes: [.font: font, .kern: kern,
                                                               .foregroundColor: NSColor(white: 1, alpha: 0.45)])
        let dark = NSAttributedString(string: s, attributes: [.font: font, .kern: kern,
                                                              .foregroundColor: NSColor(white: 0.1, alpha: 0.6)])
        let b = dark.size()
        let o = centered ? CGPoint(x: p.x - b.width / 2 + kern / 2, y: p.y - b.height / 2) : p
        light.draw(at: CGPoint(x: o.x, y: o.y + 1))
        dark.draw(at: o)
    }
}

enum Noise {
    @inline(__always) static func hash(_ x: Int32, _ y: Int32) -> Float {
        var h = UInt32(bitPattern: x &* 374_761_393 &+ y &* 668_265_263)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h & 0xFFFFFF) / Float(0xFFFFFF)
    }

    /// Smooth value noise in 0...1.
    @inline(__always) static func value(_ x: Float, _ y: Float) -> Float {
        let xf = floorf(x), yf = floorf(y)
        let xi = Int32(xf), yi = Int32(yf)
        let tx = x - xf, ty = y - yf
        let u = tx * tx * (3 - 2 * tx), v = ty * ty * (3 - 2 * ty)
        let a = hash(xi, yi), b = hash(xi + 1, yi), c = hash(xi, yi + 1), d = hash(xi + 1, yi + 1)
        return (a + (b - a) * u) + ((c + (d - c) * u) - (a + (b - a) * u)) * v
    }
}

extension PlaceholderPlates {
    /// Debug: write all scenes' plates to `dir` as PNGs.
    static func dump(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func write(_ img: CGImage, _ name: String) {
            let rep = NSBitmapImageRep(cgImage: img)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        for id in SceneID.allCases {
            let p = plates(for: id, config: SceneConfig.load(id))
            write(p.background, "\(id.rawValue)-background")
            if let l = p.lighting { write(l.image, "\(id.rawValue)-lighting") }
            if let pl = p.plinth { write(pl.image, "\(id.rawValue)-plinth") }
            for (i, f) in p.foregrounds.enumerated() { write(f.image, "\(id.rawValue)-foreground\(i)") }
        }
    }
}

extension PlaceholderPlates {
    /// Writes every scene's static art for the Fire TV app (firetv/): per scene a folder with
    /// background.jpg, plinth.png, foreground<i>.png, lighting.png and plates.json (frames are
    /// normalized, y down), plus shared record/label/sleeve/stack images. Images are resampled
    /// to `pixelsPerPoint` × their plate size (1 = a 1920-wide plate, the TV's UI resolution).
    static func exportForTV(to dir: URL, pixelsPerPoint: CGFloat = 1) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        func resized(_ img: CGImage, width: CGFloat, height: CGFloat) -> CGImage {
            let w = max(1, Int((width * pixelsPerPoint).rounded())), h = max(1, Int((height * pixelsPerPoint).rounded()))
            if img.width <= w && img.height <= h { return img }
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: Raster.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()!
        }
        func write(_ img: CGImage, _ url: URL, jpeg: Bool = false) {
            let rep = NSBitmapImageRep(cgImage: img)
            let data = jpeg ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
                            : rep.representation(using: .png, properties: [:])
            try? data?.write(to: url)
        }
        func frameJSON(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map { Double($0) } }

        for id in SceneID.allCases {
            let config = SceneConfig.load(id)
            let p = plates(for: id, config: config)
            let space = PlateSpace(aspect: config.aspect ?? 16.0 / 9.0)
            let sd = dir.appendingPathComponent(id.rawValue)
            try? fm.createDirectory(at: sd, withIntermediateDirectories: true)
            func place(_ img: CGImage, _ frame: CGRect, _ name: String) -> [String: Any] {
                write(resized(img, width: frame.width * space.size.width, height: frame.height * space.size.height),
                      sd.appendingPathComponent(name))
                return ["file": name, "frame": frameJSON(frame)]
            }
            var json: [String: Any] = [:]
            write(resized(p.background, width: space.size.width, height: space.size.height),
                  sd.appendingPathComponent("background.jpg"), jpeg: true)
            json["background"] = ["file": "background.jpg", "frame": [0.0, 0.0, 1.0, 1.0]]
            if let pl = p.plinth { json["plinth"] = place(pl.image, pl.frame, "plinth.png") }
            json["foregrounds"] = p.foregrounds.enumerated().map { place($1.image, $1.frame, "foreground\($0).png") }
            for (k, v) in p.tvInfo { json[k] = v }
            if let w = p.wallFallback { json["wallFallback"] = place(w.image, w.frame, "wall.png") }
            if let l = p.lighting {
                var entry = place(l.image, l.frame, "lighting.png")
                switch p.lightingFilter {
                case "CIMultiplyBlendMode": entry["blend"] = "multiply"
                case "CISoftLightBlendMode": entry["blend"] = "softLight"
                case "CIScreenBlendMode": entry["blend"] = "screen"
                default: entry["blend"] = "normal"
                }
                json["lighting"] = entry
            }
            if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: sd.appendingPathComponent("plates.json"))
            }
            var tvConfig = config
            if let t = tvConfig.tint, let g = SceneTheme.tint(id) {
                tvConfig.tint = TintConfig(color: g, amount: t.amount)
            }
            if let data = try? JSONEncoder().encode(tvConfig) {
                try? data.write(to: sd.appendingPathComponent("scene.json"))
            }
        }
        write(sharedRecordTexture, dir.appendingPathComponent("record.png"))
        write(sharedLabel, dir.appendingPathComponent("label.png"))
        write(sharedSleeve, dir.appendingPathComponent("sleeve.png"))
        for i in 0..<4 { write(stackPlaceholder(i), dir.appendingPathComponent("stack\(i).png")) }
    }
}
