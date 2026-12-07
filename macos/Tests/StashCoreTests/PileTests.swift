import XCTest
@testable import StashCore

/// Samma fall som Windows `test_pile` i tst_geometry.qml.
final class PileTests: XCTestCase {
    let z = Zones(screenID: "s", screen: Rect(x: 0, y: 40, w: 3440, h: 1400), settings: Settings())

    private func items(_ n: Int, h: Double) -> [PileItem] { (0..<n).map { PileItem(id: $0, y: Double($0), h: h, seq: $0) } }

    func testAloneStaysWhereItWasPut() {
        XCTAssertEqual(pile([PileItem(id: 1, y: 400, h: 500, seq: 1)], zones: z, minSpan: 150)[0].y, 400)
        // Mitten kvar på skärmen nedtill, aldrig över menyraden.
        XCTAssertEqual(pile([PileItem(id: 1, y: 5000, h: 500, seq: 1)], zones: z, minSpan: 150)[0].y, 1190)
        XCTAssertEqual(pile([PileItem(id: 1, y: -300, h: 500, seq: 1)], zones: z, minSpan: 150)[0].y, 40)
        XCTAssertTrue(pile([], zones: z, minSpan: 150).isEmpty)
    }

    func testOrderIsTheTopEdgesAndSpacingIsEven() {
        let l = pile([PileItem(id: 3, y: 900, h: 500, seq: 1), PileItem(id: 1, y: 50, h: 500, seq: 3),
                      PileItem(id: 2, y: 500, h: 500, seq: 2)], zones: z, minSpan: 150)
        XCTAssertEqual(l.map(\.id), [1, 2, 3])
        XCTAssertEqual(l.map(\.y), [40, 490, 940])       // överst till nederkanten, jämnt
        XCTAssertEqual(l.map(\.runLength), [450, 450, 500])
    }

    func testTiesPutTheLaterLower() {
        let l = pile([PileItem(id: 1, y: 300, h: 400, seq: 5), PileItem(id: 2, y: 300, h: 400, seq: 2)], zones: z, minSpan: 150)
        XCTAssertEqual(l.map(\.id), [2, 1])
    }

    func testSixEachKeepAStrip() {
        let l = pile(items(6, h: 560), zones: z, minSpan: 150)
        XCTAssertTrue(l.allSatisfy { $0.runLength >= 150 })
        XCTAssertEqual(l.map(\.y), l.map(\.y).sorted())
    }

    func testTooManyHangOffThenShrink() {
        let l = pile(items(14, h: 700), zones: z, minSpan: 150)
        XCTAssertLessThanOrEqual(l[13].y + 350, z.screen.maxY)
        XCTAssertGreaterThan(l[13].y + 700, z.screen.maxY)
        XCTAssertTrue(l[1].runLength > 44 && l[1].runLength < 150)
    }

    func testNeverHangsOntoAScreenBelow() {
        let b = Zones(screenID: "s", screen: z.screen, settings: Settings(), seamBottom: true)
        XCTAssertLessThanOrEqual(pile(items(9, h: 600), zones: b, minSpan: 150)[8].y + 600, b.screen.maxY)
        XCTAssertEqual(pile([PileItem(id: 1, y: 5000, h: 600, seq: 1)], zones: b, minSpan: 150)[0].y, 840)
    }

    func testLayingItOutAgainChangesNothing() {
        let a = pile(items(5, h: 500), zones: z, minSpan: 150)
        let b = pile(a.map { PileItem(id: $0.id, y: $0.y, h: 500, seq: 9 - $0.id) }, zones: z, minSpan: 150)
        XCTAssertEqual(a, b)
    }

    func testSpineRunsAlongTheInnermostEdge() {
        let rects = [Rect(x: 0, y: 0, w: 300, h: 600), Rect(x: 0, y: 200, w: 250, h: 600)]
        XCTAssertEqual(spineEdge(.left, rects: rects, runY: 200, runLength: 100), 300)
        XCTAssertEqual(spineEdge(.left, rects: rects, runY: 650, runLength: 100), 250)
        XCTAssertEqual(spineEdge(.right, rects: [Rect(x: 3000, y: 0, w: 400, h: 600), Rect(x: 3050, y: 0, w: 400, h: 600)],
                                 runY: 0, runLength: 100), 3000)
        XCTAssertNil(spineEdge(.left, rects: [], runY: 0, runLength: 100))
    }

    // MARK: Modellen

    private func add(_ m: inout Model, _ id: Int, at y: Double) {
        m.stash(id: id, side: .left, frame: Rect(x: 900, y: y, w: 800, h: 560), app: "A\(id)", bundleID: nil, title: "",
                centerY: nil, zones: z, settings: Settings())
    }

    func testStashJoinsAtItsOwnHeight() {
        var m = Model()
        add(&m, 1, at: 600)
        XCTAssertEqual(m.record(1)?.y, 600)              // 560 är standardhöjden: samma mitt, samma överkant
        add(&m, 2, at: 100)
        XCTAssertEqual(m.side(.left, on: "s").map(\.id), [2, 1])
        XCTAssertTrue(m.record(1)!.isAbove(m.record(2)!))    // längre ner ligger över, trots att den kom först
    }
}
