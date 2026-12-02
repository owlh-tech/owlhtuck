import XCTest
@testable import StashCore

final class TilingTests: XCTestCase {
    let stage = Rect(x: 100, y: 0, w: 1608, h: 1000)

    func testOneWindowFillsTheStage() {
        XCTAssertEqual(dwindle(stage, count: 1, gap: 8), [stage])
        XCTAssertEqual(dwindle(stage, count: 0, gap: 8), [])
    }

    func testTwoSideBySideOnAWideStage() {
        let r = dwindle(stage, count: 2, gap: 8)
        XCTAssertEqual(r[0], Rect(x: 100, y: 0, w: 800, h: 1000))
        XCTAssertEqual(r[1], Rect(x: 908, y: 0, w: 800, h: 1000))
    }

    func testThirdSplitsTheLastOneOverAndUnder() {
        let r = dwindle(stage, count: 3, gap: 8)
        XCTAssertEqual(r[0], Rect(x: 100, y: 0, w: 800, h: 1000))
        XCTAssertEqual(r[1], Rect(x: 908, y: 0, w: 800, h: 496))
        XCTAssertEqual(r[2], Rect(x: 908, y: 504, w: 800, h: 496))
    }

    func testThirdGoesOverAndUnderOnAnUltrawideToo() {
        let wide = Rect(x: 0, y: 0, w: 3008, h: 1000)    // halvan är fortfarande bredare än hög
        let r = dwindle(wide, count: 3, gap: 8)
        XCTAssertEqual(r[1], Rect(x: 1508, y: 0, w: 1500, h: 496))
        XCTAssertEqual(r[2], Rect(x: 1508, y: 504, w: 1500, h: 496))
        XCTAssertEqual(dwindle(wide, count: 4, gap: 8)[3].h, 496)   // fjärde delar sida vid sida igen
    }

    func testTilesStayInsideAndDoNotOverlap() {
        for n in 1...7 {
            let r = dwindle(stage, count: n, gap: 8)
            XCTAssertEqual(r.count, n)
            for (i, a) in r.enumerated() {
                XCTAssertTrue(a.x >= stage.x && a.y >= stage.y && a.maxX <= stage.maxX && a.maxY <= stage.maxY)
                for b in r[(i + 1)...] { XCTAssertFalse(a.intersects(b), "\(n): \(a) \(b)") }
            }
        }
    }

    func testRatiosMoveTheSplit() {
        let r = dwindle(stage, count: 2, gap: 8, ratios: [0.25])
        XCTAssertEqual(r[0], Rect(x: 100, y: 0, w: 400, h: 1000))
        XCTAssertEqual(r[1], Rect(x: 508, y: 0, w: 1200, h: 1000))
    }

    func testDraggingTheMiddleOfTwoMovesTheSplit() {
        // Vänstra fönstrets högra kant dras från 900 till 1300.
        let left = resizedTileRatios(stage, count: 2, gap: 8, ratios: [], index: 0,
                                     to: Rect(x: 100, y: 0, w: 1200, h: 1000))
        XCTAssertEqual(left, [0.75])
        // Samma linje från högra fönstrets vänstra kant.
        let right = resizedTileRatios(stage, count: 2, gap: 8, ratios: [], index: 1,
                                      to: Rect(x: 1308, y: 0, w: 400, h: 1000))
        XCTAssertEqual(right, [0.75])
        XCTAssertEqual(dwindle(stage, count: 2, gap: 8, ratios: right)[1], Rect(x: 1308, y: 0, w: 400, h: 1000))
    }

    func testOuterEdgesAndStillEdgesChangeNothing() {
        // Övre kanten på vänstra fönstret ligger mot scenens kant.
        let r = resizedTileRatios(stage, count: 2, gap: 8, ratios: [0.3], index: 0,
                                  to: Rect(x: 100, y: 100, w: 480, h: 900))
        XCTAssertEqual(r, [0.3])
    }

    func testEachEdgeMovesItsOwnSplit() {
        // A | (B / C). B:s vänsterkant flyttar delning 0, dess underkant delning 1.
        let b = resizedTileRatios(stage, count: 3, gap: 8, ratios: [], index: 1,
                                  to: Rect(x: 508, y: 0, w: 1200, h: 746))
        XCTAssertEqual(b[0], 0.25)
        // Resten blir bredare än hög men delas ändå över och under, som förut.
        XCTAssertEqual(dwindle(stage, count: 3, gap: 8, ratios: b)[1], Rect(x: 508, y: 0, w: 1200, h: 746))
        // C:s överkant flyttar delning 1, inte 0.
        let c = resizedTileRatios(stage, count: 3, gap: 8, ratios: [], index: 2,
                                  to: Rect(x: 908, y: 254, w: 800, h: 746))
        XCTAssertEqual(c[0], 0.5)
        XCTAssertEqual(dwindle(stage, count: 3, gap: 8, ratios: c)[2], Rect(x: 908, y: 254, w: 800, h: 746))
    }

    func testRatiosAreClamped() {
        let r = resizedTileRatios(stage, count: 2, gap: 8, ratios: [], index: 0, to: Rect(x: 100, y: 0, w: 20, h: 1000))
        XCTAssertEqual(r, [tileRatioRange.lowerBound])
    }

