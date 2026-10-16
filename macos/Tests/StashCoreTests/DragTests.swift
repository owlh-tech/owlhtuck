import XCTest
@testable import StashCore

final class DragTests: XCTestCase {
    let z = Zones(screen: Rect(x: 0, y: 39, w: 2056, h: 1290), settings: Settings())

    func testGutterPicksSide() {
        XCTAssertEqual(dropTarget(px: 40, py: 500, zones: z, stashed: false, travel: 500, minTravel: 80, edge: 50), .side(.left))
        XCTAssertEqual(dropTarget(px: 2030, py: 500, zones: z, stashed: true, travel: 0, minTravel: 80, edge: 50), .side(.right))
    }

    func testOnlyEdgeZoneSnaps() {
        // i rännan men längre än 50 px från kanten: inte fäst
        XCTAssertEqual(dropTarget(px: 80, py: 500, zones: z, stashed: false, travel: 500, minTravel: 80, edge: 50), .none)
        XCTAssertEqual(dropTarget(px: 1990, py: 500, zones: z, stashed: true, travel: 500, minTravel: 80, edge: 50), .stage)
        XCTAssertEqual(dropTarget(px: 2006, py: 500, zones: z, stashed: true, travel: 500, minTravel: 80, edge: 50), .side(.right))
    }

    func testStageOnlyForStashAfterTravel() {
        XCTAssertEqual(dropTarget(px: 1000, py: 500, zones: z, stashed: false, travel: 500, minTravel: 80, edge: 50), .none)
        XCTAssertEqual(dropTarget(px: 1000, py: 500, zones: z, stashed: true, travel: 50, minTravel: 80, edge: 50), .none)
        XCTAssertEqual(dropTarget(px: 1000, py: 500, zones: z, stashed: true, travel: 120, minTravel: 80, edge: 50), .stage)
    }

    func testDropLandsAtPointerHeight() {
        var m = Model()
        let s = Settings()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: s)
        for id in 1...3 {
            m.stash(id: id, side: .left, frame: Rect(x: 300, y: 300, w: 600, h: 300), app: "A\(id)", bundleID: nil, title: "",
                    centerY: nil, zones: z, settings: s)
        }
        // 1, 2, 3 uppifrån. Ny ruta som släpps högst upp hamnar först, inte sist.
        m.stash(id: 4, side: .left, frame: Rect(x: 900, y: 300, w: 600, h: 300), app: "B", bundleID: nil, title: "",
                centerY: 10, zones: z, settings: s)
        XCTAssertEqual(m.side(.left, on: "s1").map(\.id), [4, 1, 2, 3])
        // En befintlig ruta som släpps längst ner flyttar dit.
        m.stash(id: 1, side: .left, frame: Rect(x: 0, y: 0, w: 600, h: 300), app: "A1", bundleID: nil, title: "",
                centerY: 1190, zones: z, settings: s)
        XCTAssertEqual(m.side(.left, on: "s1").map(\.id), [4, 2, 3, 1])
        XCTAssertLessThan(m.record(4)!.y, m.record(2)!.y)
    }
}
