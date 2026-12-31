import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import Vinyl
@testable import VinylCore

final class PaintingPoolTests: XCTestCase {
    private var dir: URL!
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var fetches = 0
    private var failing = false
    private let list = (0..<40).map { Painting(title: "P\($0)", artist: ["Vincent van Gogh", "Claude Monet", "Gustav Klimt"][$0 % 3], file: "f\($0).jpg") }

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func pool() -> PaintingPool {
        PaintingPool(dir: dir, now: { [unowned self] in self.clock }, fetch: { [unowned self] _ in
            self.fetches += 1
            if self.failing { throw URLError(.notConnectedToInternet) }
            return Self.jpeg
        })
    }

    /// A small valid 300×200 JPEG.
    private static let jpeg: Data = {
        let ctx = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.3, green: 0.5, blue: 0.7, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        return data as Data
    }()

    func testDownloadsUntilPoolHasEight() {
        var p = pool()
        for _ in 0..<8 { XCTAssertNotNil(p.next(list: list)) }
        XCTAssertEqual(fetches, 8)
        XCTAssertNotNil(p.next(list: list))
        XCTAssertEqual(fetches, 8, "pool has 8: no new download within 4 minutes")
    }

    func testThrottlesToOnePerFourMinutes() {
        var p = pool()
        for _ in 0..<8 { _ = p.next(list: list) }
        clock += 4 * 60
        _ = p.next(list: list)
        XCTAssertEqual(fetches, 9)
        clock += 60
        _ = p.next(list: list)
        XCTAssertEqual(fetches, 9)
    }

    func testBacksOffAfterFailure() {
        var p = pool()
        failing = true
        XCTAssertNil(p.next(list: list))
        let afterFirst = fetches
        XCTAssertGreaterThan(afterFirst, 0)
        clock += 5 * 60
        XCTAssertNil(p.next(list: list))
        XCTAssertEqual(fetches, afterFirst, "backing off: no new attempts within 10 minutes")
        clock += 6 * 60
        _ = p.next(list: list)
        XCTAssertGreaterThan(fetches, afterFirst)
    }

    func testRotationAvoidsRecent() {
        var p = pool()
        for _ in 0..<10 { clock += 4 * 60; _ = p.next(list: list) }
        XCTAssertEqual(fetches, 10)
        var shown: [String] = []
        for _ in 0..<30 {
            clock += 30
            guard let (painting, _) = p.next(list: list) else { return XCTFail("nothing from the pool") }
            XCTAssertFalse(shown.suffix(5).contains(painting.file), "repeated \(painting.file) within 5")
            shown.append(painting.file)
        }
        XCTAssertEqual(fetches, 10 + 3, "one new download per 4 minutes of rotation")
    }
}
