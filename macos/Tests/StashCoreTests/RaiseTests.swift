import XCTest
@testable import StashCore

final class RaiseTests: XCTestCase {
    let zones = ["s": Zones(screenID: "s", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: Settings())]

    private func rec(_ id: Int, y: Double, w: Double = 600, h: Double, side: Side = .right) -> Record {
        Record(id: id, screen: "s", side: side, y: y, w: w, h: h, pose: .tucked, depth: id, app: "A", bundleID: nil,
               title: "", pre: Rect(x: 0, y: 0, w: w, h: h))
    }

    func testOnlyOverlappingAreRaised() {
        var m = Model()
        // 1 är störst och har just fällts in. 2 ligger över den och överlappar, 3 överlappar ingen.
        m.records = [rec(1, y: 100, h: 500), rec(2, y: 400, h: 300), rec(3, y: 800, h: 200)]
        XCTAssertEqual(m.above(m.records[0]).map(\.id), [2, 3])
        XCTAssertEqual(m.toRaise(over: m.records[0], zones: zones).map(\.id), [2])
    }

    func testRaisedOneDragsItsOwnCoverAlong() {
        var m = Model()
        // 3 överlappar inte 1, men ligger över 2: lyfts 2 hamnar den över 3, så 3 måste med.
        m.records = [rec(1, y: 100, h: 400), rec(2, y: 400, h: 300), rec(3, y: 650, h: 200)]
        XCTAssertEqual(m.toRaise(over: m.records[0], zones: zones).map(\.id), [2, 3])
    }

    func testNothingToRaiseWhenStackDoesNotOverlap() {
        var m = Model()
        m.records = [rec(1, y: 100, h: 300), rec(2, y: 420, h: 250), rec(3, y: 100, h: 200, side: .left)]
        XCTAssertTrue(m.toRaise(over: m.records[0], zones: zones).isEmpty)
    }
}
