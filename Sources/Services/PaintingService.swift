import Combine
import CoreGraphics
import Foundation
import VinylCore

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
        if !list.isEmpty && age < PaintingList.maxAge { return }
        if age >= PaintingList.maxAge, let data = try? Self.get(PaintingList.queryURL,
            accept: "application/sparql-results+json", max: 8_000_000) {
            try? FileManager.default.createDirectory(at: listURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: listURL)
        }
        guard let data = try? Data(contentsOf: listURL), let parsed = PaintingList.parse(data) else { return }
        list = parsed
    }

    private static func download(_ p: Painting) throws -> Data {
        try get(PaintingList.imageURL(p), accept: "image/*", max: 6_000_000)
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
