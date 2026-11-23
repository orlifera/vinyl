import AppKit
import QuartzCore
import CoreImage

/// Album sleeve warped onto four plate corners with a projective transform.
///   root  – homography + contact shadow
///     art     – album art
///     tint    – multiply with the scene's light color
///     shade   – soft left-to-right light falloff (matte finish)
///     gloss   – glossy glint + sparkles (After Hours)
final class SleeveLayer {
    /// Local size before the homography. Large so shadows/insets are in sane units.
    static let localSize: CGFloat = 1000

    let root = CALayer()
    let art = CALayer()

    init(config: QuadConfig, space: PlateSpace, image: CGImage, tint: TintConfig?) {
        let s = Self.localSize
        let bounds = CGRect(x: 0, y: 0, width: s, height: s)
        root.anchorPoint = .zero
        root.bounds = bounds
        root.position = .zero
        root.actions = RecordLayer.noActions

        art.frame = bounds
        art.contents = image
        art.contentsGravity = .resizeAspectFill
        art.masksToBounds = true
        art.actions = RecordLayer.noActions
        root.addSublayer(art)

        if let t = TintLayer.make(tint, frame: bounds) { root.addSublayer(t) }

        if let f = config.falloff, f > 0 {
            let shade = CAGradientLayer()
            shade.frame = bounds
            shade.startPoint = CGPoint(x: 0, y: 0.7)
            shade.endPoint = CGPoint(x: 1, y: 0.3)
            shade.colors = [NSColor(white: 1, alpha: f * 0.25).cgColor,
                            NSColor(white: 0, alpha: 0).cgColor,
                            NSColor(white: 0, alpha: f).cgColor]
            shade.locations = [0, 0.4, 1]
            root.addSublayer(shade)
        }

        if let g = config.gloss, g > 0 {
            let glint = CAGradientLayer()
            glint.frame = bounds
            glint.startPoint = CGPoint(x: 0, y: 1)
            glint.endPoint = CGPoint(x: 1, y: 0)
            let w = { (a: Double) in NSColor(white: 1, alpha: a * g).cgColor }
            glint.colors = [w(0), w(0.0), w(0.22), w(0.05), w(0), w(0.12), w(0)]
            glint.locations = [0, 0.22, 0.30, 0.36, 0.55, 0.62, 0.75]
            root.addSublayer(glint)

            let sparkle = CALayer()
            sparkle.frame = bounds
            sparkle.contents = Self.sparkles
            sparkle.opacity = Float(g) * 0.7
            root.addSublayer(sparkle)
        }

        if config.shadow ?? true {
            root.shadowPath = CGPath(rect: bounds, transform: nil)
            root.shadowOpacity = 0.5
            root.shadowRadius = 22
            root.shadowOffset = CGSize(width: 10, height: -16)
        }
        setCorners(config.corners, space: space)
    }

    func setImage(_ image: CGImage, animated: Bool) {
        RecordLayer.crossfade(art, to: image, animated: animated)
    }

    /// Corners are normalized, y-down, ordered TL, TR, BR, BL.
    func setCorners(_ corners: [[Double]], space: PlateSpace) {
        guard corners.count == 4 else { return }
        let tl = space.point(corners[0]), tr = space.point(corners[1])
        let br = space.point(corners[2]), bl = space.point(corners[3])
        // In CA (y up) local (0,0) is bottom-left of the contents.
        root.transform = Homography.transform(mapping: CGSize(width: Self.localSize, height: Self.localSize),
                                              to: [bl, br, tr, tl])
    }

    /// A few star-shaped glints along the glossy band.
    private static let sparkles: CGImage = {
        Raster.image(size: CGSize(width: 500, height: 500), scale: 2) { ctx in
            let spots: [(CGFloat, CGFloat, CGFloat)] = [(120, 330, 4), (175, 282, 2.5), (238, 214, 5),
                                                        (292, 170, 2), (340, 128, 3.5), (205, 255, 1.8)]
            for (x, y, r) in spots {
                Raster.radialGradient(ctx, center: CGPoint(x: x, y: y), radius: r * 2.2,
                                      colors: [NSColor(white: 1, alpha: 0.9), NSColor(white: 1, alpha: 0)])
                ctx.setStrokeColor(NSColor(white: 1, alpha: 0.35).cgColor)
                ctx.setLineWidth(0.6)
                ctx.move(to: CGPoint(x: x - r * 3, y: y)); ctx.addLine(to: CGPoint(x: x + r * 3, y: y))
                ctx.move(to: CGPoint(x: x, y: y - r * 3)); ctx.addLine(to: CGPoint(x: x, y: y + r * 3))
                ctx.strokePath()
            }
        }
    }()
}

/// Multiplies whatever is below it (within its parent) by the scene's light color.
enum TintLayer {
    static func make(_ tint: TintConfig?, frame: CGRect) -> CALayer? {
        guard let tint, tint.amount > 0, let c = NSColor(hex: tint.color) else { return nil }
        let a = CGFloat(min(1, tint.amount))
        // mix(white, color, amount), multiplied in.
        let mixed = NSColor(srgbRed: 1 - a + a * c.redComponent, green: 1 - a + a * c.greenComponent,
                            blue: 1 - a + a * c.blueComponent, alpha: 1)
        let l = CALayer()
        l.frame = frame
        l.backgroundColor = mixed.cgColor
        l.compositingFilter = CIFilter(name: "CIMultiplyBlendMode")
        l.actions = RecordLayer.noActions
        return l
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

enum Homography {
    /// CATransform3D that maps the rect (0,0)-(size) onto quad q
    /// where q = [p(0,0), p(w,0), p(w,h), p(0,h)].
    static func transform(mapping size: CGSize, to q: [CGPoint]) -> CATransform3D {
        let x0 = Double(q[0].x), y0 = Double(q[0].y)
        let x1 = Double(q[1].x), y1 = Double(q[1].y)
        let x2 = Double(q[2].x), y2 = Double(q[2].y)
        let x3 = Double(q[3].x), y3 = Double(q[3].y)

        var a, b, c, d, e, f, g, h: Double
        let sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3
        if abs(sx) < 1e-9 && abs(sy) < 1e-9 {
            a = x1 - x0; b = x3 - x0; c = x0
            d = y1 - y0; e = y3 - y0; f = y0
            g = 0; h = 0
        } else {
            let dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2
            let den = dx1 * dy2 - dx2 * dy1
            g = (sx * dy2 - dx2 * sy) / den
            h = (dx1 * sy - sx * dy1) / den
            a = x1 - x0 + g * x1; b = x3 - x0 + h * x3; c = x0
            d = y1 - y0 + g * y1; e = y3 - y0 + h * y3; f = y0
        }
        // Unit square -> local size.
        let w = Double(size.width), hh = Double(size.height)
        a /= w; d /= w; g /= w
        b /= hh; e /= hh; h /= hh

        var t = CATransform3DIdentity
        t.m11 = CGFloat(a); t.m12 = CGFloat(d); t.m13 = 0; t.m14 = CGFloat(g)
        t.m21 = CGFloat(b); t.m22 = CGFloat(e); t.m23 = 0; t.m24 = CGFloat(h)
        t.m31 = 0;          t.m32 = 0;          t.m33 = 1; t.m34 = 0
        t.m41 = CGFloat(c); t.m42 = CGFloat(f); t.m43 = 0; t.m44 = 1
        return t
    }
}
