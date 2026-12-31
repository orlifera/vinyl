import XCTest
@testable import VinylCore

final class SceneModelTests: XCTestCase {
    override func tearDown() {
        SceneTheme.current = .warm
        SceneStyle.detailed = false
        SceneStyle.paintings = false
    }

    // MARK: Scenes and their geometry

    func testScenes() {
        XCTAssertEqual(SceneID.allCases.map(\.id), ["listening-room", "after-hours", "turntable"])
        XCTAssertEqual(SceneID.allCases.map(\.displayName), ["Listening Room", "After Hours", "Turntable"])
        XCTAssertEqual(SceneID.allCases.map(\.isPerspective), [true, true, false])
        XCTAssertTrue(SceneID.allCases.allSatisfy(\.isAvailable))
    }

    func testBundledSceneFilesAreRead() throws {
        // The scene.json files the app ships with.
        let scenes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Assets/Scenes")
        for id in SceneID.allCases {
            let data = try Data(contentsOf: scenes.appendingPathComponent("\(id.rawValue)/scene.json"))
            let config = try JSONDecoder().decode(SceneConfig.self, from: data)
            XCTAssertEqual(config.record.center.count, 2, id.rawValue)
            XCTAssertEqual(config.sleeve?.corners.count, 4, id.rawValue)
            XCTAssertGreaterThan(config.record.radiusX, 0)
            // What the calibration window saves can be read back unchanged.
            let saved = try JSONEncoder().encode(config.rounded())
            XCTAssertEqual(try JSONDecoder().decode(SceneConfig.self, from: saved), config.rounded())
        }
    }

