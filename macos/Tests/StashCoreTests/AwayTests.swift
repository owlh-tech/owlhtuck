import XCTest
@testable import StashCore

/// Skärmar som kopplas ur och in igen.
final class AwayTests: XCTestCase {
    let s = Settings()
    lazy var a = Zones(screenID: "a", screen: Rect(x: 0, y: 0, w: 2000, h: 1000), settings: s)
    lazy var b = Zones(screenID: "b", screen: Rect(x: 2000, y: 0, w: 4000, h: 2000), settings: s)

    private func stash(_ m: inout Model, _ id: Int, _ side: Side, on z: Zones) {
        m.stash(id: id, side: side, frame: Rect(x: z.screen.x + 500, y: 200, w: 800, h: 400), app: "A\(id)", bundleID: nil,
                title: "", centerY: nil, zones: z, settings: s)
    }

    func testStashesKeepTheirSideAndComeHome() {
        var m = Model(), away = Away()
        stash(&m, 1, .right, on: b); stash(&m, 2, .left, on: b); stash(&m, 3, .left, on: a)
        let before = [m.record(1)!, m.record(2)!]
        XCTAssertNil(m.unplug(b, to: a, away: &away))
        XCTAssertEqual(m.record(1)?.screen, "a"); XCTAssertEqual(m.record(1)?.side, .right)
        XCTAssertEqual(m.record(2)?.side, .left)
        XCTAssertEqual(m.record(1)?.w, before[0].w / 2)       // samma andel av skärmen
        m.restack(zones: ["a": a], settings: s)
        // Tillbaka på en annan plats bredvid: samma sida och höjd på skärmen.
        let back = Zones(screenID: "b", screen: Rect(x: -4000, y: 100, w: 4000, h: 2000), settings: s)
        _ = m.plugIn(back, away: &away, tiling: false)
        XCTAssertEqual(m.record(1)?.screen, "b"); XCTAssertEqual(m.record(1)?.side, .right)
        XCTAssertEqual(m.record(1)?.y, before[0].y + 100)
        XCTAssertEqual(m.record(2)?.h, before[1].h)
        XCTAssertEqual(m.record(3)?.screen, "a")
        XCTAssertEqual(away, Away())
    }

    func testMainTakesAFreeStageAndComesHome() {
        var m = Model(), away = Away()
        let pre = Rect(x: 2000, y: 0, w: 2000, h: 1000)
        m.mains["b"] = Main(id: 1, pre: pre)
        XCTAssertNil(m.unplug(b, to: a, away: &away))
        XCTAssertEqual(m.mains, ["a": Main(id: 1, pre: Rect(x: 0, y: 0, w: 1000, h: 500))])
        XCTAssertEqual(m.plugIn(b, away: &away, tiling: false), [1])
        XCTAssertEqual(m.mains, ["b": Main(id: 1, pre: pre)])
    }

    func testMainIsDisplacedFromATakenStageAndComesHomeFromTheStash() {
        var m = Model(), away = Away()
        m.mains = ["a": Main(id: 1, pre: nil), "b": Main(id: 2, pre: nil)]
        XCTAssertEqual(m.unplug(b, to: a, away: &away)?.id, 2)
        XCTAssertEqual(m.mains, ["a": Main(id: 1, pre: nil)])
        stash(&m, 2, .left, on: a)
        XCTAssertEqual(m.plugIn(b, away: &away, tiling: false), [2])
        XCTAssertNil(m.record(2))
        XCTAssertEqual(m.mains, ["a": Main(id: 1, pre: nil), "b": Main(id: 2, pre: nil)])
    }

    func testFirstHomeStands() {
        let c = Zones(screenID: "c", screen: Rect(x: 0, y: 2000, w: 2000, h: 1000), settings: s)
        var m = Model(), away = Away()
        stash(&m, 1, .right, on: b)
        m.mains["b"] = Main(id: 2, pre: nil)
        _ = m.unplug(b, to: a, away: &away)
        _ = m.unplug(a, to: c, away: &away)
        XCTAssertEqual(m.plugIn(a, away: &away, tiling: false), [])       // de stod bara där
        XCTAssertEqual(m.record(1)?.screen, "c")
        XCTAssertEqual(m.plugIn(b, away: &away, tiling: false), [2])
        XCTAssertEqual(m.record(1)?.screen, "b")
    }

    func testTilesShareTheStageLeftAndComeHomeInOrder() {
        var m = Model(), away = Away()
        m.addTile(1, pre: nil, on: "a")
        m.addTile(2, pre: nil, on: "b"); m.addTile(3, pre: nil, on: "b")
        m.tileSplits["b"] = [0.7]
        XCTAssertNil(m.unplug(b, to: a, away: &away))
        XCTAssertEqual(m.tiles["a"]?.map(\.id), [1, 2, 3])
        XCTAssertEqual(m.mains["a"]?.id, 1)
        XCTAssertEqual(m.plugIn(b, away: &away, tiling: true), [2, 3])
        XCTAssertEqual(m.tiles["a"]?.map(\.id), [1]); XCTAssertEqual(m.tiles["b"]?.map(\.id), [2, 3])
        XCTAssertEqual(m.tileSplits["b"], [0.7]); XCTAssertEqual(m.mains["b"]?.id, 3)
    }

    func testForgottenWindowsStayWhereTheyAre() {
        var m = Model(), away = Away()
        stash(&m, 1, .left, on: b)
        m.mains["b"] = Main(id: 2, pre: nil)
        _ = m.unplug(b, to: a, away: &away)
        away.forget(1); away.forget(2)
        XCTAssertEqual(away, Away())
        XCTAssertEqual(m.plugIn(b, away: &away, tiling: false), [])
        XCTAssertEqual(m.record(1)?.screen, "a"); XCTAssertEqual(m.mains["a"]?.id, 2)
    }
}
