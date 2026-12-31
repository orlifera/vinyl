import Foundation

public struct LyricLine: Equatable {
    public var time: Double
    public var text: String

    public init(time: Double, text: String) {
        self.time = time
        self.text = text
    }
}

/// Time-synced lyrics (LRC).
public enum LRC {
    /// Digit counts are capped, so absurd timestamps are skipped instead of overflowing.
    private static let line = try! NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\](.*)$"#)

    public static func parse(_ s: String) -> [LyricLine] {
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
            out.append(LyricLine(time: t, text: g(4)!.trimmingCharacters(in: .whitespaces)))
        }
        return out.sorted { $0.time < $1.time }
    }

    /// Line playing at `seconds`, nil before the first.
    public static func index(at seconds: Double, in lines: [LyricLine]) -> Int? {
        lines.lastIndex { $0.time <= seconds }
    }

    /// What to show at `seconds`: the line being sung (a note before the first one), the line after it, and how
    /// long until that one starts (nil after the last line).
    public static func display(at seconds: Double, in lines: [LyricLine]) -> (now: String?, next: String?, wait: Double?) {
        let i = index(at: seconds, in: lines)
        let now = i.map { lines[$0].text }
        let nextIndex = (i ?? -1) + 1
        guard nextIndex < lines.count else { return (now, nil, nil) }
        return (now ?? "♪", lines[nextIndex].text, max(0.05, lines[nextIndex].time - seconds))
    }
}

/// What Vinyl asks lrclib.net, and how it reads the answers.
public enum LyricsQuery {
    /// The key lyrics are kept under: one per song.
    public static func key(title: String, artist: String, album: String) -> String { "\(title)|\(artist)|\(album)" }

    /// The first of several artists: "A, B" is listed under A.
    public static func firstArtist(_ artist: String) -> String {
        artist.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? artist
    }

    /// The title without "- Remastered 2011", "(feat. X)" and the like, which the database doesn't have.
    public static func cleanTitle(_ title: String) -> String {
        title
            .replacingOccurrences(of: #"\s*[-–]\s*(Remaster(ed)?|Live|Remix|Mono|Stereo).*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*[\(\[](feat|with|ft)\.?[^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
    }

    /// The exact song.
    public static func getURL(title: String, artist: String, album: String, duration: Double) -> URL {
        var q = URLComponents(string: "https://lrclib.net/api/get")!
        q.queryItems = [URLQueryItem(name: "artist_name", value: firstArtist(artist)), URLQueryItem(name: "track_name", value: cleanTitle(title))]
        if !album.isEmpty { q.queryItems?.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { q.queryItems?.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        return q.url!
    }

    /// Any version of the song.
    public static func searchURL(title: String, artist: String) -> URL {
        var s = URLComponents(string: "https://lrclib.net/api/search")!
        s.queryItems = [URLQueryItem(name: "track_name", value: cleanTitle(title)), URLQueryItem(name: "artist_name", value: firstArtist(artist))]
        return s.url!
    }

    /// The synced lyrics in the answer for the exact song; empty when it has none.
    public static func lines(inSong data: Data) throws -> [LyricLine] {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return LRC.parse(o["syncedLyrics"] as? String ?? "")
    }

    /// The first synced lyrics among the search results whose length is within 4 seconds of the song's:
    /// a different version drifts.
    public static func lines(inSearch data: Data, duration: Double) throws -> [LyricLine] {
        guard let results = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        for r in results {
            let d = r["duration"] as? Double ?? 0
            if duration > 0, d > 0, abs(d - duration) > 4 { continue }
            let l = LRC.parse(r["syncedLyrics"] as? String ?? "")
            if !l.isEmpty { return l }
        }
        return []
    }
}
