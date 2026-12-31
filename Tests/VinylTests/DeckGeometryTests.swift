import XCTest
@testable import Vinyl
@testable import VinylCore

final class DeckGeometryTests: XCTestCase {
    private let recordCenter = CGPoint(x: 901, y: 625)   // listening-room scene.json, plate points
    private let recordRadius: CGFloat = 180

    override func setUp() { PlaceholderPlates.setStyle(theme: .warm, detailed: true, paintings: true) }
    override func tearDown() { PlaceholderPlates.setStyle(theme: .warm, detailed: false, paintings: false) }

    private var deck: DeckGeometry { PlaceholderPlates.deskDeckGeometry }

    func testAngleAtDrawnPoseMatchesAngle0() {
        let arm = deck.arm
        // The arm as drawn has its stylus on the record at (978, 652) (record surface).
        let stylusGround = CGPoint(x: 978, y: 652 + arm.recordHeight)
        let centerGround = CGPoint(x: recordCenter.x, y: recordCenter.y + arm.recordHeight)
        let d = hypot(stylusGround.x - centerGround.x, (stylusGround.y - centerGround.y) / arm.squash)
        XCTAssertEqual(arm.angle(stylusDistance: d, recordCenter: recordCenter), arm.angle0, accuracy: 0.001)
    }

    func testProgressIsMonotonic() {
        let arm = deck.arm
        let a0 = arm.angle(forProgress: 0, recordCenter: recordCenter, recordRadius: recordRadius)
        let a1 = arm.angle(forProgress: 0.5, recordCenter: recordCenter, recordRadius: recordRadius)
        let a2 = arm.angle(forProgress: 1, recordCenter: recordCenter, recordRadius: recordRadius)
        // Moving toward the label swings the arm further from its rest (larger angle here).
        XCTAssertTrue((a0 < a1 && a1 < a2) || (a0 > a1 && a1 > a2), "\(a0) \(a1) \(a2)")
        XCTAssertNotEqual(arm.angle(forProgress: nil, recordCenter: recordCenter, recordRadius: recordRadius), a0)
    }

    func testExportedJSONUnchanged() throws {
        let json = deck.plateJSON()
        let arm = try XCTUnwrap(json["arm"] as? [String: Any])
        XCTAssertEqual(arm["ground"] as? [Double], [1170.0 / 1920, 604.0 / 1080])
        XCTAssertEqual(arm["pivotHeight"] as? Double, 52)
        XCTAssertEqual(arm["recordHeight"] as? Double, 24)
        XCTAssertEqual((arm["rest"] as? Double) ?? 0, 85 * .pi / 180, accuracy: 1e-9)
        let volume = try XCTUnwrap(json["volume"] as? [String: Any])
        XCTAssertEqual(volume["from"] as? [Double], [1058.0 / 1920, 729.0 / 1080])
        let wall = try XCTUnwrap(json["wallArt"] as? [String: Any])
        XCTAssertEqual(wall["box"] as? [Double], [640.0 / 1920, 80.0 / 1080, 640.0 / 1920, 420.0 / 1080])
    }
}
