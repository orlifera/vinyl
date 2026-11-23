import AppKit
import QuartzCore

/// Record assembly:
///   root     – placed at the record center; in-plane rotation (tiltDeg)
///     tilt     – X-axis tilt + perspective that turns the circle into the plate's ellipse
///       disc     – pre-rendered vinyl texture; rotates
///         label    – circular album art (+ scene tint); rotates with the disc
///       sheen    – static highlight (reflections don't rotate with the record)
///     spindle  – stays upright (not tilted), so it reads as a pin
final class RecordLayer {
    let root = CALayer()
    let tilt = CALayer()
    let disc = CALayer()
    let label = CALayer()
    let sheen = CAGradientLayer()
    let spindle = CALayer()

    init(config: RecordConfig, space: PlateSpace, texture: CGImage, labelImage: CGImage, tint: TintConfig?) {
        let rx = config.radiusX * space.size.width
        let ry = config.radiusY * space.size.height
        let r = rx
        let labelR = r * (config.labelRatio ?? 0.33)
        let size = CGSize(width: 2 * r, height: 2 * r)

        root.bounds = CGRect(origin: .zero, size: size)
        root.position = space.point(config.center)
        root.transform = CATransform3DMakeRotation(-CGFloat(config.tiltDeg ?? 0) * .pi / 180, 0, 0, 1)
        root.actions = Self.noActions

        tilt.frame = root.bounds
        tilt.actions = Self.noActions
        let squash = min(1, ry / rx)
        if squash < 0.995 {
            // Lean the far edge away. Orthographic, so the projection is exactly the
            // configured ellipse (matches the platter and the calibration outline).
            tilt.transform = CATransform3DMakeRotation(-acos(squash), 1, 0, 0)
        }
        root.addSublayer(tilt)

        disc.frame = root.bounds
        disc.contents = texture
        disc.actions = Self.noActions
        tilt.addSublayer(disc)

        label.frame = CGRect(x: r - labelR, y: r - labelR, width: 2 * labelR, height: 2 * labelR)
        label.cornerRadius = labelR
        label.masksToBounds = true
        label.contents = labelImage
        label.contentsGravity = .resizeAspectFill
        label.actions = Self.noActions
        if let tintLayer = TintLayer.make(tint, frame: label.bounds) { label.addSublayer(tintLayer) }
        disc.addSublayer(label)

        // Two opposing soft highlights; the light comes from the top-left.
        sheen.type = .conic
        sheen.frame = root.bounds
        sheen.startPoint = CGPoint(x: 0.5, y: 0.5)
        sheen.endPoint = CGPoint(x: 0.5, y: 0)
        let w = { (a: CGFloat) in NSColor(white: 1, alpha: a).cgColor }
        sheen.colors = [w(0), w(0.0), w(0.13), w(0.02), w(0), w(0), w(0.0), w(0.09), w(0.015), w(0), w(0)]
        sheen.locations = [0, 0.03, 0.10, 0.16, 0.22, 0.5, 0.53, 0.60, 0.66, 0.72, 1]
        let mask = CAShapeLayer()
        mask.frame = root.bounds
        let path = CGMutablePath()
        path.addEllipse(in: root.bounds.insetBy(dx: r * 0.015, dy: r * 0.015))
        path.addEllipse(in: label.frame.insetBy(dx: -r * 0.02, dy: -r * 0.02))
        mask.path = path
        mask.fillRule = .evenOdd
        sheen.mask = mask
        sheen.actions = Self.noActions
        tilt.addSublayer(sheen)

        // Spindle: a small upright pin at the projected center.
        let sp = max(5, r * 0.022)
        let pinH = squash < 0.995 ? sp * 2.4 : sp * 2
        spindle.bounds = CGRect(x: 0, y: 0, width: 2 * sp, height: pinH)
        spindle.anchorPoint = CGPoint(x: 0.5, y: squash < 0.995 ? sp / pinH : 0.5)
        spindle.position = CGPoint(x: r, y: r)
        spindle.contents = squash < 0.995 ? Self.pinImage() : Self.spindleImage()
        spindle.shadowOpacity = 0.5
        spindle.shadowRadius = 2
        spindle.shadowOffset = CGSize(width: 1, height: -2)
        spindle.actions = Self.noActions
        root.addSublayer(spindle)
    }

    func setLabel(_ image: CGImage, animated: Bool) {
        Self.crossfade(label, to: image, animated: animated)
    }

    /// Fade a layer's contents to a new image (track change).
    static func crossfade(_ layer: CALayer, to image: CGImage, animated: Bool, duration: CFTimeInterval = 0.4) {
        if animated, let old = layer.contents {
            let fade = CABasicAnimation(keyPath: "contents")
            fade.fromValue = old
            fade.toValue = image
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "crossfade")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        CATransaction.commit()
    }

    static let noActions: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "contents": NSNull(),
        "opacity": NSNull(), "sublayerTransform": NSNull(),
    ]

    /// Side view of the spindle for perspective scenes.
    private static func pinImage() -> CGImage {
        Raster.image(size: CGSize(width: 20, height: 24), scale: 3) { ctx in
            ctx.addPath(CGPath(roundedRect: CGRect(x: 3, y: 0, width: 14, height: 22), cornerWidth: 7, cornerHeight: 5, transform: nil))
            ctx.clip()
            Raster.linearGradient(ctx, from: CGPoint(x: 3, y: 0), to: CGPoint(x: 17, y: 0),
                                  colors: [NSColor(white: 0.45, alpha: 1), NSColor(white: 1, alpha: 1),
                                           NSColor(white: 0.6, alpha: 1), NSColor(white: 0.3, alpha: 1)])
        }
    }

    private static func spindleImage() -> CGImage {
        Raster.image(size: CGSize(width: 40, height: 40), scale: 2) { ctx in
            let r = CGRect(x: 0, y: 0, width: 40, height: 40)
            ctx.addEllipse(in: r); ctx.clip()
            Raster.radialGradient(ctx, center: CGPoint(x: 14, y: 13), radius: 26,
                                  colors: [NSColor(white: 1, alpha: 1), NSColor(white: 0.62, alpha: 1),
                                           NSColor(white: 0.35, alpha: 1)])
        }
    }
}

