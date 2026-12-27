import Combine
import CryptoKit
import Foundation
import ImageIO

/// A public-domain painting with an image on Wikimedia Commons.
struct Painting: Codable, Equatable {
    var title, artist, file: String
    var caption: String { (title.isEmpty ? "Untitled" : title) + "  ·  " + artist }
}

/// The paintings kept on disk and the rules for refreshing them (as on the TV): download while
/// there are fewer than 8, then at most one every 4 minutes; back off 10 minutes after a failure;
/// otherwise show one from disk that wasn't among the last few.
struct PaintingPool {
    static let keep = 150, minPool = 8
    static let downloadEvery: TimeInterval = 4 * 60, backoff: TimeInterval = 10 * 60

    let dir: URL
    var now: () -> Date
    var fetch: (Painting) throws -> Data
    private(set) var lastDownload: Date?
    private(set) var backoffUntil: Date?
    private var recentShown: [String] = []
    private var recentPicked: [String] = []

    init(dir: URL, now: @escaping () -> Date = Date.init, fetch: @escaping (Painting) throws -> Data) {
        self.dir = dir
        self.now = now
        self.fetch = fetch
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    mutating func next(list: [Painting]) -> (Painting, CGImage)? { next(loadList: { list }) }

    /// `loadList` is only called when a download is due (and not backing off): an empty list
    /// (offline, throttled) backs off like a failed download.
    mutating func next(loadList: () -> [Painting]) -> (Painting, CGImage)? {
        let t = now()
        let pool = cached()
        let backingOff = backoffUntil.map { t < $0 } ?? false
        let due = pool.count < Self.minPool || lastDownload.map { t.timeIntervalSince($0) >= Self.downloadEvery } ?? true
        if !backingOff && due {
            let list = loadList()
            for _ in 0..<(list.isEmpty ? 0 : 2) {
                guard let p = pick(list) else { break }
                if let img = download(p) {
                    lastDownload = t
                    remember(p.file)
                    return (p, img)
                }
            }
            backoffUntil = t.addingTimeInterval(Self.backoff)
        }
        return fromDisk(pool)
    }

    // MARK: - Internals

    /// An artist at random (so Klimt comes up as often as Monet), then one of theirs not picked lately.
    private mutating func pick(_ list: [Painting]) -> Painting? {
        let byArtist = Dictionary(grouping: list, by: \.artist)
        let artists = Array(byArtist.keys)
        for _ in 0..<10 {
            guard let a = artists.randomElement(), let p = byArtist[a]?.randomElement() else { return nil }
            if !recentPicked.contains(p.file) {
                recentPicked.append(p.file)
                if recentPicked.count > 40 { recentPicked.removeFirst() }
                return p
            }
        }
        return nil
    }

    private func download(_ p: Painting) -> CGImage? {
        guard let data = try? fetch(p), let img = Self.decode(data) else { return nil }
        let base = dir.appendingPathComponent(Self.id(p.file))
        try? data.write(to: base.appendingPathExtension("jpg"))
        try? JSONEncoder().encode(p).write(to: base.appendingPathExtension("json"))
        trim()
        return img
    }

    private func cached() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "jpg" }
    }

    private mutating func fromDisk(_ pool: [URL]) -> (Painting, CGImage)? {
        guard !pool.isEmpty else { return nil }
        let window = min(20, pool.count / 2)
        let fresh = pool.filter { !recentShown.suffix(window).contains($0.lastPathComponent) }
        for url in (fresh.isEmpty ? pool : fresh).shuffled().prefix(4) {
            guard let data = try? Data(contentsOf: url), let img = Self.decode(data),
                  let meta = try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("json")),
                  let p = try? JSONDecoder().decode(Painting.self, from: meta) else { continue }
            remember(p.file)
            return (p, img)
        }
        return nil
    }

    private mutating func remember(_ file: String) {
        recentShown.append(Self.id(file) + ".jpg")
        if recentShown.count > 40 { recentShown.removeFirst() }
    }

    private func trim() {
        let files = cached().sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }
        for url in files.dropLast(Self.keep) {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("json"))
        }
    }

    static func id(_ file: String) -> String {
        Insecure.SHA1.hash(data: Data(file.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    /// Downsampled to ≤ 1400 px; very tall or wide images aren't framed.
    static func decode(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double, let h = props[kCGImagePropertyPixelHeight] as? Double,
              h > 0, (0.35...3).contains(w / h) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 1400,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// Paintings by Van Gogh, Monet and Klimt for the wall: the list from Wikidata (refreshed
/// monthly; nudes excluded by their tags), images from Wikimedia Commons. A new one every 30 s,
/// the same on every display. Works on its own queue, never on the main thread.
final class PaintingService: ObservableObject {
    static let shared = PaintingService()

    @Published private(set) var current: (painting: Painting, image: CGImage)?

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { start() } else { stop() }
        }
    }

    private static let userAgent = "VinylMac/1.0 (personal app)"
    private static let artists = ["Q5582": "Vincent van Gogh", "Q296": "Claude Monet", "Q34661": "Gustav Klimt"]
    private static let query = """
        SELECT ?item ?creator ?image ?title WHERE { VALUES ?creator { wd:Q5582 wd:Q296 wd:Q34661 } \
        ?item wdt:P31 wd:Q3305213; wdt:P170 ?creator; wdt:P18 ?image. \
        OPTIONAL { ?item rdfs:label ?title. FILTER(LANG(?title)="en") } \
        FILTER NOT EXISTS { ?item wdt:P180|wdt:P136 ?d. VALUES ?d { wd:Q40446 wd:Q11411 wd:Q3376480 wd:Q1062579 wd:Q170737 } } }
        """

    private let queue = DispatchQueue(label: "vinyl.paintings", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var pool: PaintingPool
    private var list: [Painting] = []
    private let listURL: URL

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vinyl", isDirectory: true)
        listURL = caches.appendingPathComponent("paintings.json")
        pool = PaintingPool(dir: caches.appendingPathComponent("paintings", isDirectory: true), fetch: Self.download)
    }

    /// While nothing can be seen: no ticks, but the painting on the wall stays.
    var paused = false {
        didSet {
            guard paused != oldValue, enabled else { return }
            if paused { timer?.cancel(); timer = nil } else { start() }
        }
    }

    /// Show another painting now.
    func skip() { queue.async { self.advance() } }

    private func start() {
        guard !paused, timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 30, leeway: .seconds(2))
        t.setEventHandler { [weak self] in self?.advance() }
        t.resume()
        timer = t
    }

    private func stop() {
        timer?.cancel()
        timer = nil
        DispatchQueue.main.async { self.current = nil }
    }

    private func advance() {
        guard let next = pool.next(loadList: { self.loadList(); return self.list }) else { return }
        DispatchQueue.main.async { if self.enabled { self.current = next } }
    }

    private func loadList() {
        let age = (try? listURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            .map { Date().timeIntervalSince($0) } ?? .infinity
        if !list.isEmpty && age < 30 * 86400 { return }
        if age >= 30 * 86400, let data = try? Self.get("https://query.wikidata.org/sparql?format=json&query="
            + (Self.query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""),
            accept: "application/sparql-results+json", max: 8_000_000) {
            try? FileManager.default.createDirectory(at: listURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: listURL)
        }
        guard let data = try? Data(contentsOf: listURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = (json["results"] as? [String: Any])?["bindings"] as? [[String: Any]] else { return }
        func value(_ r: [String: Any], _ k: String) -> String? { (r[k] as? [String: Any])?["value"] as? String }
        list = rows.compactMap { r in
            guard let creator = value(r, "creator"), let artist = Self.artists[String(creator.split(separator: "/").last ?? "")],
                  let image = value(r, "image"), let range = image.range(of: "Special:FilePath/") else { return nil }
            let file = String(image[range.upperBound...])
            guard [".jpg", ".jpeg", ".png"].contains(where: { file.lowercased().hasSuffix($0) }) else { return nil }
            return Painting(title: value(r, "title") ?? "", artist: artist, file: file)
        }
    }

    private static func download(_ p: Painting) throws -> Data {
        try get("https://commons.wikimedia.org/wiki/Special:FilePath/\(p.file)?width=1200", accept: "image/*", max: 6_000_000)
    }

    /// Blocking GET (we're on our own queue).
    private static func get(_ url: String, accept: String, max: Int) throws -> Data {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var req = URLRequest(url: u, timeoutInterval: 60)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        var result: Result<Data, Error> = .failure(URLError(.unknown))
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, err in
            if let err { result = .failure(err) }
            else if (resp as? HTTPURLResponse)?.statusCode != 200 { result = .failure(URLError(.badServerResponse)) }
            else if let data, data.count <= max { result = .success(data) }
            else { result = .failure(URLError(.dataLengthExceedsMaximum)) }
            done.signal()
        }.resume()
        done.wait()
        return try result.get()
    }
}
