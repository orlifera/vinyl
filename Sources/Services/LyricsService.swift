import Combine
import Foundation
import VinylCore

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
        let key = LyricsQuery.key(title: title, artist: artist, album: album)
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
        if let data = try get(LyricsQuery.getURL(title: title, artist: artist, album: album, duration: duration)) {
            let l = try LyricsQuery.lines(inSong: data)
            if !l.isEmpty { return l }
        }
        guard let data = try get(LyricsQuery.searchURL(title: title, artist: artist)) else { return [] }
        return try LyricsQuery.lines(inSearch: data, duration: duration)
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
