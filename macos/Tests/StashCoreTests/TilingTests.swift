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
