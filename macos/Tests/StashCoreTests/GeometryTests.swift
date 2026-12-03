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

    // MARK: Flera skärmar

    let portrait = Rect(x: 0, y: 0, w: 1440, h: 2560)
    let beside = Rect(x: 1440, y: 500, w: 2560, h: 1440)

    func testSeamsFacingANeighbour() {
        let a = seams(of: portrait, among: [portrait, beside]), b = seams(of: beside, among: [portrait, beside])
        XCTAssertEqual([a.left, a.right], [false, true])
        XCTAssertEqual([b.left, b.right], [true, false])
    }

    func testNoSeamWithoutVerticalOverlap() {
        let diagonal = Rect(x: 1440, y: 2560, w: 2560, h: 1440)
        XCTAssertFalse(seams(of: portrait, among: [portrait, diagonal]).right)
    }

    func testScreenAboveIsNoSeam() {
        let above = Rect(x: 0, y: -1440, w: 2560, h: 1440)
        let s = seams(of: portrait, among: [portrait, above])
        XCTAssertFalse(s.left); XCTAssertFalse(s.right)
    }

    func testSeamHasNoGutterAndStageReachesIt() {
        let z = Zones(screen: beside, settings: Settings(), seamLeft: true)
        XCTAssertFalse(z.left); XCTAssertTrue(z.right)
        XCTAssertEqual(z.stage, Rect(x: beside.x, y: beside.y, w: beside.w - z.gutter, h: beside.h))
        XCTAssertEqual(z.pick(.left), .right)
    }

    func testScreenBetweenTwoHasNoGutter() {
        let z = Zones(screen: beside, settings: Settings(), seamLeft: true, seamRight: true)
        XCTAssertFalse(z.hasGutter)
        XCTAssertEqual(z.stage, beside)
    }

    func testHomeFrameStaysOnItsScreen() {
        let pre = Rect(x: 100, y: 100, w: 800, h: 600)
        XCTAssertEqual(homeFrame(pre, on: portrait, among: [portrait, beside]), pre)
    }

    func testHomeFrameFollowsStashToOtherScreen() {
        let pre = Rect(x: 1440, y: 500, w: 1280, h: 720)     // halva skärmen till höger
        let f = homeFrame(pre, on: portrait, among: [portrait, beside])
        XCTAssertEqual(f, Rect(x: 0, y: 0, w: 720, h: 1280))
    }

    func testHomeFrameFromNowhereLandsOnScreen() {
        let f = homeFrame(Rect(x: 9000, y: 9000, w: 3000, h: 600), on: portrait, among: [portrait, beside])
        XCTAssertEqual(f, Rect(x: 0, y: 1960, w: 1440, h: 600))
    }

    // MARK: Fönster som inte fyller

    let stage = Rect(x: 100, y: 40, w: 1800, h: 1200)

    func testFittedKeepsAWindowThatFills() {
        XCTAssertEqual(fitted(stage, in: stage), stage)
    }

    func testFittedIgnoresCellRounding() {
        let got = Rect(x: 100, y: 40, w: 1792, h: 1188)
        XCTAssertEqual(fitted(got, in: stage), Rect(x: 100, y: 40, w: 1792, h: 1188))
    }

    func testFittedCentresAFixedSizeWindow() {
        XCTAssertEqual(fitted(Rect(x: 100, y: 40, w: 600, h: 400), in: stage), Rect(x: 700, y: 440, w: 600, h: 400))
    }

    func testFittedCentresPerAxis() {
        XCTAssertEqual(fitted(Rect(x: 100, y: 40, w: 700, h: 1200), in: stage), Rect(x: 650, y: 40, w: 700, h: 1200))
    }

    func testFittedPutsARoundedTileAgainstItsNeighbour() {
        // Övre rutan i en kolumn: Terminal avrundar höjden, glappet hamnar mot scenens överkant.
        let top = Rect(x: 1000, y: 40, w: 900, h: 598)
        XCTAssertEqual(fitted(Rect(x: 1000, y: 40, w: 900, h: 590), in: top, stage: stage),
                       Rect(x: 1000, y: 48, w: 900, h: 590))
        // Undre rutan ligger redan mot grannen ovanför.
        let bottom = Rect(x: 1000, y: 642, w: 900, h: 598)
        XCTAssertEqual(fitted(Rect(x: 1000, y: 642, w: 900, h: 590), in: bottom, stage: stage),
                       Rect(x: 1000, y: 642, w: 900, h: 590))
        // Vänster ruta som avrundar bredden läggs mot grannen till höger.
        let left = Rect(x: 100, y: 40, w: 898, h: 1200)
        XCTAssertEqual(fitted(Rect(x: 100, y: 40, w: 890, h: 1200), in: left, stage: stage),
                       Rect(x: 108, y: 40, w: 890, h: 1200))
    }

    func testFittedLeavesAnOversizedWindowInTheCorner() {
        XCTAssertEqual(fitted(Rect(x: 100, y: 40, w: 2000, h: 1300), in: stage), Rect(x: 100, y: 40, w: 2000, h: 1300))
    }

    func testSpillIntoGutter() {
        XCTAssertFalse(spillsIntoGutter(stage, stage: stage))
        XCTAssertFalse(spillsIntoGutter(Rect(x: 300, y: 0, w: 800, h: 600), stage: stage))
        XCTAssertFalse(spillsIntoGutter(Rect(x: 95, y: 40, w: 1810, h: 1200), stage: stage))     // avrundning
        XCTAssertTrue(spillsIntoGutter(Rect(x: 0, y: 40, w: 1000, h: 1200), stage: stage))       // vänster halva av skärmen
        XCTAssertTrue(spillsIntoGutter(Rect(x: 100, y: 40, w: 1900, h: 1200), stage: stage))
    }

    func testUncoveredRun() {
        let (len, y) = uncoveredRun(y: 0, h: 500, covering: [(y: 150, h: 500)])
        XCTAssertEqual(len, 150); XCTAssertEqual(y, 0)
    }
}
