import QtQuick
import QtTest
import "../qml/Settings.js" as S

// Settings.js: what `set`, settings.json and the settings window may store,
// and how today's settings.json becomes the new one.
TestCase {
    name: "Settings"

    readonly property var builtins: ["searchhost\\.exe", "startmenuexperiencehost\\.exe",
                                     "shellexperiencehost\\.exe", "textinputhost\\.exe", "lockapp\\.exe"]

    function test_rail_position() {
        compare(S.valid("railPosition", "bottom"), "bottom")
        compare(S.valid("railPosition", "top"), "top")
        compare(S.valid("railPosition", "left"), undefined)
        compare(S.DEFAULTS.railPosition, "top")
        verify(S.RESET.indexOf("railPosition") < 0)
    }

    function test_valid_new_keys() {
        compare(S.valid("gutterMax", 900), 800)
        compare(S.valid("gutterMax", 100), 160)
        compare(S.valid("gutterMax", "300"), 300)
        verify(S.valid("gutterMax", "abc") === undefined)
        compare(S.valid("defaultWidth", 0.05), 0.15)
        compare(S.valid("defaultWidth", 0.9), 0.5)
        compare(S.valid("defaultHeight", 0.333), 0.333)
        compare(S.valid("motionMs", 247), 250)
        compare(S.valid("motionMs", -5), 0)
        compare(S.valid("motionMs", 9999), 500)
        verify(S.valid("stashAppWindows", "1") === true)
        verify(S.valid("stashAppWindows", false) === false)
        verify(S.valid("gutterTint", true) === undefined)
        verify(S.valid("motion", false) === undefined)
        verify(S.valid("sides", "none") === undefined)
        compare(S.valid("ratio", 0.123), 0.123)
        compare(S.valid("minHeight", 99.6), 100)
        compare(S.valid("pocketScreen", "primary"), "primary")
        compare(S.valid("pocketScreen", " \\?\DISPLAY#X "), "\\?\DISPLAY#X")
        verify(S.valid("pocketScreen", "") === undefined)
        verify(S.valid("pocketScreen", 3) === undefined)
        // The language: "system" or a code, whether or not this build has it.
        compare(S.DEFAULTS.language, "system")
        compare(S.valid("language", "system"), "system")
        compare(S.valid("language", " pt-BR "), "pt-BR")
        compare(S.valid("language", "sv"), "sv")
        verify(S.valid("language", "") === undefined)
        verify(S.valid("language", "Swedish please") === undefined)
        verify(S.valid("language", 3) === undefined)
    }

    function test_defaults_cover_spec() {
        for (var k in S.SPEC) verify(S.DEFAULTS[k] !== undefined, k)
        for (var d in S.DEFAULTS) compare(S.valid(d, S.DEFAULTS[d]), S.DEFAULTS[d], d)
        verify(S.SPEC.enabled === undefined)
        verify(S.SPEC.gutterTint === undefined)
        verify(S.SPEC.motion === undefined)
        verify(S.DEFAULTS.spineTitles === false)         // off, as on the Mac
        verify(S.DEFAULTS.badges === true)               // on, as on the Mac
        verify(S.RESET.indexOf("badges") < 0)            // as spineTitles
        verify(S.DEFAULTS.hairline === false)            // off on both, docs/PARITY.md
        compare(S.DEFAULTS.gutterMax, 420)
        compare(S.DEFAULTS.defaultWidth, 0.30)
        compare(S.DEFAULTS.defaultHeight, 0.40)
        compare(S.DEFAULTS.motionMs, 500)
        verify(S.DEFAULTS.stashAppWindows === true)
        verify(S.DEFAULTS.tiling === false)              // off, as on the Mac
        compare(S.DEFAULTS.tileGap, 4)
        compare(S.valid("tileGap", 41), 40)
        compare(S.BUILTIN_EXCLUDE, builtins)
    }

    // Reset covers the Gutters, Stashes and Behaviour sections only.
    function test_reset_keys() {
        compare(S.RESET.slice().sort(), ["clickHold", "defaultHeight", "defaultWidth", "fillNewWindows", "gutterMax", "jitter",
                                         "minHeight", "motionMs", "ratio", "shake", "sides", "stageMargin", "stashAppWindows"])
        for (var i = 0; i < S.RESET.length; i++) verify(S.DEFAULTS[S.RESET[i]] !== undefined, S.RESET[i])
    }

    function test_sides_from_toggles() {
        compare(S.sidesFor(true, true), "both")
        compare(S.sidesFor(true, false), "left")
        compare(S.sidesFor(false, true), "right")
        verify(S.sidesFor(false, false) === null)
    }

    function test_stash_color() {
        compare(S.DEFAULTS.stashColor, "border")
        compare(S.valid("stashColor", "spine"), "spine")
        compare(S.valid("stashColor", "none"), "none")
        verify(S.valid("stashColor", "both") === undefined)
        verify(S.valid("borders", true) === undefined)
        // `borders` from an older file.
        compare(S.migrate({ borders: false }).settings.stashColor, "none")
        compare(S.migrate({ borders: true }).settings.stashColor, "border")
        verify(S.migrate({ borders: true }).settings.borders === undefined)
        compare(S.migrate({ borders: false, stashColor: "spine" }).settings.stashColor, "spine")
        verify(S.migrate({}).settings.stashColor === undefined)
    }

    // `openOnStage` became `fillNewWindows`: the choice is kept.
    function test_migrate_open_on_stage() {
        var off = S.migrate({ openOnStage: false }).settings
        compare(off.fillNewWindows, false)
        verify(off.openOnStage === undefined)
        compare(S.migrate({ openOnStage: true }).settings.fillNewWindows, true)
        compare(S.migrate({ openOnStage: true, fillNewWindows: false }).settings.fillNewWindows, false)
        verify(S.migrate({}).settings.fillNewWindows === undefined)
        verify(S.DEFAULTS.fillNewWindows === true)
        verify(S.valid("openOnStage", true) === undefined)
    }

    function test_migrate_today() {
        var d = { enabled: true, motion: false, gutterTint: false, ratio: 0.16,
                  exclude: builtins.concat(["steam\\.exe"]), sizes: { "code.exe": { rw: 2, rh: 1.5 } } }
        var m = S.migrate(d)
        compare(m.settings.motionMs, 0)
        verify(m.settings.motion === undefined)
        verify(m.settings.gutterTint === undefined)
        verify(m.settings.sizes === undefined)
        compare(m.settings.exclude, ["steam\\.exe"])
        compare(m.settings.ratio, 0.16)
        verify(m.settings.enabled === true)
        compare(m.legacySizes["code.exe"].rw, 2)
        // The input is left as it was.
        verify(d.motion === false)
        compare(d.exclude.length, 6)
        // Again on its own output: nothing changes, nothing left to convert.
        var again = S.migrate(m.settings)
        compare(JSON.stringify(again.settings), JSON.stringify(m.settings))
        verify(again.legacySizes === null)
        // New-form sizes are not legacy.
        var shares = S.migrate({ sizeShares: { "a.exe": { fw: 0.3, fh: 0.4 } } })
        verify(shares.legacySizes === null)
        compare(shares.settings.sizeShares["a.exe"].fw, 0.3)
    }

    function test_migrate_exclude_case_and_twice() {
        var m = S.migrate({ exclude: ["SearchHost\\.exe", "steam\\.exe", "steam\\.exe", 3, "foo|bar"] })
        compare(m.settings.exclude, ["steam\\.exe", "foo|bar"])
    }

    function test_migrate_motion_default() {
        compare(S.migrate({}).settings.motionMs, 500)
        compare(S.migrate(null).settings.motionMs, 500)
        compare(S.migrate({ motion: true }).settings.motionMs, 500)
        compare(S.migrate({ motion: "false" }).settings.motionMs, 0)
        var kept = S.migrate({ motionMs: 200, motion: false }).settings
        compare(kept.motionMs, 200)
        verify(kept.motion === undefined)
    }

    function test_convert_sizes() {
        var by = S.sizesByScreen({ "a.exe": { "3440x1440": { w: 860.4, h: 700 }, "bad": { w: 1, h: 1 },
                                              "1920x1200": { w: 0, h: 5 } }, "b.exe": [], "c.exe": { "1x1": null } })
        compare(Object.keys(by), ["a.exe"])
        compare(Object.keys(by["a.exe"]), ["3440x1440"])
        compare(by["a.exe"]["3440x1440"].w, 860)
        compare(Object.keys(S.sizesByScreen(null)).length, 0)
        var out = S.convertSizes({ "a.exe": { rw: 2, rh: 1 } }, 400, 3200, 1600)
        compare(out["a.exe"].fw, 0.25)
        compare(out["a.exe"].fh, 0.25)
        var r = S.convertSizes({ "b.exe": { rw: 1, rh: 1 }, "bad.exe": { rw: 0, rh: 1 }, "x.exe": null }, 300, 900, 900)
        compare(r["b.exe"].fw, 0.3333)
        verify(r["bad.exe"] === undefined)
        verify(r["x.exe"] === undefined)
    }

    function test_shares() {
        var s = S.shares({ "a.exe": { fw: 0.3, fh: 0.4 }, "b.exe": { fw: "x", fh: 0.4 }, "c.exe": null,
                           "d.exe": { fw: 0, fh: 0.5 } })
        compare(Object.keys(s), ["a.exe"])
        compare(S.shares(null), {})
        compare(S.shares([1, 2]), {})
    }

    function test_is_plain_exe() {
        verify(S.isPlainExe("code\\.exe"))
        verify(S.isPlainExe("my-app_2\\.exe"))
        verify(!S.isPlainExe("foo|bar"))
        verify(!S.isPlainExe("code.*\\.exe"))
        verify(!S.isPlainExe("code.exe"))
        compare(S.excludeFor("Code.exe"), "code\\.exe")
        compare(S.excludeFor("a+b (x).exe"), "a\\+b \\(x\\)\\.exe")
        compare(S.exeOf("code\\.exe"), "code.exe")
    }

    // The window's list: plain entries as their app (named from an open
    // window, else the file), anything else as typed.
    function test_exclude_rows() {
        var rows = S.excludeRows(["steam\\.exe", "code\\.exe", "foo|bar"],
                                 { "code.exe": { name: "Visual Studio Code", addr: "1a2b" } })
        compare(rows.length, 3)
        compare(rows[0], { entry: "steam\\.exe", plain: true, exe: "steam.exe", name: "Steam", addr: "" })
        compare(rows[1], { entry: "code\\.exe", plain: true, exe: "code.exe", name: "Visual Studio Code", addr: "1a2b" })
        compare(rows[2], { entry: "foo|bar", plain: false, exe: "", name: "foo|bar", addr: "" })
        compare(S.excludeRows([], {}), [])
        compare(S.appNameOf("xboxgamebar.EXE"), "Xboxgamebar")
    }

    function test_candidates() {
        var clients = [
            { addr: "1", exe: "code.exe", eligible: true, app: "Visual Studio Code" },
            { addr: "2", exe: "code.exe", eligible: true, app: "Visual Studio Code" },
            { addr: "3", exe: "steam.exe", eligible: true, app: "Steam" },
            { addr: "4", exe: "zed.exe", eligible: false, app: "Zed" },
            { addr: "5", exe: "", eligible: true, app: "" },
            { addr: "6", exe: "tuck-win.exe", eligible: true, app: "tuck-win" },
            { addr: "7", exe: "alacritty.exe", eligible: true, app: "Alacritty", cloaked: true },
            { addr: "8", exe: "arc.exe", eligible: true, app: "Arc" }
        ]
        var out = S.candidates(clients, function(exe) { return exe === "steam.exe" },
                               function(c) { return c.app })
        compare(out, [ { exe: "arc.exe", name: "Arc", addr: "8" },
                       { exe: "code.exe", name: "Visual Studio Code", addr: "1" } ])
    }

    function test_border_colors() {
        compare(S.borderColors(undefined), undefined)
        compare(S.borderColors([]), undefined)
        compare(S.borderColors({ "Code.exe": " #00FF00 ", "bad.exe": "red", "": "#123456", "n.exe": 5 }),
                { "code.exe": "#00ff00" })
        compare(S.borderRows({ "zed.exe": "#111111", "abc.exe": "#222222" }, { "zed.exe": { name: "Aardvark", addr: "1f" } }),
                [{ exe: "zed.exe", name: "Aardvark", addr: "1f", color: "#111111" },
                 { exe: "abc.exe", name: "Abc", addr: "", color: "#222222" }])
        compare(S.nextSwatch({}), S.SWATCHES[0])
        compare(S.nextSwatch({ "a.exe": S.SWATCHES[0] }), S.SWATCHES[1])
        var all = {}
        for (var i = 0; i < S.SWATCHES.length; i++) all["x" + i + ".exe"] = S.SWATCHES[i]
        compare(S.nextSwatch(all), S.SWATCHES[0])
    }

    // innerEdges is gone (a gutter on an inner edge is like any other, its
    // stashes clipped): an older file's value is dropped, and it is no
    // setting any more.
    function test_inner_edges_gone() {
        verify(S.DEFAULTS.innerEdges === undefined)
        verify(S.valid("innerEdges", "contained") === undefined)
        verify(S.migrate({ innerEdges: "contained", ratio: 0.2 }).settings.innerEdges === undefined)
        compare(S.migrate({ innerEdges: "contained", ratio: 0.2 }).settings.ratio, 0.2)
    }

    // disabledMonitors is kept apart, like exclude: not a plain setting,
    // not in Reset, read from an array, JSON or a comma list.
    function test_disabled_monitors() {
        verify(S.SPEC.disabledMonitors === undefined)
        verify(S.valid("disabledMonitors", []) === undefined)
        verify(S.RESET.indexOf("disabledMonitors") < 0)
        compare(S.monitorKeys(["a", "b", "a", "", 3, " c "]), ["a", "b", "c"])
        // A real key has backslashes (a device path); JSON keeps them.
        var path = "\\\\?\\DISPLAY#DEL4321#5&1a2b#0#{e6f07b5f}"
        compare(S.monitorKeys(JSON.stringify([path, "z"])), [path, "z"])
        compare(S.monitorKeys("k1, k2,,k1"), ["k1", "k2"])
        compare(S.monitorKeys(""), [])
        compare(S.monitorKeys("[]"), [])
        verify(S.monitorKeys("[broken") === undefined)
        verify(S.monitorKeys({ a: 1 }) === undefined)
        verify(S.monitorKeys(null) === undefined)
        // Same keys in any order are no change.
        verify(S.sameMonitors(["a", "b"], ["b", "a"]))
        verify(!S.sameMonitors(["a"], ["a", "b"]))
        verify(!S.sameMonitors(["a", "c"], ["a", "b"]))
        // The last connected monitor that is on stays on; keys of monitors
        // not connected don't count either way.
        verify(S.monitorsAllowed(["a"], ["a", "b"]))
        verify(!S.monitorsAllowed(["a", "b"], ["a", "b"]))
        verify(S.monitorsAllowed(["a", "gone"], ["a", "b"]))
        verify(!S.monitorsAllowed(["b", "a", "gone"], ["a", "b"]))
        verify(S.monitorsAllowed(["a"], []))
        compare(S.withMonitor(["a"], "b", false), ["a", "b"])
        compare(S.withMonitor(["a", "b"], "a", true), ["b"])
        compare(S.withMonitor(["a"], "a", false), ["a"])
        compare(S.withMonitor([], "a", true), [])
    }

    // monitorSides is kept apart too: monitor key -> both | left | right,
    // for the monitors whose gutters differ from `sides`.
    function test_monitor_sides() {
        verify(S.SPEC.monitorSides === undefined)
        verify(S.valid("monitorSides", {}) === undefined)
        verify(S.RESET.indexOf("monitorSides") < 0)
        compare(S.monitorSides({ a: "left", b: "none", c: 3, " d ": "both", "": "right" }), { a: "left", d: "both" })
        var path = "\\\\?\\DISPLAY#DEL4321#5&1a2b#0#{e6f07b5f}"
        var one = {}
        one[path] = "right"
        compare(S.monitorSides(JSON.stringify(one)), one)
        compare(S.monitorSides(""), {})
        compare(S.monitorSides("{}"), {})
        verify(S.monitorSides("{broken") === undefined)
        verify(S.monitorSides(["a"]) === undefined)
        verify(S.monitorSides(null) === undefined)
        verify(S.monitorSides(undefined) === undefined)
        verify(S.sameSides({ a: "left", b: "both" }, { b: "both", a: "left" }))
        verify(!S.sameSides({ a: "left" }, { a: "right" }))
        verify(!S.sameSides({ a: "left" }, {}))
        verify(S.sameSides({}, {}))
        // A monitor's own choice, else `sides`.
        compare(S.sidesOfMonitor({ a: "left" }, "both", "a"), "left")
        compare(S.sidesOfMonitor({ a: "left" }, "both", "b"), "both")
        compare(S.sidesOfMonitor(undefined, "right", "b"), "right")
        compare(S.sidesOfMonitor({ a: "odd" }, "right", "a"), "right")
        // One gutter switched: kept only where it differs from `sides`.
        compare(S.withMonitorSide({}, "both", "a", "right", false), { a: "left" })
        compare(S.withMonitorSide({ a: "left" }, "both", "a", "right", true), {})
        compare(S.withMonitorSide({ a: "left", b: "right" }, "both", "a", "right", true), { b: "right" })
        compare(S.withMonitorSide({}, "left", "a", "right", true), { a: "both" })
        compare(S.withMonitorSide({ a: "both" }, "left", "a", "left", false), { a: "right" })
        compare(S.withMonitorSide({}, "both", "a", "left", true), {})
        // A monitor's last gutter stays.
        verify(S.withMonitorSide({ a: "left" }, "both", "a", "left", false) === null)
        verify(S.withMonitorSide({}, "right", "a", "right", false) === null)
        verify(S.withMonitorSide({}, "both", "", "left", false) === null)
        verify(S.withMonitorSide({}, "both", "a", "top", false) === null)
        // What it is given is left as it was.
        var given = { a: "left" }
        S.withMonitorSide(given, "both", "a", "right", true)
        compare(given, { a: "left" })
    }

    // ── Shortcuts ───────────────────────────────────────────────
    // A combination in its one spelling, or refused.
    function test_combo() {
        compare(S.combo("Win+Alt+H"), "Win+Alt+H")
        compare(S.combo(" alt + win + h "), "Win+Alt+H", "modifiers in their order, any case")
        compare(S.combo("win+alt+return"), "Win+Alt+Enter")
        compare(S.combo("Super+Shift+Ctrl+f5"), "Win+Ctrl+Shift+F5")
        compare(S.combo("ctrl+alt+pageup"), "Ctrl+Alt+PageUp")
        compare(S.combo("Win+Alt+left"), "Win+Alt+Left")
        compare(S.combo("Ctrl+7"), "Ctrl+7")
        compare(S.combo(""), "", "none")
        compare(S.combo("  "), "")
        compare(S.combo("H"), undefined, "a key alone")
        compare(S.combo("Shift+H"), undefined, "Shift alone would take a letter from every program")
        compare(S.combo("Win+Alt"), undefined, "no key")
        compare(S.combo("Win+H+J"), undefined, "two keys")
        compare(S.combo("Win+H+Alt"), undefined, "the key comes last")
        compare(S.combo("Win+Alt+;"), undefined, "punctuation differs between layouts")
        compare(S.combo("Win+Alt+F25"), undefined)
        compare(S.combo("Alt+Tab"), undefined, "Tab stays Windows': Alt+Tab while recording must not be the key")
        compare(S.combo(5), undefined)
    }

    // A key press (RegisterHotKey's flags and a virtual-key code) as a
    // combination, and back.
    function test_combo_of_keys() {
        compare(S.comboOf(8 | 1, 0x48), "Win+Alt+H")
        compare(S.comboOf(8 | 1 | 4, 0x4B), "Win+Alt+Shift+K")
        compare(S.comboOf(2, 0x0D), "Ctrl+Enter")
        compare(S.comboOf(8, 0x70), "Win+F1")
        compare(S.comboOf(8 | 1, 0x27), "Win+Alt+Right")
        compare(S.comboOf(0, 0x48), "", "no modifier")
        compare(S.comboOf(4, 0x48), "", "Shift alone")
        compare(S.comboOf(8 | 1, 0xBA), "", "punctuation")
        compare(S.keysOf("Win+Alt+H"), { mods: 9, vk: 0x48 })
        compare(S.keysOf("Win+Alt+Shift+L"), { mods: 13, vk: 0x4C })
        compare(S.keysOf("Ctrl+Alt+F12"), { mods: 3, vk: 0x7B })
        compare(S.keysOf("Win+Alt+Space"), { mods: 9, vk: 0x20 })
        compare(S.keysOf(""), { mods: 0, vk: 0 })
        for (var i = 0; i < S.HOTKEYS.length; i++) {
            var k = S.keysOf(S.HOTKEYS[i].key)
            compare(S.comboOf(k.mods, k.vk), S.HOTKEYS[i].key, "every default goes there and back")
        }
    }

    // The setting: only bindings that differ from their default, each a
    // combination or none.
    function test_hotkeys_setting() {
        compare(S.hotkeys(undefined), undefined)
        compare(S.hotkeys([]), undefined)
        compare(S.hotkeys("not json"), undefined)
        compare(S.hotkeys(""), {})
        compare(S.hotkeys({ swap: "win+alt+n", left: "Win+Alt+H", nope: "Win+Alt+Q", right: "Shift+L", leftArrow: "" }),
                { swap: "Win+Alt+N", leftArrow: "" }, "the default, unknown bindings and bad keys are left out")
        compare(S.hotkeys('{"unstash": "Ctrl+Alt+Enter"}'), { unstash: "Ctrl+Alt+Enter" }, "`set hotkeys` JSON")
        verify(S.sameHotkeys({}, { left: "Win+Alt+H" }))
        verify(!S.sameHotkeys({}, { left: "Win+Alt+N" }))
        compare(S.hotkeyOf({}, "swap"), "Win+Alt+J")
        compare(S.hotkeyOf({ swap: "" }, "swap"), "")
        compare(S.hotkeyOf({}, "nope"), "")
        var list = S.hotkeyList({ swap: "Ctrl+Alt+N", rightArrow: "" })
        compare(list.length, S.HOTKEYS.length)
        compare(list.filter(function(b) { return b.id === "swap" })[0],
                { id: "swap", action: "swap", key: "Ctrl+Alt+N", mods: 3, vk: 0x4E, tile: false })
        compare(list.filter(function(b) { return b.id === "rightArrow" })[0].vk, 0, "none")
        compare(list.filter(function(b) { return b.id === "tileUp" })[0],
                { id: "tileUp", action: "tileUp", key: "Win+Alt+Shift+K", mods: 13, vk: 0x4B, tile: true })
        compare(list.filter(function(b) { return b.id === "leftArrow" })[0].action, "left", "both keys stash left")
        compare(S.withHotkey({ swap: "Win+Alt+N" }, "swap", "Win+Alt+J"), {}, "back to the default is not kept")
        compare(S.withHotkey({}, "left", "Win+Alt+Y"), { left: "Win+Alt+Y" })
        var given = { swap: "Win+Alt+N" }
        S.withHotkey(given, "left", "")
        compare(given, { swap: "Win+Alt+N" })
    }

    // Keys Windows keeps for itself, and keys another binding has.
    function test_hotkey_refusal() {
        compare(S.hotkeyRefusal({}, "swap", "Win+Alt+N"), "")
        compare(S.hotkeyRefusal({}, "swap", "Win+Alt+J"), "", "its own key")
        compare(S.hotkeyRefusal({}, "swap", ""), "", "none")
        verify(S.hotkeyRefusal({}, "swap", "Win+Alt+K").indexOf("microphone") >= 0)
        compare(S.hotkeyRefusal({}, "swap", "Win+Alt+H", { left: "stashing to the left" }),
                "Win+Alt+H is already used for stashing to the left")
        compare(S.hotkeyRefusal({ left: "Win+Alt+Y" }, "swap", "Win+Alt+H"), "", "free once left has another")
        compare(S.hotkeyRefusal({}, "swap", "Win+Alt+Shift+H"), "Win+Alt+Shift+H is already used for tileLeft")
    }

    function test_pair_text() {
        compare(S.pairText("Win+Alt+H", "Win+Alt+L"), "Win+Alt+H / L")
        compare(S.pairText("Win+Alt+H", "Ctrl+Alt+L"), "Win+Alt+H / Ctrl+Alt+L")
        compare(S.pairText("Win+Alt+H", ""), "Win+Alt+H")
        compare(S.pairText("", ""), "")
        compare(S.keyParts("Win+Alt+Enter"), ["Win", "Alt", "Enter"])
        compare(S.keyParts(""), [])
    }
}
