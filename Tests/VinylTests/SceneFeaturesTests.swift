import XCTest
@testable import Vinyl
@testable import VinylCore

final class SceneFeaturesTests: XCTestCase {
    func testFeaturesOnlyInRoomScenes() {
        XCTAssertFalse(SceneFeatures.deckExtrasAvailable(scene: .turntable, hideBackground: false, isPhoto: false))
        XCTAssertFalse(SceneFeatures.deckExtrasAvailable(scene: .listeningRoom, hideBackground: true, isPhoto: false))
        XCTAssertFalse(SceneFeatures.deckExtrasAvailable(scene: .afterHours, hideBackground: false, isPhoto: true))
        XCTAssertTrue(SceneFeatures.deckExtrasAvailable(scene: .listeningRoom, hideBackground: false, isPhoto: false))
        XCTAssertTrue(SceneFeatures.deckExtrasAvailable(scene: .afterHours, hideBackground: false, isPhoto: false))
    }

    func testTurntableSizeZoom() {
        XCTAssertEqual(TurntableSize.allCases.map(\.zoom), [1.0, 1.3, 1.6])
        XCTAssertEqual(TurntableSize.allCases.map(\.displayName), ["Normal", "Large", "Close-up"])
    }
}
