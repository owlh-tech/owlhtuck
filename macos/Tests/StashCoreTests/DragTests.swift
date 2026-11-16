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

    func testSeamEdgeDoesNotSnap() {
        let z = Zones(screen: Rect(x: 0, y: 0, w: 2056, h: 1290), settings: Settings(), seamRight: true)
        XCTAssertEqual(dropTarget(px: 2030, py: 500, zones: z, stashed: false, travel: 500, minTravel: 80, edge: 50), .none)
    }

    func testRecordsLeaveASideThatIsGone() {
        var m = Model()
        let s = Settings()
        let screen = Rect(x: 0, y: 0, w: 2000, h: 1200)
        let both = Zones(screenID: "s1", screen: screen, settings: s)
        m.stash(id: 1, side: .right, frame: Rect(x: 300, y: 300, w: 600, h: 300), app: "A", bundleID: nil, title: "",
                centerY: nil, zones: both, settings: s)
        m.moveOffMissingSides(zones: ["s1": Zones(screenID: "s1", screen: screen, settings: s, seamRight: true)])
        XCTAssertEqual(m.record(1)?.side, .left)
    }

    private func saved(on screen: String, side: Side = .right, y: Double = 900, w: Double = 1500, h: Double = 1000) -> Record {
        Record(id: 1, screen: screen, side: side, y: y, w: w, h: h, depth: 1, app: "A", bundleID: nil, title: "",
               pre: Rect(x: 5000, y: 0, w: 800, h: 600))
    }

    func testSavedStashOnGoneScreenMovesToARemainingOne() {
        let s = Settings()
        let z = Zones(screenID: "kvar", screen: Rect(x: 0, y: 0, w: 1200, h: 800), settings: s, seamRight: true)
        let r = saved(on: "borta").placed(in: ["kvar": z], fallback: "kvar")
        XCTAssertEqual(r?.screen, "kvar")
        XCTAssertEqual(r?.side, .left)                 // höger sida finns inte där
        XCTAssertEqual([r?.w, r?.h], [1200, 800])      // ryms på skärmen
        XCTAssertEqual(r?.y, 400)                      // hänger över kanten högst till hälften
        XCTAssertEqual(r?.pre, Rect(x: 5000, y: 0, w: 800, h: 600))
    }

    func testSavedStashOnLiveScreenIsUntouched() {
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 1200, h: 800), settings: Settings())
        let r = saved(on: "s1")
        XCTAssertEqual(r.placed(in: ["s1": z], fallback: "s1"), r)
    }

    func testSavedStashWaitsWithoutAnyScreen() {
        XCTAssertNil(saved(on: "borta").placed(in: [:], fallback: ""))
    }

    func testTitleFollowsTheWindow() {
        var m = Model()
        let s = Settings()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: s)
        m.stash(id: 1, side: .left, frame: Rect(x: 300, y: 300, w: 600, h: 300), app: "A", bundleID: nil, title: "Gammal",
                centerY: nil, zones: z, settings: s)
        XCTAssertTrue(m.setTitle(id: 1, "Ny"))
        XCTAssertEqual(m.record(1)?.title, "Ny")
        XCTAssertFalse(m.setTitle(id: 1, "Ny"))
        XCTAssertFalse(m.setTitle(id: 1, ""))
        XCTAssertEqual(m.record(1)?.title, "Ny")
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

    // MARK: Skaka

    /// Fram och tillbaka i sidled, `legs` sträckor om `len` px, ett prov per 10 ms och 20 px.
    private func shake(_ sh: inout Shake, legs: Int, len: Double, dy: Double = 0, from t0: Double = 0) -> (Bool, Double) {
        var x = 500.0, y = 500.0, t = t0, dir = 1.0, fired = false
        sh.begin(x, y)
        for _ in 0..<legs {
            for _ in 0..<Int(len / 20) {
                x += 20 * dir; y += dy; t += 0.01
                if sh.feed(x, y, at: t) { fired = true }
            }
            dir = -dir
        }
        // en sista vändning så att sista sträckan räknas
        x += 20 * dir; t += 0.01
        if sh.feed(x, y, at: t) { fired = true }
        return (fired, t)
    }

    func testShakeFiresOnFourQuickReversals() {
        var sh = Shake()
        XCTAssertTrue(shake(&sh, legs: 5, len: 100).0)
    }

    func testShortLegsDoNotShake() {
        var sh = Shake()
        XCTAssertFalse(shake(&sh, legs: 8, len: 40).0)
    }

    func testVerticalDragDoesNotShake() {
        var sh = Shake()
        XCTAssertFalse(shake(&sh, legs: 5, len: 100, dy: 15).0)
    }

    func testSlowReversalsDoNotShake() {
        var sh = Shake()
        var x = 500.0, t = 0.0, dir = 1.0, fired = false
        sh.begin(x, 500)
        for _ in 0..<6 {
            for _ in 0..<5 { x += 20 * dir; t += 0.1; if sh.feed(x, 500, at: t) { fired = true } }
            dir = -dir
        }
        XCTAssertFalse(fired)
    }

    func testShakeCooldown() {
        var sh = Shake()
        let (first, t) = shake(&sh, legs: 5, len: 100)
        XCTAssertTrue(first)
        XCTAssertFalse(shake(&sh, legs: 5, len: 100, from: t).0)          // inom 1 s
        XCTAssertTrue(shake(&sh, legs: 5, len: 100, from: t + 1.5).0)
    }

    // MARK: Stasha andra

    func testOthersGoToNearestSideAndTiesBalance() {
        let s = Settings()
        let wz = Zones(screenID: "w", screen: Rect(x: 0, y: 0, w: 3440, h: 1440), settings: s)
        let mid = wz.stage.x + wz.stage.w / 2
        let fill = Rect(x: wz.stage.x, y: 0, w: wz.stage.w, h: 1000)           // mitten på scenens mitt
        let left = Rect(x: mid - 900, y: 0, w: 600, h: 400)
        let right = Rect(x: mid + 300, y: 0, w: 600, h: 400)
        XCTAssertEqual(sidesForOthers([left, right], zones: wz, left: 0, right: 0), [.left, .right])
        // lika nära: dit färre är, räknat medan de går, vänster när det är jämnt
        XCTAssertEqual(sidesForOthers([fill, fill, fill], zones: wz, left: 0, right: 0), [.left, .right, .left])
        XCTAssertEqual(sidesForOthers([fill], zones: wz, left: 3, right: 1), [.right])
        var one = s; one.leftEnabled = false
        let rz = Zones(screenID: "w", screen: wz.screen, settings: one)
        XCTAssertEqual(sidesForOthers([left], zones: rz, left: 0, right: 0), [.right])
    }

    // MARK: Storleksminne

    func testRememberedSizeIsNotCapped() {
        var m = Model()
        let s = Settings()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1000), settings: s)
        m.sizes["A"] = [0.7, 0.95]
        let (w, h) = m.arrivalSize(app: "A", zones: z, settings: s)
        XCTAssertEqual([w, h], [1400, 950])
        let (dw, _) = m.arrivalSize(app: "B", zones: z, settings: s)
        XCTAssertEqual(dw, 600)       // standard 30 %
    }

    func testRefusedSizeIsNotRemembered() {
        var m = Model()
        let s = Settings()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1000), settings: s)
        m.stash(id: 1, side: .left, frame: Rect(x: 300, y: 300, w: 800, h: 600), app: "A", bundleID: nil, title: "",
                centerY: nil, zones: z, settings: s)
        m.adoptSize(id: 1, real: Rect(x: 0, y: 0, w: 900, h: 500), zones: ["s1": z], remember: false)
        XCTAssertEqual(m.record(1)?.w, 900)
        XCTAssertNil(m.sizes["A"])
        m.adoptSize(id: 1, real: Rect(x: 0, y: 0, w: 1000, h: 500), zones: ["s1": z])
        XCTAssertEqual(m.sizes["A"]?.first, 0.5)
    }

    /// En app som rundar storleken några px (Terminal): med 1 px tolerans tar rutan den verkliga.
    func testAdoptSizeTolerance() {
        let s = Settings()
        var m = Model()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1000), settings: s)
        m.stash(id: 1, side: .left, frame: Rect(x: 300, y: 300, w: 800, h: 600), app: "A", bundleID: nil, title: "",
                centerY: nil, zones: z, settings: s)
        let w = m.record(1)!.w, h = m.record(1)!.h
        m.adoptSize(id: 1, real: Rect(x: 0, y: 0, w: w - 5, h: h), zones: ["s1": z], remember: false)
        XCTAssertEqual(m.record(1)?.w, w)
        m.adoptSize(id: 1, real: Rect(x: 0, y: 0, w: w - 5, h: h), zones: ["s1": z], remember: false, tolerance: 1)
        XCTAssertEqual(m.record(1)?.w, w - 5)
        XCTAssertNil(m.sizes["A"])
    }
}
