import XCTest
@testable import Vinyl
@testable import VinylCore

final class FramingTests: XCTestCase {
    private let plate = CGSize(width: 1920, height: 1080)
    private let focal = CGPoint(x: 0.5, y: 0.55)
    /// Sleeve + deck of the room scenes, normalized (y down).
    private let content = CGRect(x: 0.117, y: 0.152, width: 0.54, height: 0.60)

    /// Today's SceneView.layoutPlate math (CA coordinates, y up).
    private func legacy(view: CGSize) -> (CGFloat, CGPoint) {
        let s = max(view.width / plate.width, view.height / plate.height)
        let sw = plate.width * s, sh = plate.height * s
        let ox = min(0, max(view.width - sw, view.width / 2 - focal.x * sw))
        let oy = min(0, max(view.height - sh, view.height / 2 - (1 - focal.y) * sh))
        return (s, CGPoint(x: ox, y: oy))
    }

    func testZoomOneMatchesTodaysLayout() {
        for view in [CGSize(width: 1728, height: 1080), CGSize(width: 3440, height: 1440)] {
            let new = Framing.layout(plate: plate, view: view, focal: focal, content: content, zoom: 1)
            let old = legacy(view: view)
            XCTAssertEqual(new.scale, old.0, accuracy: 1e-6)
            XCTAssertEqual(new.origin.x, old.1.x, accuracy: 1e-6)
            XCTAssertEqual(new.origin.y, old.1.y, accuracy: 1e-6)
        }
    }

    func testZoomKeepsContentInView() {
        let view = CGSize(width: 1728, height: 1117)
        let f = Framing.layout(plate: plate, view: view, focal: focal, content: content, zoom: 1.6)
        let sw = plate.width * f.scale, sh = plate.height * f.scale
        for p in [CGPoint(x: content.minX, y: content.minY), CGPoint(x: content.maxX, y: content.maxY)] {
            let x = f.origin.x + p.x * sw, y = f.origin.y + (1 - p.y) * sh
            XCTAssertTrue(x >= -1 && x <= view.width + 1, "x \(x)")
            XCTAssertTrue(y >= -1 && y <= view.height + 1, "y \(y)")
        }
        XCTAssertGreaterThan(f.scale, legacy(view: view).0 * 1.3)
    }

    func testZoomCappedWhenContentTooBig() {
        let view = CGSize(width: 1920, height: 1080)
        let wide = CGRect(x: 0.05, y: 0.2, width: 0.9, height: 0.5)
        let f = Framing.layout(plate: plate, view: view, focal: focal, content: wide, zoom: 1.6)
        XCTAssertEqual(f.scale, 1 / (0.9 * 1.06), accuracy: 1e-6)
    }
}
