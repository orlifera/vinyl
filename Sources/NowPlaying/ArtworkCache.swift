import AppKit
import VinylCore

/// Album art cache: memory + ~/Library/Caches/<bundle id>/Artwork.
final class ArtworkCache {
    static let shared = ArtworkCache()

    private let memory = NSCache<NSString, NSImage>()
    private let dir: URL
    private let io = DispatchQueue(label: "vinyl.artwork-cache", qos: .utility)

    private init() {
        memory.countLimit = 12
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Vinyl")
            .appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func file(_ key: String) -> URL {
        dir.appendingPathComponent(Artwork.cacheName(key)).appendingPathExtension("png")
    }

    func image(for key: String, _ done: @escaping (NSImage?) -> Void) {
        if let m = memory.object(forKey: key as NSString) { done(m); return }
        let url = file(key)
        io.async {
            let img = (try? Data(contentsOf: url)).flatMap(NSImage.init(data:))
            DispatchQueue.main.async {
                if let img { self.memory.setObject(img, forKey: key as NSString) }
                done(img)
            }
        }
    }

    func store(_ image: NSImage, for key: String) {
        memory.setObject(image, forKey: key as NSString)
        let url = file(key)
        io.async {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: url, options: .atomic)
        }
    }

    // MARK: - Network

    static func download(_ url: URL, _ done: @escaping (NSImage?) -> Void) {
        URLSession.shared.dataTask(with: url) { data, response, _ in
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            let img = ok ? data.flatMap(NSImage.init(data:)) : nil
            DispatchQueue.main.async { done(img) }
        }.resume()
    }

    /// iTunes Search API fallback; asks for 1000×1000 art. `matched` is true when the
    /// result's album name matches the track's album.
    static func searchITunes(track: TrackInfo, _ done: @escaping (_ image: NSImage?, _ matched: Bool) -> Void) {
        guard let search = Artwork.searchURL(track) else { done(nil, false); return }
        URLSession.shared.dataTask(with: search) { data, _, _ in
            guard let (url, matched) = Artwork.storeCover(in: data, album: track.album) else {
                DispatchQueue.main.async { done(nil, false) }; return
            }
            download(url) { done($0, matched) }
        }.resume()
    }

    static func pixelWidth(_ image: NSImage?) -> Int {
        guard let image else { return 0 }
        return image.representations.map(\.pixelsWide).max() ?? Int(image.size.width)
    }
}