/// Drives the disc rotation like a real platter: eases up to 33⅓ rpm on play,
/// coasts down on pause. While ramping it uses a display link (≤60 fps); at
/// steady speed it hands off to an infinite CABasicAnimation so the app does no
/// per-frame work.
final class SpinController: NSObject {
    static let rpm: Double = 100.0 / 3.0
    static let omega: Double = 2 * .pi * rpm / 60          // rad/s
    static let spinUp: Double = 0.8
    static let spinDown: Double = 1.2
    private static let animKey = "spin"

    private let layer: CALayer
    private weak var host: NSView?
    private var link: CADisplayLink?

    /// Angle in CA convention (counter-clockwise positive). Records turn clockwise,
    /// so velocity is negative while playing.
    private var angle: Double = 0
    private var velocity: Double = 0
    private var ramp: (from: Double, to: Double, start: CFTimeInterval, duration: Double)?
    private var steadyStart: (angle: Double, time: CFTimeInterval)?
    private var lastTick: CFTimeInterval = 0
    private var tickCount = 0

    private(set) var isSpinning = false

    init(layer: CALayer, host: NSView) {
        self.layer = layer
        self.host = host
    }

    deinit { link?.invalidate() }

    /// Screen asleep/locked or the desktop is covered: freeze in place, no work at all.
    private(set) var isSuspended = false

    func setSuspended(_ s: Bool) {
        guard s != isSuspended else { return }
        isSuspended = s
        let now = CACurrentMediaTime()
        if s {
            leaveSteady(at: now)
            ramp = nil
            stopLink()
            velocity = 0
            Self.trace("suspended")
        } else {
            Self.trace("resumed")
            if isSpinning {
                velocity = -Self.omega
                startSteady(at: now)
            }
        }
    }

    func setSpinning(_ on: Bool, animated: Bool = true) {
        guard on != isSpinning || !animated else { return }
        isSpinning = on
        if isSuspended { return }          // applied on resume
        let now = CACurrentMediaTime()
        let target = on ? -Self.omega : 0

        leaveSteady(at: now)

        guard animated else {
            ramp = nil
            velocity = target
            stopLink()
            if on { startSteady(at: now) }
            return
        }
        if velocity == target {
            if on { startSteady(at: now) }
            return
        }
        ramp = (velocity, target, now, on ? Self.spinUp : Self.spinDown)
        Self.trace("ramp start -> \(on ? "on" : "off")")
        lastTick = now
        tickCount = 0
        startLink()
    }

    /// Leave the free-running animation; continue from where it visually is.
    private func leaveSteady(at now: CFTimeInterval) {
        guard let s = steadyStart else { return }
        angle = s.angle - Self.omega * (now - s.time)
        angle = angle.truncatingRemainder(dividingBy: 2 * .pi)
        layer.removeAnimation(forKey: Self.animKey)
        steadyStart = nil
        velocity = -Self.omega
        apply()
    }

    private func startSteady(at now: CFTimeInterval) {
        apply()
        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = angle
        anim.toValue = angle - 2 * .pi
        anim.duration = 2 * .pi / Self.omega
        anim.repeatCount = .infinity
        anim.isRemovedOnCompletion = false
        anim.beginTime = layer.convertTime(now, from: nil)
        layer.add(anim, forKey: Self.animKey)
        Self.trace("steady spin (animation handoff)")
        steadyStart = (angle, now)
    }

    private func startLink() {
        if link == nil, let host {
            let l = host.displayLink(target: self, selector: #selector(tick(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common)
            link = l
        }
        link?.isPaused = false
    }

    private func stopLink() {
        if link?.isPaused == false { Self.trace("display link paused") }
        link?.isPaused = true
    }

    static let tracing = ProcessInfo.processInfo.environment["VINYL_TRACE_SPIN"] != nil
    static func trace(_ s: String) { if tracing { NSLog("Vinyl spin: %@", s) } }

    @objc private func tick(_ l: CADisplayLink) {
        guard let r = ramp else { stopLink(); return }
        let now = CACurrentMediaTime()
        let dt = min(0.1, max(0, now - lastTick))
        lastTick = now
        tickCount += 1
        let p = min(1, (now - r.start) / r.duration)
        let e = p * p * (3 - 2 * p)                       // smoothstep
        let v = r.from + (r.to - r.from) * e
        angle += 0.5 * (velocity + v) * dt
        angle = angle.truncatingRemainder(dividingBy: 2 * .pi)
        velocity = v
        apply()
        if p >= 1 {
            Self.trace(String(format: "ramp end after %.2fs, %d frames", now - r.start, tickCount))
            ramp = nil
            velocity = r.to
            stopLink()
            if r.to != 0 { startSteady(at: now) }
        }
    }

    private func apply() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        CATransaction.commit()
    }

    func invalidate() {
        link?.invalidate()
        link = nil
    }
}
