import AppKit
import QuartzCore
import CoreImage

/// Hosts one scene's layer tree. All scene layers live in `plate`, a container in
/// plate coordinates (1920 wide); aspect-fill + focal point is applied once to it.
///
/// Layer order (bottom to top): background, sleeve, plinth, record (+ static sheen),
/// stack (After Hours), foregrounds, lighting; then screen-space vignette and grain.
/// With `hideBackground` only the sleeve, turntable and stack are drawn, on clear.
final class SceneView: NSView {
    private let plate = CALayer()
    private let vignette = CAGradientLayer()
    private let grain = CALayer()
    private var stackHolders: [CALayer] = []   // wrap stack sleeves for the push animation
    private var grainKey = ""
    private var space = PlateSpace(aspect: 16.0 / 9.0)
    private var config: SceneConfig?
    private(set) var sceneID: SceneID?
    private var record: RecordLayer?
    private var sleeve: SleeveLayer?
    private var stack: [SleeveLayer] = []      // index 0 = top of the pile
    private var spin: SpinController?
    private var plates: ScenePlates?

    private var artwork: CGImage?
    private var history: [CGImage] = []
    private var wantsSpin = false
    private var lowPowerPause = false
    private var suspended = false
    private(set) var hideBackground = false
    /// Camera zoom toward the turntable (1 = the whole scene), and what to keep in view.
    private var zoom: CGFloat = 1
    /// Detailed room scenes: the moving tonearm, and where it should be.
    private var armLayer: ArmLayer?
    /// Detailed room scenes: the volume fader's cap, and the volume it shows (nil = unknown).
    private let faderCap = CALayer()
    private var deck: DeckGeometry?
    /// Room scenes with paintings: the framed painting (shared image, nil = none yet) over the
    /// scene's original wall picture, which shows when there's no painting.
    private let paintingLayer = CALayer()
    /// Song, progress and lyrics, in screen space over everything.
    let captions = CaptionLayer()
    private var wallFallbackLayer: CALayer?
    private var paintingImage: CGImage?
    private var volume: Double?
    private var armPlaying = false
    private var armProgress: Double?
    private var content = CGRect(x: 0, y: 0, width: 1, height: 1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true          // multiply tint on album art
        layerContentsRedrawPolicy = .never
        layer?.backgroundColor = NSColor.black.cgColor
        plate.anchorPoint = .zero
        plate.actions = RecordLayer.noActions
        plate.masksToBounds = true
        layer?.addSublayer(plate)

        vignette.type = .radial
        vignette.startPoint = CGPoint(x: 0.5, y: 0.5)
        vignette.endPoint = CGPoint(x: 1.2, y: 1.2)
        vignette.actions = RecordLayer.noActions
        layer?.addSublayer(vignette)

        grain.actions = RecordLayer.noActions
        layer?.addSublayer(grain)
        layer?.addSublayer(captions)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    func load(scene id: SceneID, config override: SceneConfig? = nil) {
        spin?.invalidate()
        plate.sublayers?.forEach { $0.removeFromSuperlayer() }
        sleeve = nil
        record = nil
        armLayer = nil
        deck = nil
        wallFallbackLayer = nil
        stack = []
        stackHolders = []

        let config = override ?? SceneConfig.load(id)
        self.config = config
        space = PlateSpace(aspect: config.aspect ?? 16.0 / 9.0)
        // A geometry-only reload (calibration) keeps the plates it already has.
        let plates = (override != nil && sceneID == id ? self.plates : nil)
            ?? PlaceholderPlates.plates(for: id, config: config)
        self.plates = plates
        self.sceneID = id
        let wall = SceneStyle.paintings && SceneFeatures.deckExtrasAvailable(scene: id, hideBackground: hideBackground,
                                                                            isPhoto: plates.isPhoto)
            ? PlaceholderPlates.deskDeckGeometry.wallArt : nil
        content = Framing.content(config: config, plate: space.size, wallArt: wall)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.bounds = CGRect(origin: .zero, size: space.size)

        layer?.backgroundColor = hideBackground ? NSColor.clear.cgColor : NSColor.black.cgColor
        if !hideBackground {
            add(image: plates.background, frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        if SceneStyle.paintings, !hideBackground, !plates.isPhoto, id.isPerspective {
            if let w = plates.wallFallback { wallFallbackLayer = add(image: w.image, frame: w.frame) }
            let box = PlaceholderPlates.deskDeckGeometry.wallArt.insetBy(dx: -PaintingFrame.margin, dy: -PaintingFrame.margin)
            paintingLayer.frame = space.rect(CGRect(x: box.minX / space.size.width, y: box.minY / space.size.height,
                                                    width: box.width / space.size.width, height: box.height / space.size.height))
            paintingLayer.actions = RecordLayer.noActions
            plate.addSublayer(paintingLayer)
            showPainting(animated: false)
        }

        if let s = config.sleeve {
            let layer = SleeveLayer(config: s, space: space, image: artwork ?? plates.placeholderSleeve, tint: config.tint)
            plate.addSublayer(layer.root)
            sleeve = layer
        }
        if hideBackground, let c = plates.cutout {
            add(image: c.image, frame: c.frame)
        } else if let p = plates.plinth {
            add(image: p.image, frame: p.frame)
        }

        let rec = RecordLayer(config: config.record, space: space, texture: plates.recordTexture,
                              labelImage: artwork ?? plates.placeholderLabel, tint: config.tint)
        plate.addSublayer(rec.root)
        record = rec
        if let d = plates.deck, !hideBackground {
            deck = d
            faderCap.contents = Self.faderCapImage
            faderCap.bounds = CGRect(x: 0, y: 0, width: 14, height: 11)
            plate.addSublayer(faderCap)
            placeFaderCap(animated: false)
        }


        addStack(config.stack ?? [], config: config)

        for f in plates.foregrounds { add(image: f.image, frame: f.frame) }
        if let deck = plates.deck, !hideBackground {
            let r = config.record
            let arm = ArmLayer(arm: deck.arm,
                               recordCenter: CGPoint(x: r.center[0] * space.size.width, y: r.center[1] * space.size.height),
                               recordRadius: r.radiusX * space.size.width, plateHeight: space.size.height)
            arm.setSuspended(true)                  // start in place, no swing on load
            arm.setTarget(playing: armPlaying, progress: armProgress)
            arm.setSuspended(suspended)
            plate.addSublayer(arm)
            armLayer = arm
        }
        if !hideBackground, let l = plates.lighting {
            add(image: l.image, frame: l.frame, filter: plates.lightingFilter)
        }

        let v = hideBackground ? 0 : CGFloat(config.vignette ?? 0.2)
        vignette.colors = [NSColor(white: 0, alpha: 0).cgColor, NSColor(white: 0, alpha: 0).cgColor,
                           NSColor(white: 0, alpha: v * 0.6).cgColor, NSColor(white: 0, alpha: v).cgColor]
        vignette.locations = [0, 0.45, 0.75, 1]
        vignette.isHidden = v <= 0
        let g = hideBackground ? 0 : Float(config.grain ?? 0.5)
        grain.opacity = g
        grain.isHidden = g <= 0
        CATransaction.commit()
        layoutOverlays()

        layoutPlate()
        let s = SpinController(layer: rec.disc, host: self)
        spin = s
        s.setSpinning(shouldSpin, animated: false)
        s.setSuspended(suspended)
    }

    /// After Hours stack. Bottom-most first so index 0 ends up on top.
    private func addStack(_ quads: [QuadConfig], config: SceneConfig) {
        var built: [SleeveLayer] = []
        var holders: [CALayer] = []
        for (i, q) in quads.enumerated().reversed() {
            let l = SleeveLayer(config: q, space: space, image: stackImage(i), tint: config.tint)
            let holder = CALayer()
            holder.frame = plate.bounds
            holder.actions = RecordLayer.noActions
            holder.addSublayer(l.root)
            plate.addSublayer(holder)
            built.insert(l, at: 0)
            holders.insert(holder, at: 0)
        }
        stack = built
        stackHolders = holders
    }

    /// The framed painting from PaintingFrame.render (nil: the original wall picture).
    func setPainting(_ framed: CGImage?) {
        paintingImage = framed
        showPainting(animated: !suspended)
    }

    private func showPainting(animated: Bool) {
        if animated, paintingLayer.contents != nil || paintingImage != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 1.2
            paintingLayer.add(fade, forKey: "fade")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        paintingLayer.contents = paintingImage
        wallFallbackLayer?.isHidden = paintingImage != nil
        CATransaction.commit()
    }

    /// Output volume 0…1 (nil if unknown) for the fader cap.
    func setVolume(_ level: Double?) {
        volume = level
        placeFaderCap(animated: !suspended)
    }

    private func placeFaderCap(animated: Bool) {
        guard let d = deck else { return }
        let v = CGFloat(volume ?? 0.5)
        let x = d.volumeFrom.x + (d.volumeTo.x - d.volumeFrom.x) * v
        let y = d.volumeFrom.y + (d.volumeTo.y - d.volumeFrom.y) * v
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.25)
        faderCap.position = space.point([Double(x / space.size.width), Double((y - 1) / space.size.height)])
        faderCap.opacity = volume == nil ? 0.55 : 1
        CATransaction.commit()
    }

    /// Silver cap with a dark centre line and a drop shadow (14 × 11 points).
    private static let faderCapImage: CGImage = Raster.image(size: CGSize(width: 14, height: 11), scale: 3) { ctx in
        ctx.setShadow(offset: CGSize(width: 1, height: 2), blur: 2, color: NSColor(white: 0, alpha: 0.5).cgColor)
        ctx.setFillColor(NSColor(white: 0.32, alpha: 1).cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 1, y: 4, width: 12, height: 6), cornerWidth: 2, cornerHeight: 2, transform: nil))
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        let top = CGRect(x: 1, y: 1, width: 12, height: 6)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: top, cornerWidth: 2, cornerHeight: 2, transform: nil)); ctx.clip()
        Raster.linearGradient(ctx, from: CGPoint(x: 1, y: 0), to: CGPoint(x: 13, y: 0),
                              colors: [NSColor(white: 0.6, alpha: 1), NSColor(white: 0.98, alpha: 1),
                                       NSColor(white: 0.75, alpha: 1), NSColor(white: 0.55, alpha: 1)])
        ctx.restoreGState()
        ctx.setFillColor(NSColor(white: 0.12, alpha: 0.8).cgColor)
        ctx.fill(CGRect(x: 6.5, y: 2, width: 1, height: 4))
    }

    /// Tonearm: on the record at `progress` (0…1, nil if unknown) while playing, else on its rest.
    func setArm(playing: Bool, progress: Double?) {
        armPlaying = playing
        armProgress = progress
        armLayer?.setTarget(playing: playing, progress: progress)
    }

    /// 1 = the whole scene; larger moves the camera in on the sleeve and turntable.
    func setZoom(_ z: CGFloat) {
        zoom = z
        layoutPlate()
    }

    /// Takes effect on the next `load(scene:)`.
    func setHideBackground(_ on: Bool) {
        hideBackground = on
    }

    /// Nothing on screen to see (asleep, locked, covered): freeze the record.
    func setSuspended(_ on: Bool) {
        suspended = on
        spin?.setSuspended(on)
        armLayer?.setSuspended(on)
    }

    /// Current album art, or nil for the placeholder sleeve/label.
    func setArtwork(_ image: CGImage?, animated: Bool = true) {
        artwork = image
        guard let plates else { return }
        sleeve?.setImage(image ?? plates.placeholderSleeve, animated: animated)
        record?.setLabel(image ?? plates.placeholderLabel, animated: animated)
    }

    /// Previously played covers, most recent first. `pushed`: a new cover went on top,
    /// so drop it onto the pile instead of crossfading.
    func setHistory(_ images: [CGImage], animated: Bool = true, pushed: Bool = false) {
        history = images
        for (i, l) in stack.enumerated() {
            l.setImage(stackImage(i), animated: animated && !(pushed && i == 0))
        }
        if animated, pushed, !suspended, let top = stackHolders.first { dropOnto(top) }
    }

    /// The previous cover lands on the stack: falls in from above, settles with a slight turn.
    private func dropOnto(_ holder: CALayer) {
        let duration = 0.55
        let ease = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.3, 1)
        let move = CABasicAnimation(keyPath: "transform")
        move.fromValue = CATransform3DMakeTranslation(-30, 110, 0)
        move.toValue = CATransform3DIdentity
        move.duration = duration
        move.timingFunction = ease
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration * 0.5
        holder.add(move, forKey: "drop")
        holder.add(fade, forKey: "dropFade")
    }

    private func stackImage(_ i: Int) -> CGImage {
        i < history.count ? history[i] : PlaceholderPlates.stackPlaceholder(i)
    }

    func setSpinning(_ on: Bool) {
        wantsSpin = on
        spin?.setSpinning(shouldSpin)
    }

    /// Low Power Mode is on and the user wants it to pause spinning.
    func setLowPowerPause(_ on: Bool) {
        lowPowerPause = on
        spin?.setSpinning(shouldSpin)
    }

    private var shouldSpin: Bool {
        wantsSpin && !(lowPowerPause && (config?.pausesInLowPower ?? false))
    }

    func teardown() {
        spin?.invalidate()
        spin = nil
    }

    @discardableResult
    private func add(image: CGImage, frame: CGRect, filter: String? = nil) -> CALayer {
        let l = CALayer()
        l.frame = space.rect(frame)
        l.contents = image
        if let filter { l.compositingFilter = CIFilter(name: filter) }
        l.actions = RecordLayer.noActions
        plate.addSublayer(l)
        return l
    }

    override func layout() {
        super.layout()
        layoutPlate()
        layoutOverlays()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layoutOverlays()
    }

    /// Vignette and grain are in screen space so the grain is pixel-sized everywhere.
    private func layoutOverlays() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        vignette.frame = bounds
        grain.frame = bounds
        captions.frame = bounds
        captions.contentsScale = window?.backingScaleFactor ?? 2
        if let screen = window?.screen {
            let f = screen.frame, v = screen.visibleFrame
            captions.setInsets(NSEdgeInsets(top: f.maxY - v.maxY, left: v.minX - f.minX,
                                            bottom: v.minY - f.minY, right: f.maxX - v.maxX))
        }
        if !grain.isHidden {
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            let tile = Grain.tile(scale: scale)
            let side = CGFloat(Grain.tilePixels) / scale
            let cols = Int((bounds.width / side).rounded(.up)), rows = Int((bounds.height / side).rounded(.up))
            let key = "\(cols)x\(rows)@\(scale)"
            if key != grainKey {
                grainKey = key
                grain.sublayers?.forEach { $0.removeFromSuperlayer() }
                for r in 0..<rows {
                    for c in 0..<cols {
                        let t = CALayer()
                        t.frame = CGRect(x: CGFloat(c) * side, y: CGFloat(r) * side, width: side, height: side)
                        t.contents = tile
                        t.contentsScale = scale
                        t.actions = RecordLayer.noActions
                        grain.addSublayer(t)
                    }
                }
            }
        }
        CATransaction.commit()
    }

    /// Aspect-fill the plate into the view, keeping the focal point as centered as
    /// possible without exposing the plate's edges.
    private func layoutPlate() {
        let W = bounds.width, H = bounds.height
        guard W > 0, H > 0 else { return }
        let f = config?.focalPoint ?? [0.5, 0.5]
        let fit = Framing.layout(plate: space.size, view: bounds.size, focal: CGPoint(x: f[0], y: f[1]),
                                 content: content, zoom: zoom)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.position = fit.origin
        plate.transform = CATransform3DMakeScale(fit.scale, fit.scale, 1)
        CATransaction.commit()
    }
}

/// Static film grain: one small noise tile, repeated. Balanced light/dark specks at
/// low alpha so it adds texture without shifting the overall brightness.
enum Grain {
    static let tilePixels = 256
    private static var cached: (scale: CGFloat, image: CGImage)?

    static func tile(scale: CGFloat) -> CGImage {
        if let c = cached, c.scale == scale { return c.image }
        var rng = SplitMix(seed: 0x5eed)
        let n = tilePixels
        var data = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<(n * n) {
            // Roughly gaussian (sum of uniforms), centered on 0.
            let u = (Double(rng.nextUInt() % 1000) + Double(rng.nextUInt() % 1000) + Double(rng.nextUInt() % 1000)) / 3000 - 0.5
            let a = min(1, abs(u) * 2) * 0.09          // premultiplied alpha
            let v: Double = u > 0 ? a : 0              // white or black speck
            data[i * 4 + 0] = UInt8(v * 255)
            data[i * 4 + 1] = UInt8(v * 255)
            data[i * 4 + 2] = UInt8(v * 255)
            data[i * 4 + 3] = UInt8(a * 255)
        }
        let ctx = CGContext(data: &data, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                            space: Raster.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = ctx.makeImage()!
        cached = (scale, image)
        return image
    }
}
