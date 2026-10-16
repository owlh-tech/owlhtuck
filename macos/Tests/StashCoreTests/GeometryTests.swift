import XCTest
@testable import StashCore

final class GeometryTests: XCTestCase {
    let laptop = Rect(x: 0, y: 39, w: 2056, h: 1290)

    func testCompactZones() {
        let z = Zones(screen: laptop, settings: Settings())
        XCTAssertTrue(z.compact)
        XCTAssertEqual(z.gutter, 100)
        XCTAssertEqual(z.stage, Rect(x: 100, y: 39, w: 1856, h: 1290))
    }

    func testWideZones() {
        let z = Zones(screen: Rect(x: 0, y: 0, w: 3440, h: 1440), settings: Settings())
        XCTAssertFalse(z.compact)
        XCTAssertEqual(z.gutter, 420)        // 550 klämt till taket
    }

    func testGutterScalesWithWidth() {
        XCTAssertEqual(Zones(screen: Rect(x: 0, y: 0, w: 2600, h: 1440), settings: Settings()).gutter, 416)
        XCTAssertEqual(Zones(screen: Rect(x: 0, y: 0, w: 5120, h: 1440), settings: Settings()).gutter, 420)
        XCTAssertEqual(Zones(screen: laptop, settings: Settings()).gutter, 100)   // compact: fast
    }

    func testTuckShowsStrip() {
        let z = Zones(screen: laptop, settings: Settings())
        let r = place(side: .left, y: 100, w: 600, h: 400, out: false, zones: z)
        XCTAssertEqual(r.maxX, 76)   // remsan är 76 px
        let p = place(side: .left, y: 100, w: 600, h: 400, out: true, zones: z)
        XCTAssertEqual(p.x, 0)
    }

    func testWideTuckShowsMore() {
        let wide = Rect(x: 0, y: 0, w: 3440, h: 1440)
        let z = Zones(screen: wide, settings: Settings())
        XCTAssertEqual(z.strip, 411)   // 98 % av rännan på 420
        let r = place(side: .right, y: 100, w: 1000, h: 600, out: false, zones: z)
        XCTAssertEqual(r.x, wide.maxX - 411)
        let n = place(side: .left, y: 100, w: 200, h: 600, out: false, zones: z)
        XCTAssertEqual(n.x, -80)        // smalare än remsan: mot kanten, 60 % syns
    }

    func testRecessIsStableAndBounded() {
        let z = Zones(screen: Rect(x: 0, y: 0, w: 3440, h: 1440), settings: Settings())
        XCTAssertEqual(z.recessMax, 60)                     // 40 % av 420 = 168, taket 60
        let vs = (1...20).map { z.visible(id: $0) }
        XCTAssertTrue(vs.allSatisfy { $0 >= z.strip - 60 && $0 <= z.strip })
        XCTAssertGreaterThan(Set(vs).count, 10)             // spridda, inte på en linje
        XCTAssertEqual(z.visible(id: 7), z.visible(id: 7))
    }

    func testDefaultStackOverlaps() {
        let s = Settings()
        let ys = stackColumn(heights: [300, 300], screen: laptop, gap: s.stackGap, spineRun: s.spineRun)
        XCTAssertLessThan(ys[1], ys[0] + 300)               // inget glapp, de överlappar
    }

    func testStackFits() {
        let ys = stackColumn(heights: [400, 400], screen: laptop, gap: 12, spineRun: 150)
        XCTAssertEqual(ys, [39, 451])
    }

    func testStackOverflowKeepsSpineRun() {
        let ys = stackColumn(heights: [800, 800, 800], screen: laptop, gap: 12, spineRun: 150)
        XCTAssertGreaterThanOrEqual(ys[1] - ys[0], 150)
        XCTAssertLessThanOrEqual(ys[2], laptop.maxY - 400)   // centrum på skärmen
    }

    func testNearestSide() {
        XCTAssertEqual(nearestSide(Rect(x: 100, y: 0, w: 800, h: 600), in: laptop), .left)
        XCTAssertEqual(nearestSide(Rect(x: 1200, y: 0, w: 800, h: 600), in: laptop), .right)
    }

    func testClampKeepsSize() {
        let r = clamp(Rect(x: -500, y: 1200, w: 800, h: 600), into: laptop)
        XCTAssertEqual(r, Rect(x: 0, y: laptop.maxY - 600, w: 800, h: 600))
        XCTAssertEqual(clamp(Rect(x: 300, y: 300, w: 800, h: 600), into: laptop), Rect(x: 300, y: 300, w: 800, h: 600))
    }

    func testClipVertically() {
        XCTAssertEqual(clipVertically(Rect(x: 0, y: 1000, w: 500, h: 600), to: laptop), Rect(x: 0, y: 1000, w: 500, h: laptop.maxY - 1000))
    }

    func testDrawerStartAnchorsFacingEdge() {
        let stage = Rect(x: 100, y: 39, w: 1856, h: 1290)
        // från vänster ränna: högerkanten står still
        let l = drawerStart(from: Rect(x: -600, y: 300, w: 700, h: 500), to: stage)
        XCTAssertEqual(l.maxX, 100); XCTAssertEqual(l.w, stage.w); XCTAssertEqual(l.y, stage.y)
        // från höger ränna: vänsterkanten står still
        let r = drawerStart(from: Rect(x: 1980, y: 300, w: 700, h: 500), to: stage)
        XCTAssertEqual(r.x, 1980); XCTAssertEqual(r.h, stage.h)
    }

    func testUncoveredRun() {
        let (len, y) = uncoveredRun(y: 0, h: 500, covering: [(y: 150, h: 500)])
        XCTAssertEqual(len, 150); XCTAssertEqual(y, 0)
    }
}