    func testOnlyTheRecordIsRequired() throws {
        let config = try JSONDecoder().decode(SceneConfig.self, from: Data(#"{"record": {"center": [0.5, 0.5], "radiusX": 0.1, "radiusY": 0.2}}"#.utf8))
        XCTAssertNil(config.sleeve); XCTAssertNil(config.stack); XCTAssertNil(config.tint); XCTAssertNil(config.aspect)
        XCTAssertEqual(config.record, RecordConfig(center: [0.5, 0.5], radiusX: 0.1, radiusY: 0.2))
        XCTAssertThrowsError(try JSONDecoder().decode(SceneConfig.self, from: Data("{}".utf8)))
    }

    func testBuiltinIsTheFlatTurntable() {
        let b = SceneConfig.builtin(.afterHours)
        XCTAssertEqual(b, SceneConfig.builtin(.turntable), "the last resort is the same for every scene")
        XCTAssertEqual(b.record.tiltDeg, 0)
        XCTAssertEqual(b.aspect, 16.0 / 9.0)
        XCTAssertEqual(b.pausesInLowPower, false)
        // A round record on a 16:9 plate.
        XCTAssertEqual(b.record.radiusX * 1920, b.record.radiusY * 1080, accuracy: 0.1)
    }

    func testRoundingToFourDecimals() {
        var c = SceneConfig.builtin(.turntable)
        c.sleeve = QuadConfig(corners: [[0.123449, 0.5], [0.98765432, 0.00004], [1, 1], [0, 1]], shadow: true, gloss: 0.3, falloff: 0.123456)
        c.stack = [QuadConfig(corners: [[0.111111, 0.222222], [0.3, 0.4], [0.5, 0.6], [0.7, 0.8]])]
        c.record = RecordConfig(center: [0.53491234, 0.49999], radiusX: 0.17716, radiusY: 0.31484, tiltDeg: 12.3456789, labelRatio: 0.33)
        c.focalPoint = [0.55556, 0.44444]
        let r = c.rounded()
        XCTAssertEqual(r.sleeve?.corners, [[0.1234, 0.5], [0.9877, 0], [1, 1], [0, 1]])
        XCTAssertEqual(r.sleeve?.falloff, 0.123456, "only positions are rounded")
        XCTAssertEqual(r.stack?[0].corners[0], [0.1111, 0.2222])
        XCTAssertEqual(r.record.center, [0.5349, 0.5])
        XCTAssertEqual(r.record.radiusX, 0.1772); XCTAssertEqual(r.record.radiusY, 0.3148)
        XCTAssertEqual(r.record.tiltDeg, 12.3456789)
        XCTAssertEqual(r.focalPoint, [0.5556, 0.4444])
        var bare = c; bare.sleeve = nil; bare.stack = nil; bare.focalPoint = nil
        XCTAssertNil(bare.rounded().sleeve); XCTAssertNil(bare.rounded().stack); XCTAssertNil(bare.rounded().focalPoint)
    }

    func testPlateSpaceFlipsToCoreAnimationsYUp() {
        let wide = PlateSpace(aspect: 16.0 / 9.0)
        XCTAssertEqual(wide.size, CGSize(width: 1920, height: 1080))
        XCTAssertEqual(PlateSpace(aspect: 1.5).size.height, 1280)
        XCTAssertEqual(wide.point([0, 0]), CGPoint(x: 0, y: 1080), "top left")
        XCTAssertEqual(wide.point([0.5, 0.75]), CGPoint(x: 960, y: 270))
        XCTAssertEqual(wide.rect(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.25)), CGRect(x: 480, y: 540, width: 960, height: 270))
    }

    func testContentBoxHoldsTheDeckTheSleeveAndMostOfThePainting() {
        let plate = CGSize(width: 1920, height: 1080)
        var c = SceneConfig.builtin(.turntable)
        c.record = RecordConfig(center: [0.5, 0.5], radiusX: 0.1, radiusY: 0.1)
        c.sleeve = nil
        // The deck alone: 1.1 radii left of the centre, 2 right, 0.9 up, 1.05 down.
        let deck = Framing.content(config: c, plate: plate, wallArt: nil)
        XCTAssertEqual(deck.minX, 0.5 - 0.11, accuracy: 1e-9); XCTAssertEqual(deck.maxX, 0.5 + 0.2, accuracy: 1e-9)
        XCTAssertEqual(deck.minY, 0.5 - 192 * 0.9 / 1080, accuracy: 1e-9); XCTAssertEqual(deck.maxY, 0.5 + 192 * 1.05 / 1080, accuracy: 1e-9)
        // The sleeve widens it.
        c.sleeve = QuadConfig(corners: [[0.1, 0.2], [0.3, 0.2], [0.3, 0.8], [0.1, 0.8]])
        let withSleeve = Framing.content(config: c, plate: plate, wallArt: nil)
        XCTAssertEqual(withSleeve.minX, 0.1, accuracy: 1e-9); XCTAssertEqual(withSleeve.minY, 0.2, accuracy: 1e-9)
        XCTAssertEqual(withSleeve.maxY, 0.8, accuracy: 1e-9); XCTAssertEqual(withSleeve.maxX, deck.maxX, accuracy: 1e-9)
        // A painting above raises the top to a fifth of the way down the painting, and changes nothing else.
        let art = CGRect(x: 640, y: 80, width: 640, height: 400)
        let withArt = Framing.content(config: c, plate: plate, wallArt: art)
        XCTAssertEqual(withArt.minY, 160.0 / 1080, accuracy: 1e-9)
        XCTAssertEqual(withArt.maxY, withSleeve.maxY, accuracy: 1e-9); XCTAssertEqual(withArt.minX, withSleeve.minX, accuracy: 1e-9)
        // A painting lower than the content's top changes nothing.
        XCTAssertEqual(Framing.content(config: c, plate: plate, wallArt: CGRect(x: 640, y: 300, width: 640, height: 400)), withSleeve)
    }

    func testZoomOnATallScreenCentresContentTooTallToFit() {
        // Content taller than what the zoomed view shows: centred on the content, not on the focal point.
        let f = Framing.layout(plate: CGSize(width: 1920, height: 1080), view: CGSize(width: 1920, height: 400),
                               focal: CGPoint(x: 0.5, y: 0.5), content: CGRect(x: 0.4, y: 0.1, width: 0.2, height: 0.6), zoom: 1.5)
        let sh = 1080 * f.scale
        XCTAssertEqual(f.origin.y, 200 - (1 - 0.4) * sh, accuracy: 1e-6)
    }

    func testZoomOnANarrowScreenCentresContentTooWideToFit() {
        let f = Framing.layout(plate: CGSize(width: 1920, height: 1080), view: CGSize(width: 400, height: 1080),
                               focal: CGPoint(x: 0.5, y: 0.5), content: CGRect(x: 0.2, y: 0.4, width: 0.5, height: 0.2), zoom: 1.5)
        let sw = 1920 * f.scale
        XCTAssertEqual(f.scale, 1.5, accuracy: 1e-9)
        XCTAssertEqual(f.origin.x, 200 - 0.45 * sw, accuracy: 1e-6, "the middle of the content in the middle of the screen")
    }

    // MARK: Themes and style

    func testThemePicksItsOwnValue() {
        var seen: [String] = []
        for t in SceneTheme.allCases {
            SceneTheme.current = t
            seen.append(SceneTheme.pick("warm", green: "green", wine: "wine", gray: "gray"))
        }
        XCTAssertEqual(seen, ["warm", "green", "wine", "gray"])
    }

    func testTintsOnlyInTheRoomsAndNotInWarm() {
        for id in SceneID.allCases {
            SceneTheme.current = .warm
            XCTAssertNil(SceneTheme.tint(id))
        }
        var tints: Set<String> = []
        for t in [SceneTheme.green, .wine, .gray] {
            SceneTheme.current = t
            XCTAssertNil(SceneTheme.tint(.turntable))
            for id in [SceneID.listeningRoom, .afterHours] {
                let hex = try? XCTUnwrap(SceneTheme.tint(id))
                XCTAssertNotNil(hex.flatMap(HexColor.init), "\(t) \(id) is a colour")
                tints.insert(hex ?? "")
            }
        }
        XCTAssertEqual(tints.count, 6, "one light per theme and room")
    }

    func testPlatesAreRedrawnWhenSceneThemeOrStyleChanges() {
        XCTAssertEqual(SceneStyle.cacheKey(.afterHours), "after-hours|warm|false|false")
        var keys: Set<String> = [SceneStyle.cacheKey(.afterHours), SceneStyle.cacheKey(.listeningRoom)]
        SceneTheme.current = .wine; keys.insert(SceneStyle.cacheKey(.afterHours))
        SceneStyle.detailed = true; keys.insert(SceneStyle.cacheKey(.afterHours))
        SceneStyle.paintings = true; keys.insert(SceneStyle.cacheKey(.afterHours))
        XCTAssertEqual(keys.count, 5)
    }

    func testTurntableSizes() {
        XCTAssertEqual(TurntableSize.allCases.map(\.id), ["normal", "large", "closeUp"])
    }

    // MARK: Colours and the sleeve's perspective

    func testHexColours() {
        XCTAssertEqual(HexColor("#FF8000"), HexColor(red: 1, green: 128.0 / 255, blue: 0))
        XCTAssertEqual(HexColor("  0000ff "), HexColor(red: 0, green: 0, blue: 1))
        XCTAssertNil(HexColor("#FFF"), "no short form")
        XCTAssertNil(HexColor("#GGGGGG"))
        XCTAssertNil(HexColor(""))
    }

    func testTintIsWhiteMixedWithTheLight() throws {
        XCTAssertNil(TintConfig(color: "#FF0000", amount: 0).multiplier, "no tint")
        XCTAssertNil(TintConfig(color: "red", amount: 0.5).multiplier)
        let half = try XCTUnwrap(TintConfig(color: "#FF0000", amount: 0.5).multiplier)
        XCTAssertEqual(half, HexColor(red: 1, green: 0.5, blue: 0.5))
        XCTAssertEqual(TintConfig(color: "#FF0000", amount: 3).multiplier, HexColor(red: 1, green: 0, blue: 0), "never more than the light itself")
    }

    func testHomographyPutsTheCornersOnTheQuad() {
        let size = CGSize(width: 1000, height: 1000)
        let quad = [CGPoint(x: 120, y: 80), CGPoint(x: 520, y: 140), CGPoint(x: 470, y: 610), CGPoint(x: 90, y: 480)]
        let m = Homography.matrix(mapping: size, to: quad)
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 1000, y: 0), CGPoint(x: 1000, y: 1000), CGPoint(x: 0, y: 1000)]
        for (from, to) in zip(corners, quad) {
            let p = m.apply(from)
            XCTAssertEqual(p.x, to.x, accuracy: 1e-6); XCTAssertEqual(p.y, to.y, accuracy: 1e-6)
        }
        XCTAssertNotEqual(m.g, 0, "a leaning sleeve needs perspective")
        // Straight lines stay straight: the middle of the picture is where the quad's diagonals cross.
        let mid = m.apply(CGPoint(x: 500, y: 500))
        func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        XCTAssertEqual(cross(quad[0], quad[2], mid), 0, accuracy: 1e-6)
        XCTAssertEqual(cross(quad[1], quad[3], mid), 0, accuracy: 1e-6)
    }

    func testHomographyOfAParallelogramHasNoPerspective() {
        let quad = [CGPoint(x: 10, y: 20), CGPoint(x: 210, y: 40), CGPoint(x: 260, y: 140), CGPoint(x: 60, y: 120)]
        let m = Homography.matrix(mapping: CGSize(width: 100, height: 50), to: quad)
        XCTAssertEqual(m.g, 0); XCTAssertEqual(m.h, 0)
        XCTAssertEqual(m, Homography.Matrix(a: 2, b: 1, c: 10, d: 0.2, e: 2, f: 20, g: 0, h: 0))
        XCTAssertEqual(m.apply(CGPoint(x: 50, y: 25)), CGPoint(x: 135, y: 80))
    }
}
