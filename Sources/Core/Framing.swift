import CoreGraphics

/// How the plate fills a screen: aspect-fill with the focal point centred (as always), and with a
/// zoom above 1 the camera moves in on `content` (the sleeve and deck), never further than fits.
public enum Framing {
    /// `focal` and `content` are normalized, y down. Returns the plate's scale and its origin in
    /// the view (Core Animation, y up).
    public static func layout(plate: CGSize, view: CGSize, focal: CGPoint, content: CGRect, zoom: CGFloat)
        -> (scale: CGFloat, origin: CGPoint) {
        let base = max(view.width / plate.width, view.height / plate.height)
        let fit = min(1 / max(0.01, content.width * 1.06), 1 / max(0.01, content.height * 1.06))
        let z = max(1, min(zoom, fit))
        let s = base * z
        let sw = plate.width * s, sh = plate.height * s
        // Blend from the scene's focal point to the content's centre (a little below it, so the
        // content sits high and the desk below is free for text).
        let k = min(1, (z - 1) / 0.3)
        var fx = focal.x + (content.midX - focal.x) * k
        var fy = focal.y + (content.midY + 0.06 - focal.y) * k
        if z > 1 {
            // Keep the whole content in view (the offset above only where there's room).
            let vw = view.width / sw, vh = view.height / sh   // visible part of the plate, normalized
            fx = vw >= content.width ? min(max(fx, content.maxX - vw / 2), content.minX + vw / 2) : content.midX
            fy = vh >= content.height ? min(max(fy, content.maxY - vh / 2), content.minY + vh / 2) : content.midY
        }
        let ox = min(0, max(view.width - sw, view.width / 2 - fx * sw))
        let oy = min(0, max(view.height - sh, view.height / 2 - (1 - fy) * sh))
        return (s, CGPoint(x: ox, y: oy))
    }

    /// The sleeve plus the deck around the record (and the lower 80% of the painting, when there
    /// is one), normalized, y down.
    public static func content(config: SceneConfig, plate: CGSize, wallArt: CGRect?) -> CGRect {
        let r = config.record
        let cx = r.center[0] * plate.width, cy = r.center[1] * plate.height, rad = r.radiusX * plate.width
        var box = CGRect(x: cx - rad * 1.1, y: cy - rad * 0.9, width: rad * 3.1, height: rad * 1.95)
        for c in config.sleeve?.corners ?? [] {
            box = box.union(CGRect(x: c[0] * plate.width, y: c[1] * plate.height, width: 0, height: 0))
        }
        if let w = wallArt {
            let top = w.minY + w.height * 0.2
            if top < box.minY { box = CGRect(x: box.minX, y: top, width: box.width, height: box.maxY - top) }
        }
        return CGRect(x: box.minX / plate.width, y: box.minY / plate.height,
                      width: box.width / plate.width, height: box.height / plate.height)
    }
}
