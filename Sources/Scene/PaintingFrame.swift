import AppKit

/// A painting hung on the wall: dark wood frame sized to the painting's own shape inside the
/// wall box, a gold lip, faint glass sheen and a small brass plaque (port of the TV's).
enum PaintingFrame {
    /// Margin around the wall box for the frame's shadow.
    static let margin: CGFloat = 40

    /// Rendered for `box` (plate points, y down); the image covers `box` inset by -margin.
    static func render(_ img: CGImage, caption: String?, box: CGRect) -> CGImage {
        let area = box.insetBy(dx: -margin, dy: -margin)
        return Raster.image(size: area.size, scale: 2) { ctx in
            ctx.translateBy(x: -area.minX, y: -area.minY)
            draw(ctx, img: img, caption: caption, box: box)
        }
    }

    private static func draw(_ ctx: CGContext, img: CGImage, caption: String?, box: CGRect) {
        let plaqueH: CGFloat = caption == nil ? 0 : 22
        let t = min(box.width, box.height) * 0.045
        let maxW = box.width - 2 * t, maxH = box.height - 2 * t - plaqueH - 10
        let a = CGFloat(img.width) / CGFloat(img.height)
        let w = min(maxW, maxH * a), h = w / a
        let top = box.minY + (box.height - plaqueH - 10 - (h + 2 * t)) / 2
        let inner = CGRect(x: box.midX - w / 2, y: top + t, width: w, height: h)
        let outer = inner.insetBy(dx: -t, dy: -t)

        // Shadow on the wall.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: t * 0.4, height: t * 0.8), blur: t * 1.6, color: NSColor(white: 0, alpha: 0.55).cgColor)
        ctx.setFillColor(NSColor(srgbRed: 0.16, green: 0.12, blue: 0.09, alpha: 1).cgColor)
        ctx.fill(outer)
        ctx.restoreGState()
        // Dark wood frame.
        ctx.saveGState(); ctx.clip(to: outer)
        Raster.linearGradient(ctx, from: CGPoint(x: outer.minX, y: outer.minY), to: CGPoint(x: outer.maxX, y: outer.maxY),
                              colors: [NSColor(srgbRed: 0.23, green: 0.17, blue: 0.13, alpha: 1),
                                       NSColor(srgbRed: 0.12, green: 0.09, blue: 0.07, alpha: 1),
                                       NSColor(srgbRed: 0.17, green: 0.13, blue: 0.10, alpha: 1)])
        ctx.restoreGState()
        // Gold lip.
        let lip = max(1.5, t * 0.16)
        ctx.saveGState()
        ctx.setLineWidth(lip)
        ctx.addRect(inner.insetBy(dx: -lip / 2, dy: -lip / 2)); ctx.replacePathWithStrokedPath(); ctx.clip()
        Raster.linearGradient(ctx, from: CGPoint(x: inner.minX, y: inner.minY), to: CGPoint(x: inner.maxX, y: inner.maxY),
                              colors: [NSColor(srgbRed: 0.93, green: 0.81, blue: 0.55, alpha: 1),
                                       NSColor(srgbRed: 0.59, green: 0.44, blue: 0.20, alpha: 1),
                                       NSColor(srgbRed: 0.86, green: 0.73, blue: 0.46, alpha: 1)])
        ctx.restoreGState()
        // The painting (images are y-up in CG; the context here is y-down).
        ctx.saveGState()
        ctx.translateBy(x: inner.minX, y: inner.maxY); ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(origin: .zero, size: inner.size))
        ctx.restoreGState()
        // Faint glass sheen.
        ctx.saveGState(); ctx.clip(to: inner)
        Raster.linearGradient(ctx, from: CGPoint(x: inner.minX, y: inner.minY), to: CGPoint(x: inner.maxX, y: inner.maxY),
                              colors: [NSColor(white: 1, alpha: 0.10), NSColor(white: 1, alpha: 0), NSColor(white: 1, alpha: 0.04)])
        ctx.restoreGState()

        guard let caption else { return }
        let font = NSFont(name: "Georgia-Bold", size: 9) ?? NSFont.boldSystemFont(ofSize: 9)
        var text = caption
        let maxText = min(outer.width * 0.8, 300)
        func width(_ s: String) -> CGFloat { NSAttributedString(string: s, attributes: [.font: font]).size().width }
        while width(text) > maxText && text.count > 4 { text.removeLast(2) }
        if text != caption { text = text.trimmingCharacters(in: .whitespaces) + "…" }
        let pw = width(text) + 16
        let plaque = CGRect(x: box.midX - pw / 2, y: outer.maxY + 8, width: pw, height: 15)
        ctx.setFillColor(NSColor(white: 0, alpha: 0.35).cgColor)
        ctx.fill(plaque.offsetBy(dx: 1, dy: 2))
        ctx.saveGState(); ctx.clip(to: plaque)
        Raster.linearGradient(ctx, from: CGPoint(x: plaque.minX, y: plaque.minY), to: CGPoint(x: plaque.maxX, y: plaque.maxY),
                              colors: [NSColor(srgbRed: 0.89, green: 0.76, blue: 0.47, alpha: 1),
                                       NSColor(srgbRed: 0.69, green: 0.54, blue: 0.26, alpha: 1),
                                       NSColor(srgbRed: 0.84, green: 0.71, blue: 0.42, alpha: 1)])
        ctx.restoreGState()
        NSAttributedString(string: text, attributes: [.font: font,
                                                      .foregroundColor: NSColor(srgbRed: 0.19, green: 0.14, blue: 0.07, alpha: 1)])
            .draw(at: CGPoint(x: plaque.minX + 8, y: plaque.minY + 2))
    }
}
