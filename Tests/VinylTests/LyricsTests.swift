import XCTest
@testable import Vinyl
@testable import VinylCore

final class LyricsTests: XCTestCase {
    func testParsesTimestamps() {
        let lines = LRC.parse("[00:12.34] first\n[01:02.50] second\n[1:05] third")
        XCTAssertEqual(lines.map(\.text), ["first", "second", "third"])
        XCTAssertEqual(lines[0].time, 12.34, accuracy: 1e-9)
        XCTAssertEqual(lines[1].time, 62.5, accuracy: 1e-9)
        XCTAssertEqual(lines[2].time, 65, accuracy: 1e-9)
    }

    func testRejectsHugeTimestamps() {
        let lines = LRC.parse("[99999999:00.00] evil\n[00:xx] junk\n[00:01.00] ok")
        XCTAssertEqual(lines.map(\.text), ["ok"])
    }

    func testIndexBackwardsAfterSeek() {
        let lines = LRC.parse("[00:10.00] a\n[00:20.00] b\n[00:30.00] c")
        XCTAssertNil(LRC.index(at: 5, in: lines))
        XCTAssertEqual(LRC.index(at: 25, in: lines), 1)
        XCTAssertEqual(LRC.index(at: 31, in: lines), 2)
        XCTAssertEqual(LRC.index(at: 12, in: lines), 0)   // after seeking back
    }
}
