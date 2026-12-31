import XCTest
@testable import VinylCore

final class PreferencesTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "vinyl-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testFirstLaunchKeepsTheOriginalLook() {
        let p = Preferences(defaults)
        XCTAssertEqual(p.scene, .turntable)
        XCTAssertEqual(p.displayMode, .all)
        XCTAssertEqual(p.theme, .warm)
        XCTAssertEqual(p.turntableSize, .normal)
        XCTAssertTrue(p.pauseInLowPower, "on unless turned off")
        XCTAssertFalse(p.hideBackground); XCTAssertFalse(p.detailedDeck); XCTAssertFalse(p.paintings)
        XCTAssertFalse(p.showSubtitle); XCTAssertFalse(p.showProgress); XCTAssertFalse(p.showLyrics)
    }

    func testChoicesAreReadBackByANewLaunch() {
        let p = Preferences(defaults)
        p.scene = .afterHours
        p.displayMode = .main
        p.theme = .wine
        p.turntableSize = .closeUp
        p.pauseInLowPower = false
        p.hideBackground = true; p.detailedDeck = true; p.paintings = true
        p.showSubtitle = true; p.showProgress = true; p.showLyrics = true
        let again = Preferences(UserDefaults(suiteName: suite)!)
        XCTAssertEqual(again.scene, .afterHours)
        XCTAssertEqual(again.displayMode, .main)
        XCTAssertEqual(again.theme, .wine)
        XCTAssertEqual(again.turntableSize, .closeUp)
        XCTAssertFalse(again.pauseInLowPower)
        XCTAssertTrue(again.hideBackground); XCTAssertTrue(again.detailedDeck); XCTAssertTrue(again.paintings)
        XCTAssertTrue(again.showSubtitle); XCTAssertTrue(again.showProgress); XCTAssertTrue(again.showLyrics)
    }

    func testTheyAreKeptUnderTheNamesOlderVersionsUsed() {
        let p = Preferences(defaults)
        p.scene = .listeningRoom; p.displayMode = .main; p.theme = .green; p.turntableSize = .large
        p.pauseInLowPower = false; p.hideBackground = true; p.detailedDeck = true; p.paintings = true
        p.showSubtitle = true; p.showProgress = true; p.showLyrics = true
        XCTAssertEqual(defaults.string(forKey: "scene"), "listening-room")
        XCTAssertEqual(defaults.string(forKey: "displayMode"), "main")
        XCTAssertEqual(defaults.string(forKey: "theme"), "green")
        XCTAssertEqual(defaults.string(forKey: "turntableSize"), "large")
        XCTAssertEqual(defaults.object(forKey: "pauseInLowPower") as? Bool, false)
        for key in ["hideBackground", "detailedDeck", "paintings", "showSubtitle", "showProgress", "showLyrics"] {
            XCTAssertEqual(defaults.object(forKey: key) as? Bool, true, key)
        }
    }

    func testValuesFromAnotherVersionFallBackToTheDefaults() {
        defaults.set("jazz-club", forKey: "scene")
        defaults.set("second", forKey: "displayMode")
        defaults.set("neon", forKey: "theme")
        defaults.set("huge", forKey: "turntableSize")
        defaults.set("yes please", forKey: "pauseInLowPower")
        let p = Preferences(defaults)
        XCTAssertEqual(p.scene, .turntable)
        XCTAssertEqual(p.displayMode, .all)
        XCTAssertEqual(p.theme, .warm)
        XCTAssertEqual(p.turntableSize, .normal)
        XCTAssertTrue(p.pauseInLowPower)
    }

    func testDisplayModes() {
        XCTAssertEqual(DisplayMode.allCases.map(\.id), ["all", "main"])
        XCTAssertEqual(DisplayMode.allCases.map(\.displayName), ["All displays", "Main display only"])
    }
}
