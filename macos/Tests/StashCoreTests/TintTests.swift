import XCTest
@testable import StashCore

final class TintTests: XCTestCase {
    private func px(_ c: (UInt8, UInt8, UInt8, UInt8), _ n: Int) -> [UInt8] {
        (0..<n).flatMap { _ in [c.0, c.1, c.2, c.3] }
    }

    func testMostCommonSaturatedHueWins() {
        // mest vitt, en del blått, lite rött: blått är appens färg
        let c = dominantColor(rgba: px((255, 255, 255, 255), 600) + px((20, 90, 230, 255), 300) + px((230, 30, 30, 255), 100))
        XCTAssertNotNil(c)
        XCTAssertTrue(c!.b > c!.r && c!.b > c!.g)
    }

    func testTransparentPixelsDoNotCount() {
        let c = dominantColor(rgba: px((230, 30, 30, 0), 900) + px((30, 200, 60, 255), 100))
        XCTAssertTrue(c!.g > c!.r)
    }

    func testGreyIconHasNoColor() {
        XCTAssertNil(dominantColor(rgba: px((40, 40, 40, 255), 500) + px((235, 235, 235, 255), 500)))
        // en handfull färgade bildpunkter räcker inte
        XCTAssertNil(dominantColor(rgba: px((40, 40, 40, 255), 995) + px((30, 200, 60, 255), 5)))
    }

    func testFillIsDarkEnoughForWhiteText() {
        for c in [RGB(r: 1, g: 0.9, b: 0.1), RGB(r: 0.2, g: 0.9, b: 0.4), RGB(r: 0.1, g: 0.3, b: 0.9), RGB(r: 1, g: 1, b: 1)] {
            let f = spineFill(c)
            XCTAssertLessThanOrEqual(f.luminance, 0.18)
            XCTAssertGreaterThanOrEqual((1.05) / (f.luminance + 0.05), 4.5)
        }
        // redan mörk: rörs inte
        let dark = RGB(r: 0.1, g: 0.1, b: 0.4)
        XCTAssertEqual(spineFill(dark), dark)
    }

    func testHexRoundTrip() {
        XCTAssertEqual(RGB(hex: "#e74856")?.hex, "#e74856")
        for bad in ["", "e74856", "#e7485", "#e7485g", "#+74856"] { XCTAssertNil(RGB(hex: bad), bad) }
    }

    func testTextColourFollowsTheFill() {
        XCTAssertTrue(RGB(hex: "#ffffff")!.wantsDarkText)
        XCTAssertTrue(RGB(hex: "#ffb900")!.wantsDarkText)
        XCTAssertFalse(RGB(hex: "#202060")!.wantsDarkText)
    }

    func testNextSwatchIsUnused() {
        XCTAssertEqual(nextSwatch([:]), swatches[0])
        XCTAssertEqual(nextSwatch(["a": swatches[0], "b": swatches[2]]), swatches[1])
    }
}
