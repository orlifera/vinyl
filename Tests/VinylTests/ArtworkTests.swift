import XCTest
@testable import VinylCore

final class ArtworkTests: XCTestCase {
    private let song = TrackInfo(title: "Blue in Green", artist: "Miles Davis", album: "Kind of Blue", duration: 337)

    func testCacheNameIsStableAndSafeAsAFileName() {
        // SHA-256 of "abc", the standard test vector.
        XCTAssertEqual(Artwork.cacheName("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let name = Artwork.cacheName("spotify|AC/DC|Back in Black")
        XCTAssertEqual(name.count, 64)
        XCTAssertFalse(name.contains("/"))
        XCTAssertNotEqual(name, Artwork.cacheName("music|AC/DC|Back in Black"))
    }

    func testSpotifyCoverHasASharperVariant() {
        let small = URL(string: "https://i.scdn.co/image/ab67616d0000b2731234abcd")!
        XCTAssertEqual(Artwork.spotifyHiRes(small), URL(string: "https://i.scdn.co/image/ab67616d000082c11234abcd"))
        XCTAssertNil(Artwork.spotifyHiRes(URL(string: "https://i.scdn.co/image/ab6765630000ba8a1234")!), "a podcast's cover has none")
    }

    func testStoreIsSearchedByArtistAndAlbum() throws {
        XCTAssertEqual(Artwork.searchTerm(song), "Miles Davis Kind of Blue")
        XCTAssertEqual(Artwork.searchTerm(TrackInfo(title: "Radio Edit", artist: "DJ", album: "", duration: 0)), "DJ Radio Edit")
        XCTAssertEqual(Artwork.searchTerm(TrackInfo(title: "News", artist: "", album: "", duration: 0)), "News")
        let url = try XCTUnwrap(Artwork.searchURL(song))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(url.host, "itunes.apple.com")
        XCTAssertEqual(items, [URLQueryItem(name: "term", value: "Miles Davis Kind of Blue"), URLQueryItem(name: "entity", value: "album"),
                               URLQueryItem(name: "limit", value: "5")])
        XCTAssertNil(Artwork.searchURL(TrackInfo(title: "", artist: "", album: "", duration: 0)), "nothing to search for")
    }

    private func answer(_ albums: [(String?, String?)]) -> Data {
        let results = albums.map { name, art in
            var r: [String: Any] = [:]
            if let name { r["collectionName"] = name }
            if let art { r["artworkUrl100"] = art }
            return r
        }
        return try! JSONSerialization.data(withJSONObject: ["resultCount": results.count, "results": results])
    }
    private func art(_ id: String) -> String { "https://is1-ssl.mzstatic.com/image/thumb/\(id)/100x100bb.jpg" }
    private func big(_ id: String) -> URL { URL(string: "https://is1-ssl.mzstatic.com/image/thumb/\(id)/1000x1000bb.jpg")! }

    func testTheAlbumOfTheSameNameIsTakenAtFullSize() throws {
        let data = answer([("Kind of Blue (Legacy Edition)", art("a")), ("KIND OF BLUE", art("b")), ("Sketches of Spain", art("c"))])
        let cover = try XCTUnwrap(Artwork.storeCover(in: data, album: "Kind of Blue"))
        XCTAssertEqual(cover.url, big("b"), "the exact name wins over one that only contains it")
        XCTAssertTrue(cover.matched)
    }

    func testAnAlbumWhoseNameContainsItIsAMatchToo() throws {
        let data = answer([("Sketches of Spain", art("c")), ("Kind of Blue (Legacy Edition)", art("a"))])
        let cover = try XCTUnwrap(Artwork.storeCover(in: data, album: "Kind of Blue"))
        XCTAssertEqual(cover.url, big("a")); XCTAssertTrue(cover.matched)
    }

    func testOtherwiseTheFirstResultIsAGuess() throws {
        let data = answer([("Sketches of Spain", art("c")), (nil, art("d"))])
        let other = try XCTUnwrap(Artwork.storeCover(in: data, album: "Kind of Blue"))
        XCTAssertEqual(other.url, big("c")); XCTAssertFalse(other.matched)
        let noAlbum = try XCTUnwrap(Artwork.storeCover(in: data, album: ""))
        XCTAssertEqual(noAlbum.url, big("c")); XCTAssertFalse(noAlbum.matched, "a song without an album can't match one")
    }

    func testNoCoverInTheAnswer() {
        XCTAssertNil(Artwork.storeCover(in: nil, album: "Kind of Blue"), "offline")
        XCTAssertNil(Artwork.storeCover(in: Data("Service Unavailable".utf8), album: "Kind of Blue"))
        XCTAssertNil(Artwork.storeCover(in: answer([]), album: "Kind of Blue"))
        XCTAssertNil(Artwork.storeCover(in: answer([("Kind of Blue", nil)]), album: "Kind of Blue"), "the match has no picture")
        XCTAssertNil(Artwork.storeCover(in: answer([("Kind of Blue", "")]), album: "Kind of Blue"), "nor an address")
    }

    func testStoreIsAskedOnlyWhenTheFilesCoverIsMissingOrSmall() {
        XCTAssertTrue(Artwork.needsStore(embeddedWidth: nil))
        XCTAssertTrue(Artwork.needsStore(embeddedWidth: 600))
        XCTAssertFalse(Artwork.needsStore(embeddedWidth: 1000))
        XCTAssertFalse(Artwork.needsStore(embeddedWidth: 3000))
    }

    func testRealArtIsNeverSwappedForAGuess() {
        XCTAssertTrue(Artwork.prefersStore(embeddedWidth: nil, storeWidth: 100, matched: false), "anything beats a blank sleeve")
        XCTAssertTrue(Artwork.prefersStore(embeddedWidth: 600, storeWidth: 1000, matched: true), "same album, sharper")
        XCTAssertFalse(Artwork.prefersStore(embeddedWidth: 600, storeWidth: 1000, matched: false), "another album")
        XCTAssertFalse(Artwork.prefersStore(embeddedWidth: 600, storeWidth: 600, matched: true), "no sharper")
    }
}
