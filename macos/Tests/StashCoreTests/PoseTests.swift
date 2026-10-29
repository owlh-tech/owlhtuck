import XCTest
@testable import StashCore

final class PoseTests: XCTestCase {
    func testEnterPeeks() { XCTAssertEqual(transition(from: .rest, event: .enter, targeted: true), .peek) }
    func testPeekSurvivesOvershoot() { XCTAssertNil(transition(from: .peek, event: .leaveEdge, targeted: true)) }
    func testPeekTucksOnStage() { XCTAssertEqual(transition(from: .peek, event: .leaveStage, targeted: true), .tucked) }
    func testLandingIgnoresEnter() { XCTAssertNil(transition(from: .landing, event: .enter, targeted: true)) }
    func testHeldReleases() { XCTAssertEqual(transition(from: .held, event: .release, targeted: true), .peek) }
    func testClickHold() { XCTAssertNil(transition(from: .held, event: .release, targeted: true, clickHold: true)) }

    func testDwell() {
        var d = Dwell<String>(samples: 3)
        XCTAssertNil(d.feed("a")); XCTAssertNil(d.feed("a")); XCTAssertEqual(d.feed("a"), "a")
        XCTAssertNil(d.feed("a"))                 // bara ändringar
        d.reset(); XCTAssertEqual(d.feed("a"), "a") // omrapportering efter reset
    }

