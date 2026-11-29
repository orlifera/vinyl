import AppKit
import QuartzCore

/// Timing of a tonearm move: lift (first 18%), swing (eased), set down (last 18%).
enum ArmMotion {
    static let duration: CFTimeInterval = 1.7
    static let maxLift: CGFloat = 12

    static func state(from: CGFloat, to: CGFloat, t: Double) -> (angle: CGFloat, lift: CGFloat) {
        let t = min(1, max(0, t))
        var swing = min(1, max(0, (t - 0.18) / 0.64))
        swing = swing * swing * (3 - 2 * swing)
        var up = t < 0.18 ? t / 0.18 : t > 0.82 ? (1 - t) / 0.18 : 1
        up = up * up * (3 - 2 * up)
        return (from + (to - from) * CGFloat(swing), maxLift * CGFloat(up))
    }

    /// Big moves (rest ↔ record) are animated; small ones (following the song) aren't.
    static func isBigMove(from: CGFloat, to: CGFloat) -> Bool { abs(to - from) > 0.08 }
}

/// The tonearm, drawn in 3D at its current angle (shadow, counterweight, S-shaped tube, gimbal,
/// headshell): on its rest when paused, on the record while playing, following the song. Only
/// the arm's swing area is drawn, and only when the arm moves; at rest it costs nothing.
final class ArmLayer: CALayer {
    private let arm: DeckGeometry.Arm
    private let recordCenter: CGPoint, recordRadius: CGFloat
    /// Swing area in plate points (y down).
    private let region: CGRect
    private var angle: CGFloat, lift: CGFloat = 0
    private var target: CGFloat
    private var targetPlaying = false
    private var move: (from: CGFloat, start: CFTimeInterval)?
    /// A swing is in progress (and when it started).
    var isMoving: Bool { move != nil }
    var moveStartedAt: CFTimeInterval? { move?.start }
    private var timer: Timer?
    private var suspended = false

    /// `recordCenter` is the record's centre on the plate (y down), `plateHeight` the plate's height.
    init(arm: DeckGeometry.Arm, recordCenter: CGPoint, recordRadius: CGFloat, plateHeight: CGFloat) {
        self.arm = arm
        self.recordCenter = recordCenter
        self.recordRadius = recordRadius
        let reach = arm.length + 40
        region = CGRect(x: arm.ground.x - reach, y: arm.ground.y - arm.pivotHeight - 50,
                        width: 2 * reach, height: arm.pivotHeight + 50 + reach * arm.squash + 30)
        angle = arm.rest
        target = arm.rest
        super.init()
        // Plate container is y up.
        frame = CGRect(x: region.minX, y: plateHeight - region.maxY, width: region.width, height: region.height)
        contentsScale = 2
        needsDisplayOnBoundsChange = true
        actions = RecordLayer.noActions
        setNeedsDisplay()
    }

    override init(layer: Any) {
        let l = layer as! ArmLayer
        arm = l.arm; recordCenter = l.recordCenter; recordRadius = l.recordRadius; region = l.region
        angle = l.angle; target = l.target
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { timer?.invalidate() }

    /// On the record (at `progress` 0…1, nil if unknown) while playing, else on the rest.
    func setTarget(playing: Bool, progress: Double?) {
        let t = playing ? arm.angle(forProgress: progress, recordCenter: recordCenter, recordRadius: recordRadius) : arm.rest
        guard abs(t - target) > 0.0005 else { return }
        // Mid-swing toward the same place (song position ticked on): just retarget; tick() reads it.
        if move != nil, playing == targetPlaying {
            target = t
            return
        }
        target = t
        targetPlaying = playing
        if suspended || !ArmMotion.isBigMove(from: angle, to: t) {
            stop()
            angle = t
            lift = 0
            setNeedsDisplay()
            return
        }
        move = (angle, CACurrentMediaTime())
        if timer == nil {
            let tm = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(tm, forMode: .common)
            timer = tm
        }
    }

    /// Nothing on screen: finish any move at once and stop.
    func setSuspended(_ s: Bool) {
        suspended = s
        if s, move != nil { stop(); angle = target; lift = 0; setNeedsDisplay() }
    }

    private func tick() {
        guard let m = move else { stop(); return }
        let t = (CACurrentMediaTime() - m.start) / ArmMotion.duration
        let s = ArmMotion.state(from: m.from, to: target, t: t)
        angle = s.angle
        lift = s.lift
        if t >= 1 { stop(); angle = target; lift = 0 }
        setNeedsDisplay()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        move = nil
    }

    // MARK: - Drawing (plate points, y down; a port of the TV's SceneView.drawArm)

    private func height(_ u: CGFloat) -> CGFloat {
        let f = max(0, u) / arm.length
        return arm.pivotHeight * (1 - f) + (arm.recordHeight + 3) * f + lift * f
    }

    private func bend(_ u: CGFloat) -> CGFloat {
        0.055 * arm.length * sin(2 * .pi * min(1, max(0, u / (arm.length * 0.86))))
    }

    private func p(_ u: CGFloat, _ v: CGFloat, _ h: CGFloat) -> CGPoint {
        arm.project(angle: angle, u: u, v: v, height: h)
    }

    private static func gray(_ v: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(gray: v, alpha: a) }

    override func draw(in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -region.minX, y: -region.minY)
        let L = arm.length, n = 24
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Shadow on the deck / record.
        let shadow = CGMutablePath()
        for i in 0...n {
            let u = L * CGFloat(i) / CGFloat(n)
            let q = p(u, bend(u), min(height(u), arm.recordHeight))
            let s = CGPoint(x: q.x + 6, y: q.y + 8)
            i == 0 ? shadow.move(to: s) : shadow.addLine(to: s)
        }
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 6, color: Self.gray(0, 0.5))
        ctx.addPath(shadow)
        ctx.setStrokeColor(Self.gray(0, max(0.05, 0.27 - lift * 0.012)))
        ctx.setLineWidth(6)
        ctx.strokePath()
        ctx.restoreGState()

