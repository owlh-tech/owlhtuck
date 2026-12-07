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

    func testEveryScreenHasRoomForTheSpine() {
        let wide = Rect(x: 0, y: 0, w: 3440, h: 1440)
        let z = Zones(screen: wide, settings: Settings())
        XCTAssertEqual(z.strip, 396)   // rännan på 420 minus taggens plats
        XCTAssertEqual(place(side: .right, y: 100, w: 1000, h: 600, out: false, zones: z).x, wide.maxX - 396)
        // Smalare än remsan: också på linjen, och står kvar där utfälld.
        let n = place(side: .left, y: 100, w: 200, h: 600, out: false, zones: z)
        XCTAssertEqual(n.maxX, 396)
        XCTAssertEqual(place(side: .left, y: 100, w: 200, h: 600, out: true, zones: z), n)
    }

    func testPeekBringsItAllIn() {
        let z = Zones(screen: laptop, settings: Settings())
        XCTAssertEqual(place(side: .right, y: laptop.maxY - 100, w: 700, h: 500, out: true, zones: z),
                       Rect(x: laptop.maxX - 700, y: laptop.maxY - 500, w: 700, h: 500))
        XCTAssertEqual(place(side: .left, y: 300, w: 700, h: 2000, out: true, zones: z).y, laptop.y)   // högre än skärmen
    }

    func testJitterStepsOutStablyAndBounded() {
        var s = Settings()
        let wide = Rect(x: 0, y: 0, w: 3440, h: 1440)
        XCTAssertTrue((1...20).allSatisfy { Zones(screen: wide, settings: s).visible(id: $0) == 396 })   // 0: på linjen
        s.jitter = 1
        let z = Zones(screen: wide, settings: s)
        let vs = (1...20).map { z.visible(id: $0) }
        XCTAssertTrue(vs.allSatisfy { $0 <= 396 && $0 >= 396 - 76 })       // högst 18 % av 420
        XCTAssertGreaterThan(Set(vs).count, 10)
        XCTAssertEqual(z.visible(id: 7), z.visible(id: 7))
    }

    func testHairlineInsetsTheStageButNotTheTuckLine() {
        var s = Settings()
        let off = Zones(screen: laptop, settings: s)
        XCTAssertNil(off.hairline)
        s.hairline = true
        let on = Zones(screen: laptop, settings: s)
        XCTAssertEqual(on.hairline, Rect(x: 106, y: 45, w: 1844, h: 1278))
        XCTAssertEqual(on.stage, Rect(x: 108, y: 47, w: 1840, h: 1274))
        XCTAssertEqual(on.strip, off.strip)
    }

    func testCentredKeepsSizeAndStaysOnScreen() {
        let st = Rect(x: 100, y: 39, w: 1856, h: 1290)
        XCTAssertEqual(centred(Rect(x: 0, y: 0, w: 400, h: 300), on: st, within: laptop), Rect(x: 828, y: 534, w: 400, h: 300))
        // För stor för scenen men inte skärmen: mitt på ändå.
        XCTAssertEqual(centred(Rect(x: 0, y: 0, w: 1900, h: 300), on: st, within: laptop).x, 78)
        // Scenen ligger snett och fönstret når utanför skärmen: håll det inne.
        XCTAssertEqual(centred(Rect(x: 0, y: 0, w: 2000, h: 300), on: Rect(x: 0, y: 39, w: 1956, h: 1290), within: laptop).x, 0)
        // För stort för skärmen: hörnet kvar.
        let big = centred(Rect(x: 0, y: 0, w: 3000, h: 2000), on: st, within: laptop)
        XCTAssertEqual([big.x, big.y], [laptop.x, laptop.y])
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

    func testScreenAboveIsNoSideSeam() {
        let above = Rect(x: 0, y: -1440, w: 2560, h: 1440)
        let s = seams(of: portrait, among: [portrait, above])
        XCTAssertFalse(s.left); XCTAssertFalse(s.right); XCTAssertFalse(s.bottom)
        XCTAssertTrue(seams(of: above, among: [portrait, above]).bottom)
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
}