    /// Spec 5.3: dra en fil ut ur en stash. Rutan stannar ute medan knappen är nere,
    /// även när pekaren vilar på scenen, och fälls in först efter släppet.
    func testHeldSurvivesStageUntilRelease() {
        var m = Model()
        let s = Settings()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: s)
        m.stash(id: 1, side: .left, frame: Rect(x: 300, y: 300, w: 800, h: 600), app: "A", bundleID: nil, title: "",
                centerY: nil, zones: z, settings: s)
        m.stash(id: 2, side: .left, frame: Rect(x: 300, y: 300, w: 800, h: 600), app: "B", bundleID: nil, title: "",
                centerY: nil, zones: z, settings: s)
        _ = m.handle(.leaveStage)
        _ = m.handle(.enter, target: 1)
        _ = m.handle(.press, target: 1)
        XCTAssertEqual(m.record(1)?.pose, .held)
        _ = m.handle(.leaveStage)                       // pekaren över scenen med knappen nere
        XCTAssertEqual(m.record(1)?.pose, .held)
        _ = m.handle(.release, target: 1)
        XCTAssertEqual(m.record(1)?.pose, .peek)
        _ = m.handle(.leaveStage)                       // läget spelas upp igen efter släppet
        XCTAssertEqual(m.record(1)?.pose, .tucked)
        // tryck någon annanstans fäller in en utfälld ruta direkt
        _ = m.handle(.enter, target: 2)
        _ = m.handle(.pressOut)
        XCTAssertEqual(m.record(2)?.pose, .tucked)
    }

    /// `clickHold`: efter ett klick stannar rutan ute även när knappen släppts och pekaren vilar
    /// på scenen. Först ett tryck någon annanstans släpper den (till peek, sedan avgör pekaren).
    func testClickHoldKeepsOutUntilClickElsewhere() {
        var m = Model()
        let s = Settings()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: s)
        m.stash(id: 1, side: .left, frame: Rect(x: 300, y: 300, w: 800, h: 600), app: "A", bundleID: nil, title: "",
                centerY: nil, zones: z, settings: s)
        _ = m.handle(.leaveStage)
        _ = m.handle(.press, target: 1, clickHold: true)
        _ = m.handle(.release, target: 1, clickHold: true)
        XCTAssertEqual(m.record(1)?.pose, .held)
        _ = m.handle(.leaveStage, clickHold: true)
        XCTAssertEqual(m.record(1)?.pose, .held)
        _ = m.handle(.pressOut, clickHold: true)
        XCTAssertEqual(m.record(1)?.pose, .peek)
        _ = m.handle(.leaveStage, clickHold: true)
        XCTAssertEqual(m.record(1)?.pose, .tucked)
    }

    func testModelStashAndHandle() {
        var m = Model()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: Settings())
        m.stash(id: 1, side: .left, frame: Rect(x: 300, y: 300, w: 800, h: 600), app: "A", bundleID: nil, title: "t",
                centerY: nil, zones: z, settings: Settings())
        XCTAssertEqual(m.records.first?.screen, "s1")
        XCTAssertEqual(m.records.first?.pose, .landing)
        m.handle(.leaveStage)
        XCTAssertEqual(m.records.first?.pose, .tucked)
        m.handle(.enter, target: 1)
        XCTAssertEqual(m.out?.id, 1)
    }

    func testSwapTradesPlaces() {
        var m = Model()
        let s = Settings()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: s)
        let before = Rect(x: 300, y: 300, w: 800, h: 600)
        m.stash(id: 1, side: .right, frame: before, app: "A", bundleID: nil, title: "", centerY: nil, zones: z, settings: s)
        m.mains["s1"] = Main(id: 2, pre: Rect(x: 50, y: 50, w: 900, h: 700))
        let old = m.record(1)!
        m.sizes["B"] = [0.6, 0.5]
        m.swap(stash: 1, tile: (id: 2, frame: z.stage, app: "B", bundleID: nil, title: "b"), zones: ["s1": z], settings: s)
        XCTAssertNil(m.record(1))
        XCTAssertEqual(m.mains["s1"], Main(id: 1, pre: before))
        let t = m.record(2)!
        XCTAssertEqual([t.side == old.side, t.y == old.y, t.depth == old.depth], [true, true, true])
        XCTAssertEqual([t.w, t.h], [1200, 600])     // platser byts, inte storlekar: B:s egen storlek, utan tak
        XCTAssertEqual(t.pre, Rect(x: 50, y: 50, w: 900, h: 700))   // huvudets ram före, inte scenen
    }

    func testSwapEmptyStage() {
        var m = Model()
        let s = Settings()
        let z = Zones(screenID: "s1", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: s)
        m.stash(id: 1, side: .left, frame: Rect(x: 300, y: 300, w: 800, h: 600), app: "A", bundleID: nil, title: "", centerY: nil, zones: z, settings: s)
        m.swap(stash: 1, tile: nil, zones: ["s1": z], settings: s)
        XCTAssertTrue(m.records.isEmpty)
        XCTAssertEqual(m.mains["s1"]?.id, 1)
    }

    func testSmallerIsAlwaysAbove() {
        let p = Rect(x: 0, y: 0, w: 1, h: 1)
        let big = Record(id: 1, screen: "s", side: .left, y: 0, w: 800, h: 600, depth: 5, app: "A", bundleID: nil, title: "", pre: p)
        let small = Record(id: 2, screen: "s", side: .left, y: 0, w: 320, h: 600, depth: 1, app: "B", bundleID: nil, title: "", pre: p)
        let twin = Record(id: 3, screen: "s", side: .left, y: 0, w: 800, h: 600, depth: 9, app: "C", bundleID: nil, title: "", pre: p)
        XCTAssertTrue(small.isAbove(big))       // mindre vinner trots äldre
        XCTAssertTrue(twin.isAbove(big))        // lika stora: senare överst
        var m = Model(); m.records = [big, small, twin]
        XCTAssertEqual(m.above(big).map(\.id), [3, 2])   // nerifrån och upp
        XCTAssertTrue(m.above(small).isEmpty)
    }

    func testMoveScreenScalesAndTakesMain() {
        var m = Model()
        let s = Settings()
        let lap = Zones(screenID: "lap", screen: Rect(x: 0, y: 0, w: 2000, h: 1000), settings: s)
        let big = Zones(screenID: "big", screen: Rect(x: -1000, y: -2000, w: 4000, h: 2000), settings: s)
        m.stash(id: 1, side: .right, frame: Rect(x: 500, y: 250, w: 800, h: 500), app: "A", bundleID: nil, title: "", centerY: nil, zones: lap, settings: s)
        m.mains["lap"] = Main(id: 2, pre: Rect(x: 0, y: 0, w: 1000, h: 500))
        let before = m.record(1)!
        m.moveScreen(from: lap, to: big)
        let r = m.record(1)!
        XCTAssertEqual(r.screen, "big")
        XCTAssertEqual(r.w, before.w * 2)
        XCTAssertEqual(r.h, before.h * 2)
        XCTAssertEqual(r.pre, Rect(x: 0, y: -1500, w: 1600, h: 1000))   // samma andel av den stora skärmen
        XCTAssertNil(m.mains["lap"])
        XCTAssertEqual(m.mains["big"]?.id, 2)
        XCTAssertEqual(m.mains["big"]?.pre, Rect(x: -1000, y: -2000, w: 2000, h: 1000))
    }

    func testTwoScreensIndependentStacks() {
        var m = Model()
        let s = Settings()
        let a = Zones(screenID: "a", screen: Rect(x: 0, y: 0, w: 2000, h: 1200), settings: s)
        let b = Zones(screenID: "b", screen: Rect(x: 2000, y: 0, w: 3000, h: 1400), settings: s)
        m.stash(id: 1, side: .left, frame: Rect(x: 100, y: 100, w: 800, h: 600), app: "A", bundleID: nil, title: "", centerY: nil, zones: a, settings: s)
        m.stash(id: 2, side: .left, frame: Rect(x: 2100, y: 100, w: 800, h: 600), app: "B", bundleID: nil, title: "", centerY: nil, zones: b, settings: s)
        XCTAssertEqual(m.record(2)?.side, .left)
        XCTAssertEqual(m.side(.left, on: "a").count, 1)
        XCTAssertEqual(m.side(.left, on: "b").count, 1)
        // skärm b försvinner: 2 räddas till a
        m.zonesChanged(old: ["a": a, "b": b], new: ["a": a], fallback: "a")
        XCTAssertEqual(m.record(2)?.screen, "a")
    }
}
