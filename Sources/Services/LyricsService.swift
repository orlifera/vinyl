import Combine
import Foundation

struct LyricLine: Equatable {
    var time: Double
    var text: String
}

/// Time-synced lyrics (LRC).
enum LRC {
    /// Digit counts are capped, so absurd timestamps are skipped instead of overflowing.
    private static let line = try! NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\](.*)$"#)

    static func parse(_ s: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in s.split(whereSeparator: \.isNewline) {
            let str = raw.trimmingCharacters(in: .whitespaces)
            let ns = str as NSString
            guard let m = line.firstMatch(in: str, range: NSRange(location: 0, length: ns.length)) else { continue }
            func g(_ i: Int) -> String? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            var t = Double(g(1)!)! * 60 + Double(g(2)!)!
            if let f = g(3) { t += Double(f)! / pow(10, Double(f.count)) }
            out.append(LyricLine(time: t, text: (g(4) ?? "").trimmingCharacters(in: .whitespaces)))
        }
        return out.sorted { $0.time < $1.time }
    }

    /// Line playing at `seconds`, nil before the first.
    static func index(at seconds: Double, in lines: [LyricLine]) -> Int? {
        lines.lastIndex { $0.time <= seconds }
    }
}

/// Lyrics for the current song from lrclib.net (a free public lyrics database), only when the
/// user turned lyrics on: it sends the song's title and artist there. Synced lyrics only.
final class LyricsService: ObservableObject {
    static let shared = LyricsService()

    /// Lines for `trackKey` (empty: none found).
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var trackKey = ""

    var enabled = false

    private let queue = DispatchQueue(label: "vinyl.lyrics", qos: .utility)
    private var cache: [String: [LyricLine]] = [:]
    private var wanted = ""

    /// Fetches lyrics for a song (if enabled and not already known).
    func load(title: String, artist: String, album: String, duration: Double) {
        let key = "\(title)|\(artist)|\(album)"
        guard enabled, !title.isEmpty, key != wanted else { return }
        wanted = key
        if let c = cache[key] { publish(key, c); return }
        publish(key, [])
        queue.async {
            let found = (try? Self.fetch(title: title, artist: artist, album: album, duration: duration)) ?? nil
            DispatchQueue.main.async {
                if let found { self.cache[key] = found }
                if self.wanted == key { self.publish(key, found ?? []) }
            }
        }
    }

    private func publish(_ key: String, _ l: [LyricLine]) {
        trackKey = key
        lines = l
    }

    /// nil on a network error (not cached, so it's retried with the next song change).
    private static func fetch(title: String, artist: String, album: String, duration: Double) throws -> [LyricLine]? {
        let artist0 = artist.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? artist
        let clean = title
            .replacingOccurrences(of: #"\s*[-–]\s*(Remaster(ed)?|Live|Remix|Mono|Stereo).*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*[\(\[](feat|with|ft)\.?[^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        var q = URLComponents(string: "https://lrclib.net/api/get")!
        q.queryItems = [URLQueryItem(name: "artist_name", value: artist0), URLQueryItem(name: "track_name", value: clean)]
        if !album.isEmpty { q.queryItems?.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { q.queryItems?.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        if let data = try get(q.url!),
           let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let l = LRC.parse(o["syncedLyrics"] as? String ?? "")
            if !l.isEmpty { return l }
        }
        var s = URLComponents(string: "https://lrclib.net/api/search")!
        s.queryItems = [URLQueryItem(name: "track_name", value: clean), URLQueryItem(name: "artist_name", value: artist0)]
        guard let data = try get(s.url!), let results = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        for r in results {
            let d = r["duration"] as? Double ?? 0
            if duration > 0, d > 0, abs(d - duration) > 4 { continue }   // a different version drifts
            let l = LRC.parse(r["syncedLyrics"] as? String ?? "")
            if !l.isEmpty { return l }
        }
        return []
    }

    /// Blocking GET; nil on 404.
    private static func get(_ url: URL) throws -> Data? {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("VinylMac/1.0 (personal app)", forHTTPHeaderField: "User-Agent")
        var result: Result<Data?, Error> = .success(nil)
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if let err { result = .failure(err) }
            else if code == 404 { result = .success(nil) }
            else if code != 200 { result = .failure(URLError(.badServerResponse)) }
            else if let data, data.count < 2_000_000 { result = .success(data) }
            else { result = .failure(URLError(.dataLengthExceedsMaximum)) }
            done.signal()
        }.resume()
        done.wait()
        return try result.get()
    }
}
