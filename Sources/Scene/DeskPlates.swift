import AppKit
import CoreGraphics
import CoreImage

/// Drawn plates for the 3/4 front scenes (Listening Room, After Hours).
/// Plate points are 1920×1080, y down. Wood and plaster come from CC0 photo textures
/// (Assets/Textures, Poly Haven); everything else is drawn. Geometry matches
/// Assets/Scenes/{listening-room,after-hours}/scene.json.
extension PlaceholderPlates {
    /// Where the wall meets the desk.
    private static let deskLine: CGFloat = 560

    // Turntable.
    private static let ttBack = (l: CGPoint(x: 722, y: 566), r: CGPoint(x: 1222, y: 566))
    private static let ttFront = (l: CGPoint(x: 696, y: 741), r: CGPoint(x: 1250, y: 741))
    private static let ttLip: CGFloat = 8          // cream front edge thickness
    private static let ttBaseBottom: CGFloat = 803  // walnut base front face bottom
    private static let platterC = CGPoint(x: 901, y: 625)
    private static let platterRX: CGFloat = 183, platterRY: CGFloat = 76, platterH: CGFloat = 24

    // Record stand (left). The sleeve's bottom edge sits in the groove.
    private static let standBack = (l: CGPoint(x: 240, y: 732), r: CGPoint(x: 652, y: 712))
    private static let standGroove = (l: CGPoint(x: 239, y: 744), r: CGPoint(x: 655, y: 724))
    private static let standFront = (l: CGPoint(x: 237, y: 756), r: CGPoint(x: 659, y: 736))
    private static let standDepth: CGFloat = 46     // front face height

    // Lamp (right).
    private static let lampX: CGFloat = 1640
    private static let bulb = CGPoint(x: 1640, y: 428)

    static func desk(_ config: SceneConfig, night: Bool) -> ScenePlates {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let background = deskBackground(config: config, night: night)

        let plinthFrame = CGRect(x: 640, y: 520, width: 680, height: 330)
        let plinth = PlateImage(image: turntable(frame: plinthFrame, night: night), frame: normalized(plinthFrame))

        let armFrame = CGRect(x: 940, y: 470, width: 340, height: 220)
        let arm = PlateImage(image: tonearm(frame: armFrame), frame: normalized(armFrame))
        let lipFrame = CGRect(x: 200, y: 700, width: 500, height: 140)
        let lip = PlateImage(image: standLip(frame: lipFrame, night: night), frame: normalized(lipFrame))

        let lighting = PlateImage(image: lightingOverlay(night: night), frame: full)
        var plates = ScenePlates(background: background, plinth: plinth, foregrounds: [arm, lip],
                                 lighting: lighting, recordTexture: sharedRecordTexture,
                                 placeholderLabel: sharedLabel, placeholderSleeve: sharedSleeve,
                                 lightingFilter: "CIMultiplyBlendMode")
        if SceneStyle.detailed {
            // The original wall picture as its own layer: the TV shows it when there's no painting.
            let wallFrame = CGRect(x: 918 - 80, y: 0, width: 463 + 160, height: 277 - 40 + 80)
            plates.wallFallback = PlateImage(image: Raster.image(size: wallFrame.size, scale: 2) { ctx in
                ctx.translateBy(x: -wallFrame.minX, y: -wallFrame.minY)
                let frame = CGRect(x: 918, y: -40, width: 463, height: 277)
                if night { backlitFloral(ctx, frame: frame) } else { mapPrint(ctx, frame: frame) }
            }, frame: normalized(wallFrame))
            // The TV draws the moving arm itself (in 3D, at any angle); export its geometry.
            let g = armGeometry
            func n(_ p: CGPoint) -> [Double] { [Double(p.x / plateW), Double(p.y / plateH)] }
            plates.tvInfo = [
                "arm": ["ground": n(armGround), "pivotHeight": Double(armPivotHeight), "recordHeight": Double(armRecordHeight),
                        "squash": Double(g.squash), "length": Double(g.length), "angle0": Double(g.angle0),
                        "rest": Double(armRestAngle)],
                "volume": ["from": n(volumeFrom), "to": n(volumeTo)],
                "wallArt": ["box": [Double(wallArtBox.minX / plateW), Double(wallArtBox.minY / plateH),
                                    Double(wallArtBox.width / plateW), Double(wallArtBox.height / plateH)]],
            ]
        }
        return plates
    }

    // MARK: - TV geometry (detailed style)

    private static let armPivot = CGPoint(x: 1170, y: 552)
    private static let armHead = CGPoint(x: 978, y: 652)        // headshell as drawn (on the record)
    // The arm in 3D: the deck point under the pivot, the pivot's height, and the record's surface
    // height (the stylus rests on it). Heights are in plate points, straight up on screen.
    private static let armGround = CGPoint(x: 1170, y: 604)
    private static let armPivotHeight: CGFloat = 52, armRecordHeight: CGFloat = 24
    private static let armRestAngle: CGFloat = 85 * .pi / 180   // in the deck's plane, 0 = pointing right
    private static let volumeFrom = CGPoint(x: 1058, y: 729), volumeTo = CGPoint(x: 1160, y: 729)
    /// Where the TV hangs the painting (it sizes the frame to each painting inside this box).
    private static let wallArtBox = CGRect(x: 640, y: 80, width: 640, height: 420)

    /// The arm in the deck's plane (the view squashes depth by platterRY/platterRX): its length
    /// from pivot to stylus, and its angle as drawn on the record.
    private static var armGeometry: (squash: CGFloat, length: CGFloat, angle0: CGFloat) {
        let s = platterRY / platterRX
        let dx = armHead.x - armGround.x, dy = (armHead.y + armRecordHeight - armGround.y) / s
        return (s, hypot(dx, dy), atan2(dy, dx))
    }

    /// Deck point (screen) a fraction `f` along the arm at deck-plane angle `a`, and the arm's height there.
    private static func alongArm(_ f: CGFloat, angle a: CGFloat) -> (ground: CGPoint, height: CGFloat) {
        let g = armGeometry
        let p = CGPoint(x: armGround.x + f * g.length * cos(a), y: armGround.y + f * g.length * sin(a) * g.squash)
        return (p, armPivotHeight * (1 - f) + (armRecordHeight + 3) * f)
    }

    // MARK: - Palette

    private struct Palette {
        let wallMid: NSColor, wallDark: NSColor, wallLit: NSColor
        let woodTint: (CGFloat, CGFloat, CGFloat)
        let cream: NSColor, creamShade: NSColor
    }

