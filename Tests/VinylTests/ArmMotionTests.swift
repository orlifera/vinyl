import XCTest
@testable import Vinyl
@testable import VinylCore

final class ArmMotionTests: XCTestCase {
    func testMotionEndpoints() {
        let start = ArmMotion.state(from: 1.5, to: 2.3, t: 0)
        XCTAssertEqual(start.angle, 1.5, accuracy: 1e-9)
        XCTAssertEqual(start.lift, 0, accuracy: 1e-9)
        let end = ArmMotion.state(from: 1.5, to: 2.3, t: 1)
        XCTAssertEqual(end.angle, 2.3, accuracy: 1e-9)
        XCTAssertEqual(end.lift, 0, accuracy: 1e-9)
        XCTAssertEqual(ArmMotion.state(from: 1.5, to: 2.3, t: 0.5).lift, 12, accuracy: 1e-9)
        // Lifts first, then swings: no swing during the first 18%.
        XCTAssertEqual(ArmMotion.state(from: 1.5, to: 2.3, t: 0.15).angle, 1.5, accuracy: 1e-9)
    }

    func testSmallChangesDontLift() {
        XCTAssertFalse(ArmMotion.isBigMove(from: 2.0, to: 2.05))
        XCTAssertTrue(ArmMotion.isBigMove(from: 1.48, to: 2.2))
    }
}
