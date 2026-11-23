import AppKit
import CryptoKit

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
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(hash).appendingPathExtension("png")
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
        let term = [track.artist, track.album.isEmpty ? track.title : track.album]
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty else { done(nil, false); return }
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [URLQueryItem(name: "term", value: term),
                        URLQueryItem(name: "entity", value: "album"),
                        URLQueryItem(name: "limit", value: "5")]
        URLSession.shared.dataTask(with: c.url!) { data, _, _ in
            struct Result: Decodable { let collectionName: String?; let artworkUrl100: String? }
            struct Response: Decodable { let results: [Result] }
            let results = data.flatMap { try? JSONDecoder().decode(Response.self, from: $0) }?.results ?? []
            let album = track.album.lowercased()
            let matchedResult = album.isEmpty ? nil
                : results.first { ($0.collectionName ?? "").lowercased() == album }
                ?? results.first { ($0.collectionName ?? "").lowercased().contains(album) }
            let best = matchedResult ?? results.first
            let matched = matchedResult != nil
            guard let small = best?.artworkUrl100 else { DispatchQueue.main.async { done(nil, false) }; return }
            let big = small.replacingOccurrences(of: #"/\d+x\d+bb"#, with: "/1000x1000bb", options: .regularExpression)
            guard let url = URL(string: big) else { DispatchQueue.main.async { done(nil, false) }; return }
            download(url) { done($0, matched) }
        }.resume()
    }

    static func pixelWidth(_ image: NSImage?) -> Int {
        guard let image else { return 0 }
        return image.representations.map(\.pixelsWide).max() ?? Int(image.size.width)
    }
}
