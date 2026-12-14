import XCTest
@testable import StashCore

final class EdgeTilingTests: XCTestCase {
    private final class Store: EdgeTilingStore {
        var system: Bool?
        var saved: EdgeTilingBefore?
        init(_ system: Bool?) { self.system = system }
    }

    func testOffWhileHeldAndBackAfter() {
        for before in [nil, true] as [Bool?] {
            let s = Store(before)
            EdgeTiling.hold(s)
            XCTAssertEqual(s.system, false)
            EdgeTiling.release(s)
            XCTAssertEqual(s.system, before)
            XCTAssertNil(s.saved)
        }
    }

    func testAlreadyOffStaysOff() {
        let s = Store(false)
        EdgeTiling.hold(s)
        EdgeTiling.release(s)
        XCTAssertEqual(s.system, false)
    }

    func testStartAfterCrashKeepsTheUsersValue() {
        let s = Store(nil)
        EdgeTiling.hold(s)
        EdgeTiling.hold(s)      // ny start utan release emellan
        EdgeTiling.release(s)
        XCTAssertNil(s.system)
    }

    func testTurnedOnByHandWhileHeldIsTurnedOffAgain() {
        let s = Store(nil)
        EdgeTiling.hold(s)
        s.system = true
        EdgeTiling.hold(s)
        XCTAssertEqual(s.system, false)
    }

    func testReleaseWithoutHoldTouchesNothing() {
        let s = Store(true)
        EdgeTiling.release(s)
        XCTAssertEqual(s.system, true)
    }
}
