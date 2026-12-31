import XCTest
@testable import Vinyl
@testable import VinylCore

final class StyleTests: XCTestCase {
    override func tearDown() {
        PlaceholderPlates.setStyle(theme: .warm, detailed: false, paintings: false)
    }

    func testCacheKeyChangesWithStyle() {
        PlaceholderPlates.setStyle(theme: .warm, detailed: false, paintings: false)
        let warm = PlaceholderPlates.cacheKey(.listeningRoom)
        PlaceholderPlates.setStyle(theme: .green, detailed: false, paintings: false)
        let green = PlaceholderPlates.cacheKey(.listeningRoom)
        PlaceholderPlates.setStyle(theme: .green, detailed: true, paintings: false)
        let detailed = PlaceholderPlates.cacheKey(.listeningRoom)
        PlaceholderPlates.setStyle(theme: .green, detailed: true, paintings: true)
        let paintings = PlaceholderPlates.cacheKey(.listeningRoom)
        XCTAssertEqual(Set([warm, green, detailed, paintings]).count, 4)
    }

    func testStackPlaceholdersFollowTheme() {
        PlaceholderPlates.setStyle(theme: .warm, detailed: false, paintings: false)
        let warm = pixel(PlaceholderPlates.stackPlaceholder(0), 128, 128)
        PlaceholderPlates.setStyle(theme: .green, detailed: false, paintings: false)
        let green = pixel(PlaceholderPlates.stackPlaceholder(0), 128, 128)
        XCTAssertNotEqual(warm, green)
    }

    private func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
        return px
    }
}
