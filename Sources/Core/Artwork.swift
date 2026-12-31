import CryptoKit
import Foundation

/// Where album covers come from and which one to keep.
public enum Artwork {
    /// A cover this wide (pixels) is sharp enough for the sleeve.
    public static let sharpWidth = 1000

    /// The file name a cover is cached under.
    public static func cacheName(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Spotify hands out 640 px art. Its CDN also serves a ~2000 px variant of the same
    /// image id, which the sleeve on a 5K plate needs. nil when the address isn't of that kind.
    public static func spotifyHiRes(_ url: URL) -> URL? {
        let s = url.absoluteString
        return s.contains("ab67616d0000b273")
            ? URL(string: s.replacingOccurrences(of: "ab67616d0000b273", with: "ab67616d000082c1")) : nil
    }

    /// What to look for in the iTunes Store: the artist and the album, or the song when there is no album.
    public static func searchTerm(_ track: TrackInfo) -> String {
        [track.artist, track.album.isEmpty ? track.title : track.album]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The iTunes Search API address for the track's album; nil when there is nothing to search for.
    public static func searchURL(_ track: TrackInfo) -> URL? {
        let term = searchTerm(track)
        guard !term.isEmpty else { return nil }
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [URLQueryItem(name: "term", value: term),
                        URLQueryItem(name: "entity", value: "album"),
                        URLQueryItem(name: "limit", value: "5")]
        return c.url
    }

    /// The cover to take from the store's answer, at 1000×1000. `matched` is true when the result's album name
    /// matches the track's album: the same name first, then one that contains it, else the first result.
    public static func storeCover(in data: Data?, album: String) -> (url: URL, matched: Bool)? {
        struct Result: Decodable { let collectionName: String?; let artworkUrl100: String? }
        struct Response: Decodable { let results: [Result] }
        let results = data.flatMap { try? JSONDecoder().decode(Response.self, from: $0) }?.results ?? []
        let album = album.lowercased()
        let matchedResult = album.isEmpty ? nil
            : results.first { ($0.collectionName ?? "").lowercased() == album }
            ?? results.first { ($0.collectionName ?? "").lowercased().contains(album) }
        guard let small = (matchedResult ?? results.first)?.artworkUrl100 else { return nil }
        let big = small.replacingOccurrences(of: #"/\d+x\d+bb"#, with: "/1000x1000bb", options: .regularExpression)
        return URL(string: big).map { ($0, matchedResult != nil) }
    }

    /// The cover inside the song's file is missing (some streamed tracks) or too small for the sleeve: try the store.
    public static func needsStore(embeddedWidth: Int?) -> Bool {
        (embeddedWidth ?? 0) < sharpWidth
    }

    /// Whether the store's cover replaces the one in the file: anything beats a blank sleeve; otherwise only
    /// the same album and sharper. Real art is never swapped for a guess.
    public static func prefersStore(embeddedWidth: Int?, storeWidth: Int, matched: Bool) -> Bool {
        guard let embeddedWidth else { return true }
        return matched && storeWidth > embeddedWidth
    }
}
