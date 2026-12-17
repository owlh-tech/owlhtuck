import XCTest
@testable import StashCore

final class TranslationTests: XCTestCase {
    func testLookupFallsBackToEnglish() {
        let c = Catalog(json: Data(#"{"Quit": "Avsluta", "Empty": "", "Left": "Vänster", "Left @key": "←"}"#.utf8))!
        XCTAssertEqual(c.text("Quit"), "Avsluta")
        XCTAssertEqual(c.text("Empty"), "Empty")              // tom översättning: engelska
        XCTAssertEqual(c.text("Missing"), "Missing")
        XCTAssertEqual(c.text("Left", note: "key"), "←")
        XCTAssertEqual(c.text("Left", note: "side"), "Vänster")  // ingen egen: den vanliga
        XCTAssertNil(Catalog(json: Data("[1]".utf8)))
    }

    func testArgFillsLowestPlaceholderEverywhere() {
        XCTAssertEqual("%1 windows stashed".arg(3), "3 windows stashed")
        XCTAssertEqual("%2 is used for %1".arg("A").arg("B"), "B is used for A")
        XCTAssertEqual("%1%  ·  Charging".arg(80), "80%  ·  Charging")
        XCTAssertEqual("%1 and %1".arg("x"), "x and x")
        XCTAssertEqual("no place".arg(1), "no place")
    }

    func testPickLikeWindows() {
        let codes = ["en", "sv", "pt-BR"]
        XCTAssertEqual(LanguageInfo.pick(preferred: ["sv-SE", "en-US"], codes: codes), "sv")
        XCTAssertEqual(LanguageInfo.pick(preferred: ["pt-PT"], codes: codes), "pt-BR")
        XCTAssertEqual(LanguageInfo.pick(preferred: ["pt-BR"], codes: codes), "pt-BR")
        XCTAssertEqual(LanguageInfo.pick(preferred: ["en-SE", "sv-SE"], codes: codes), "en")   // första som finns avgör
        XCTAssertEqual(LanguageInfo.pick(preferred: ["de-DE", "sv-SE"], codes: codes), "sv")
        XCTAssertEqual(LanguageInfo.pick(preferred: ["de-DE"], codes: codes), "en")
        XCTAssertEqual(LanguageInfo.resolve(setting: "sv", preferred: ["en"], codes: codes), "sv")
        XCTAssertEqual(LanguageInfo.resolve(setting: "xx", preferred: ["sv"], codes: codes), "en")
        XCTAssertEqual(LanguageInfo.resolve(setting: "system", preferred: ["sv"], codes: codes), "sv")
    }

    func testLanguageList() {
        let l = LanguageInfo.list(json: Data(#"[{"code":"sv","name":"Svenska","verified":true},{"code":"pt-BR","name":"Português (Brasil)"}]"#.utf8))
        XCTAssertEqual(l.map(\.code), ["en", "sv", "pt-BR"])
        XCTAssertEqual(l[2].verified, false)
        XCTAssertEqual(LanguageInfo.list(json: nil).map(\.code), ["en"])
    }

    /// Den riktiga listan i i18n/, som både Windows och Mac läser.
    func testRepoLanguagesParse() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../i18n/languages.json").standardized
        let l = LanguageInfo.list(json: try Data(contentsOf: url))
        XCTAssertTrue(l.contains { $0.code == "sv" })
        for code in l.map(\.code) where code != "en" {
            let f = url.deletingLastPathComponent().appendingPathComponent("\(code).json")
            XCTAssertNotNil(Catalog(json: try Data(contentsOf: f)), code)
        }
    }
}

final class ShortcutTests: XCTestCase {
    func testComboSpelling() {
        XCTAssertEqual(Combo("cmd+opt+return")?.text, "Cmd+Opt+Return")
        XCTAssertEqual(Combo("Shift + Cmd + f5")?.text, "Cmd+Shift+F5")
        XCTAssertEqual(Combo("Alt+Ctrl+h")?.text, "Ctrl+Opt+H")
        XCTAssertNil(Combo("Shift+H"))          // ⇧ ensam räcker inte
        XCTAssertNil(Combo("Cmd+Opt"))          // ingen tangent
        XCTAssertNil(Combo("Cmd+H+J"))
        XCTAssertNil(Combo("Cmd+§"))            // skiljetecken finns inte
        XCTAssertEqual(Combo("Cmd+Opt+Shift+H")?.caps(), ["⌘", "⌥", "⇧", "H"])
        XCTAssertEqual(Combo("Cmd+Opt+Left")?.symbol(), "⌘⌥←")
        XCTAssertEqual(Combo("Cmd+Opt+H")?.keyCode, 0x04)
        XCTAssertEqual(Combo("Cmd+Opt+H")?.carbonMods, 0x0100 | 0x0800)
        XCTAssertEqual(Combo(mods: [.cmd, .opt], keyCode: 0x25)?.text, "Cmd+Opt+L")
        XCTAssertNil(Combo(mods: [.cmd], keyCode: 0x35))     // Esc
        XCTAssertEqual(Combo.mods(eventFlags: (1 << 20) | (1 << 19)), [.cmd, .opt])
    }

    func testMapKeepsOnlyWhatDiffers() {
        XCTAssertEqual(Shortcuts.clean(["left": "cmd+opt+h", "right": "Ctrl+Opt+L", "swap": "", "nope": "Cmd+X", "others": "junk"]),
                       ["right": "Ctrl+Opt+L", "swap": ""])
        var m = Shortcuts.with([:], "left", "Ctrl+Opt+H")
        XCTAssertEqual(Shortcuts.key(m, "left"), "Ctrl+Opt+H")
        XCTAssertEqual(Shortcuts.key(m, "right"), "Cmd+Opt+L")
        m = Shortcuts.with(m, "left", "Cmd+Opt+H")
        XCTAssertEqual(m, [:])
        XCTAssertNil(Shortcuts.combo(Shortcuts.with([:], "swap", ""), "swap"))
    }

    func testTakenByAnother() {
        XCTAssertEqual(Shortcuts.taken([:], by: "left", "Cmd+Opt+J"), "swap")
        XCTAssertNil(Shortcuts.taken([:], by: "swap", "Cmd+Opt+J"))
        XCTAssertNil(Shortcuts.taken([:], by: "left", ""))
        XCTAssertNil(Shortcuts.taken(["swap": ""], by: "left", "Cmd+Opt+J"))
    }

    func testPair() {
        XCTAssertEqual(Shortcuts.pair(Combo("Cmd+Opt+H"), Combo("Cmd+Opt+L")), "⌘⌥H / L")
        XCTAssertEqual(Shortcuts.pair(Combo("Cmd+Opt+H"), Combo("Ctrl+L")), "⌘⌥H / ⌃L")
        XCTAssertEqual(Shortcuts.pair(nil, Combo("Ctrl+L")), "⌃L")
    }
}
