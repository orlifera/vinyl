import CoreGraphics
import Foundation

/// A colour written as "#RRGGBB" (the "#" is optional), as red, green and blue from 0 to 1.
public struct HexColor: Equatable {
    public var red, green, blue: Double

    public init?(_ hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        red = Double((v >> 16) & 0xFF) / 255
        green = Double((v >> 8) & 0xFF) / 255
        blue = Double(v & 0xFF) / 255
    }

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public extension TintConfig {
    /// The colour to multiply album art by: white mixed with the scene's light colour by `amount` (at most 1).
    /// nil when there is nothing to tint with.
    var multiplier: HexColor? {
        guard amount > 0, let c = HexColor(color) else { return nil }
        let a = min(1, amount)
        return HexColor(red: 1 - a + a * c.red, green: 1 - a + a * c.green, blue: 1 - a + a * c.blue)
    }
}

/// The perspective that puts a flat picture onto four points (the sleeve leaning against the wall).
public enum Homography {
    /// x' = (a·x + b·y + c) / (g·x + h·y + 1), y' = (d·x + e·y + f) / (g·x + h·y + 1).
    public struct Matrix: Equatable {
        public var a, b, c, d, e, f, g, h: Double

        /// Where the matrix sends a point.
        public func apply(_ p: CGPoint) -> CGPoint {
            let x = Double(p.x), y = Double(p.y), w = g * x + h * y + 1
            return CGPoint(x: (a * x + b * y + c) / w, y: (d * x + e * y + f) / w)
        }
    }

    /// The matrix that maps the rect (0,0)-(size) onto quad q
    /// where q = [p(0,0), p(w,0), p(w,h), p(0,h)].
    public static func matrix(mapping size: CGSize, to q: [CGPoint]) -> Matrix {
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
        return Matrix(a: a, b: b, c: c, d: d, e: e, f: f, g: g, h: h)
    }
}
