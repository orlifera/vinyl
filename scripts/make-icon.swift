// Draws the app icon and writes Resources/AppIcon.icns.
//   swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func grad(_ cols: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: cols as CFArray, locations: locs)!
}

// Tile: macOS grid is an 824 pt rounded square centered in 1024.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: c(0, 0, 0, 0.35))
ctx.addPath(tilePath); ctx.setFillColor(c(0.9, 0.6, 0.3)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
// Warm amber wall light, top-right to bottom-left.
ctx.drawLinearGradient(grad([c(1.0, 0.80, 0.52), c(0.93, 0.55, 0.26), c(0.55, 0.25, 0.11)], [0, 0.55, 1]),
                       start: CGPoint(x: 900, y: 924), end: CGPoint(x: 150, y: 100), options: [])
// Soft lamp glow.
ctx.drawRadialGradient(grad([c(1, 0.93, 0.75, 0.55), c(1, 0.9, 0.7, 0)]),
                       startCenter: CGPoint(x: 820, y: 840), startRadius: 0,
                       endCenter: CGPoint(x: 820, y: 840), endRadius: 420, options: [])

// Record.
let center = CGPoint(x: 470, y: 470), R: CGFloat = 330
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 10, height: -22), blur: 40, color: c(0.2, 0.06, 0, 0.55))
ctx.addEllipse(in: CGRect(x: center.x - R, y: center.y - R, width: 2 * R, height: 2 * R))
ctx.setFillColor(c(0.06, 0.06, 0.07)); ctx.fillPath()
ctx.restoreGState()
// Grooves.
var r = R - 14
var i = 0
while r > R * 0.38 {
    ctx.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
    ctx.setStrokeColor(c(1, 1, 1, i % 7 == 0 ? 0.10 : 0.035)); ctx.setLineWidth(i % 7 == 0 ? 2.5 : 1.2)
    ctx.strokePath()
    r -= 7; i += 1
}
// Sheen: two opposite light wedges.
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: center.x - R + 6, y: center.y - R + 6, width: 2 * R - 12, height: 2 * R - 12)); ctx.clip()
for (a0, alpha) in [(CGFloat.pi * 0.62, 0.22), (CGFloat.pi * 1.62, 0.14)] {
    ctx.move(to: center)
    ctx.addArc(center: center, radius: R, startAngle: a0, endAngle: a0 + 0.32, clockwise: false)
    ctx.closePath()
    ctx.setFillColor(c(1, 1, 1, CGFloat(alpha)))
    ctx.fillPath()
}
ctx.restoreGState()
// Label.
let L = R * 0.34
ctx.addEllipse(in: CGRect(x: center.x - L, y: center.y - L, width: 2 * L, height: 2 * L))
ctx.saveGState(); ctx.clip()
ctx.drawLinearGradient(grad([c(0.98, 0.42, 0.16), c(0.82, 0.22, 0.08)]),
                       start: CGPoint(x: center.x - L, y: center.y + L), end: CGPoint(x: center.x + L, y: center.y - L), options: [])
ctx.restoreGState()
ctx.addEllipse(in: CGRect(x: center.x - 14, y: center.y - 14, width: 28, height: 28))
ctx.setFillColor(c(0.92, 0.9, 0.86)); ctx.fillPath()

// Tonearm: pivot top-right, arm down onto the record.
let pivot = CGPoint(x: 800, y: 790)
let head = CGPoint(x: 640, y: 330)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 8, height: -14), blur: 18, color: c(0.2, 0.06, 0, 0.5))
ctx.setLineCap(.round)
ctx.setStrokeColor(c(0.86, 0.86, 0.88)); ctx.setLineWidth(26)
ctx.move(to: pivot)
ctx.addCurve(to: head, control1: CGPoint(x: 800, y: 600), control2: CGPoint(x: 700, y: 430))
ctx.strokePath()
ctx.restoreGState()
ctx.setLineCap(.round)
ctx.setStrokeColor(c(1, 1, 1, 0.6)); ctx.setLineWidth(7)
ctx.move(to: CGPoint(x: pivot.x - 6, y: pivot.y))
ctx.addCurve(to: CGPoint(x: head.x - 6, y: head.y + 4), control1: CGPoint(x: 794, y: 600), control2: CGPoint(x: 694, y: 430))
ctx.strokePath()
// Headshell.
ctx.saveGState()
ctx.translateBy(x: head.x, y: head.y); ctx.rotate(by: 0.62)
ctx.addPath(CGPath(roundedRect: CGRect(x: -26, y: -46, width: 52, height: 78), cornerWidth: 10, cornerHeight: 10, transform: nil))
ctx.setFillColor(c(0.15, 0.15, 0.16)); ctx.fillPath()
ctx.addPath(CGPath(roundedRect: CGRect(x: -16, y: -40, width: 32, height: 30), cornerWidth: 5, cornerHeight: 5, transform: nil))
ctx.setFillColor(c(1, 0.5, 0.12)); ctx.fillPath()
ctx.restoreGState()
// Pivot base.
ctx.addEllipse(in: CGRect(x: pivot.x - 62, y: pivot.y - 62, width: 124, height: 124))
ctx.setFillColor(c(0.78, 0.78, 0.8)); ctx.fillPath()
ctx.drawRadialGradient(grad([c(1, 1, 1), c(0.6, 0.6, 0.63)]), startCenter: CGPoint(x: pivot.x - 14, y: pivot.y + 14),
                       startRadius: 0, endCenter: pivot, endRadius: 44, options: [])
ctx.restoreGState()

// Write iconset.
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let master = ctx.makeImage()!
for (pt, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
    for s in scales {
        let px = pt * s
        let small = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        small.interpolationQuality = .high
        small.draw(master, in: CGRect(x: 0, y: 0, width: px, height: px))
        let rep = NSBitmapImageRep(cgImage: small.makeImage()!)
        let name = "icon_\(pt)x\(pt)\(s == 2 ? "@2x" : "").png"
        try! rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
print(iconset.path)
