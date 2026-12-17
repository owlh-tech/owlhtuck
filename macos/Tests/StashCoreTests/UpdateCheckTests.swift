import XCTest
@testable import StashCore

final class UpdateCheckTests: XCTestCase {
    private func release(_ tag: String, _ assets: [String], draft: Bool = false) -> [String: Any] {
        ["tag_name": tag, "draft": draft, "html_url": "https://example.invalid/\(tag)",
         "assets": assets.map { ["name": $0] }]
    }
    private func json(_ r: [[String: Any]]) -> Data { try! JSONSerialization.data(withJSONObject: r) }

    func testCompare() {
        XCTAssertEqual(UpdateCheck.compare("0.2.0", "0.1.9"), 1)
        XCTAssertEqual(UpdateCheck.compare("v0.2.0", "0.2.0"), 0)
        XCTAssertEqual(UpdateCheck.compare("0.2", "0.2.0"), 0)
        XCTAssertEqual(UpdateCheck.compare("0.1.10", "0.1.9"), 1)
        XCTAssertEqual(UpdateCheck.compare("0.2.0-beta", "0.2.0"), -1)
        XCTAssertEqual(UpdateCheck.compare("0.2.0", "0.2.0-beta"), 1)
    }

    func testRunningVersionIsReleaseOrLocal() {
        XCTAssertTrue(UpdateCheck.isRelease("0.2.0"))
        XCTAssertTrue(UpdateCheck.isRelease("0.2.0-beta"))
        XCTAssertTrue(UpdateCheck.isRelease("v0.1"))
        XCTAssertFalse(UpdateCheck.isRelease(nil))
        XCTAssertFalse(UpdateCheck.isRelease("dev-2026.12.17"))
        XCTAssertFalse(UpdateCheck.isRelease(""))
    }

    func testDmgNames() {
        XCTAssertTrue(UpdateCheck.isDmg("OwlhTuck-mac.dmg"))
        XCTAssertTrue(UpdateCheck.isDmg("OwlhTuck-0.2.0.dmg"))
        XCTAssertTrue(UpdateCheck.isDmg("owlhtuck.dmg"))
        XCTAssertFalse(UpdateCheck.isDmg("OwlhTuck-Setup.exe"))
        XCTAssertFalse(UpdateCheck.isDmg("Other.dmg"))
    }

    /// Nyaste efter version, bara med dmg, inga utkast eller suffix.
    func testNewestMac() {
        let list = [
            release("v0.2.1", ["OwlhTuck-Setup.exe"]),           // bara Windows
            release("v0.3.0-beta", ["OwlhTuck-mac.dmg"]),        // beta
            release("v0.4.0", ["OwlhTuck-mac.dmg"], draft: true),
            release("v0.1.5", ["OwlhTuck-mac.dmg"]),
            release("v0.2.0", ["OwlhTuck-mac.dmg", "OwlhTuck-Setup.exe"]),
            release("v0.1.4", ["OwlhTuck-mac.dmg"]),
        ]
        XCTAssertEqual(UpdateCheck.newestMac(list)?.version, "0.2.0")
        XCTAssertEqual(UpdateCheck.newestMac(list)?.url, "https://example.invalid/v0.2.0")
    }

    /// Planens kontroll (#6): 0.1.9 erbjuds 0.2.0, och 0.2.0 är senaste.
    func testAnswer() {
        let data = json([release("v0.2.0", ["OwlhTuck-mac.dmg"]), release("v0.1.5", ["OwlhTuck-mac.dmg"])])
        let r = UpdateCheck.Release(version: "0.2.0", url: "https://example.invalid/v0.2.0")
        XCTAssertEqual(UpdateCheck.answer(data, running: "0.1.9"), .newer(r))
        XCTAssertEqual(UpdateCheck.answer(data, running: "0.2.0"), .current(r))
        XCTAssertEqual(UpdateCheck.answer(data, running: "0.2.0-beta"), .newer(r))
        XCTAssertEqual(UpdateCheck.answer(data, running: "dev-2026.12.17"), .local(r))
        XCTAssertEqual(UpdateCheck.answer(data, running: nil), .local(r))
    }

    func testAnswerFails() {
        XCTAssertEqual(UpdateCheck.answer(Data("nej".utf8), running: "0.2.0"), .failed("GitHubs svar gick inte att läsa"))
        XCTAssertEqual(UpdateCheck.answer(json([release("v0.2.0", ["OwlhTuck-Setup.exe"])]), running: "0.2.0"),
                       .failed("Ingen release har en Mac-version"))
    }
}
