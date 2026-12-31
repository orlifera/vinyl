#if DEBUG
import AppKit
import Metal
import QuartzCore
import SwiftUI
import VinylCore

/// The menu and the scenes with an invented song, drawn into a file for the tests of the screens (Tests/Screens).
/// VINYL_SCENE=1 draws the scene chosen in the settings, anything else the menu. Not part of release builds.
@MainActor enum Shots {
    static func take(to path: String) {
        let env = ProcessInfo.processInfo.environment, settings = Settings.shared, cover = sleeve()
        if env["VINYL_SCENE"] != nil {
            let extras = SceneFeatures.deckExtrasAvailable(scene: settings.scene, hideBackground: false, isPhoto: SceneFeatures.hasPhotoPlates(settings.scene))
            PlaceholderPlates.setStyle(theme: settings.theme, detailed: settings.detailedDeck && extras, paintings: false)
            let v = SceneView(frame: CGRect(x: 0, y: 0, width: 1280, height: 720))
            v.setSuspended(true); v.setArtwork(cover, animated: false); v.load(scene: settings.scene)
            v.setVolume(0.6); v.setArm(playing: env["VINYL_PLAYING"] != nil, progress: 0.3); v.setZoom(settings.turntableSize.zoom); v.layoutSubtreeIfNeeded()
            Shot.finish(draw(v.layer!, v.bounds.size), path)
        }
        if env["VINYL_PLAYING"] != nil {
            NowPlayingService.shared.sample(NowPlayingState(source: .music, title: "Low Tide", artist: "The Harbour Lights", album: "Postcards", artwork: NSImage(cgImage: cover, size: .zero), artworkID: 1, duration: 214, position: 83, isPlaying: false))
        }
        let v = NSHostingView(rootView: MenuContent(settings: settings, nowPlaying: .shared).background(Color(nsColor: .windowBackgroundColor)))
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: v.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = v; Shot.save(w, to: path, fit: true)
    }
    /// Metal draws the layers with their blend modes, which other ways of drawing off screen leave out.
    private static func draw(_ l: CALayer, _ size: CGSize) -> Data? {
        let w = Int(size.width), h = Int(size.height), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let g = MTLCreateSystemDefaultDevice(), let q = g.makeCommandQueue(), let t = g.makeTexture(descriptor: d) else { return nil }
        let r = CARenderer(mtlTexture: t, options: [kCARendererColorSpace: space, kCARendererMetalCommandQueue: q])
        r.layer = l; r.bounds = l.bounds; CATransaction.flush()
        r.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
        guard let b = q.makeCommandBuffer() else { return nil }; b.commit(); b.waitUntilCompleted()
        var raw = [UInt8](repeating: 0, count: w * h * 4); t.getBytes(&raw, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        // Layers count from the bottom, pictures from the top.
        let rows = (0..<h).reversed().reduce(into: Data(capacity: raw.count)) { $0.append(contentsOf: raw[$1 * w * 4..<($1 + 1) * w * 4]) }
        guard let p = CGDataProvider(data: rows as CFData), let i = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space, bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)], provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])
    }
    /// The cover of a record that does not exist.
    private static func sleeve() -> CGImage {
        let c = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        func fill(_ r: Double, _ g: Double, _ b: Double) { c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1)) }
        fill(0.93, 0.80, 0.62); c.fill(CGRect(x: 0, y: 0, width: 600, height: 600)); fill(0.85, 0.36, 0.25); c.fillEllipse(in: CGRect(x: 190, y: 250, width: 220, height: 220))
        fill(0.15, 0.34, 0.40); c.fill(CGRect(x: 0, y: 0, width: 600, height: 300)); fill(0.93, 0.80, 0.62); for k in 0..<5 { c.fill(CGRect(x: 220 - Double(k) * 14, y: 262 - Double(k) * 46, width: 160 + Double(k) * 28, height: 10)) }
        return c.makeImage()!
    }
}
#endif