        // Counterweight on a short stub behind the pivot: a ridged drum along the arm's axis.
        let p0 = p(0, 0, arm.pivotHeight), p1 = p(-L * 0.16, 0, arm.pivotHeight + 3)
        ctx.setStrokeColor(Self.gray(0.6)); ctx.setLineWidth(4)
        ctx.move(to: p0); ctx.addLine(to: p1); ctx.strokePath()
        let axis = atan2(p1.y - p0.y, p1.x - p0.x)
        let drumLen = max(14, min(32, 18 + hypot(p1.x - p0.x, p1.y - p0.y) * 0.25))
        ctx.saveGState()
        ctx.translateBy(x: p1.x, y: p1.y); ctx.rotate(by: axis)
        let drum = CGRect(x: -drumLen / 2, y: -14, width: drumLen, height: 28)
        ctx.addPath(CGPath(roundedRect: drum, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.clip()
        let g = CGGradient(colorsSpace: Raster.sRGB, colors: [Self.gray(0.98), Self.gray(0.62), Self.gray(0.84), Self.gray(0.30)] as CFArray,
                           locations: nil)!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: -14), end: CGPoint(x: 0, y: 14), options: [])
        ctx.setFillColor(Self.gray(0, 0.22))
        for k in 0..<6 { ctx.fill(CGRect(x: drum.minX + 3 + CGFloat(k) * (drum.width - 6) / 5, y: -14, width: 1.1, height: 28)) }
        ctx.setFillColor(Self.gray(0.1, 0.85)); ctx.fill(CGRect(x: drum.maxX - 5, y: -14, width: 5, height: 28))
        ctx.restoreGState()

        // Tube: dark edge, body, highlight.
        let tube = CGMutablePath()
        for i in 0...n {
            let u = L * 0.93 * CGFloat(i) / CGFloat(n)
            let q = p(u, bend(u), height(u))
            i == 0 ? tube.move(to: q) : tube.addLine(to: q)
        }
        for (w, c) in [(6.5, Self.gray(0.44)), (4.5, Self.gray(0.79))] as [(CGFloat, CGColor)] {
            ctx.addPath(tube); ctx.setStrokeColor(c); ctx.setLineWidth(w); ctx.strokePath()
        }
        ctx.saveGState(); ctx.translateBy(x: 0, y: -1.4)
        ctx.addPath(tube); ctx.setStrokeColor(Self.gray(1, 0.95)); ctx.setLineWidth(1.4); ctx.strokePath()
        ctx.restoreGState()

        // Gimbal: two chrome rings at the pivot.
        for (r, cols) in [(CGFloat(15), [Self.gray(1), Self.gray(0.55), Self.gray(0.25)]),
                          (CGFloat(10), [Self.gray(0.2), Self.gray(0.7), Self.gray(0.95)])] {
            ctx.saveGState()
            ctx.addEllipse(in: CGRect(x: p0.x - r, y: p0.y - r * 0.9, width: 2 * r, height: 1.8 * r)); ctx.clip()
            let gg = CGGradient(colorsSpace: Raster.sRGB, colors: cols as CFArray, locations: nil)!
            ctx.drawLinearGradient(gg, start: CGPoint(x: p0.x - r, y: p0.y - r), end: CGPoint(x: p0.x + r, y: p0.y + r), options: [])
            ctx.restoreGState()
        }
        ctx.setFillColor(Self.gray(0.08)); ctx.fillEllipse(in: CGRect(x: p0.x - 3, y: p0.y - 3, width: 6, height: 6))

        // Headshell, cartridge, stylus guard, finger lift.
        let hs = L * 0.93, he = L + 6, w: CGFloat = 8, b = bend(hs)
        let shell = CGMutablePath()
        shell.addLines(between: [p(hs, b - w, height(hs) + 1), p(he, b - w + 3, height(he) + 1),
                                 p(he, b + w - 1, height(he) + 1), p(hs, b + w, height(hs) + 1)])
        shell.closeSubpath()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 2, height: 4), blur: 4, color: Self.gray(0, 0.47))
        ctx.addPath(shell); ctx.setFillColor(Self.gray(0.19)); ctx.fillPath()
        ctx.restoreGState()
        let c0 = p(he - 16, b, height(he) - 2), c1 = p(he - 2, b, height(he) - 2)
        ctx.setLineCap(.butt)
        ctx.setStrokeColor(Self.gray(0.06)); ctx.setLineWidth(9)
        ctx.move(to: c0); ctx.addLine(to: c1); ctx.strokePath()
        ctx.setStrokeColor(CGColor(srgbRed: 0.78, green: 0.2, blue: 0.16, alpha: 1)); ctx.setLineWidth(3)
        ctx.move(to: CGPoint(x: c0.x, y: c0.y + 4.5)); ctx.addLine(to: CGPoint(x: c1.x, y: c1.y + 4.5)); ctx.strokePath()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(Self.gray(0.75)); ctx.setLineWidth(1.6)
        ctx.move(to: p(he - 6, b - w - 2, height(he) + 2)); ctx.addLine(to: p(he + 4, b - w - 12, height(he) + 9)); ctx.strokePath()
        ctx.restoreGState()
    }
}