    private static func palette(_ night: Bool) -> Palette {
        switch SceneTheme.current {
        case .warm: break
        case .green:
            return night
                ? Palette(wallMid: rgb(0.40, 0.58, 0.46), wallDark: rgb(0.09, 0.19, 0.14), wallLit: rgb(0.76, 0.90, 0.72),
                          woodTint: (0.020, 0.045, 0.026),
                          cream: rgb(0.88, 0.90, 0.83), creamShade: rgb(0.62, 0.68, 0.59))
                : Palette(wallMid: rgb(0.75, 0.82, 0.73), wallDark: rgb(0.48, 0.56, 0.48), wallLit: rgb(0.94, 0.98, 0.89),
                          woodTint: (0.045, 0.085, 0.050),
                          cream: rgb(0.93, 0.94, 0.89), creamShade: rgb(0.70, 0.74, 0.67))
        case .wine:
            return night
                ? Palette(wallMid: rgb(0.56, 0.24, 0.30), wallDark: rgb(0.17, 0.05, 0.08), wallLit: rgb(0.92, 0.64, 0.64),
                          woodTint: (0.032, 0.006, 0.011),
                          cream: rgb(0.91, 0.84, 0.82), creamShade: rgb(0.64, 0.52, 0.52))
                : Palette(wallMid: rgb(0.78, 0.62, 0.64), wallDark: rgb(0.50, 0.33, 0.36), wallLit: rgb(0.96, 0.86, 0.86),
                          woodTint: (0.080, 0.016, 0.026),
                          cream: rgb(0.95, 0.91, 0.90), creamShade: rgb(0.74, 0.65, 0.65))
        case .gray:
            return night
                ? Palette(wallMid: rgb(0.42, 0.44, 0.47), wallDark: rgb(0.10, 0.11, 0.12), wallLit: rgb(0.80, 0.82, 0.86),
                          woodTint: (0.020, 0.021, 0.023),
                          cream: rgb(0.90, 0.90, 0.89), creamShade: rgb(0.64, 0.65, 0.66))
                : Palette(wallMid: rgb(0.82, 0.83, 0.84), wallDark: rgb(0.56, 0.57, 0.59), wallLit: rgb(0.97, 0.97, 0.98),
                          woodTint: (0.060, 0.061, 0.065),
                          cream: rgb(0.94, 0.94, 0.93), creamShade: rgb(0.72, 0.72, 0.72))
        }
        return night
            ? Palette(wallMid: rgb(0.93, 0.68, 0.50), wallDark: rgb(0.44, 0.27, 0.16), wallLit: rgb(1.0, 0.82, 0.62),
                      woodTint: (0.115, 0.036, 0.012),
                      cream: rgb(0.93, 0.84, 0.72), creamShade: rgb(0.70, 0.58, 0.46))
            : Palette(wallMid: rgb(0.90, 0.86, 0.80), wallDark: rgb(0.66, 0.62, 0.57), wallLit: rgb(0.99, 0.96, 0.90),
                      woodTint: (0.30, 0.13, 0.055),
                      cream: rgb(0.94, 0.91, 0.85), creamShade: rgb(0.74, 0.70, 0.64))
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// A colour per theme.
    private static func tone(_ warm: NSColor, _ green: NSColor, _ wine: NSColor, _ gray: NSColor) -> NSColor {
        SceneTheme.pick(warm, green: green, wine: wine, gray: gray)
    }

    // MARK: - Background

    private static func deskBackground(config: SceneConfig, night: Bool) -> CGImage {
        let pal = palette(night)
        let W = plateW, H = plateH
        let desk = deskImage(night: night)
        let plaster = plasterDetail()

        return Raster.image(size: CGSize(width: W, height: H), scale: 2) { ctx in
            // Wall base: lit in the middle, dark toward the ceiling corners.
            let wall = CGRect(x: 0, y: 0, width: W, height: deskLine)
            ctx.saveGState(); ctx.clip(to: wall)
            ctx.setFillColor(pal.wallDark.cgColor); ctx.fill(wall)
            ellipseGlow(ctx, center: CGPoint(x: 980, y: 520), rx: 1300, ry: 700, color: pal.wallMid, alpha: 1)
            if let plaster {
                ctx.setBlendMode(.multiply)
                Raster.drawUpright(ctx, plaster, in: CGRect(x: 0, y: 0, width: W, height: W * 0.6))
                ctx.setBlendMode(.normal)
            }
            if night {
                // Warm light from a source off to the left, raking across the lower wall.
                ellipseGlow(ctx, center: CGPoint(x: 60, y: 470), rx: 620, ry: 380, color: pal.wallLit, alpha: 0.85, mode: .screen)
                // Lamp halo.
                ellipseGlow(ctx, center: bulb, rx: 560, ry: 520, color: tone(rgb(1, 0.72, 0.42), rgb(0.92, 0.95, 0.66), rgb(1, 0.70, 0.64), rgb(0.95, 0.93, 0.86)), alpha: 0.75, mode: .screen)
                ellipseGlow(ctx, center: bulb, rx: 220, ry: 220, color: tone(rgb(1, 0.86, 0.62), rgb(1, 0.98, 0.80), rgb(1, 0.86, 0.80), rgb(1, 0.98, 0.94)), alpha: 0.6, mode: .screen)
            } else {
                ellipseGlow(ctx, center: CGPoint(x: 300, y: 300), rx: 900, ry: 520, color: pal.wallLit, alpha: 0.7, mode: .screen)
            }
            // Contact darkening where wall meets desk.
            ctx.clip(to: CGRect(x: 0, y: deskLine - 40, width: W, height: 40))
            Raster.linearGradient(ctx, from: CGPoint(x: 0, y: deskLine - 40), to: CGPoint(x: 0, y: deskLine),
                                  colors: [rgb(0, 0, 0, 0), rgb(0, 0, 0, 0.28)])
            ctx.restoreGState()

            // Wall art.
            // (On the TV the wall art is a painting slideshow, drawn by the app.)
            let frame = CGRect(x: 918, y: -40, width: 463, height: 277)
            if !SceneStyle.paintings {
                if night { backlitFloral(ctx, frame: frame) } else { mapPrint(ctx, frame: frame) }
            }

            // Desk.
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: deskLine, width: W, height: H - deskLine))
            if let desk { Raster.drawUpright(ctx, desk, in: CGRect(x: 0, y: 0, width: W, height: H)) }
            else { ctx.setFillColor(rgb(0.42, 0.2, 0.09).cgColor); ctx.fill(CGRect(x: 0, y: deskLine, width: W, height: H - deskLine)) }
            // Back edge of the desk top catches a little light.
            ctx.setFillColor(rgb(1, 0.85, 0.7, night ? 0.16 : 0.22).cgColor)
            ctx.fill(CGRect(x: 0, y: deskLine, width: W, height: 2))
            if night {
                // Light from the left spilling onto the desk.
                ellipseGlow(ctx, center: CGPoint(x: 20, y: 640), rx: 420, ry: 150, color: tone(rgb(1, 0.62, 0.32), rgb(0.70, 0.88, 0.55), rgb(0.95, 0.52, 0.52), rgb(0.80, 0.82, 0.86)), alpha: 0.5, mode: .screen)
                // Lamp pool + its reflection in the varnish.
                ellipseGlow(ctx, center: CGPoint(x: lampX, y: 640), rx: 700, ry: 190, color: tone(rgb(1, 0.6, 0.28), rgb(0.80, 0.90, 0.52), rgb(1, 0.58, 0.52), rgb(0.90, 0.88, 0.80)), alpha: 0.55, mode: .screen)
                ellipseGlow(ctx, center: CGPoint(x: lampX - 10, y: 720), rx: 70, ry: 190, color: tone(rgb(1, 0.78, 0.5), rgb(0.95, 0.98, 0.72), rgb(1, 0.78, 0.72), rgb(0.96, 0.95, 0.90)), alpha: 0.30, mode: .screen)
                ellipseGlow(ctx, center: CGPoint(x: 820, y: 760), rx: 900, ry: 260, color: tone(rgb(1, 0.55, 0.25), rgb(0.62, 0.84, 0.50), rgb(0.85, 0.40, 0.44), rgb(0.70, 0.72, 0.76)), alpha: 0.22, mode: .screen)
            } else {
                ellipseGlow(ctx, center: CGPoint(x: 600, y: 700), rx: 1100, ry: 260, color: rgb(1, 0.95, 0.85), alpha: 0.35, mode: .screen)
            }
            ctx.restoreGState()

            // Contact shadows of things standing on the desk (one blurred layer).
            Raster.drawUpright(ctx, contactShadows(config: config), in: CGRect(x: 0, y: 0, width: W, height: H))

            standBackPart(ctx, night: night)
            lamp(ctx, night: night)
        }
    }

    /// Walnut photo texture, graded and laid onto the desk plane in perspective.
    private static func deskImage(night: Bool) -> CGImage? {
        guard let url = Bundle.main.url(forResource: "walnut", withExtension: "jpg", subdirectory: "Textures"),
              let tex = CIImage(contentsOf: url) else { return nil }
        let pal = palette(night)
        let s: CGFloat = 2
        let W = plateW * s, H = plateH * s
        let graded = grade(tex, color: pal.woodTint)
        // One tile stretched 3× along the grain (which runs left-right): no seams.
        let tiled = graded.transformed(by: CGAffineTransform(scaleX: 3, y: 1))
        // Vanishing point straight above the plate center: far edge on the desk line,
        // near edge well below the plate.
        let yFar = H - deskLine * s, nearY: CGFloat = 1700
        let k = nearY / deskLine
        func xNear(_ xFar: CGFloat) -> CGFloat { 960 + (xFar - 960) * k }
        let warped = tiled.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(x: -300 * s, y: yFar),
            "inputTopRight": CIVector(x: 2220 * s, y: yFar),
            "inputBottomLeft": CIVector(x: xNear(-300) * s, y: H - nearY * s),
            "inputBottomRight": CIVector(x: xNear(2220) * s, y: H - nearY * s),
        ])
        return Raster.ciContext.createCGImage(warped, from: CGRect(x: 0, y: 0, width: W, height: H),
                                              format: .RGBA8, colorSpace: Raster.sRGB)
    }

    /// Texture → wood of a given (linear) colour. The texture is normalised by its own
    /// average so any photo works; `gamma` > 1 deepens the grain.
    private static func grade(_ img: CIImage, color: (CGFloat, CGFloat, CGFloat), gamma: CGFloat = 1.6) -> CIImage {
        let gray = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        let k = 0.5 / max(0.01, meanLuma(gray))
        let mid = pow(0.5, gamma)
        return gray
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)])
            .applyingFilter("CIGammaAdjust", parameters: ["inputPower": gamma])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: color.0 / mid, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: color.1 / mid, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: color.2 / mid, w: 0)])
    }

    /// Grey detail centred on white (for multiply): 1 + (v/mean − 1)·strength.
    private static func detail(_ img: CIImage, strength: CGFloat) -> CIImage {
        let gray = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        let k = strength / max(0.01, meanLuma(gray))
        let b = 1 - strength
        return gray.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0), "inputBiasVector": CIVector(x: b, y: b, z: b, w: 0)])
            .applyingFilter("CIColorClamp")
    }

    private static func meanLuma(_ img: CIImage) -> CGFloat {
        let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: img.extent)])
        var px = [Float](repeating: 0, count: 4)
        Raster.ciContext.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                format: .RGBAf, colorSpace: nil)
        return CGFloat(px[0])
    }

    /// Plaster photo texture as a near-white multiply layer (mottling, no colour).
    private static func plasterDetail() -> CGImage? {
        guard let url = Bundle.main.url(forResource: "plaster", withExtension: "jpg", subdirectory: "Textures"),
              let tex = CIImage(contentsOf: url) else { return nil }
        let out = detail(tex, strength: 0.35)
        return Raster.ciContext.createCGImage(out, from: tex.extent, format: .RGBA8, colorSpace: Raster.sRGB)
    }

    // MARK: - Wall art

    private static func pictureFrame(_ ctx: CGContext, frame: CGRect, matColor: NSColor) -> CGRect {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 6, height: 12), blur: 18, color: rgb(0, 0, 0, 0.45).cgColor)
        ctx.setFillColor(rgb(0.22, 0.13, 0.07).cgColor); ctx.fill(frame)
        ctx.restoreGState()
        // Frame moulding: lit top/left, shaded bottom/right.
        ctx.saveGState(); ctx.clip(to: frame)
        Raster.linearGradient(ctx, from: frame.origin, to: CGPoint(x: frame.maxX, y: frame.maxY),
                              colors: [rgb(0.42, 0.27, 0.15), rgb(0.20, 0.11, 0.06)])
        ctx.restoreGState()
        let mat = frame.insetBy(dx: 12, dy: 12)
        ctx.setFillColor(matColor.cgColor); ctx.fill(mat)
        // Mat bevel shadow along the top inner edge.
        ctx.saveGState(); ctx.clip(to: mat)
        Raster.linearGradient(ctx, from: CGPoint(x: 0, y: mat.minY), to: CGPoint(x: 0, y: mat.minY + 14),
                              colors: [rgb(0, 0, 0, 0.25), rgb(0, 0, 0, 0)])
        ctx.restoreGState()
        return CGRect(x: mat.minX + 50, y: mat.minY, width: mat.width - 100, height: mat.height - 52)
    }

    /// Dark floral still life with warm light bleeding around the frame (After Hours).
    private static func backlitFloral(_ ctx: CGContext, frame: CGRect) {
        // Backlight glow on the wall behind the frame.
        ctx.saveGState()
        for (blur, a) in [(CGFloat(120), CGFloat(0.9)), (50, 0.9), (18, 0.8)] {
            ctx.setShadow(offset: .zero, blur: blur, color: rgb(1, 0.74, 0.42, a).cgColor)
            ctx.setFillColor(rgb(1, 0.7, 0.4).cgColor)
            ctx.fill(frame.insetBy(dx: 6, dy: 6))
        }
        ctx.restoreGState()
        let pic = pictureFrame(ctx, frame: frame, matColor: rgb(0.80, 0.70, 0.56))

        ctx.saveGState(); ctx.clip(to: pic)
        ctx.setFillColor(rgb(0.05, 0.04, 0.03).cgColor); ctx.fill(pic)
        ellipseGlow(ctx, center: CGPoint(x: pic.midX - 30, y: pic.midY - 10), rx: pic.width * 0.55, ry: pic.height * 0.6,
                    color: rgb(0.20, 0.14, 0.09), alpha: 1)
        var rng = SplitMix(seed: 11)
        // Leaves.
        for _ in 0..<26 {
            let c = CGPoint(x: pic.midX + rng.next(-150, 150), y: pic.midY + rng.next(-80, 70))
            ctx.saveGState(); ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: rng.next(0, 6.28))
            ctx.setFillColor(rgb(0.09 + rng.next(0, 0.05), 0.15 + rng.next(0, 0.06), 0.08, 0.9).cgColor)
            ctx.fillEllipse(in: CGRect(x: -22, y: -7, width: 44, height: 14))
            ctx.restoreGState()
        }
        // Blooms: overlapping petals with darker hearts.
        let colors: [NSColor] = [rgb(0.66, 0.16, 0.13), rgb(0.88, 0.80, 0.66), rgb(0.80, 0.42, 0.18),
                                 rgb(0.52, 0.12, 0.22), rgb(0.86, 0.60, 0.52), rgb(0.93, 0.88, 0.80)]
        for i in 0..<22 {
            let color = colors[i % colors.count]
            let r = rng.next(10, 26)
            let c = CGPoint(x: pic.midX + rng.next(-150, 140), y: pic.midY + rng.next(-85, 30))
            for p in 0..<8 {
                let a = CGFloat(p) / 8 * 6.28 + rng.next(0, 0.4)
                let pc = CGPoint(x: c.x + cos(a) * r * 0.5, y: c.y + sin(a) * r * 0.5)
                ellipseGlow(ctx, center: pc, rx: r * 0.7, ry: r * 0.7, color: color, alpha: 0.75)
            }
            ellipseGlow(ctx, center: c, rx: r * 0.4, ry: r * 0.4, color: rgb(0.15, 0.08, 0.03), alpha: 0.8)
        }
        // Grapes, lower right.
        for _ in 0..<22 {
            let c = CGPoint(x: pic.maxX - 90 + rng.next(-30, 30), y: pic.maxY - 55 + rng.next(-22, 26))
            ellipseGlow(ctx, center: c, rx: 9, ry: 9, color: rgb(0.80, 0.74, 0.30), alpha: 0.85)
            ellipseGlow(ctx, center: CGPoint(x: c.x - 3, y: c.y - 3), rx: 3, ry: 3, color: rgb(1, 1, 0.8), alpha: 0.5)
        }
        // Varnish: aged and warm.
        ctx.setBlendMode(.multiply)
        ctx.setFillColor(rgb(0.85, 0.70, 0.50).cgColor); ctx.fill(pic)
        ctx.setBlendMode(.normal)
        ctx.restoreGState()
    }

    /// Framed Japanese-style map print (Listening Room).
    private static func mapPrint(_ ctx: CGContext, frame: CGRect) {
        let pic = pictureFrame(ctx, frame: frame, matColor: rgb(0.95, 0.93, 0.88))
        let pw = Int(pic.width * 2), ph = Int(pic.height * 2)
        let map = Raster.pixels(width: pw, height: ph) { x, y in
            let fx = Float(x), fy = Float(y)
            let n = Noise.value(fx * 0.006, fy * 0.006) * 0.7 + Noise.value(fx * 0.02, fy * 0.02) * 0.3
            let diag = (fx / Float(pw)) * 0.8 + (fy / Float(ph)) * 0.5
            let land = n * 0.7 + diag * 0.45
            let paper = 0.97 - Noise.value(fx * 0.3, fy * 0.3) * 0.05
            var c: (Float, Float, Float) = land > 0.66 ? (land > 0.8 ? (0.72, 0.70, 0.52) : (0.86, 0.76, 0.56)) : (0.80, 0.83, 0.78)
            if abs(land - 0.66) < 0.012 { c = (0.42, 0.33, 0.24) }
            if x % 64 == 0 || y % 64 == 0 { c = (c.0 * 0.85, c.1 * 0.82, c.2 * 0.80) }
            return (c.0 * paper, c.1 * paper * 0.97, c.2 * paper * 0.9, 1)
        }
        Raster.drawUpright(ctx, map, in: pic)
        ctx.setFillColor(rgb(0.72, 0.14, 0.10, 0.9).cgColor)
        ctx.fill(CGRect(x: pic.maxX - 34, y: pic.maxY - 34, width: 20, height: 20))
    }

    // MARK: - Lamp: ribbed glass cloche on a brass base

    private static func lamp(_ ctx: CGContext, night: Bool) {
        let cx = lampX
        let domeTop: CGFloat = 278, domeBottom: CGFloat = 536, halfW: CGFloat = 96
        let footY: CGFloat = 604, footRX: CGFloat = 70, footRY: CGFloat = 13

        // Cord.
        ctx.setStrokeColor(rgb(0.08, 0.06, 0.05).cgColor); ctx.setLineWidth(3)
        ctx.move(to: CGPoint(x: cx + 50, y: footY - 2))
        ctx.addCurve(to: CGPoint(x: plateW + 10, y: 582), control1: CGPoint(x: cx + 140, y: footY + 6),
                     control2: CGPoint(x: plateW - 100, y: 584))
        ctx.strokePath()

        // Brass base: a flared stem and a round foot.
        let brass = [rgb(0.36, 0.24, 0.10), rgb(0.86, 0.68, 0.38), rgb(1.0, 0.90, 0.62), rgb(0.62, 0.44, 0.20), rgb(0.30, 0.19, 0.08)]
        let foot = CGRect(x: cx - footRX, y: footY - footRY, width: 2 * footRX, height: 2 * footRY)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 10, height: 6), blur: 14, color: rgb(0, 0, 0, 0.6).cgColor)
        ctx.setFillColor(rgb(0.4, 0.28, 0.12).cgColor)
        ctx.fillEllipse(in: foot)
        ctx.restoreGState()
        ctx.saveGState(); ctx.addEllipse(in: foot); ctx.clip()
        Raster.linearGradient(ctx, from: CGPoint(x: cx - footRX, y: 0), to: CGPoint(x: cx + footRX, y: 0), colors: brass)
        ctx.restoreGState()
        let stem = CGMutablePath()
        stem.move(to: CGPoint(x: cx - 15, y: domeBottom + 8))
        stem.addLine(to: CGPoint(x: cx + 15, y: domeBottom + 8))
        stem.addCurve(to: CGPoint(x: cx + footRX - 8, y: footY - 2), control1: CGPoint(x: cx + 18, y: footY - 30),
                      control2: CGPoint(x: cx + footRX - 30, y: footY - 10))
        stem.addLine(to: CGPoint(x: cx - footRX + 8, y: footY - 2))
        stem.addCurve(to: CGPoint(x: cx - 15, y: domeBottom + 8), control1: CGPoint(x: cx - footRX + 30, y: footY - 10),
                      control2: CGPoint(x: cx - 18, y: footY - 30))
        stem.closeSubpath()
        ctx.saveGState(); ctx.addPath(stem); ctx.clip()
        Raster.linearGradient(ctx, from: CGPoint(x: cx - footRX, y: 0), to: CGPoint(x: cx + footRX, y: 0), colors: brass)
        if night { ellipseGlow(ctx, center: CGPoint(x: cx - 4, y: domeBottom + 20), rx: 26, ry: 30, color: rgb(1, 0.9, 0.6), alpha: 0.8, mode: .screen) }
        ctx.restoreGState()

        // Socket.
        ctx.setFillColor(rgb(0.12, 0.10, 0.08).cgColor)
        ctx.fill(CGRect(x: cx - 11, y: domeBottom - 40, width: 22, height: 48))

        // Bulb.
        if night {
            ellipseGlow(ctx, center: bulb, rx: 120, ry: 140, color: rgb(1, 0.85, 0.55), alpha: 0.9, mode: .screen)
            ellipseGlow(ctx, center: bulb, rx: 46, ry: 58, color: rgb(1, 0.97, 0.85), alpha: 1)
            ellipseGlow(ctx, center: bulb, rx: 22, ry: 34, color: rgb(1, 1, 0.97), alpha: 1)
        } else {
            ellipseGlow(ctx, center: bulb, rx: 40, ry: 52, color: rgb(1, 1, 1), alpha: 0.6)
            ctx.setStrokeColor(rgb(0.5, 0.4, 0.3, 0.6).cgColor); ctx.setLineWidth(1)
            ctx.strokeEllipse(in: CGRect(x: bulb.x - 30, y: bulb.y - 42, width: 60, height: 84))
        }

        // Glass dome: a tall cloche with a rounded top.
        let dome = CGMutablePath()
        dome.move(to: CGPoint(x: cx - halfW + 10, y: domeBottom))
        dome.addCurve(to: CGPoint(x: cx - halfW, y: domeTop + halfW), control1: CGPoint(x: cx - halfW - 6, y: domeBottom - 50),
                      control2: CGPoint(x: cx - halfW, y: domeTop + halfW + 60))
        dome.addArc(center: CGPoint(x: cx, y: domeTop + halfW), radius: halfW, startAngle: .pi, endAngle: 0, clockwise: false)
        dome.addCurve(to: CGPoint(x: cx + halfW - 10, y: domeBottom), control1: CGPoint(x: cx + halfW, y: domeTop + halfW + 60),
                      control2: CGPoint(x: cx + halfW + 6, y: domeBottom - 50))
        dome.addQuadCurve(to: CGPoint(x: cx - halfW + 10, y: domeBottom), control: CGPoint(x: cx, y: domeBottom + 14))
        dome.closeSubpath()

        ctx.saveGState()
        ctx.addPath(dome); ctx.clip()
        if night {
            ctx.setFillColor(rgb(1, 0.72, 0.40, 0.55).cgColor); ctx.fill(dome.boundingBox)
            ellipseGlow(ctx, center: bulb, rx: 150, ry: 210, color: rgb(1, 0.85, 0.55), alpha: 1, mode: .screen)
            ellipseGlow(ctx, center: CGPoint(x: cx, y: domeTop + 40), rx: 120, ry: 90, color: rgb(1, 0.70, 0.40), alpha: 0.35, mode: .screen)
        } else {
            ctx.setFillColor(rgb(1, 1, 1, 0.16).cgColor); ctx.fill(dome.boundingBox)
        }
        // Ribs: vertical flutes following the dome's curvature.
        for i in 0..<22 {
            let u = (CGFloat(i) + 0.5) / 22 * 2 - 1
            let curve = CGMutablePath()
            let topY = domeTop + halfW - sqrt(max(0, 1 - u * u)) * halfW
            curve.move(to: CGPoint(x: cx + u * halfW, y: topY))
            curve.addLine(to: CGPoint(x: cx + u * (halfW - 8), y: domeBottom + 6))
            let edge = abs(u)
            ctx.setStrokeColor(rgb(1, 0.95, 0.85, (night ? 0.38 : 0.45) * (1 - edge * 0.5)).cgColor)
            ctx.setLineWidth(2.2)
            ctx.addPath(curve); ctx.strokePath()
            ctx.setStrokeColor(rgb(0.35, 0.2, 0.1, night ? 0.22 : 0.12).cgColor)
            ctx.setLineWidth(1.6)
            ctx.saveGState(); ctx.translateBy(x: 4, y: 0); ctx.addPath(curve); ctx.strokePath(); ctx.restoreGState()
        }
        // Edge darkening + a crisp specular highlight on the left.
        ctx.setBlendMode(.multiply)
        Raster.linearGradient(ctx, from: CGPoint(x: cx - halfW, y: 0), to: CGPoint(x: cx + halfW, y: 0),
                              colors: [rgb(0.75, 0.65, 0.55), rgb(1, 1, 1), rgb(1, 1, 1), rgb(0.7, 0.58, 0.48)])
        ctx.setBlendMode(.normal)
        ellipseGlow(ctx, center: CGPoint(x: cx - halfW * 0.62, y: domeTop + halfW + 30), rx: 10, ry: 120,
                    color: rgb(1, 1, 1), alpha: night ? 0.35 : 0.55)
        ctx.restoreGState()
        ctx.setStrokeColor(rgb(1, 0.9, 0.75, night ? 0.45 : 0.6).cgColor); ctx.setLineWidth(1.5)
        ctx.addPath(dome); ctx.strokePath()
        if night {
            // Bulb seen through the glass, and bloom over everything around it.
            ellipseGlow(ctx, center: bulb, rx: 42, ry: 56, color: rgb(1, 0.98, 0.88), alpha: 1, mode: .screen)
            ellipseGlow(ctx, center: bulb, rx: 20, ry: 30, color: rgb(1, 1, 1), alpha: 1)
            ellipseGlow(ctx, center: bulb, rx: 260, ry: 300, color: rgb(1, 0.70, 0.38), alpha: 0.45, mode: .screen)
        }
    }

    // MARK: - Wood helpers

    private static func woodFill(_ ctx: CGContext, path: CGPath, dark: Bool, night: Bool, lit: CGFloat) {
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let base = night ? tone(rgb(0.46, 0.27, 0.13), rgb(0.17, 0.29, 0.20), rgb(0.32, 0.10, 0.14), rgb(0.22, 0.22, 0.23))
                         : tone(rgb(0.55, 0.36, 0.20), rgb(0.24, 0.36, 0.25), rgb(0.42, 0.17, 0.21), rgb(0.36, 0.36, 0.37))
        ctx.setFillColor((dark ? base.blended(withFraction: 0.35, of: .black)! : base).cgColor)
        ctx.fill(path.boundingBox)
        if let tex = woodSwatch(dark: dark) {
            ctx.setBlendMode(.multiply)
            Raster.drawUpright(ctx, tex, in: path.boundingBox.insetBy(dx: -40, dy: -10))
            ctx.setBlendMode(.normal)
        }
        ctx.setFillColor(rgb(1, 0.9, 0.75, lit).cgColor); ctx.fill(path.boundingBox)
        ctx.restoreGState()
    }

    private static var swatches: [Bool: CGImage] = [:]
    /// Near-white wood-grain multiply swatch from the photo texture.
    private static func woodSwatch(dark: Bool) -> CGImage? {
        if let s = swatches[dark] { return s }
        guard let url = Bundle.main.url(forResource: dark ? "walnut-dark" : "walnut", withExtension: "jpg", subdirectory: "Textures"),
              let tex = CIImage(contentsOf: url) else { return nil }
        let crop = tex.cropped(to: CGRect(x: 0, y: 0, width: tex.extent.width, height: tex.extent.height * 0.25))
        let out = detail(crop, strength: 0.6)
        let img = Raster.ciContext.createCGImage(out, from: crop.extent, format: .RGBA8, colorSpace: Raster.sRGB)
        swatches[dark] = img
        return img
    }

    private static func quadPath(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> CGPath {
        let p = CGMutablePath(); p.addLines(between: [a, b, c, d]); p.closeSubpath(); return p
    }

    // MARK: - Record stand

    /// The part of the stand behind the sleeve (top surface up to the groove).
    private static func standBackPart(_ ctx: CGContext, night: Bool) {
        let top = quadPath(standBack.l, standBack.r, standGroove.r, standGroove.l)
        woodFill(ctx, path: top, dark: false, night: night, lit: 0.18)
        ctx.setFillColor(rgb(0.08, 0.04, 0.02, 0.85).cgColor)
        ctx.addPath(quadPath(standGroove.l, standGroove.r, CGPoint(x: standGroove.r.x, y: standGroove.r.y + 3),
                             CGPoint(x: standGroove.l.x, y: standGroove.l.y + 3)))
        ctx.fillPath()
    }

    /// Front of the stand: drawn over the sleeve's bottom edge.
    private static func standLip(frame: CGRect, night: Bool) -> CGImage {
        Raster.image(size: frame.size, scale: 2) { ctx in
            ctx.translateBy(x: -frame.minX, y: -frame.minY)
            let g = (l: CGPoint(x: standGroove.l.x, y: standGroove.l.y + 2), r: CGPoint(x: standGroove.r.x, y: standGroove.r.y + 2))
            let top = quadPath(g.l, g.r, standFront.r, standFront.l)
            woodFill(ctx, path: top, dark: false, night: night, lit: 0.25)
            let bl = CGPoint(x: standFront.l.x + 2, y: standFront.l.y + standDepth)
            let br = CGPoint(x: standFront.r.x + 1, y: standFront.r.y + standDepth)
            let face = quadPath(standFront.l, standFront.r, br, bl)
            woodFill(ctx, path: face, dark: false, night: night, lit: 0.0)
            ctx.saveGState(); ctx.addPath(face); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: 0, y: standFront.r.y), to: CGPoint(x: 0, y: bl.y),
                                  colors: [rgb(0, 0, 0, 0.05), rgb(0, 0, 0, 0.45)])
            ctx.restoreGState()
            ctx.setStrokeColor(rgb(1, 0.85, 0.65, night ? 0.55 : 0.6).cgColor); ctx.setLineWidth(1.4)
            ctx.move(to: standFront.l); ctx.addLine(to: standFront.r); ctx.strokePath()
            // The sleeve's shadow in the groove.
            ctx.setFillColor(rgb(0, 0, 0, 0.35).cgColor)
            ctx.addPath(quadPath(g.l, g.r, CGPoint(x: g.r.x, y: g.r.y + 4), CGPoint(x: g.l.x, y: g.l.y + 4))); ctx.fillPath()
        }
    }

    // MARK: - Turntable

    private static func ell(_ c: CGPoint, _ rx: CGFloat, _ ry: CGFloat) -> CGRect {
        CGRect(x: c.x - rx, y: c.y - ry, width: 2 * rx, height: 2 * ry)
    }

    private static func turntable(frame: CGRect, night: Bool) -> CGImage {
        let pal = palette(night)
        return Raster.image(size: frame.size, scale: 2) { ctx in
            ctx.translateBy(x: -frame.minX, y: -frame.minY)
            let fl = ttFront.l, fr = ttFront.r

            // Walnut base (front face).
            let base = quadPath(CGPoint(x: fl.x, y: fl.y + ttLip), CGPoint(x: fr.x, y: fr.y + ttLip),
                                CGPoint(x: fr.x, y: ttBaseBottom), CGPoint(x: fl.x, y: ttBaseBottom))
            woodFill(ctx, path: base, dark: true, night: night, lit: night ? 0.04 : 0.08)
            ctx.saveGState(); ctx.addPath(base); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: 0, y: fl.y + ttLip), to: CGPoint(x: 0, y: ttBaseBottom),
                                  colors: [rgb(0, 0, 0, 0.0), rgb(0, 0, 0, 0.35)])
            Raster.linearGradient(ctx, from: CGPoint(x: fl.x, y: 0), to: CGPoint(x: fr.x, y: 0),
                                  colors: [rgb(1, 0.8, 0.6, 0.10), rgb(0, 0, 0, 0.12)])
            ctx.restoreGState()
            Raster.engrave("V I N Y L", at: CGPoint(x: fl.x + 90, y: (fl.y + ttBaseBottom) / 2 + 4), size: 11, kern: 3, centered: true)

            // Cream top + its front lip.
            let top = quadPath(ttBack.l, ttBack.r, fr, fl)
            ctx.saveGState(); ctx.addPath(top); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: 0, y: ttBack.l.y), to: CGPoint(x: 0, y: fl.y),
                                  colors: [pal.cream.blended(withFraction: 0.12, of: pal.creamShade)!, pal.cream])
            Raster.linearGradient(ctx, from: CGPoint(x: fl.x, y: 0), to: CGPoint(x: fr.x, y: 0),
                                  colors: [rgb(1, 1, 1, night ? 0.06 : 0.1), rgb(0, 0, 0, 0), rgb(0.3, 0.15, 0.05, night ? 0.14 : 0.06)])
            ctx.restoreGState()
            let lip = quadPath(fl, fr, CGPoint(x: fr.x, y: fr.y + ttLip), CGPoint(x: fl.x, y: fl.y + ttLip))
            ctx.addPath(lip); ctx.setFillColor(pal.creamShade.cgColor); ctx.fillPath()
            ctx.setStrokeColor(rgb(1, 1, 1, 0.55).cgColor); ctx.setLineWidth(1)
            ctx.move(to: fl); ctx.addLine(to: fr); ctx.strokePath()
            ctx.setStrokeColor(rgb(0.4, 0.3, 0.2, 0.4).cgColor)
            ctx.move(to: ttBack.l); ctx.addLine(to: ttBack.r); ctx.strokePath()

            // Platter shadow on the top plate.
            ctx.saveGState()
            ctx.addPath(top); ctx.clip()
            ctx.setShadow(offset: CGSize(width: 8, height: 14), blur: 16, color: rgb(0, 0, 0, 0.45).cgColor)
            ctx.setFillColor(rgb(0.2, 0.2, 0.2).cgColor)
            ctx.fillEllipse(in: ell(CGPoint(x: platterC.x, y: platterC.y + platterH), platterRX, platterRY))
            ctx.restoreGState()

            // Platter side: a thick machined aluminium band with ridges.
            let side = CGMutablePath()
            side.addArc(center: .zero, radius: 1, startAngle: 0, endAngle: .pi, clockwise: false,
                        transform: CGAffineTransform(translationX: platterC.x, y: platterC.y + platterH).scaledBy(x: platterRX, y: platterRY))
            side.addArc(center: .zero, radius: 1, startAngle: .pi, endAngle: 0, clockwise: true,
                        transform: CGAffineTransform(translationX: platterC.x, y: platterC.y).scaledBy(x: platterRX, y: platterRY))
            side.closeSubpath()
            ctx.saveGState(); ctx.addPath(side); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: platterC.x - platterRX, y: 0), to: CGPoint(x: platterC.x + platterRX, y: 0),
                                  colors: [rgb(0.42, 0.38, 0.34), rgb(0.92, 0.88, 0.82), rgb(0.62, 0.58, 0.52),
                                           rgb(0.82, 0.78, 0.72), rgb(0.36, 0.32, 0.28)])
            for k in 0..<5 {
                let dy = platterH * (CGFloat(k) + 0.5) / 5
                ctx.setStrokeColor(rgb(0, 0, 0, 0.22).cgColor); ctx.setLineWidth(1.2)
                ctx.strokeEllipse(in: ell(CGPoint(x: platterC.x, y: platterC.y + dy), platterRX, platterRY))
                ctx.setStrokeColor(rgb(1, 1, 1, 0.18).cgColor); ctx.setLineWidth(0.8)
                ctx.strokeEllipse(in: ell(CGPoint(x: platterC.x, y: platterC.y + dy + 1.4), platterRX, platterRY))
            }
            ctx.restoreGState()
            ctx.setFillColor(rgb(0.10, 0.10, 0.11).cgColor)
            ctx.fillEllipse(in: ell(platterC, platterRX, platterRY))

            if !SceneStyle.detailed {
            // Controls, front right.
            ctx.setFillColor(rgb(0.08, 0.07, 0.07).cgColor)
            if !SceneStyle.detailed { ctx.fillEllipse(in: ell(CGPoint(x: 1148, y: 722), 5, 2.6)) }
            let knob = CGPoint(x: 1192, y: 712)
            let knobBody = quadPath(CGPoint(x: knob.x - 13, y: knob.y - 14), CGPoint(x: knob.x + 13, y: knob.y - 14),
                                    CGPoint(x: knob.x + 13, y: knob.y), CGPoint(x: knob.x - 13, y: knob.y))
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 4, height: 4), blur: 5, color: rgb(0, 0, 0, 0.45).cgColor)
            ctx.addPath(knobBody); ctx.setFillColor(rgb(0.6, 0.45, 0.2).cgColor); ctx.fillPath()
            ctx.fillEllipse(in: ell(knob, 13, 5))
            ctx.restoreGState()
            ctx.saveGState(); ctx.addPath(knobBody); ctx.addEllipse(in: ell(knob, 13, 5)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: knob.x - 13, y: 0), to: CGPoint(x: knob.x + 13, y: 0),
                                  colors: [rgb(0.42, 0.29, 0.12), rgb(0.95, 0.80, 0.50), rgb(0.55, 0.39, 0.17)])
            ctx.restoreGState()
            ctx.setFillColor(rgb(0.95, 0.84, 0.6).cgColor)
            ctx.fillEllipse(in: ell(CGPoint(x: knob.x, y: knob.y - 14), 13, 5))
            }
            if SceneStyle.detailed { turntableDetails(ctx, night: night) }
        }
    }

    /// Tonearm: black post, silver pivot and counterweight, straight arm, headshell on the record.
    private static func tonearm(frame: CGRect) -> CGImage {
        if SceneStyle.detailed { return detailedTonearm(frame: frame, part: .base) }
        return Raster.image(size: frame.size, scale: 2) { ctx in
            ctx.translateBy(x: -frame.minX, y: -frame.minY)
            let post = CGPoint(x: 1170, y: 600)
            let pivot = CGPoint(x: 1172, y: 548)
            let head = CGPoint(x: 978, y: 652)

            // Arm rest.
            ctx.setFillColor(rgb(0.15, 0.14, 0.13).cgColor)
            ctx.fill(CGRect(x: 1210, y: 620, width: 5, height: 18))

            // Post: black cylinder with a satin top.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 10, height: 10), blur: 10, color: rgb(0, 0, 0, 0.45).cgColor)
            ctx.setFillColor(rgb(0.08, 0.08, 0.09).cgColor)
            ctx.fill(CGRect(x: post.x - 21, y: post.y - 36, width: 42, height: 36))
            ctx.fillEllipse(in: ell(post, 21, 8))
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addRect(CGRect(x: post.x - 21, y: post.y - 36, width: 42, height: 36)); ctx.addEllipse(in: ell(post, 21, 8)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: post.x - 21, y: 0), to: CGPoint(x: post.x + 21, y: 0),
                                  colors: [rgb(0.05, 0.05, 0.06), rgb(0.32, 0.30, 0.30), rgb(0.06, 0.06, 0.07)])
            ctx.restoreGState()
            ctx.setFillColor(rgb(0.25, 0.24, 0.24).cgColor)
            ctx.fillEllipse(in: ell(CGPoint(x: post.x, y: post.y - 36), 21, 8))

            // Arm shadow on the plinth/record.
            ctx.saveGState()
            ctx.setStrokeColor(rgb(0, 0, 0, 0.28).cgColor); ctx.setLineWidth(6); ctx.setLineCap(.round)
            ctx.setShadow(offset: .zero, blur: 6, color: rgb(0, 0, 0, 0.4).cgColor)
            ctx.move(to: CGPoint(x: pivot.x + 6, y: pivot.y + 50)); ctx.addLine(to: CGPoint(x: head.x + 12, y: head.y + 16)); ctx.strokePath()
            ctx.restoreGState()

            // Counterweight behind the pivot (up and to the right).
            ctx.saveGState()
            ctx.translateBy(x: pivot.x + 26, y: pivot.y - 20); ctx.rotate(by: -0.52)
            let cw = CGRect(x: -20, y: -13, width: 40, height: 26)
            ctx.addPath(CGPath(roundedRect: cw, cornerWidth: 5, cornerHeight: 5, transform: nil)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: 0, y: -13), to: CGPoint(x: 0, y: 13),
                                  colors: [rgb(0.95, 0.95, 0.95), rgb(0.55, 0.55, 0.57), rgb(0.30, 0.30, 0.32)])
            ctx.restoreGState()

            // Arm tube.
            ctx.setLineCap(.round)
            ctx.setStrokeColor(rgb(0.55, 0.55, 0.57).cgColor); ctx.setLineWidth(6)
            let mid = CGPoint(x: 1070, y: 598)
            ctx.move(to: pivot); ctx.addQuadCurve(to: head, control: mid); ctx.strokePath()
            ctx.setStrokeColor(rgb(0.97, 0.97, 0.97, 0.9).cgColor); ctx.setLineWidth(2)
            ctx.move(to: CGPoint(x: pivot.x, y: pivot.y - 2))
            ctx.addQuadCurve(to: CGPoint(x: head.x, y: head.y - 2), control: CGPoint(x: mid.x, y: mid.y - 2))
            ctx.strokePath()

            // Pivot housing.
            ctx.saveGState()
            ctx.addEllipse(in: ell(pivot, 13, 13)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: pivot.x - 13, y: pivot.y - 13), to: CGPoint(x: pivot.x + 13, y: pivot.y + 13),
                                  colors: [rgb(1, 1, 1), rgb(0.6, 0.6, 0.62), rgb(0.3, 0.3, 0.32)])
            ctx.restoreGState()

            // Headshell + cartridge.
            ctx.saveGState()
            ctx.translateBy(x: head.x, y: head.y); ctx.rotate(by: -0.42)
            ctx.setShadow(offset: CGSize(width: 3, height: 6), blur: 5, color: rgb(0, 0, 0, 0.5).cgColor)
            ctx.setFillColor(rgb(0.14, 0.13, 0.13).cgColor)
            ctx.fill(CGRect(x: -22, y: -6, width: 30, height: 13))
            ctx.restoreGState()
            ctx.saveGState()
            ctx.translateBy(x: head.x, y: head.y); ctx.rotate(by: -0.42)
            ctx.setFillColor(rgb(0.72, 0.36, 0.12).cgColor)
            ctx.fill(CGRect(x: -18, y: 4, width: 16, height: 7))
            ctx.setStrokeColor(rgb(0.7, 0.7, 0.72).cgColor); ctx.setLineWidth(1.5)
            ctx.move(to: CGPoint(x: -22, y: -4)); ctx.addLine(to: CGPoint(x: -32, y: -10)); ctx.strokePath()
            ctx.restoreGState()
        }
    }

    // MARK: - Detailed turntable (TV)

    /// Point on the platter's ellipse at angle `a` (0 = right, π/2 = front), `dy` lower.
    private static func onPlatter(_ a: CGFloat, rx: CGFloat = platterRX, ry: CGFloat = platterRY, dy: CGFloat = 0) -> CGPoint {
        CGPoint(x: platterC.x + rx * cos(a), y: platterC.y + dy + ry * sin(a))
    }

    /// A small rounded box seen from the 3/4 view: top face plus a darker front face.
    private static func button(_ ctx: CGContext, center c: CGPoint, w: CGFloat, d: CGFloat, h: CGFloat,
                               top: NSColor, front: NSColor) {
        let r = CGRect(x: c.x - w / 2, y: c.y - d / 2, width: w, height: d)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 2, height: 3), blur: 3, color: rgb(0, 0, 0, 0.45).cgColor)
        ctx.addPath(CGPath(roundedRect: r.offsetBy(dx: 0, dy: h), cornerWidth: 2.5, cornerHeight: 2, transform: nil))
        ctx.setFillColor(front.cgColor); ctx.fillPath()
        ctx.restoreGState()
        ctx.addRect(CGRect(x: r.minX, y: r.midY, width: r.width, height: h)); ctx.setFillColor(front.cgColor); ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 2.5, cornerHeight: 2, transform: nil))
        ctx.setFillColor(top.cgColor); ctx.fillPath()
        ctx.setStrokeColor(rgb(1, 1, 1, 0.35).cgColor); ctx.setLineWidth(0.8)
        ctx.move(to: CGPoint(x: r.minX + 2, y: r.minY + 0.6)); ctx.addLine(to: CGPoint(x: r.maxX - 2, y: r.minY + 0.6)); ctx.strokePath()
    }

    private static func label(_ s: String, at p: CGPoint, size: CGFloat, color: NSColor) {
        let attr = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color, .kern: 0.6])
        let sz = attr.size()
        attr.draw(at: CGPoint(x: p.x - sz.width / 2, y: p.y - sz.height / 2))
    }

    /// Strobe dots, controls, pitch slider, trim, hinges and feet on top of the simple deck.
    private static func turntableDetails(_ ctx: CGContext, night: Bool) {
        let fl = ttFront.l, fr = ttFront.r

        // Strobe dots on the platter rim (front half only; the back is hidden).
        for i in 0..<120 {
            let a = CGFloat.pi * CGFloat(i) / 119
            let p = onPlatter(a, dy: platterH * 0.42)
            let w = 1.7 * max(0.25, sin(a))
            ctx.setFillColor(rgb(0.10, 0.10, 0.11, 0.75).cgColor)
            ctx.fill(CGRect(x: p.x - w / 2, y: p.y - 2.2, width: w, height: 4.4))
        }
        // A thin bright bevel on the platter's top edge.
        ctx.setStrokeColor(rgb(1, 1, 1, 0.55).cgColor); ctx.setLineWidth(1)
        let bevel = CGMutablePath()
        bevel.addArc(center: .zero, radius: 1, startAngle: 0.08, endAngle: .pi - 0.08, clockwise: false,
                     transform: CGAffineTransform(translationX: platterC.x, y: platterC.y + 1).scaledBy(x: platterRX, y: platterRY))
        ctx.beginPath(); ctx.addPath(bevel); ctx.strokePath()

        // Chrome trim along the front edge of the top plate.
        ctx.saveGState()
        ctx.setLineWidth(1.6)
        let trim = CGMutablePath(); trim.move(to: CGPoint(x: fl.x + 2, y: fl.y - 1)); trim.addLine(to: CGPoint(x: fr.x - 2, y: fr.y - 1))
        ctx.addPath(trim); ctx.replacePathWithStrokedPath(); ctx.clip()
        Raster.linearGradient(ctx, from: CGPoint(x: fl.x, y: 0), to: CGPoint(x: fr.x, y: 0),
                              colors: [rgb(0.6, 0.6, 0.62), rgb(1, 1, 1), rgb(0.7, 0.7, 0.72), rgb(0.95, 0.95, 0.96), rgb(0.55, 0.55, 0.57)])
        ctx.restoreGState()

        // Front left: START·STOP, then 33 / 45 with a lit speed light.
        let dark = rgb(0.13, 0.13, 0.14), darkFront = rgb(0.05, 0.05, 0.06)
        button(ctx, center: CGPoint(x: 742, y: 722), w: 52, d: 12, h: 4, top: dark, front: darkFront)
        label("START · STOP", at: CGPoint(x: 742, y: 722), size: 4.6, color: rgb(0.85, 0.85, 0.85, 0.85))
        let silver = rgb(0.80, 0.80, 0.82), silverFront = rgb(0.48, 0.48, 0.50)
        button(ctx, center: CGPoint(x: 800, y: 726), w: 22, d: 10, h: 3, top: silver, front: silverFront)
        button(ctx, center: CGPoint(x: 828, y: 728), w: 22, d: 10, h: 3, top: silver, front: silverFront)
        label("33", at: CGPoint(x: 800, y: 726), size: 5.5, color: rgb(0.15, 0.15, 0.16))
        label("45", at: CGPoint(x: 828, y: 728), size: 5.5, color: rgb(0.15, 0.15, 0.16))
        let led = CGPoint(x: 800, y: 715)
        ellipseGlow(ctx, center: led, rx: 9, ry: 6, color: rgb(0.45, 1, 0.55), alpha: night ? 0.7 : 0.45)
        ctx.setFillColor(rgb(0.6, 1, 0.65).cgColor); ctx.fillEllipse(in: ell(led, 2.2, 1.5))

        // Volume fader along the front: track and ticks only; the TV draws the cap at the real volume.
        ctx.setStrokeColor(rgb(0.05, 0.05, 0.06, 0.9).cgColor); ctx.setLineWidth(3.2); ctx.setLineCap(.round)
        ctx.move(to: volumeFrom); ctx.addLine(to: volumeTo); ctx.strokePath()
        ctx.setStrokeColor(rgb(1, 1, 1, 0.3).cgColor); ctx.setLineWidth(0.7)
        ctx.move(to: CGPoint(x: volumeFrom.x, y: volumeFrom.y + 1.9)); ctx.addLine(to: CGPoint(x: volumeTo.x, y: volumeTo.y + 1.9)); ctx.strokePath()
        for k in 0...10 {
            let x = volumeFrom.x + (volumeTo.x - volumeFrom.x) * CGFloat(k) / 10
            ctx.setStrokeColor(rgb(0.2, 0.2, 0.2, k % 5 == 0 ? 0.8 : 0.45).cgColor); ctx.setLineWidth(0.8)
            ctx.move(to: CGPoint(x: x, y: volumeFrom.y - (k % 5 == 0 ? 8 : 6))); ctx.addLine(to: CGPoint(x: x, y: volumeFrom.y - 3.5)); ctx.strokePath()
        }
        label("VOLUME", at: CGPoint(x: (volumeFrom.x + volumeTo.x) / 2, y: volumeFrom.y - 13), size: 4.6, color: rgb(0.25, 0.25, 0.25, 0.8))

        // Dust-cover hinges on the back edge, behind the platter.
        ctx.saveGState()
        ctx.addRect(CGRect(x: 0, y: 0, width: plateW, height: plateH))
        ctx.addEllipse(in: ell(platterC, platterRX + 1, platterRY + 1))
        ctx.clip(using: .evenOdd)
        defer { ctx.restoreGState() }
        for hx: CGFloat in [790, 1150] {
            let r = CGRect(x: hx - 17, y: 556, width: 34, height: 11)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 2, height: 3), blur: 3, color: rgb(0, 0, 0, 0.4).cgColor)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 2, cornerHeight: 2, transform: nil))
            ctx.setFillColor(rgb(0.12, 0.12, 0.13).cgColor); ctx.fillPath()
            ctx.restoreGState()
            ctx.setFillColor(rgb(1, 1, 1, 0.18).cgColor); ctx.fill(CGRect(x: r.minX + 2, y: r.minY + 1, width: r.width - 4, height: 1.2))
        }

        ctx.restoreGState(); ctx.saveGState()   // end of the hinge clip

        // Feet under the front corners.
        for fx: CGFloat in [fl.x + 26, fr.x - 26] {
            let r = CGRect(x: fx - 22, y: ttBaseBottom - 1, width: 44, height: 9)
            ctx.saveGState(); ctx.addPath(CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: r.minX, y: 0), to: CGPoint(x: r.maxX, y: 0),
                                  colors: [rgb(0.10, 0.10, 0.11), rgb(0.42, 0.42, 0.44), rgb(0.08, 0.08, 0.09)])
            ctx.restoreGState()
        }
    }

    /// Detailed tonearm: base plate, gimbal pivot, ridged counterweight, anti-skate dial,
    /// S-shaped arm, headshell with finger lift and cartridge, arm rest and lift lever.
    enum ArmPart { case all, base, arm }

    private static func detailedTonearm(frame: CGRect, part: ArmPart = .all) -> CGImage {
        Raster.image(size: frame.size, scale: 2) { ctx in
            ctx.translateBy(x: -frame.minX, y: -frame.minY)
            let post = CGPoint(x: 1170, y: 604)
            let pivot = armPivot
            let head = armHead
            let base = part != .arm, moving = part != .base
            let chrome = [rgb(0.55, 0.55, 0.57), rgb(1, 1, 1), rgb(0.72, 0.72, 0.74), rgb(0.92, 0.92, 0.93), rgb(0.42, 0.42, 0.44)]
            func cylinder(_ c: CGPoint, rx: CGFloat, ry: CGFloat, h: CGFloat, colors: [NSColor], top: NSColor, shadow: Bool = false) {
                let body = CGMutablePath()
                body.addRect(CGRect(x: c.x - rx, y: c.y - h, width: 2 * rx, height: h))
                body.addEllipse(in: ell(c, rx, ry))
                ctx.saveGState()
                if shadow { ctx.setShadow(offset: CGSize(width: 9, height: 10), blur: 9, color: rgb(0, 0, 0, 0.45).cgColor) }
                ctx.addPath(body); ctx.setFillColor(colors[colors.count / 2].cgColor); ctx.fillPath()
                ctx.restoreGState()
                ctx.saveGState(); ctx.addPath(body); ctx.clip()
                Raster.linearGradient(ctx, from: CGPoint(x: c.x - rx, y: 0), to: CGPoint(x: c.x + rx, y: 0), colors: colors)
                ctx.restoreGState()
                ctx.setFillColor(top.cgColor); ctx.fillEllipse(in: ell(CGPoint(x: c.x, y: c.y - h), rx, ry))
            }

            if base {
            // Arm rest: a post whose cradle sits right under the arm in its rest position.
            let at = alongArm(0.8, angle: armRestAngle)
            let h = at.height - 3
            cylinder(at.ground, rx: 3.5, ry: 1.6, h: h, colors: [rgb(0.1, 0.1, 0.1), rgb(0.35, 0.35, 0.36), rgb(0.08, 0.08, 0.08)],
                     top: rgb(0.3, 0.3, 0.3), shadow: true)
            ctx.setStrokeColor(rgb(0.12, 0.12, 0.13).cgColor); ctx.setLineWidth(2.5)
            ctx.addArc(center: CGPoint(x: at.ground.x, y: at.ground.y - h - 2), radius: 6, startAngle: 0.2, endAngle: .pi - 0.2, clockwise: false)
            ctx.strokePath()

            // Lift lever: a short arm with a knob, beside the post.
            cylinder(CGPoint(x: 1222, y: 600), rx: 7, ry: 3, h: 10, colors: chrome, top: rgb(0.85, 0.85, 0.86), shadow: true)
            ctx.setStrokeColor(rgb(0.75, 0.75, 0.77).cgColor); ctx.setLineWidth(2.4); ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: 1222, y: 590)); ctx.addLine(to: CGPoint(x: 1240, y: 600)); ctx.strokePath()
            ctx.setFillColor(rgb(0.1, 0.1, 0.1).cgColor); ctx.fillEllipse(in: ell(CGPoint(x: 1241, y: 600), 3.5, 3))

            // Base plate (chrome ring) and black post with a chrome collar.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 6, height: 6), blur: 6, color: rgb(0, 0, 0, 0.4).cgColor)
            ctx.addEllipse(in: ell(post, 36, 14)); ctx.setFillColor(rgb(0.7, 0.7, 0.72).cgColor); ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState(); ctx.addEllipse(in: ell(post, 36, 14)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: post.x - 36, y: post.y - 14), to: CGPoint(x: post.x + 36, y: post.y + 14), colors: chrome)
            ctx.restoreGState()
            ctx.setFillColor(rgb(0.1, 0.1, 0.11).cgColor); ctx.fillEllipse(in: ell(CGPoint(x: post.x, y: post.y - 1), 27, 10))
            cylinder(post, rx: 18, ry: 7, h: 34, colors: [rgb(0.05, 0.05, 0.06), rgb(0.30, 0.29, 0.29), rgb(0.06, 0.06, 0.07)],
                     top: rgb(0.22, 0.22, 0.22))
            cylinder(CGPoint(x: post.x, y: post.y - 30), rx: 19, ry: 7, h: 6, colors: chrome, top: rgb(0.9, 0.9, 0.91))

            // Anti-skate dial on the base.
            let dial = CGPoint(x: 1130, y: 612)
            cylinder(dial, rx: 9, ry: 4, h: 6, colors: chrome, top: rgb(0.2, 0.2, 0.21), shadow: true)
            ctx.setStrokeColor(rgb(0.95, 0.95, 0.95).cgColor); ctx.setLineWidth(0.9)
            ctx.move(to: CGPoint(x: dial.x, y: dial.y - 6)); ctx.addLine(to: CGPoint(x: dial.x + 6, y: dial.y - 8)); ctx.strokePath()

            }

            guard moving else { return }
            // Arm shadow on the plinth and record.
            ctx.saveGState()
            ctx.setStrokeColor(rgb(0, 0, 0, 0.26).cgColor); ctx.setLineWidth(6); ctx.setLineCap(.round)
            ctx.setShadow(offset: .zero, blur: 7, color: rgb(0, 0, 0, 0.4).cgColor)
            ctx.move(to: CGPoint(x: pivot.x + 6, y: pivot.y + 56))
            ctx.addCurve(to: CGPoint(x: head.x + 14, y: head.y + 18), control1: CGPoint(x: 1120, y: 640), control2: CGPoint(x: 1040, y: 650))
            ctx.strokePath()
            ctx.restoreGState()

            // Counterweight on its stub, behind the pivot: ridged chrome drum.
            ctx.saveGState()
            ctx.setStrokeColor(rgb(0.6, 0.6, 0.62).cgColor); ctx.setLineWidth(4)
            ctx.move(to: pivot); ctx.addLine(to: CGPoint(x: pivot.x + 30, y: pivot.y - 20)); ctx.strokePath()
            ctx.translateBy(x: pivot.x + 36, y: pivot.y - 24); ctx.rotate(by: -0.58)
            let cw = CGRect(x: -16, y: -14, width: 32, height: 28)
            ctx.addPath(CGPath(roundedRect: cw, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: 0, y: -14), to: CGPoint(x: 0, y: 14),
                                  colors: [rgb(0.98, 0.98, 0.98), rgb(0.62, 0.62, 0.64), rgb(0.82, 0.82, 0.84), rgb(0.28, 0.28, 0.30)])
            for k in 0..<7 {
                let x = -13 + CGFloat(k) * 4.3
                ctx.setFillColor(rgb(0, 0, 0, 0.22).cgColor); ctx.fill(CGRect(x: x, y: -14, width: 1.1, height: 28))
            }
            ctx.setFillColor(rgb(0.1, 0.1, 0.1, 0.85).cgColor); ctx.fill(CGRect(x: 10, y: -14, width: 6, height: 28))
            ctx.restoreGState()

            // S-shaped arm tube.
            let arm = CGMutablePath()
            arm.move(to: pivot)
            arm.addCurve(to: CGPoint(x: 1065, y: 610), control1: CGPoint(x: 1140, y: 600), control2: CGPoint(x: 1100, y: 590))
            arm.addCurve(to: CGPoint(x: head.x + 8, y: head.y - 6), control1: CGPoint(x: 1030, y: 628), control2: CGPoint(x: 1010, y: 650))
            ctx.setLineCap(.round)
            ctx.addPath(arm); ctx.setStrokeColor(rgb(0.45, 0.45, 0.47).cgColor); ctx.setLineWidth(6.5); ctx.strokePath()
            ctx.addPath(arm); ctx.setStrokeColor(rgb(0.78, 0.78, 0.8).cgColor); ctx.setLineWidth(4.5); ctx.strokePath()
            ctx.saveGState(); ctx.translateBy(x: 0, y: -1.6)
            ctx.addPath(arm); ctx.setStrokeColor(rgb(1, 1, 1, 0.95).cgColor); ctx.setLineWidth(1.4); ctx.strokePath()
            ctx.restoreGState()

            // Gimbal pivot: two chrome rings.
            for (r, a) in [(CGFloat(15), CGFloat(0.0)), (CGFloat(10), CGFloat(1))] {
                ctx.saveGState(); ctx.addEllipse(in: ell(pivot, r, r * 0.9)); ctx.clip()
                Raster.linearGradient(ctx, from: CGPoint(x: pivot.x - r, y: pivot.y - r), to: CGPoint(x: pivot.x + r, y: pivot.y + r),
                                      colors: a == 0 ? [rgb(1, 1, 1), rgb(0.55, 0.55, 0.57), rgb(0.25, 0.25, 0.27)]
                                                     : [rgb(0.2, 0.2, 0.22), rgb(0.7, 0.7, 0.72), rgb(0.95, 0.95, 0.96)])
                ctx.restoreGState()
            }
            ctx.setFillColor(rgb(0.08, 0.08, 0.09).cgColor); ctx.fillEllipse(in: ell(pivot, 3, 3))

            // Headshell, finger lift and cartridge.
            ctx.saveGState()
            ctx.translateBy(x: head.x, y: head.y); ctx.rotate(by: -0.42)
            ctx.setShadow(offset: CGSize(width: 3, height: 6), blur: 5, color: rgb(0, 0, 0, 0.5).cgColor)
            let shell = CGMutablePath()
            shell.move(to: CGPoint(x: 12, y: -5)); shell.addLine(to: CGPoint(x: -24, y: -8))
            shell.addLine(to: CGPoint(x: -26, y: 8)); shell.addLine(to: CGPoint(x: 12, y: 5)); shell.closeSubpath()
            ctx.addPath(shell); ctx.setFillColor(rgb(0.2, 0.2, 0.21).cgColor); ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.translateBy(x: head.x, y: head.y); ctx.rotate(by: -0.42)
            ctx.setFillColor(rgb(1, 1, 1, 0.25).cgColor); ctx.fill(CGRect(x: -24, y: -7.5, width: 34, height: 1.2))
            ctx.setFillColor(rgb(0.06, 0.06, 0.07).cgColor); ctx.fill(CGRect(x: -20, y: 3, width: 18, height: 9))     // cartridge
            ctx.setFillColor(rgb(0.78, 0.20, 0.16).cgColor); ctx.fill(CGRect(x: -20, y: 9, width: 18, height: 3))     // stylus guard
            ctx.setStrokeColor(rgb(0.75, 0.75, 0.77).cgColor); ctx.setLineWidth(1.6); ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: -24, y: -6)); ctx.addCurve(to: CGPoint(x: -40, y: -16), control1: CGPoint(x: -32, y: -6), control2: CGPoint(x: -36, y: -12))
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    // MARK: - Lighting overlay (multiplied over everything, including the album art)

    private static func lightingOverlay(night: Bool) -> CGImage {
        let img = Raster.image(size: CGSize(width: 960, height: 540), scale: 1) { ctx in
            let r = CGRect(x: 0, y: 0, width: 960, height: 540)
            ctx.setFillColor(NSColor.white.cgColor); ctx.fill(r)
            if night {
                ctx.saveGState(); ctx.clip(to: r)
                let g = CGGradient(colorsSpace: Raster.sRGB, colors: [rgb(1, 1, 1).cgColor, rgb(1, 0.95, 0.9).cgColor,
                                                                    tone(rgb(0.70, 0.58, 0.50), rgb(0.52, 0.64, 0.56), rgb(0.62, 0.46, 0.50), rgb(0.58, 0.59, 0.62)).cgColor] as CFArray,
                                   locations: [0, 0.55, 1])!
                ctx.translateBy(x: 470, y: 330); ctx.scaleBy(x: 1, y: 0.62)
                ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 700,
                                       options: [.drawsAfterEndLocation])
                ctx.restoreGState()
            } else {
                // Soft window-frame shadows from the left.
                ctx.setFillColor(rgb(0.86, 0.83, 0.80).cgColor)
                for i in 0..<3 {
                    let x = CGFloat(40 + i * 150)
                    ctx.addPath(quadPath(CGPoint(x: x, y: 0), CGPoint(x: x + 24, y: 0),
                                         CGPoint(x: x + 260, y: 540), CGPoint(x: x + 236, y: 540)))
                    ctx.fillPath()
                }
                ctx.saveGState(); ctx.clip(to: r)
                Raster.linearGradient(ctx, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 960, y: 540),
                                      colors: [rgb(1, 1, 1, 0), rgb(0.9, 0.88, 0.86, 0.5)])
                ctx.restoreGState()
            }
        }
        return night ? img : Raster.blur(img, radius: 12)
    }

    // MARK: - Helpers

    /// Elliptical radial falloff from `color` at `alpha` to transparent.
    private static func ellipseGlow(_ ctx: CGContext, center: CGPoint, rx: CGFloat, ry: CGFloat, color: NSColor,
                                    alpha: CGFloat, mode: CGBlendMode = .normal) {
        ctx.saveGState()
        ctx.setBlendMode(mode)
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: 1, y: ry / max(rx, 0.01))
        let c = color.usingColorSpace(.sRGB) ?? color
        let g = CGGradient(colorsSpace: Raster.sRGB,
                           colors: [c.withAlphaComponent(alpha).cgColor, c.withAlphaComponent(alpha * 0.45).cgColor,
                                    c.withAlphaComponent(0).cgColor] as CFArray,
                           locations: [0, 0.45, 1])!
        ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: rx, options: [])
        ctx.restoreGState()
    }

    /// Soft shadows under the turntable, stand, lamp and stack.
    private static func contactShadows(config: SceneConfig) -> CGImage {
        let img = Raster.image(size: CGSize(width: plateW, height: plateH), scale: 0.5) { ctx in
            ctx.setFillColor(rgb(0.06, 0.02, 0.0, 0.75).cgColor)
            ctx.fill(CGRect(x: 690, y: 788, width: 575, height: 26))                       // turntable
            ctx.addPath(quadPath(CGPoint(x: 234, y: 786), CGPoint(x: 664, y: 764),
                                 CGPoint(x: 668, y: 792), CGPoint(x: 236, y: 812))); ctx.fillPath()  // stand
            ctx.fillEllipse(in: CGRect(x: lampX - 60, y: 600, width: 150, height: 22))     // lamp foot
            if let top = config.stack?.first {
                let pts = top.corners.map { CGPoint(x: $0[0] * plateW - 10, y: $0[1] * plateH + 12) }
                let p = CGMutablePath(); p.addLines(between: pts); p.closeSubpath()
                ctx.setFillColor(rgb(0.06, 0.02, 0.0, 0.6).cgColor)
                ctx.addPath(p); ctx.fillPath()
            }
        }
        return Raster.blur(img, radius: 7)
    }
}

struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func nextUInt() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func next(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        lo + (hi - lo) * CGFloat(nextUInt() % 1_000_000) / 1_000_000
    }
}
