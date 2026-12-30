#if DEBUG
import AppKit

/// Draws a window into a file without showing it, then ends the app. For the pictures in the README and for the tests of
/// the screens (scripts/screens.swift). Not part of release builds.
@MainActor enum Shot {
    /// SHOT_LOOK=dark or light, whatever the Mac is set to.
    static let look = ProcessInfo.processInfo.environment["SHOT_LOOK"].map { NSAppearance(named: $0 == "dark" ? .darkAqua : .aqua)! }

    /// SHOT_TIME=2026-06-21T10:00:00Z stops the clock there.
    nonisolated static let time = ProcessInfo.processInfo.environment["SHOT_TIME"].flatMap { ISO8601DateFormatter().date(from: $0) }

    /// Waits until the picture has stayed the same for a while. A screen that keeps moving ends with code 3.
    /// `frame` takes the title bar too; `fit` lets the window grow with its content; `ready` says when work in the
    /// background is done.
    static func save(_ w: NSWindow, to path: String, frame: Bool = false, fit: Bool = false, ready: @escaping () -> Bool = { true }) {
        if let look { NSApp.appearance = look; w.appearance = look }
        w.colorSpace = .sRGB
        Task {
            var last: Data?, same = 0
            for _ in 0..<100 {
                try? await Task.sleep(for: .seconds(0.25))
                if fit, let v = w.contentView, v.fittingSize != v.bounds.size { w.setContentSize(v.fittingSize) }
                let new = picture(frame ? w.contentView!.superview! : w.contentView!); same = new == last && ready() ? same + 1 : 0; last = new
                if same == 4 { finish(new, path) }
            }
            if let last { try? last.write(to: URL(fileURLWithPath: path)) }; exit(3)
        }
    }
    static func finish(_ png: Data?, _ path: String) -> Never {
        do { guard let png else { exit(1) }; try png.write(to: URL(fileURLWithPath: path)); exit(0) } catch { print(error.localizedDescription); exit(1) }
    }
    /// Two pixels per point, on any screen.
    private static func picture(_ v: NSView) -> Data? {
        v.layoutSubtreeIfNeeded(); let b = v.bounds
        guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB) else { return nil }
        r.size = b.size; v.cacheDisplay(in: b, to: r); return r.representation(using: .png, properties: [:])
    }
}
#endif
