import CryptoKit
import Foundation
import ImageIO

/// A public-domain painting with an image on Wikimedia Commons.
public struct Painting: Codable, Equatable {
    public var title, artist, file: String

    public init(title: String, artist: String, file: String) {
        self.title = title
        self.artist = artist
        self.file = file
    }

    public var caption: String { (title.isEmpty ? "Untitled" : title) + "  ·  " + artist }
}

/// The paintings kept on disk and the rules for refreshing them (as on the TV): download while
/// there are fewer than 8, then at most one every 4 minutes; back off 10 minutes after a failure;
/// otherwise show one from disk that wasn't among the last few.
public struct PaintingPool {
    public static let keep = 150, minPool = 8
    public static let downloadEvery: TimeInterval = 4 * 60, backoff: TimeInterval = 10 * 60

    public let dir: URL
    public var now: () -> Date
    public var fetch: (Painting) throws -> Data
    public private(set) var lastDownload: Date?
    public private(set) var backoffUntil: Date?
    private var recentShown: [String] = []
    private var recentPicked: [String] = []

    public init(dir: URL, now: @escaping () -> Date = Date.init, fetch: @escaping (Painting) throws -> Data) {
        self.dir = dir
        self.now = now
        self.fetch = fetch
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    public mutating func next(list: [Painting]) -> (Painting, CGImage)? { next(loadList: { list }) }

    /// `loadList` is only called when a download is due (and not backing off): an empty list
    /// (offline, throttled) backs off like a failed download.
    public mutating func next(loadList: () -> [Painting]) -> (Painting, CGImage)? {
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
        // A file whose date can't be read counts as the oldest.
        func modified(_ url: URL) -> Date {
            guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return .distantPast }
            return date
        }
        let files = cached().sorted { modified($0) < modified($1) }
        for url in files.dropLast(Self.keep) {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("json"))
        }
    }

    public static func id(_ file: String) -> String {
        Insecure.SHA1.hash(data: Data(file.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    /// Downsampled to ≤ 1400 px; very tall or wide images aren't framed.
    public static func decode(_ data: Data) -> CGImage? {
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

/// The list of paintings: by Van Gogh, Monet and Klimt, from Wikidata, nudes excluded by their tags.
public enum PaintingList {
    public static let artists = ["Q5582": "Vincent van Gogh", "Q296": "Claude Monet", "Q34661": "Gustav Klimt"]
    public static let query = """
        SELECT ?item ?creator ?image ?title WHERE { VALUES ?creator { wd:Q5582 wd:Q296 wd:Q34661 } \
        ?item wdt:P31 wd:Q3305213; wdt:P170 ?creator; wdt:P18 ?image. \
        OPTIONAL { ?item rdfs:label ?title. FILTER(LANG(?title)="en") } \
        FILTER NOT EXISTS { ?item wdt:P180|wdt:P136 ?d. VALUES ?d { wd:Q40446 wd:Q11411 wd:Q3376480 wd:Q1062579 wd:Q170737 } } }
        """
    /// The list is asked for again after a month.
    public static let maxAge: TimeInterval = 30 * 86400

    /// Where Wikidata answers the query.
    public static var queryURL: String {
        // The query is the text above, which can always be escaped.
        "https://query.wikidata.org/sparql?format=json&query=" + query.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    }

    /// Where Wikimedia Commons serves the picture, 1200 pixels wide.
    public static func imageURL(_ p: Painting) -> String {
        "https://commons.wikimedia.org/wiki/Special:FilePath/\(p.file)?width=1200"
    }

    /// The paintings in Wikidata's answer: those by the three painters with a JPEG or PNG on Commons.
    /// nil when the answer can't be read.
    public static func parse(_ data: Data) -> [Painting]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = (json["results"] as? [String: Any])?["bindings"] as? [[String: Any]] else { return nil }
        func value(_ r: [String: Any], _ k: String) -> String? { (r[k] as? [String: Any])?["value"] as? String }
        return rows.compactMap { r in
            guard let creator = value(r, "creator"), let artist = artists[String(creator.split(separator: "/").last ?? "")],
                  let image = value(r, "image"), let range = image.range(of: "Special:FilePath/") else { return nil }
            let file = String(image[range.upperBound...])
            guard [".jpg", ".jpeg", ".png"].contains(where: { file.lowercased().hasSuffix($0) }) else { return nil }
            return Painting(title: value(r, "title") ?? "", artist: artist, file: file)
        }
    }
}
