import XCTest
@testable import Vinyl
@testable import VinylCore

/// Tests for the final review's Important findings.
final class ReviewFixTests: XCTestCase {
    // 1. The painting list is only loaded when a download is due, and an empty list backs off.
    func testListLoadedOnlyWhenDownloadDue() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var clock = Date(timeIntervalSince1970: 0)
        var listLoads = 0
        var pool = PaintingPool(dir: dir, now: { clock }, fetch: { _ in throw URLError(.notConnectedToInternet) })
        let loadList: () -> [Painting] = { listLoads += 1; return [] }   // offline: no list
        XCTAssertNil(pool.next(loadList: loadList))
        XCTAssertEqual(listLoads, 1)
        for _ in 0..<10 { clock += 30; _ = pool.next(loadList: loadList) }   // 5 minutes of 30 s ticks
        XCTAssertEqual(listLoads, 1, "backing off: no list requests")
        clock += 6 * 60
        _ = pool.next(loadList: loadList)
        XCTAssertEqual(listLoads, 2)
    }

    // 2. The detailed / painting style only where its live parts can be shown.
    func testStyleOffWhereLivePartsCantShow() {
        XCTAssertEqual(SceneFeatures.effectiveStyle(detailed: true, paintings: true, scene: .listeningRoom,
                                                    hideBackground: true, isPhoto: false).detailed, false)
        XCTAssertEqual(SceneFeatures.effectiveStyle(detailed: true, paintings: true, scene: .listeningRoom,
                                                    hideBackground: true, isPhoto: false).paintings, false)
        XCTAssertEqual(SceneFeatures.effectiveStyle(detailed: true, paintings: false, scene: .afterHours,
                                                    hideBackground: false, isPhoto: false).detailed, true)
    }

    // 3. Background work stops when nothing is visible or in Low Power.
    func testBackgroundWorkPausesWhenSuspended() {
        let visible = BackgroundWork.plan(suspended: false, lowPower: false, playing: true, armShown: true,
                                          lyricsShowing: true, paintingsShown: true)
        XCTAssertTrue(visible.armTimer && visible.fastPolling && visible.progressAnimated && visible.paintings)
        let hidden = BackgroundWork.plan(suspended: true, lowPower: false, playing: true, armShown: true,
                                         lyricsShowing: true, paintingsShown: true)
        XCTAssertFalse(hidden.armTimer || hidden.fastPolling || hidden.progressAnimated || hidden.paintings)
        let lowPower = BackgroundWork.plan(suspended: false, lowPower: true, playing: true, armShown: true,
                                           lyricsShowing: false, paintingsShown: false)
        XCTAssertFalse(lowPower.progressAnimated)
        let noArm = BackgroundWork.plan(suspended: false, lowPower: false, playing: true, armShown: false,
                                        lyricsShowing: false, paintingsShown: false)
        XCTAssertFalse(noArm.armTimer || noArm.fastPolling)
    }

    // 4. Small target changes during a swing don't restart or snap it.
    func testRetargetDuringSwingKeepsMoving() {
        PlaceholderPlates.setStyle(theme: .warm, detailed: true, paintings: false)
        defer { PlaceholderPlates.setStyle(theme: .warm, detailed: false, paintings: false) }
        let arm = ArmLayer(arm: PlaceholderPlates.deskDeckGeometry.arm, recordCenter: CGPoint(x: 901, y: 625),
                           recordRadius: 180, plateHeight: 1080)
        arm.setTarget(playing: true, progress: 0.10)
        XCTAssertTrue(arm.isMoving)
        let started = arm.moveStartedAt
        arm.setTarget(playing: true, progress: 0.11)
        XCTAssertTrue(arm.isMoving, "still swinging")
        XCTAssertEqual(arm.moveStartedAt, started, "not restarted")
    }
}