    func testModelKeepsSplitsAsWindowsComeAndGo() {
        var m = Model()
        for id in 1...3 { m.addTile(id, pre: nil, on: "s") }
        XCTAssertTrue(m.resizeTile(1, to: Rect(x: 100, y: 0, w: 1200, h: 1000), stage: stage, gap: 8))
        XCTAssertEqual(m.tileSplits["s"], [0.75, 0.5])
        XCTAssertEqual(m.tileFrame(2, stage: stage, gap: 8), Rect(x: 1308, y: 0, w: 400, h: 496))
        m.swapTiles(1, 2)                               // rutorna står kvar, fönstren byter
        XCTAssertEqual(m.tileFrame(1, stage: stage, gap: 8), Rect(x: 1308, y: 0, w: 400, h: 496))
        m.removeTile(3)                                 // sist: delningen före det försvinner
        XCTAssertEqual(m.tileSplits["s"], [0.75])
        m.removeTile(2)
        XCTAssertNil(m.tileSplits["s"])
        m.addTile(4, pre: nil, on: "s")
        XCTAssertEqual(m.tileFrame(4, stage: stage, gap: 8), Rect(x: 908, y: 0, w: 800, h: 1000))
    }

    func testOldSavedModelWithoutSplitsDecodes() throws {
        var m = Model()
        m.addTile(1, pre: nil, on: "s")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as! [String: Any]
        json["splitLists"] = nil
        let back = try JSONDecoder().decode(Model.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back.tileSplits, [:])
    }

    func testModelKeepsOrderAndFallsBackToTheLatest() {
        var m = Model()
        m.addTile(1, pre: nil, on: "s")
        m.addTile(2, pre: nil, on: "s")
        m.addTile(3, pre: nil, on: "s")
        XCTAssertEqual(m.mains["s"]?.id, 3)
        m.addTile(1, pre: nil, on: "s")          // redan där: behåller platsen, blir vald
        XCTAssertEqual(m.tiles["s"]?.map(\.id), [1, 2, 3])
        XCTAssertEqual(m.mains["s"]?.id, 1)
        m.removeTile(1)
        XCTAssertEqual(m.tiles["s"]?.map(\.id), [2, 3])
        XCTAssertEqual(m.mains["s"]?.id, 3)
        XCTAssertEqual(m.tileFrame(3, stage: stage, gap: 8), Rect(x: 908, y: 0, w: 800, h: 1000))
    }

    func testStashingATileTakesItOffTheStage() {
        var m = Model()
        let z = Zones(screenID: "s", screen: Rect(x: 0, y: 0, w: 2056, h: 1329), full: Rect(x: 0, y: 0, w: 2056, h: 1329),
                      settings: Settings())
        m.addTile(1, pre: nil, on: "s")
        m.addTile(2, pre: nil, on: "s")
        m.stash(id: 2, side: .left, frame: Rect(x: 0, y: 0, w: 500, h: 500), app: "A", bundleID: nil, title: "",
                centerY: nil, zones: z, settings: Settings())
        XCTAssertEqual(m.tiles["s"]?.map(\.id), [1])
        XCTAssertEqual(m.mains["s"]?.id, 1)
    }

    func testSwapTakesTheTilesPlaceInTheOrder() {
        var m = Model()
        let z = Zones(screenID: "s", screen: Rect(x: 0, y: 0, w: 2056, h: 1329), full: Rect(x: 0, y: 0, w: 2056, h: 1329),
                      settings: Settings())
        m.addTile(1, pre: nil, on: "s")
        m.addTile(2, pre: nil, on: "s")
        m.stash(id: 9, side: .left, frame: Rect(x: 0, y: 0, w: 500, h: 500), app: "A", bundleID: nil, title: "",
                centerY: nil, zones: z, settings: Settings())
        m.swap(stash: 9, tile: (id: 1, frame: Rect(x: 0, y: 0, w: 900, h: 1000), app: "B", bundleID: nil, title: ""),
               zones: ["s": z], settings: Settings(), tiling: true)
        XCTAssertEqual(m.tiles["s"]?.map(\.id), [9, 2])
        XCTAssertEqual(m.mains["s"]?.id, 9)
        XCTAssertNotNil(m.record(1))
    }

    func testOldSnapshotWithoutTilesStillDecodes() throws {
        let old = #"{"records":[],"mains":{},"nextDepth":1,"sizes":{}}"#
        let m = try JSONDecoder().decode(Model.self, from: Data(old.utf8))
        XCTAssertTrue(m.tiles.isEmpty)
    }
}

final class TileNeighborTests: XCTestCase {
    // A | B över C:  A=0, B=1, C=2
    let r = dwindle(Rect(x: 0, y: 0, w: 1608, h: 1000), count: 3, gap: 8)

    func testLeftAndRight() {
        XCTAssertEqual(neighbor(of: 0, in: r, toward: .right), 1)   // B och C lika nära: B, vars mitt ligger närmast
        XCTAssertEqual(neighbor(of: 1, in: r, toward: .left), 0)
        XCTAssertEqual(neighbor(of: 2, in: r, toward: .left), 0)
        XCTAssertNil(neighbor(of: 0, in: r, toward: .left))
    }

    func testUpAndDown() {
        XCTAssertEqual(neighbor(of: 1, in: r, toward: .down), 2)
        XCTAssertEqual(neighbor(of: 2, in: r, toward: .up), 1)
        XCTAssertNil(neighbor(of: 0, in: r, toward: .up))
        XCTAssertNil(neighbor(of: 0, in: r, toward: .down))
    }

    func testSwapTilesSwapsOrder() {
        var m = Model()
        m.addTile(1, pre: nil, on: "s"); m.addTile(2, pre: nil, on: "s"); m.addTile(3, pre: nil, on: "s")
        m.swapTiles(1, 3)
        XCTAssertEqual(m.tiles["s"]?.map(\.id), [3, 2, 1])
        m.addTile(4, pre: nil, on: "t")
        m.swapTiles(3, 4)                       // olika skärmar: inget händer
        XCTAssertEqual(m.tiles["s"]?.map(\.id), [3, 2, 1])
    }
}
