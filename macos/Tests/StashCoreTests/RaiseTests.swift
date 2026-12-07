import XCTest
@testable import StashCore

final class RaiseTests: XCTestCase {
    let zones = ["s": Zones(screenID: "s", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: Settings())]

    private func rec(_ id: Int, y: Double, h: Double, side: Side = .right, pose: Pose = .tucked) -> Record {
        Record(id: id, screen: "s", side: side, y: y, w: 600, h: h, pose: pose, depth: id, app: "A", bundleID: nil,
               title: "", pre: Rect(x: 0, y: 0, w: 600, h: h))
    }
    private func model(_ r: [Record]) -> Model { var m = Model(); m.records = r; return m }

    func testPileInOrderNeedsNothing() {
        let m = model([rec(1, y: 0, h: 500), rec(2, y: 300, h: 500), rec(3, y: 600, h: 500)])
        XCTAssertEqual(m.toRaise(z: [3, 2, 1], zones: zones), [])
    }

    func testReturnedWindowGoesBehindTheOnesBelowIt() {
        let m = model([rec(1, y: 0, h: 500), rec(2, y: 300, h: 500), rec(3, y: 600, h: 500)])
        // 1 har varit utfälld och ligger överst: 2 lyfts över den, och 3 över 2 fast den inte rör 1.
        XCTAssertEqual(m.toRaise(z: [1, 3, 2], zones: zones), [2, 3])
        XCTAssertEqual(m.toRaise(z: [2, 3, 1], zones: zones), [3])
    }

    func testOnlyOverlappingAreRaised() {
        let m = model([rec(1, y: 0, h: 250), rec(2, y: 300, h: 250), rec(3, y: 0, h: 250, side: .left)])
        XCTAssertEqual(m.toRaise(z: [1, 2, 3], zones: zones), [])
    }

    func testOutAndHiddenDoNotCount() {
        let m = model([rec(1, y: 0, h: 500, pose: .peek), rec(2, y: 300, h: 500), rec(3, y: 600, h: 500)])
        XCTAssertEqual(m.toRaise(z: [1, 3, 2], zones: zones), [])     // 1 är ute och ska ligga överst
        XCTAssertEqual(m.toRaise(z: [2], zones: zones), [])           // 3 syns inte
        XCTAssertEqual(m.toRaise(z: [2, 3], on: ["annan"], zones: zones), [])
    }
}
