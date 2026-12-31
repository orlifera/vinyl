import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import VinylCore

final class PaintingListTests: XCTestCase {
    private func row(creator: String?, image: String?, title: String? = nil) -> [String: Any] {
        var r: [String: Any] = ["item": ["type": "uri", "value": "http://www.wikidata.org/entity/Q1"]]
        if let creator { r["creator"] = ["type": "uri", "value": "http://www.wikidata.org/entity/\(creator)"] }
        if let image { r["image"] = ["type": "uri", "value": image] }
        if let title { r["title"] = ["xml:lang": "en", "type": "literal", "value": title] }
        return r
    }
    private func answer(_ rows: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["head": ["vars": ["item", "creator", "image", "title"]], "results": ["bindings": rows]])
    }
    private let commons = "http://commons.wikimedia.org/wiki/Special:FilePath/"

    func testPaintingsOfTheThreePaintersAreRead() {
        let list = PaintingList.parse(answer([
            row(creator: "Q5582", image: commons + "Starry%20Night.jpg", title: "The Starry Night"),
            row(creator: "Q296", image: commons + "Water%20Lilies.JPEG"),
            row(creator: "Q34661", image: commons + "The%20Kiss.png", title: "The Kiss"),
        ]))
        XCTAssertEqual(list, [Painting(title: "The Starry Night", artist: "Vincent van Gogh", file: "Starry%20Night.jpg"),
                              Painting(title: "", artist: "Claude Monet", file: "Water%20Lilies.JPEG"),
                              Painting(title: "The Kiss", artist: "Gustav Klimt", file: "The%20Kiss.png")])
    }

    func testRowsThatCannotBeShownAreLeftOut() {
        let list = PaintingList.parse(answer([
            row(creator: "Q5593", image: commons + "Guernica.jpg", title: "by someone else"),
            row(creator: "Q296", image: commons + "Scan.tif", title: "a format the wall can't show"),
            row(creator: "Q296", image: "http://example.com/elsewhere.jpg", title: "not on Commons"),
            row(creator: "Q296", image: nil, title: "no picture"),
            row(creator: nil, image: commons + "Anonymous.jpg"),
            ["creator": ["type": "uri", "value": ""], "image": ["type": "uri", "value": commons + "Blank.jpg"]],
            row(creator: "Q296", image: commons + "Poplars.jpg", title: "Poplars"),
        ]))
        XCTAssertEqual(list?.map(\.title), ["Poplars"])
    }

    func testAnswerThatIsNotAListIsNoList() {
        XCTAssertNil(PaintingList.parse(Data("<html>Too many requests</html>".utf8)))
        XCTAssertNil(PaintingList.parse(Data(#"{"results": {}}"#.utf8)))
        XCTAssertNil(PaintingList.parse(Data(#"{"error": "timeout"}"#.utf8)))
        XCTAssertEqual(PaintingList.parse(answer([])), [], "an empty answer is a list, with nothing in it")
    }

    func testAddresses() {
        XCTAssertEqual(PaintingList.imageURL(Painting(title: "", artist: "", file: "The%20Kiss.png")),
                       "https://commons.wikimedia.org/wiki/Special:FilePath/The%20Kiss.png?width=1200")
        let url = PaintingList.queryURL
        XCTAssertTrue(url.hasPrefix("https://query.wikidata.org/sparql?format=json&query=SELECT%20%3Fitem"))
        XCTAssertNotNil(URL(string: url), "fully escaped")
        let query = url.components(separatedBy: "query=")[1]
        XCTAssertNil(query.rangeOfCharacter(from: CharacterSet(charactersIn: "{}?&|: \n")), "nothing left that could end the query early")
        // The painters asked for are the ones the answer is read for.
        for id in PaintingList.artists.keys { XCTAssertTrue(PaintingList.query.contains("wd:\(id) "), id) }
        XCTAssertEqual(PaintingList.maxAge, 30 * 24 * 3600)
    }

    func testCaption() {
        XCTAssertEqual(Painting(title: "The Kiss", artist: "Gustav Klimt", file: "k.jpg").caption, "The Kiss  ·  Gustav Klimt")
        XCTAssertEqual(Painting(title: "", artist: "Claude Monet", file: "m.jpg").caption, "Untitled  ·  Claude Monet")
    }

    // MARK: The pool on disk

    private func jpeg(_ w: Int, _ h: Int) -> Data {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.6, green: 0.4, blue: 0.2, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        return data as Data
    }

    func testPicturesAreShrunkAndOddShapesRefused() throws {
        let big = try XCTUnwrap(PaintingPool.decode(jpeg(2800, 2000)))
        XCTAssertEqual(big.width, 1400); XCTAssertEqual(big.height, 1000)
        XCTAssertNotNil(PaintingPool.decode(jpeg(300, 200)))
        XCTAssertNil(PaintingPool.decode(jpeg(1000, 100)), "a frieze: too wide to frame")
        XCTAssertNil(PaintingPool.decode(jpeg(100, 400)), "a scroll: too tall")
        XCTAssertNil(PaintingPool.decode(Data("<html>".utf8)), "not a picture")
        XCTAssertNil(PaintingPool.decode(Data()))
    }

    func testFileNamesOnDiskAreShortAndStable() {
        XCTAssertEqual(PaintingPool.id("abc"), "a9993e364706816aba3e", "the first 10 bytes of SHA-1")
        XCTAssertNotEqual(PaintingPool.id("The%20Kiss.png"), PaintingPool.id("The%20Kiss.jpg"))
    }

    private func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vinyl-tests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }
    private func files(_ dir: URL, _ ext: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix("." + ext) }.sorted()
    }

    func testADownloadIsKeptWithItsDescription() throws {
        let dir = tempDir(), picture = jpeg(300, 200)
        let kiss = Painting(title: "The Kiss", artist: "Gustav Klimt", file: "The%20Kiss.jpg")
        var pool = PaintingPool(dir: dir, now: { Date(timeIntervalSince1970: 5000) }, fetch: { _ in picture })
        let shown = try XCTUnwrap(pool.next(list: [kiss]))
        XCTAssertEqual(shown.0, kiss)
        XCTAssertEqual(pool.lastDownload, Date(timeIntervalSince1970: 5000))
        XCTAssertNil(pool.backoffUntil)
        let name = PaintingPool.id(kiss.file)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(name + ".jpg")), picture)
        XCTAssertEqual(try JSONDecoder().decode(Painting.self, from: Data(contentsOf: dir.appendingPathComponent(name + ".json"))), kiss)
    }

    func testAShortListRunsOutAndThePoolShowsWhatItHas() throws {
        // One painting only: once it is downloaded there is nothing new to pick, which counts as a failure
        // (wait 10 minutes), and the painting on disk is shown again.
        let dir = tempDir(), picture = jpeg(300, 200)
        var clock = Date(timeIntervalSince1970: 5000), fetches = 0
        let only = Painting(title: "Poplars", artist: "Claude Monet", file: "Poplars.jpg")
        var pool = PaintingPool(dir: dir, now: { clock }, fetch: { _ in fetches += 1; return picture })
        XCTAssertEqual(pool.next(list: [only])?.0, only)
        clock += 30
        XCTAssertEqual(pool.next(list: [only])?.0, only)
        XCTAssertEqual(fetches, 1, "not downloaded twice")
        XCTAssertEqual(pool.backoffUntil, clock.addingTimeInterval(PaintingPool.backoff))
    }

    func testABrokenDownloadIsNotKept() {
        let dir = tempDir()
        var pool = PaintingPool(dir: dir, now: { Date(timeIntervalSince1970: 5000) }, fetch: { _ in Data("<html>Not found</html>".utf8) })
        let list = (0..<5).map { Painting(title: "P\($0)", artist: "Claude Monet", file: "f\($0).jpg") }
        XCTAssertNil(pool.next(list: list))
        XCTAssertEqual(files(dir, "jpg"), [])
        XCTAssertEqual(pool.backoffUntil, Date(timeIntervalSince1970: 5000 + 600), "two tries, then wait")
        XCTAssertNil(pool.lastDownload)
    }

    func testDamagedFilesOnDiskAreSkipped() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // A picture without its description, a description without a readable picture, and a whole one.
        try jpeg(300, 200).write(to: dir.appendingPathComponent("orphan.jpg"))
        try Data("not a jpeg".utf8).write(to: dir.appendingPathComponent("broken.jpg"))
        try JSONEncoder().encode(Painting(title: "Broken", artist: "x", file: "broken")).write(to: dir.appendingPathComponent("broken.json"))
        let good = Painting(title: "Good", artist: "Gustav Klimt", file: "good")
        try jpeg(300, 200).write(to: dir.appendingPathComponent("good.jpg"))
        try JSONEncoder().encode(good).write(to: dir.appendingPathComponent("good.json"))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("notes.json"))
        // Offline, so only the disk can answer.
        var pool = PaintingPool(dir: dir, now: Date.init, fetch: { _ in throw URLError(.notConnectedToInternet) })
        for _ in 0..<6 { XCTAssertEqual(pool.next(loadList: { [] })?.0, good) }
    }

    func testNothingOnDiskAndNothingToDownloadShowsNothing() {
        var pool = PaintingPool(dir: tempDir(), fetch: { _ in throw URLError(.notConnectedToInternet) })
        XCTAssertNil(pool.next(loadList: { [] }))
        XCTAssertNotNil(pool.backoffUntil)
    }

    func testAFolderThatCannotBeMadeShowsNothing() throws {
        // Something else is in the way of the cache folder: nothing is kept, nothing is shown, nothing crashes.
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("paintings")
        try Data("in the way".utf8).write(to: file)
        var fetches = 0
        var pool = PaintingPool(dir: file, fetch: { _ in fetches += 1; throw URLError(.notConnectedToInternet) })
        XCTAssertNil(pool.next(list: [Painting(title: "Poplars", artist: "Claude Monet", file: "Poplars.jpg")]))
        XCTAssertGreaterThan(fetches, 0, "it did try")
        XCTAssertEqual(try Data(contentsOf: file), Data("in the way".utf8))
    }

    func testOnlyDamagedFilesShowsNothing() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not a jpeg".utf8).write(to: dir.appendingPathComponent("broken.jpg"))
        var pool = PaintingPool(dir: dir, fetch: { _ in throw URLError(.notConnectedToInternet) })
        XCTAssertNil(pool.next(loadList: { [] }))
    }

    func testOldestPicturesAreDeletedPastTheLimit() throws {
        let dir = tempDir(), picture = jpeg(30, 20)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 152 pictures already on disk, each a minute newer than the one before.
        for i in 0..<152 {
            let name = String(format: "old%03d", i)
            for ext in ["jpg", "json"] {
                let url = dir.appendingPathComponent(name + "." + ext)
                try (ext == "jpg" ? picture : JSONEncoder().encode(Painting(title: name, artist: "Claude Monet", file: name))).write(to: url)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000 + Double(i) * 60)], ofItemAtPath: url.path)
            }
        }
        // The pool is full, so a download is due only because none was made yet.
        let new = Painting(title: "New", artist: "Gustav Klimt", file: "new.jpg")
        var pool = PaintingPool(dir: dir, fetch: { _ in picture })
        XCTAssertEqual(pool.next(list: [new])?.0, new)
        let kept = files(dir, "jpg")
        XCTAssertEqual(kept.count, PaintingPool.keep)
        XCTAssertTrue(kept.contains(PaintingPool.id(new.file) + ".jpg"))
        XCTAssertEqual(Set(["old000.jpg", "old001.jpg", "old002.jpg"]).intersection(kept), [], "the three oldest went")
        XCTAssertTrue(kept.contains("old003.jpg"))
        XCTAssertEqual(files(dir, "json").count, PaintingPool.keep, "with their descriptions")
    }
}
