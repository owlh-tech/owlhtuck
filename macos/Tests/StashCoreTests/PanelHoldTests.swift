import XCTest
@testable import StashCore

final class PanelHoldTests: XCTestCase {
    private func inPanel() -> PanelHold {
        var h = PanelHold()
        XCTAssertFalse(h.sample(out: 1, pointer: .panel, open: true))
        return h
    }

    func testPointerOutsideWithoutPanelDoesNotHold() {
        var h = PanelHold()
        XCTAssertFalse(h.sample(out: 1, pointer: .outside, open: true))
        XCTAssertFalse(h.press(out: 1))
    }

    func testHoldsAfterPanelClosedUntilPointerIsBack() {
        var h = inPanel()
        XCTAssertTrue(h.sample(out: 1, pointer: .outside, open: false))
        XCTAssertFalse(h.sample(out: 1, pointer: .stash, open: false))
        XCTAssertFalse(h.sample(out: 1, pointer: .outside, open: false))
    }

    func testFirstPressOnlyClosesThePanel() {
        var h = inPanel()
        XCTAssertTrue(h.press(out: 1))
        XCTAssertTrue(h.sample(out: 1, pointer: .outside, open: false))
        XCTAssertFalse(h.press(out: 1))
        XCTAssertFalse(h.sample(out: 1, pointer: .outside, open: false))
    }

    /// Teckenvisaren som eget fönster stängs inte av ett klick utanför: den får inte hålla rutan ute för alltid.
    func testSecondPressCountsEvenIfThePanelStays() {
        var h = inPanel()
        XCTAssertTrue(h.press(out: 1))
        XCTAssertTrue(h.sample(out: 1, pointer: .outside, open: true))
        XCTAssertFalse(h.press(out: 1))
    }

    func testPressAfterThePanelClosedItselfCounts() {
        var h = inPanel()
        _ = h.sample(out: 1, pointer: .outside, open: false)
        XCTAssertFalse(h.press(out: 1))
    }

    func testAnotherStashOutIsNotHeld() {
        var h = inPanel()
        XCTAssertFalse(h.sample(out: 2, pointer: .outside, open: true))
        XCTAssertFalse(h.sample(out: nil, pointer: .outside, open: true))
    }
}
