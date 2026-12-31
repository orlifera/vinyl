import XCTest
@testable import VinylCore

final class MotionTests: XCTestCase {
    // MARK: The platter

    func testFullSpeedIsThirtyThreeAndAThird() {
        XCTAssertEqual(SpinMotion.omega * 60 / (2 * .pi), 100.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(SpinMotion.turnTime, 1.8, accuracy: 1e-12, "one turn every 1.8 seconds")
    }

    func testPlayingTurnsClockwiseAndStartsFasterThanItStops() {
        let on = SpinMotion.target(spinning: true), off = SpinMotion.target(spinning: false)
        XCTAssertEqual(on.velocity, -SpinMotion.omega)
        XCTAssertEqual(off.velocity, 0)
        XCTAssertEqual(on.duration, 0.8)
        XCTAssertEqual(off.duration, 1.2)
    }

    func testRampProgressStopsAtOne() {
        XCTAssertEqual(SpinMotion.progress(elapsed: 0, duration: 0.8), 0)
        XCTAssertEqual(SpinMotion.progress(elapsed: 0.4, duration: 0.8), 0.5)
        XCTAssertEqual(SpinMotion.progress(elapsed: 5, duration: 0.8), 1)
    }

    func testSpinUpIsGentleAtBothEnds() {
        let w = SpinMotion.omega
        XCTAssertEqual(SpinMotion.velocity(from: 0, to: -w, progress: 0), 0)
        XCTAssertEqual(SpinMotion.velocity(from: 0, to: -w, progress: 0.5), -w / 2, accuracy: 1e-12)
        XCTAssertEqual(SpinMotion.velocity(from: 0, to: -w, progress: 1), -w)
        // A tenth of the way in, far less than a tenth of the speed; and it only ever speeds up.
        XCTAssertLessThan(abs(SpinMotion.velocity(from: 0, to: -w, progress: 0.1)), w * 0.03)
        let speeds = stride(from: 0.0, through: 1.0, by: 0.05).map { abs(SpinMotion.velocity(from: 0, to: -w, progress: $0)) }
        XCTAssertEqual(speeds, speeds.sorted())
    }

    func testSpinDownFromMidRampStartsWhereItWas() {
        let v = SpinMotion.velocity(from: -2, to: 0, progress: 0)
        XCTAssertEqual(v, -2)
        XCTAssertEqual(SpinMotion.velocity(from: -2, to: 0, progress: 1), 0)
    }

    func testFrameTimeIsNeverNegativeNorLong() {
        XCTAssertEqual(SpinMotion.frameTime(now: 10.016, last: 10), 0.016, accuracy: 1e-9)
        XCTAssertEqual(SpinMotion.frameTime(now: 12, last: 10), 0.1, "a stalled frame doesn't make the record jump")
        XCTAssertEqual(SpinMotion.frameTime(now: 9, last: 10), 0)
    }

    func testStepUsesTheAverageSpeedAndWrapsAround() {
        XCTAssertEqual(SpinMotion.step(angle: 0, velocity: -1, next: -3, dt: 0.1), -0.2, accuracy: 1e-12)
        let wrapped = SpinMotion.step(angle: -2 * .pi + 0.05, velocity: -1, next: -1, dt: 0.1)
        XCTAssertEqual(wrapped, -0.05, accuracy: 1e-9)
    }

    func testAFullRampTurnsHalfAsFarAsFullSpeedWould() {
        // Smoothstep is symmetric, so spinning up over 0.8 s covers the angle of 0.4 s at full speed.
        var angle = 0.0, v = 0.0, total = 0.0
        let frames = 480
        for i in 1...frames {
            let p = SpinMotion.progress(elapsed: 0.8 * Double(i) / Double(frames), duration: 0.8)
            let next = SpinMotion.velocity(from: 0, to: -SpinMotion.omega, progress: p)
            let before = angle
            angle = SpinMotion.step(angle: angle, velocity: v, next: next, dt: 0.8 / Double(frames))
            total += angle - before
            v = next
        }
        XCTAssertEqual(total, -SpinMotion.omega * 0.4, accuracy: 1e-6)
        XCTAssertEqual(v, -SpinMotion.omega)
    }

    func testSteadyAngle() {
        XCTAssertEqual(SpinMotion.steadyAngle(from: 0.5, elapsed: 0), 0.5)
        XCTAssertEqual(SpinMotion.steadyAngle(from: 0, elapsed: 0.9), -.pi, accuracy: 1e-9, "half a turn in 0.9 s")
        // Ten whole turns later it points the same way, and the angle hasn't grown past one turn.
        let later = SpinMotion.steadyAngle(from: 0.25, elapsed: 18)
        XCTAssertEqual(cos(later), cos(0.25), accuracy: 1e-9); XCTAssertEqual(sin(later), sin(0.25), accuracy: 1e-9)
        XCTAssertLessThan(abs(later), 2 * .pi)
    }

    // MARK: The tonearm

    func testArmLiftsSwingsAndSetsDown() {
        // Up within the first 18%, level until 82%, down by the end.
        XCTAssertEqual(ArmMotion.state(from: 1, to: 2, t: 0.09).lift, 6, accuracy: 1e-9)
        XCTAssertEqual(ArmMotion.state(from: 1, to: 2, t: 0.18).lift, 12, accuracy: 1e-9)
        XCTAssertEqual(ArmMotion.state(from: 1, to: 2, t: 0.6).lift, 12, accuracy: 1e-9)
        XCTAssertEqual(ArmMotion.state(from: 1, to: 2, t: 0.91).lift, 6, accuracy: 1e-9)
        // No swing while lifting or setting down; half way at the middle.
        XCTAssertEqual(ArmMotion.state(from: 1, to: 2, t: 0.5).angle, 1.5, accuracy: 1e-9)
        XCTAssertEqual(ArmMotion.state(from: 1, to: 2, t: 0.9).angle, 2, accuracy: 1e-9)
    }

    func testArmTimeOutsideTheMoveIsClamped() {
        let before = ArmMotion.state(from: 1, to: 2, t: -3), after = ArmMotion.state(from: 1, to: 2, t: 7)
        XCTAssertEqual(before.angle, 1); XCTAssertEqual(before.lift, 0)
        XCTAssertEqual(after.angle, 2); XCTAssertEqual(after.lift, 0, accuracy: 1e-9)
    }

    func testBigMoveThreshold() {
        XCTAssertFalse(ArmMotion.isBigMove(from: 1, to: 1.07))
        XCTAssertTrue(ArmMotion.isBigMove(from: 1.1, to: 1))
    }

    private let arm = DeckGeometry.Arm(ground: CGPoint(x: 1000, y: 600), pivotHeight: 50, recordHeight: 20, squash: 0.5,
                                       length: 200, angle0: 2.5, rest: 1.5)

    func testArmHeightRunsFromThePivotToJustOverTheRecord() {
        XCTAssertEqual(arm.height(at: 0, lift: 0), 50)
        XCTAssertEqual(arm.height(at: 200, lift: 0), 23)
        XCTAssertEqual(arm.height(at: 100, lift: 0), 36.5)
        XCTAssertEqual(arm.height(at: 200, lift: 12), 35, "the stylus rises by the whole lift")
        XCTAssertEqual(arm.height(at: 100, lift: 12), 42.5, "the middle by half of it")
        XCTAssertEqual(arm.height(at: -30, lift: 12), 50, "the counterweight's stub stays at the pivot's height")
    }

    func testTubeBendsOnceEachWayAndIsStraightAtTheEnds() {
        XCTAssertEqual(arm.bend(at: 0), 0)
        XCTAssertEqual(arm.bend(at: 43), 11, accuracy: 1e-9, "a quarter of the bent part: furthest out, 5.5% of the length")
        XCTAssertEqual(arm.bend(at: 86), 0, accuracy: 1e-9)
        XCTAssertEqual(arm.bend(at: 129), -11, accuracy: 1e-9)
        XCTAssertEqual(arm.bend(at: 172), 0, accuracy: 1e-9)
        XCTAssertEqual(arm.bend(at: 195), 0, accuracy: 1e-9, "the headshell is straight")
        XCTAssertEqual(arm.bend(at: -20), 0)
    }

    func testSwingRegionHoldsTheArmFromItsRestToTheLabel() {
        let region = arm.swingRegion
        for angle in stride(from: Double(arm.rest), through: Double(arm.angle0) + 0.3, by: 0.05) {
            for u in [-0.16 * arm.length, 0, arm.length, arm.length + 6] {
                let p = arm.project(angle: CGFloat(angle), u: u, v: arm.bend(at: u), height: arm.height(at: u, lift: ArmMotion.maxLift))
                XCTAssertTrue(region.contains(p), "\(p) at \(angle)")
            }
        }
    }

    func testProjectionSquashesDepthAndRaisesByTheHeight() {
        XCTAssertEqual(arm.project(angle: 0, u: 100, v: 0, height: 0), CGPoint(x: 1100, y: 600))
        let down = arm.project(angle: .pi / 2, u: 100, v: 0, height: 30)
        XCTAssertEqual(down.x, 1000, accuracy: 1e-9)
        XCTAssertEqual(down.y, 600 + 50 - 30, accuracy: 1e-9)
        let across = arm.project(angle: 0, u: 0, v: 10, height: 0)
        XCTAssertEqual(across.x, 1000, accuracy: 1e-9); XCTAssertEqual(across.y, 605, accuracy: 1e-9)
    }

    func testStylusLandsWhereAsked() {
        // The angle for a stylus 150 points from the record's centre puts it there.
        let center = CGPoint(x: 800, y: 620)
        let a = arm.angle(stylusDistance: 150, recordCenter: center)
        let tip = arm.project(angle: a, u: arm.length, v: 0, height: arm.recordHeight)
        XCTAssertEqual(hypot(tip.x - center.x, (tip.y - center.y) / arm.squash), 150, accuracy: 1e-6)
        // Out of reach: as close as the arm gets, without a NaN.
        XCTAssertFalse(arm.angle(stylusDistance: 5000, recordCenter: center).isNaN)
    }

    func testOfTheTwoWaysToReachTheGrooveTheOneNearerTheDrawnArmIsTaken() {
        // The stylus can reach a groove from either side of the line from pivot to spindle; an arm drawn on the
        // other side of that line swings on that side.
        let center = CGPoint(x: 800, y: 620)
        let phi = atan2(80.0, -200.0)   // where the spindle is, seen from the pivot, in the deck's plane
        var other = arm; other.angle0 = CGFloat(phi + 0.6)
        var this = arm; this.angle0 = CGFloat(phi - 0.6)
        let a = this.angle(stylusDistance: 150, recordCenter: center), b = other.angle(stylusDistance: 150, recordCenter: center)
        XCTAssertLessThan(Double(a), phi); XCTAssertGreaterThan(Double(b), phi)
        XCTAssertEqual(Double(a + b) / 2, phi, accuracy: 1e-9, "mirror images")
    }

    func testProgressOutsideTheSongIsClamped() {
        let c = CGPoint(x: 800, y: 620)
        XCTAssertEqual(arm.angle(forProgress: -1, recordCenter: c, recordRadius: 180), arm.angle(forProgress: 0, recordCenter: c, recordRadius: 180))
        XCTAssertEqual(arm.angle(forProgress: 9, recordCenter: c, recordRadius: 180), arm.angle(forProgress: 1, recordCenter: c, recordRadius: 180))
        XCTAssertEqual(arm.angle(forProgress: nil, recordCenter: c, recordRadius: 180), arm.angle(forProgress: 0.25, recordCenter: c, recordRadius: 180))
        XCTAssertEqual(arm.angle(forProgress: 0, recordCenter: c, recordRadius: 180), arm.angle(stylusDistance: 180 * 0.93, recordCenter: c))
        XCTAssertEqual(arm.angle(forProgress: 1, recordCenter: c, recordRadius: 180), arm.angle(stylusDistance: 180 * 0.38, recordCenter: c), accuracy: 1e-9)
    }

    // MARK: The fader

    func testFaderFollowsTheVolume() {
        let deck = DeckGeometry(arm: arm, volumeFrom: CGPoint(x: 100, y: 700), volumeTo: CGPoint(x: 200, y: 720), wallArt: .zero)
        XCTAssertEqual(deck.faderPoint(volume: 0), CGPoint(x: 100, y: 700))
        XCTAssertEqual(deck.faderPoint(volume: 1), CGPoint(x: 200, y: 720))
        XCTAssertEqual(deck.faderPoint(volume: 0.25), CGPoint(x: 125, y: 705))
        XCTAssertEqual(deck.faderPoint(volume: nil), CGPoint(x: 150, y: 710), "in the middle when the output has no volume")
    }
}
