import QtQuick
import QtTest
import TuckWin

// The real StashService over a made-up desktop (FakeBackend.qml, which the
// test build lists as `Backend`): that it loads at all, and the main window
// rule. One normal window owns each stage; whatever takes the stage sends
// what lay there to the stash; dialogs are only centred; with tiling the
// tiles are the stage. Any warning fails a test: StashService reports an
// exception in a handler as one.
TestCase {
    id: tc
    name: "Service"

    Component { id: svcC; StashService {} }
    property var svc: null

    // A 1920 x 1080 monitor with a 40 px taskbar: compact, so 100 px
    // gutters; the stage runs from x 100 to 1820 and a fill sits 9 px in.
    readonly property var fill: ({ x: 109, y: 9, w: 1702, h: 1022 })
    function mon(id, x, primary) {
        return { id: id, name: id, key: "k" + id, label: id, primary: !!primary, x: x, y: 0, w: 1920, h: 1080, dpi: 96,
                 work: { x: x, y: 0, w: 1920, h: 1040 }, base: { x: x, y: 0, w: 1920, h: 1040 } }
    }
    function win(addr, x, y, w, h, extra) {
        return Object.assign({ addr: addr, cls: "Window", exe: addr + ".exe", app: addr, name: "", appId: "", title: addr,
                               at: [x, y], size: [w, h], normal: { x: x, y: y, w: w, h: h },
                               maximized: false, minimized: false, fullscreen: false, monitor: "A", cloaked: false,
                               eligible: true, resizable: true, dialog: false, stashed: false }, extra || {})
    }
    // Tuck starts on that desktop, the mode on. Windows are listed front
    // first; `active` has the keyboard.
    function start(clients, active, settings, monitors) {
        Backend.reset()
        Backend.files = { "settings.json": Object.assign({ enabled: true, motionMs: 0, rail: false }, settings || {}) }
        Backend.monitors = monitors || [mon("A", 0, true)]
        Backend.clients = clients
        Backend.active = active
        svc = createTemporaryObject(svcC, tc)
        verify(svc)
        verify(svc.enabled)
        return svc
    }
    function open(c) { Backend.clients = [c].concat(Backend.clients) }
    function mains() { return svc.status().mains }
    function stashed(a) { return svc.records[a] !== undefined }
    function rectOf(a) {
        var c = Backend.client(a)
        return { x: c.at[0], y: c.at[1], w: c.size[0], h: c.size[1] }
    }

    function init() { failOnWarning(/.*/) }

    // ── Start ─────────────────────────────────────────────────────
    function test_start_leaves_the_focused_window_on_the_stage() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600), win("c", 900, 300, 800, 600)], "b")
        compare(mains(), { A: "b" })
        verify(stashed("a") && stashed("c") && !stashed("b"))
        compare(svc.records["a"].side, "left")
        compare(svc.records["c"].side, "right")
        compare(rectOf("b"), { x: 500, y: 200, w: 800, h: 600 })      // where and as it was
    }

    // The settings window's preview draws the stashes from this: each by
    // its app's name and colour, where and as large as it rests.
    function test_the_preview_gets_the_stashes_as_they_rest() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600), win("c", 900, 300, 800, 600)], "b")
        var list = svc.previewStashes()
        compare(list.map(function(e) { return e.addr }).sort(), ["a", "c"])
        for (var i = 0; i < list.length; i++) {
            var e = list[i], rec = svc.records[e.addr]
            compare([e.monitor, e.side], [rec.monitor, rec.side])
            compare([e.y, e.w, e.h], [rec.rest.y, rec.rest.w, rec.rest.h])
            compare(e.color, "#808080")
            verify(e.name.length > 0)
        }
        svc.setEnabled(false)
        compare(svc.previewStashes(), [])
    }

    function test_start_without_focus_keeps_the_frontmost() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "")
        compare(mains(), { A: "a" })
        verify(stashed("b"))
    }

    function test_start_fills_a_maximized_main_window() {
        var b = win("b", 0, 0, 1920, 1040, { maximized: true, normal: { x: 400, y: 200, w: 800, h: 600 } })
        start([win("a", 300, 100, 800, 600), b], "b")
        compare(mains(), { A: "b" })
        verify(!Backend.client("b").maximized)
        compare(rectOf("b"), fill)
        verify(stashed("a"))
    }

    function test_start_leaves_dialogs_and_excluded_apps_alone() {
        start([win("d", 600, 300, 400, 300, { dialog: true, resizable: false }), win("x", 200, 100, 800, 600),
               win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "d", { exclude: ["x\\.exe"] })
        compare(mains(), { A: "a" })
        verify(stashed("b") && !stashed("d") && !stashed("x"))
        compare(rectOf("d"), { x: 600, y: 300, w: 400, h: 300 })
    }

    function test_start_takes_minimized_windows_as_they_are() {
        start([win("a", 300, 100, 800, 600), win("m", 500, 200, 800, 600, { minimized: true })], "a")
        compare(mains(), { A: "a" })
        verify(!stashed("m"))
        verify(Backend.client("m").minimized)
    }

    function test_each_monitor_has_its_own_main_window() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600),
               win("c", 2300, 100, 800, 600, { monitor: "B" }), win("d", 2500, 200, 800, 600, { monitor: "B" })],
              "b", {}, [mon("A", 0, true), mon("B", 1920)])
        compare(mains(), { A: "b", B: "c" })
        compare(svc.records["a"].monitor, "A")
        compare(svc.records["a"].side, "left")           // the nearer side
        compare(svc.records["d"].monitor, "B")
        compare(svc.records["d"].side, "right")
    }

    // ── Taking the stage ──────────────────────────────────────────
    function test_a_window_picked_in_a_switcher_takes_the_stage() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("n", 600, 300, 600, 400))
        Backend.picked("n", false)
        compare(mains(), { A: "n" })
        compare(rectOf("n"), fill)
        verify(stashed("b"))
        // The one before, picked there in turn, trades places with it.
        Backend.picked("b", false)
        compare(mains(), { A: "b" })
        compare(rectOf("b"), fill)
        verify(stashed("n") && !stashed("b"))
    }

    function test_the_main_window_picked_again_keeps_its_place() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("l", 600, 300, 600, 400))               // came to lie on the stage
        var before = Backend.ops.length
        Backend.picked("b", false)
        compare(mains(), { A: "b" })
        compare(rectOf("b"), { x: 500, y: 200, w: 800, h: 600 })
        verify(stashed("l"))
        compare(Backend.ops.slice(before).filter(function(o) { return o.hwnd === "b" }).length, 0)
        verify(Backend.ops.length > before)              // only the other one moved
        // And once more, with nothing else on the stage: nothing moves at all.
        var after = Backend.ops.length
        Backend.picked("b", false)
        compare(Backend.ops.length, after)
        compare(rectOf("b"), { x: 500, y: 200, w: 800, h: 600 })
        compare(mains(), { A: "b" })
    }

    // The window's rect once its user maximizes it: a fill goes back to the
    // size it had before it filled.
    function unfill(a) {
        var c = Backend.client(a)
        c.normal = rectOf(a)
        c.maximized = true
        Backend.maximized(a)
        Backend.land()
        return rectOf(a)
    }

    function test_a_window_picked_twice_keeps_its_size_to_go_back_to() {
        // Windows reports a window brought back from the taskbar as picked,
        // and then as restored.
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("m", 400, 100, 700, 500))
        Backend.picked("m", false)
        compare(rectOf("m"), fill)
        var n = Backend.ops.length
        Backend.picked("m", true)
        compare(Backend.ops.length, n)
        compare(mains(), { A: "m" })
        compare(unfill("m"), { x: 400, y: 100, w: 700, h: 500 })
    }

    // ── With motion: a window on its way has the size, not the place ──
    function test_in_flight_a_fill_picked_again_is_not_filled_again() {
        start([win("b", 500, 200, 800, 600)], "b", { motionMs: 200 })
        open(win("m", 400, 100, 700, 500))
        Backend.lag = true
        Backend.picked("m", false)
        compare(Backend.client("m").size, [1702, 1022])
        verify(rectOf("m").x !== fill.x)                 // still on its way
        var n = Backend.ops.length
        Backend.picked("m", true)
        Backend.picked("m", false)
        compare(Backend.ops.filter(function(o, i) { return i >= n && o.hwnd === "m" }).length, 0)
        Backend.land()
        compare(rectOf("m"), fill)
        compare(mains(), { A: "m" })
        compare(unfill("m"), { x: 400, y: 100, w: 700, h: 500 })
    }

    function test_in_flight_a_fill_sent_to_the_stash_keeps_its_size() {
        start([win("b", 500, 200, 800, 600)], "b", { motionMs: 200 })
        open(win("m", 400, 100, 700, 500))
        Backend.lag = true
        Backend.picked("m", false)
        svc.command("left", ["m"])
        verify(stashed("m"))
        compare(svc.records["m"].pre.maximized, true)
        compare(svc.records["m"].pre.rect, { x: 400, y: 100, w: 700, h: 500 })
    }

    function test_in_flight_a_fill_swapped_out_keeps_its_size() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "b", { motionMs: 200 })
        verify(stashed("a"))
        open(win("m", 400, 100, 700, 500))
        Backend.lag = true
        Backend.picked("m", false)
        svc.command("swap", ["a"])
        compare(mains(), { A: "a" })
        verify(stashed("m"))
        compare(svc.records["m"].pre.maximized, true)
        compare(svc.records["m"].pre.rect, { x: 400, y: 100, w: 700, h: 500 })
    }

    function test_in_flight_two_quick_picks_trade_places_cleanly() {
        start([win("b", 500, 200, 800, 600)], "b", { motionMs: 200 })
        open(win("m", 400, 100, 700, 500))
        Backend.lag = true
        Backend.picked("m", false)                       // m on its way in, b on its way out
        Backend.picked("b", false)                       // the stash, picked: back it comes
        compare(mains(), { A: "b" })
        verify(stashed("m") && !stashed("b"))
        compare(svc.records["m"].pre.rect, { x: 400, y: 100, w: 700, h: 500 })
        Backend.land()
        compare(unfill("b"), { x: 500, y: 200, w: 800, h: 600 })
    }

    // ── A new window is the open path's alone ─────────────────────
    function test_a_window_opened_and_picked_at_once_opens_once() {
        // A program started from its pinned taskbar button.
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("n", 600, 300, 600, 400))
        var n = Backend.ops.length
        Backend.windowOpened("n", 960, 500)
        Backend.picked("n", false)
        compare(Backend.ops.length, n)                   // the pick did nothing
        compare(mains(), { A: "b" })
        wait(250)
        compare(mains(), { A: "n" })
        compare(rectOf("n"), fill)
        verify(stashed("b"))
        var back = unfill("n")                           // its own size, not the fill's
        compare([back.w, back.h], [600, 400])
    }

    function test_a_window_picked_then_opened_opens_once() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("n", 600, 300, 600, 400))
        Backend.picked("n", false)                       // tuck never saw it before: Hooks sends none,
        Backend.windowOpened("n", 960, 500)              // but should one come first, the size holds
        wait(250)
        compare(mains(), { A: "n" })
        compare(rectOf("n"), fill)
        var back = unfill("n")
        compare([back.w, back.h], [600, 400])
    }

    function test_a_window_opened_and_picked_goes_to_the_pointers_monitor_only() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })],
              "a", {}, [mon("A", 0, true), mon("B", 1920)])
        open(win("n", 600, 300, 600, 400))               // its app put it on A; the pointer is on B
        Backend.windowOpened("n", 2880, 500)
        Backend.picked("n", false)
        wait(250)
        compare(mains(), { A: "a", B: "n" })
        verify(!stashed("a") && stashed("c"))
    }

    // `fillNewWindows` off: the size is its app's, the stage is still its.
    function test_with_fillNewWindows_off_a_window_opened_and_picked_opens_once() {
        start([win("b", 500, 200, 800, 600)], "b", { fillNewWindows: false })
        open(win("n", 1300, 700, 600, 400))
        var n = Backend.ops.length
        Backend.windowOpened("n", 960, 500)
        Backend.picked("n", false)
        compare(Backend.ops.length, n)
        wait(250)
        compare(mains(), { A: "n" })
        verify(stashed("b"))
        compare(Backend.client("n").size, [600, 400])
        compare(rectOf("n").x, 660)                      // centred on the stage
    }

    function test_with_fillNewWindows_off_a_window_that_opens_maximized_fills() {
        start([win("b", 500, 200, 800, 600)], "b", { fillNewWindows: false })
        open(win("n", 0, 0, 1920, 1040, { maximized: true, normal: { x: 600, y: 300, w: 600, h: 400 } }))
        Backend.active = "n"
        Backend.windowOpened("n", 960, 500)
        Backend.maximized("n")
        wait(250)
        compare(mains(), { A: "n" })
        verify(stashed("b"))
        verify(!Backend.client("n").maximized)           // it fills, as any maximized window does
        compare(rectOf("n"), fill)
    }

    function test_an_old_openOnStage_setting_is_read_as_fillNewWindows() {
        start([win("b", 500, 200, 800, 600)], "b", { openOnStage: false })
        compare(svc.fillNewWindows, false)
        // And the file is written again under the new name.
        tryVerify(function() { return Backend.files["settings.json"].fillNewWindows === false }, 3000)
        verify(Backend.files["settings.json"].openOnStage === undefined)
    }

    // ── Shortcuts ─────────────────────────────────────────────────
    // The setting `hotkeys` reaches the hooks at start and on every change,
    // is saved, and `status` says what each key is.
    function test_shortcuts_reach_the_hooks_and_the_file() {
        start([win("b", 500, 200, 800, 600)], "b", { hotkeys: { swap: "Win+Alt+N", left: "Win+Alt+H" } })
        compare(svc.hotkeys, { swap: "Win+Alt+N" }, "the default isn't kept")
        function bound(id) { return Backend.hotkeyList.filter(function(b) { return b.id === id })[0] }
        compare(bound("swap"), { id: "swap", action: "swap", key: "Win+Alt+N", mods: 9, vk: 0x4E, tile: false })
        compare(bound("left").key, "Win+Alt+H")
        verify(svc.setValue("hotkeys", '{"unstash": "Ctrl+Alt+Enter", "rightArrow": ""}'))   // `set hotkeys`
        compare(bound("unstash").mods, 3)
        compare(bound("rightArrow").vk, 0)
        compare(bound("swap").key, "Win+Alt+J", "the whole map is the setting")
        verify(!svc.setValue("hotkeys", { unstash: "Ctrl+Alt+Enter", rightArrow: "" }), "the same again")
        verify(!svc.setValue("hotkeys", "not json"))
        tryVerify(function() { return JSON.stringify(Backend.files["settings.json"].hotkeys)
                                      === JSON.stringify({ unstash: "Ctrl+Alt+Enter", rightArrow: "" }) })
        Backend.hotkeysTaken = ["unstash"]
        compare(svc.status().hotkeys.unstash, "Ctrl+Alt+Enter (taken)")
        compare(svc.status().hotkeys.rightArrow, "")
        compare(svc.status().hotkeys.left, "Win+Alt+H")
        // A hotkey runs its binding's action.
        Backend.hotkey("left")
        verify(stashed("b"))
    }

    // ── Picked again and again ────────────────────────────────────
    function test_alt_tab_back_and_forth_trades_them_every_time() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "b")
        verify(stashed("a"))
        var order = ["a", "b", "a", "b", "a", "b"]
        for (var i = 0; i < order.length; i++) {
            var p = order[i], o = p === "a" ? "b" : "a"
            Backend.raise(p, true)
            Backend.picked(p, false)
            compare(mains(), { A: p })
            verify(stashed(o) && !stashed(p), "pick " + i)
            compare(rectOf(p), fill)
        }
        compare(unfill("b"), { x: 500, y: 200, w: 800, h: 600 })
    }

    function test_alt_tab_back_and_forth_in_flight() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "b", { motionMs: 200 })
        Backend.lag = true
        var order = ["a", "b", "a", "b", "a"]
        for (var i = 0; i < order.length; i++) {
            var p = order[i], o = p === "a" ? "b" : "a"
            Backend.raise(p, true)
            Backend.picked(p, false)
            compare(mains(), { A: p })
            verify(stashed(o) && !stashed(p), "pick " + i)
            if (i % 2) Backend.land()                    // some land, some are caught mid-flight
        }
        Backend.land()
        compare(rectOf("a"), fill)
        compare(unfill("a"), { x: 300, y: 100, w: 800, h: 600 })
    }

    function test_a_window_that_opens_maximized_takes_the_stage_once() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("n", 0, 0, 1920, 1040, { maximized: true, normal: { x: 600, y: 300, w: 600, h: 400 } }))
        Backend.active = "n"
        Backend.windowOpened("n", 960, 500)
        Backend.maximized("n")
        compare(mains(), { A: "b" })                     // not yet: Opening places it
        wait(250)
        compare(mains(), { A: "n" })
        verify(stashed("b"))
        compare(rectOf("n"), fill)
        var back = unfill("n")
        compare([back.w, back.h], [600, 400])
    }

    // ── Windows that are not there to take or to tidy ─────────────
    function test_start_leaves_fullscreen_cloaked_and_parked_windows_alone() {
        start([win("f", 0, 0, 1920, 1080, { fullscreen: true }), win("k", 400, 150, 800, 600, { cloaked: true }),
               win("o", -32000, -32000, 800, 600), win("t", 1300, 100, 400, 300, { topmost: true }),
               win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "f")
        compare(mains(), { A: "a" })
        verify(stashed("b"))
        verify(!stashed("f") && !stashed("k") && !stashed("o") && !stashed("t") && !stashed("a"))
        compare(rectOf("o"), { x: -32000, y: -32000, w: 800, h: 600 })
    }

    function test_a_window_always_on_top_takes_no_stage() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("t", 1300, 100, 400, 300, { topmost: true }))
        var n = Backend.ops.length
        Backend.picked("t", false)
        Backend.windowOpened("t", 960, 500)
        wait(250)
        compare(mains(), { A: "b" })
        verify(!stashed("b") && !stashed("t"))
        compare(Backend.client("t").size, [400, 300])
    }

    function test_a_fullscreen_main_window_is_settled_when_it_is_a_window_again() {
        start([win("b", 500, 200, 800, 600)], "b")
        Backend.client("b").fullscreen = true
        open(win("n", 600, 300, 600, 400))
        Backend.picked("n", false)
        compare(mains(), { A: "n" })
        verify(!stashed("b"))                            // can't go anywhere now
        Backend.active = "n"
        Backend.client("b").fullscreen = false
        svc.pressed("")                                  // any event: tuck looks again
        verify(stashed("b"))
        compare(mains(), { A: "n" })
    }

    function test_a_fullscreen_main_window_left_with_the_keyboard_takes_the_stage_back() {
        start([win("b", 500, 200, 800, 600)], "b")
        Backend.client("b").fullscreen = true
        open(win("n", 600, 300, 600, 400))
        Backend.picked("n", false)
        Backend.active = "b"
        Backend.client("b").fullscreen = false
        svc.pressed("")
        compare(mains(), { A: "b" })
        verify(stashed("n") && !stashed("b"))
    }

    function test_each_virtual_desktop_has_its_own_main_window() {
        start([win("b", 500, 200, 800, 600)], "b")
        Backend.client("b").cloaked = true               // to another desktop, where n is
        open(win("n", 600, 300, 600, 400))
        Backend.active = "n"
        svc.pressed("")
        compare(mains(), { A: "n" })
        Backend.client("n").cloaked = true               // and back
        Backend.client("b").cloaked = false
        Backend.active = "b"
        svc.pressed("")
        compare(mains(), { A: "b" })
        compare(svc.count, 0)
    }

    function test_a_restored_window_comes_back_filling_the_stage() {
        start([win("b", 500, 200, 800, 600), win("m", 400, 100, 700, 500, { minimized: true })], "b")
        Backend.picked("m", true)
        compare(mains(), { A: "m" })
        verify(!Backend.client("m").minimized)
        compare(rectOf("m"), fill)
        verify(stashed("b"))
    }

    function test_a_picked_dialog_changes_nothing() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("d", 600, 300, 400, 300, { dialog: true, resizable: false }))
        var before = Backend.ops.length
        Backend.picked("d", false)
        compare(mains(), { A: "b" })
        verify(!stashed("b") && !stashed("d"))
        compare(Backend.ops.length, before)
    }

    function test_a_new_window_takes_the_stage() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("n", 600, 300, 600, 400))
        Backend.windowOpened("n", 960, 500)
        wait(250)
        compare(mains(), { A: "n" })
        compare(rectOf("n"), fill)
        verify(stashed("b"))
        wait(900)                                        // looked at again twice: still there
        compare(rectOf("n"), fill)
    }

    function test_a_new_window_fills_an_empty_stage() {
        start([], "")
        open(win("n", 600, 300, 600, 400))
        Backend.windowOpened("n", 960, 500)
        wait(250)
        compare(mains(), { A: "n" })
        compare(rectOf("n"), fill)
        compare(svc.count, 0)
    }

    function test_with_fillNewWindows_off_a_new_window_keeps_its_size_on_the_stage() {
        start([win("b", 500, 200, 800, 600)], "b", { fillNewWindows: false })
        open(win("n", 1300, 700, 600, 400))
        Backend.windowOpened("n", 960, 500)
        wait(250)
        compare(mains(), { A: "n" })                     // the main window all the same
        verify(stashed("b"))
        compare(Backend.client("n").size, [600, 400])
        compare(rectOf("n").x, 660)
        wait(900)                                        // looked at again twice: not filled after all
        compare(Backend.client("n").size, [600, 400])
    }

    function test_with_fillNewWindows_off_a_new_window_lands_on_the_pointers_monitor() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })],
              "a", { fillNewWindows: false }, [mon("A", 0, true), mon("B", 1920)])
        open(win("n", 600, 300, 600, 400))
        Backend.windowOpened("n", 2880, 500)
        wait(250)
        compare(mains(), { A: "a", B: "n" })
        verify(stashed("c") && !stashed("a"))
        compare(Backend.client("n").size, [600, 400])
        compare(Backend.client("n").monitor, "B")
    }

    function test_return_leaves_a_normal_window_alone_on_its_stage() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("l", 300, 100, 600, 400))
        open(win("k", 900, 300, 600, 400))
        svc.command("unstash", ["k"])
        compare(mains(), { A: "k" })
        compare(rectOf("k"), fill)
        verify(stashed("b") && stashed("l"))
    }

    function test_return_on_a_stash_gives_it_the_stage() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "b")
        verify(stashed("a"))
        svc.command("unstash", ["a"])
        compare(mains(), { A: "a" })
        compare(rectOf("a"), fill)
        verify(stashed("b") && !stashed("a"))
    }

    function test_a_swap_trades_the_stash_and_the_main_window() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "b")
        var side = svc.records["a"].side
        svc.command("swap", ["a"])
        compare(mains(), { A: "a" })
        compare(rectOf("a"), fill)
        verify(stashed("b") && !stashed("a"))
        compare(svc.records["b"].side, side)
    }

    function test_stashing_the_main_window_leaves_the_stage_empty() {
        start([win("b", 500, 200, 800, 600)], "b")
        svc.command("left", ["b"])
        verify(stashed("b"))
        compare(mains(), {})
    }

    function test_stash_others_makes_the_one_kept_the_main_window() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("l", 300, 100, 600, 400))
        open(win("d", 700, 300, 400, 300, { dialog: true, resizable: false }))
        svc.command("others", ["l"])
        compare(mains(), { A: "l" })
        compare(rectOf("l"), { x: 300, y: 100, w: 600, h: 400 })      // not resized
        verify(stashed("b") && !stashed("d"))
    }

    function test_a_maximized_window_fills_and_takes_the_stage() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("l", 0, 0, 1920, 1040, { maximized: true, normal: { x: 300, y: 100, w: 600, h: 400 } }))
        Backend.active = "l"
        Backend.maximized("l")
        compare(mains(), { A: "l" })
        verify(!Backend.client("l").maximized)
        compare(rectOf("l"), fill)
        verify(stashed("b"))
        // Maximized again it goes back to its size, still the main window.
        Backend.client("l").maximized = true
        Backend.client("l").normal = fill
        Backend.maximized("l")
        compare(rectOf("l"), { x: 300, y: 100, w: 600, h: 400 })
        compare(mains(), { A: "l" })
    }

    function test_a_window_dropped_on_another_monitors_stage_takes_it() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })],
              "a", {}, [mon("A", 0, true), mon("B", 1920)])
        compare(mains(), { A: "a", B: "c" })
        var a = Backend.client("a")
        a.at = [2400, 150]; a.normal = { x: 2400, y: 150, w: 800, h: 600 }; a.monitor = "B"
        Backend.dropped({ addr: "a", x: 2800, y: 160, moved: 2100, cx: 2800, cy: 450, maxd: 2100, ax: 300, ay: 100,
                          w0: 800, h0: 600, armed: false, resized: false, maximized0: false })
        compare(mains(), { B: "a" })                     // and A's stage is left empty
        compare(rectOf("a"), fillOf("B"))
        verify(stashed("c"))
        compare(svc.records["c"].monitor, "B")
        compare(unfill("a"), { x: 2400, y: 150, w: 800, h: 600 })     // back to its size, where it was dropped
    }

    // ── Two monitors ──────────────────────────────────────────────
    function fillOf(m) {
        var f = svc._fillRect(svc.zones[m])
        return { x: f.x, y: f.y, w: f.w, h: f.h }
    }
    readonly property var two: [mon("A", 0, true), mon("B", 1920)]
    // Window `a` dragged by its title bar and let go with the pointer at x, y.
    function drag(a, x, y, to, monitor) {
        var c = Backend.client(a), r = rectOf(a)
        c.at = [to[0], to[1]]; c.normal = { x: to[0], y: to[1], w: r.w, h: r.h }; c.monitor = monitor
        Backend.dropped({ addr: a, x: x, y: y, moved: Math.abs(x - r.x), cx: to[0] + r.w / 2, cy: to[1] + r.h / 2,
                          maxd: Math.abs(x - r.x), ax: r.x, ay: r.y, w0: r.w, h0: r.h, armed: false, resized: false,
                          maximized0: false })
    }

    // ── Gutters between monitors ──────────────────────────────────
    // A's right edge touches B: a stash in that gutter can't hang off it.
    // It stays on A, up against the edge, and only its strip is shown
    // (Backend.setClips: [l, r, x, right]); out, it is whole.
    function test_a_stash_at_a_shared_edge_stays_on_its_monitor_clipped() {
        start([win("a", 300, 100, 800, 600), win("b", 900, 200, 800, 600)], "a", {}, two)
        var z = svc.zones["A"]
        verify(z.rightOn && z.containRight && !z.containLeft)
        compare(svc.records["b"].side, "right")
        var r = rectOf("b")
        compare(r.x + r.w, 1920)                          // its outer edge on the shared edge
        verify(r.x >= 0, "all of it on A")
        var strip = z.sr - z.tr
        compare(Backend.clips, { b: [r.w - strip, r.w, z.tr, 1] })
        compare(svc.status().spines[0].edge, z.tr)        // the spine runs along the strip's end
        // The pointer on it (after it has been to the stage once: a stash
        // just put down doesn't peek): whole, and in from the edge like any
        // stash.
        Backend.pointer("", "stage")
        compare(Backend.clips, { b: [r.w - strip, r.w, z.tr, 1] })
        Backend.pointer("b", "on")
        compare(Backend.clips, {})
        compare(rectOf("b").x + rectOf("b").w, z.right.x1)
        // Back to the stage: its strip again.
        Backend.pointer("", "stage")
        compare(Backend.clips, { b: [r.w - strip, r.w, z.tr, 1] })
        compare(rectOf("b").x + rectOf("b").w, 1920)
        // A click in it holds it out, whole.
        Backend.pressed("b")
        compare(Backend.clips, {})
        Backend.pressed("")
        Backend.pointer("", "stage")
        compare(Backend.clips, { b: [r.w - strip, r.w, z.tr, 1] })
        // To the free side: it hangs off the edge there, nothing cut.
        svc.command("left", ["b"])
        compare(svc.records["b"].side, "left")
        compare(Backend.clips, {})
        compare(rectOf("b").x + rectOf("b").w, z.tl)
        // And out of the stash from the shared edge: whole.
        svc.command("right", ["b"])
        compare(Object.keys(Backend.clips), ["b"])
        svc.command("unstash", ["b"])
        verify(!stashed("b"))
        compare(Backend.clips, {})
    }

    function test_both_gutters_of_both_monitors_take_stashes() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        // B's left gutter is at the shared edge: Win+Alt+H stays on B.
        svc.command("left", ["c"])
        compare(svc.records["c"].monitor, "B")
        compare(svc.records["c"].side, "left")
        var r = rectOf("c"), z = svc.zones["B"]
        compare(r.x, 1920)                                // on B, against the shared edge
        compare(Backend.clips, { c: [0, z.tl - z.sl, z.sl, 0] })
        // In the hand it is whole; let go where it was, its strip again.
        Backend.dragHover("left", 1960, 300, "c", 2400, 400, false)
        compare(Backend.clips, {})
        Backend.dragIdle()
        compare(Backend.clips, { c: [0, z.tl - z.sl, z.sl, 0] })
        // The mode off: every window whole.
        svc.setEnabled(false)
        compare(Backend.clips, {})
    }

    // One monitor's own gutters (monitorSides): B without its left one
    // hands Win+Alt+H on to A, as a monitor with one side always did.
    function test_a_monitors_own_gutters() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        verify(svc.setMonitorSide("kB", "left", false))
        compare(svc.monitorSides, { kB: "right" })
        tryVerify(function() { return !svc.zones["B"].leftOn })
        verify(svc.zones["B"].rightOn && svc.zones["A"].leftOn && svc.zones["A"].rightOn)
        compare(svc.zones["B"].GL, 0)
        svc.command("left", ["c"])
        compare(svc.records["c"].monitor, "A")
        compare(svc.records["c"].side, "left")
        compare(Backend.clips, {})                        // A's left edge is free
        // Its last gutter stays.
        verify(!svc.setMonitorSide("kB", "right", false))
        compare(svc.monitorSides, { kB: "right" })
        // Back on: the same as `sides`, so nothing is kept for it.
        verify(svc.setMonitorSide("kB", "left", true))
        compare(svc.monitorSides, {})
        tryVerify(function() { return JSON.stringify(Backend.files["settings.json"].monitorSides) === "{}" })
        tryVerify(function() { return svc.zones["B"].leftOn })
        // A stash in a gutter that is switched off moves to the other one.
        svc.command("left", ["c"])
        tryCompare(svc.records["c"], "monitor", "A")
        svc.command("unstash", ["c"])
        var b = win("d", 2300, 100, 800, 600, { monitor: "B" })
        open(b)
        svc.command("left", ["d"])
        compare(svc.records["d"].monitor, "B")
        verify(svc.setValue("monitorSides", { kB: "right" }))
        tryCompare(svc.records["d"], "side", "right")
        compare(Backend.clips, {})
    }

    function test_a_window_dropped_on_an_empty_stage_of_another_monitor_fills_it() {
        start([win("a", 300, 100, 800, 600)], "a", {}, two)
        drag("a", 2800, 160, [2400, 150], "B")
        compare(mains(), { B: "a" })
        compare(rectOf("a"), fillOf("B"))
        compare(svc.count, 0)
    }

    function test_a_drop_goes_by_the_pointer_not_by_where_most_of_the_window_lies() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        drag("a", 2100, 160, [1500, 150], "A")           // most of it still on A
        compare(mains(), { B: "a" })
        compare(rectOf("a"), fillOf("B"))
        verify(stashed("c"))
    }

    function test_a_fill_dragged_to_another_monitor_keeps_its_size_to_go_back_to() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        svc.command("unstash", ["a"])                    // Win+Alt+Return: it fills A
        compare(rectOf("a"), fillOf("A"))
        drag("a", 2800, 160, [2100, 60], "B")
        compare(mains(), { B: "a" })
        compare(rectOf("a"), fillOf("B"))
        verify(stashed("c"))
        var back = unfill("a")
        compare([back.w, back.h], [800, 600])
    }

    function test_a_window_moved_about_its_own_stage_changes_nothing() {
        start([win("a", 300, 100, 800, 600)], "a", {}, two)
        var n = Backend.ops.length
        drag("a", 900, 260, [500, 250], "A")
        compare(mains(), { A: "a" })
        compare(rectOf("a"), { x: 500, y: 250, w: 800, h: 600 })
        compare(Backend.ops.length, n)
    }

    // The ghost: where the window in the hand lands if let go now. The
    // hook says where the pointer is (the area, and again when the monitor
    // under it changes).
    function hover(a, zone, x, y) { Backend.dragHover(zone, x, y, a, x, y, false) }
    function ghostRect() {
        var g = svc.ghost
        return g ? { x: g.x, y: g.y, w: g.w, h: g.h } : null
    }

    function test_a_window_dragged_over_another_monitors_stage_shows_the_stage_it_takes() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        hover("a", "focus", 700, 120)                    // picked up on its own stage
        compare(svc.ghost, null)
        hover("a", "focus", 2600, 300)                   // over B's stage
        compare(ghostRect(), fillOf("B"))
        compare(svc.ghost.scale, svc.zones["B"].scale)
        hover("a", "right", 3830, 300)                   // on into B's gutter: a stash, no ghost
        compare(svc.ghost, null)
        hover("a", "focus", 2600, 300)
        compare(ghostRect(), fillOf("B"))
        hover("a", "focus", 700, 120)                    // and home again
        compare(svc.ghost, null)
        hover("a", "focus", 2600, 300)
        Backend.dragIdle()                               // let go
        compare(svc.ghost, null)
        // What the ghost showed is what the drop does.
        drag("a", 2600, 300, [2200, 280], "B")
        compare(rectOf("a"), fillOf("B"))
    }

    function test_the_ghost_goes_by_where_the_drag_began_not_where_the_window_is_now() {
        start([win("a", 300, 100, 800, 600)], "a", {}, two)
        hover("a", "focus", 700, 120)
        var c = Backend.client("a")
        c.at = [2200, 280]; c.monitor = "B"              // the window follows the hand
        hover("a", "focus", 2600, 300)
        compare(ghostRect(), fillOf("B"))
        Backend.dragIdle()
        // The next drag starts on B: B's stage is its own now.
        hover("a", "focus", 2600, 300)
        compare(svc.ghost, null)
        hover("a", "focus", 700, 120)
        compare(ghostRect(), fillOf("A"))
        Backend.dragIdle()
    }

    function test_no_ghost_for_a_window_that_takes_no_stage() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        open(win("d", 600, 300, 400, 300, { dialog: true, resizable: false }))
        hover("d", "focus", 700, 320)
        hover("d", "focus", 2600, 300)
        compare(svc.ghost, null)
        Backend.dragIdle()
        // One that can't be resized keeps its size wherever it is let go.
        open(win("e", 600, 300, 400, 300, { resizable: false }))
        hover("e", "focus", 700, 320)
        hover("e", "focus", 2600, 300)
        compare(svc.ghost, null)
        Backend.dragIdle()
    }

    function test_a_tile_dragged_over_another_monitors_stage_shows_the_slot_it_takes() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", { tiling: true }, two)
        verify(svc._isTile("a") && svc._isTile("c"))
        hover("a", "focus", 2600, 300)
        var slot = svc.ghost
        verify(slot)
        var f = fillOf("B")
        verify(slot.x >= f.x && slot.x + slot.w <= f.x + f.w && slot.w < f.w)   // beside c, on B
        Backend.dragIdle()
        compare(svc.ghost, null)
    }

    // Win+Shift+Arrow: Windows puts the window on the next monitor. Tuck
    // looks at it a beat later (`settle` false: not waited for).
    function shiftTo(a, x, monitor, settle) {
        var c = Backend.client(a), r = rectOf(a)
        c.at = [x, r.y]; c.normal = { x: x, y: r.y, w: r.w, h: r.h }; c.monitor = monitor
        Backend.monitorChanged(a)
        if (settle !== false) wait(250)
    }

    function test_win_shift_arrow_takes_the_main_window_to_the_other_stage() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        compare(mains(), { A: "a", B: "c" })
        shiftTo("a", 2220, "B")
        compare(mains(), { B: "a" })                     // A's stage is left empty
        compare(rectOf("a"), fillOf("B"))
        verify(stashed("c"))
        compare(svc.records["c"].monitor, "B")
        compare(unfill("a"), { x: 2220, y: 100, w: 800, h: 600 })
    }

    function test_win_shift_arrow_onto_an_empty_stage_fills_it() {
        start([win("a", 300, 100, 800, 600)], "a", {}, two)
        shiftTo("a", 2220, "B")
        compare(mains(), { B: "a" })
        compare(rectOf("a"), fillOf("B"))
        // And back again.
        shiftTo("a", 300, "A")
        compare(mains(), { A: "a" })
        compare(rectOf("a"), fillOf("A"))
    }

    function test_win_shift_arrow_on_a_window_that_owns_no_stage_only_moves_it() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        open(win("d", 600, 300, 400, 300, { dialog: true, resizable: false }))
        var n = Backend.ops.length
        shiftTo("d", 2500, "B")
        compare(mains(), { A: "a", B: "c" })
        compare(Backend.ops.length, n)
    }

    function test_win_shift_arrow_of_a_fill_fills_the_other_stage() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        svc.command("unstash", ["a"])                    // Win+Alt+Return: it fills A
        compare(rectOf("a"), fillOf("A"))
        shiftTo("a", fillOf("A").x + 1920, "B")          // Windows carries the fill over as it is
        compare(mains(), { B: "a" })
        compare(rectOf("a"), fillOf("B"))
        verify(stashed("c"))
        var back = unfill("a")
        compare([back.w, back.h], [800, 600])
    }

    // Windows is still at it when the hook says so: nothing is decided on
    // what the window is in that moment.
    function test_win_shift_arrow_waits_for_a_window_still_cloaked() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        var c = Backend.client("a")
        c.cloaked = true; c.eligible = false
        shiftTo("a", 2220, "B")
        verify(!stashed("c"))
        compare(svc.status().mains.A, "a")               // its own meanwhile
        c.cloaked = false; c.eligible = true
        wait(250)
        compare(mains(), { B: "a" })
        compare(rectOf("a"), fillOf("B"))
        verify(stashed("c"))
    }

    function test_win_shift_arrow_survives_a_look_at_the_desktop_in_between() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        shiftTo("a", 2220, "B", false)
        Backend.foreground("a")
        svc._query(function() {})                        // as any handler does: a snapshot, and the books kept
        compare(svc.status().mains, { A: "a", B: "c" })  // not handed over or dropped on the way
        wait(250)
        compare(mains(), { B: "a" })
        compare(rectOf("a"), fillOf("B"))
        verify(stashed("c"))
    }

    function test_win_shift_arrow_there_and_back_changes_nothing() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        var n = Backend.ops.length
        shiftTo("a", 2220, "B", false)
        shiftTo("a", 300, "A")
        compare(mains(), { A: "a", B: "c" })
        compare(rectOf("a"), { x: 300, y: 100, w: 800, h: 600 })
        compare(Backend.ops.length, n)
    }

    // Chromium sets its own bounds once more after it has changed monitor.
    function test_win_shift_arrow_fills_again_when_the_app_places_its_window_after() {
        start([win("a", 300, 100, 800, 600)], "a", {}, two)
        shiftTo("a", 2220, "B")
        compare(rectOf("a"), fillOf("B"))
        var c = Backend.client("a")
        c.at = [2220, 100]; c.size = [800, 600]
        wait(500)
        compare(rectOf("a"), fillOf("B"))
        compare(mains(), { B: "a" })
    }

    function test_win_shift_arrow_on_a_stash_puts_it_back_in_its_place() {
        start([win("a", 300, 100, 800, 600), win("s", 500, 200, 800, 600),
               win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        verify(stashed("s"))
        var home = rectOf("s"), rec = JSON.stringify(svc.records["s"])
        shiftTo("s", 2500, "B")
        compare(rectOf("s"), home)
        compare(JSON.stringify(svc.records["s"]), rec)
        compare(mains(), { A: "a", B: "c" })
    }

    function test_win_shift_arrow_to_a_monitor_tuck_is_off_on_leaves_the_stage_empty() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a",
              { disabledMonitors: ["kB"] }, two)
        compare(mains(), { A: "a" })
        var n = Backend.ops.length
        shiftTo("a", 2220, "B")
        compare(mains(), {})
        compare(rectOf("a"), { x: 2220, y: 100, w: 800, h: 600 })
        compare(Backend.ops.length, n)
    }

    // ── A monitor unplugged, and plugged in again ─────────────────
    // Windows puts the windows of a monitor that is gone on one that is left.
    function unplugB(moved) {
        Backend.monitors = [mon("A", 0, true)]
        for (var i = 0; i < moved.length; i++) {
            var c = Backend.client(moved[i])
            c.at = [200 + 60 * i, 120 + 40 * i]; c.monitor = "A"
            c.normal = { x: c.at[0], y: c.at[1], w: c.size[0], h: c.size[1] }
        }
        Backend.displaysChanged()
        wait(300)
    }
    function plugB() {
        Backend.monitors = two
        Backend.displaysChanged()
        wait(300)
    }

    function test_an_unplugged_monitors_windows_come_to_the_one_left_and_go_home_again() {
        start([win("a", 300, 100, 800, 600), win("s", 500, 200, 800, 600),
               win("c", 2300, 100, 800, 600, { monitor: "B" }), win("d", 2500, 200, 800, 600, { monitor: "B" })],
              "a", {}, two)
        compare(mains(), { A: "a", B: "c" })
        verify(stashed("s") && stashed("d"))
        compare(svc.records["d"].monitor, "B")
        var side = svc.records["d"].side
        svc.command("unstash", ["c"])                    // Win+Alt+Return: c fills B
        compare(rectOf("c"), fillOf("B"))

        unplugB(["c", "d"])
        compare(svc.records["d"].monitor, "A")           // a stash is a stash there
        verify(stashed("s"))
        verify(stashed("c"))                             // A's stage is taken: B's main window is stashed
        compare(svc.records["c"].monitor, "A")
        compare(mains(), { A: "a" })
        compare(rectOf("a"), { x: 300, y: 100, w: 800, h: 600 })

        plugB()
        compare(svc.records["d"].monitor, "B")           // home again, on its old side
        compare(svc.records["d"].side, side)
        compare(svc.records["s"].monitor, "A")
        verify(!stashed("c"))
        compare(mains(), { A: "a", B: "c" })             // and B's main window fills its stage as before
        compare(rectOf("c"), fillOf("B"))
        var back = unfill("c")
        compare([back.w, back.h], [800, 600])
    }

    function test_an_unplugged_monitors_main_window_takes_an_empty_stage() {
        start([win("c", 2300, 100, 800, 600, { monitor: "B" }), win("d", 2500, 200, 800, 600, { monitor: "B" })],
              "c", {}, two)
        compare(mains(), { B: "c" })
        svc.command("unstash", ["c"])
        compare(rectOf("c"), fillOf("B"))

        unplugB(["c", "d"])
        compare(mains(), { A: "c" })
        compare(rectOf("c"), fillOf("A"))                // it filled its stage: it fills this one
        compare(svc.records["d"].monitor, "A")

        plugB()
        compare(mains(), { B: "c" })
        compare(rectOf("c"), fillOf("B"))
        compare(svc.records["d"].monitor, "B")
        verify(!stashed("c"))
    }

    function test_a_main_window_that_did_not_fill_keeps_its_size_through_an_unplug() {
        start([win("c", 2300, 100, 800, 600, { monitor: "B" })], "c", {}, two)
        unplugB(["c"])
        compare(mains(), { A: "c" })
        compare(Backend.client("c").size, [800, 600])
    }

    // Plugged in, a monitor gets back the windows Windows remembers on it,
    // the main window of the one left among them: that one goes back to its
    // stage, and the takeover of the new monitor doesn't stash it.
    function test_a_main_window_windows_moves_to_a_monitor_plugged_in_goes_back() {
        start([win("a", 300, 100, 800, 600), win("s", 500, 200, 800, 600)], "a", {}, [mon("A", 0, true)])
        svc.command("unstash", ["a"])                    // Win+Alt+Return: a fills A
        compare(rectOf("a"), fillOf("A"))
        Backend.displaysChanging()
        Backend.monitors = two
        var a = Backend.client("a")
        a.at = [2220, 100]; a.monitor = "B"
        svc.pressed("")                                  // events meanwhile: tuck looks again
        compare(mains(), { A: "a" })                     // held while monitors change
        Backend.displaysChanged()
        wait(300)
        compare(mains(), { A: "a" })
        verify(!stashed("a"))
        compare(rectOf("a"), fillOf("A"))
    }

    // Windows minimizes windows by itself while a monitor goes.
    function test_a_stash_minimized_while_monitors_change_stays_a_stash() {
        start([win("a", 300, 100, 800, 600), win("s", 500, 200, 800, 600)], "a", {}, two)
        verify(stashed("s"))
        Backend.displaysChanging()
        Backend.client("s").minimized = true
        Backend.minimized("s")
        verify(stashed("s"))
        Backend.displaysChanged()
        wait(300)
        verify(stashed("s"))
        verify(!Backend.client("s").minimized)           // shown again in its place
    }

    // Each main window has one home: the laptop's goes to the stash on the
    // monitor left, then Windows swaps the monitors (the laptop back, the
    // other gone), and each main window ends on its own stage again.
    function test_main_windows_go_home_through_a_swap_of_monitors() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", {}, two)
        compare(mains(), { A: "a", B: "c" })

        Backend.displaysChanging()                       // A goes
        Backend.monitors = [mon("B", 1920, true)]
        var a = Backend.client("a")
        a.at = [2100, 120]; a.monitor = "B"; a.normal = { x: 2100, y: 120, w: 800, h: 600 }
        Backend.displaysChanged()
        wait(300)
        compare(mains(), { B: "c" })
        verify(stashed("a"))                             // B's stage is c's: a stands in in the stash

        Backend.displaysChanging()                       // A back, B gone
        Backend.monitors = [mon("A", 0, true)]
        var c = Backend.client("c")
        c.at = [200, 120]; c.monitor = "A"; c.normal = { x: 200, y: 120, w: 800, h: 600 }
        a = Backend.client("a")
        a.at = [100, 300]; a.monitor = "A"
        Backend.displaysChanged()
        wait(300)
        compare(mains(), { A: "a" })                     // home first
        verify(!stashed("a"))
        verify(stashed("c"))                             // and c stands in, in the stash

        Backend.displaysChanging()                       // B back
        Backend.monitors = two
        Backend.displaysChanged()
        wait(300)
        compare(mains(), { A: "a", B: "c" })
        verify(!stashed("c"))
    }

    function test_the_rail_puts_a_window_on_the_stage() {
        start([win("b", 500, 200, 800, 600), win("m", 400, 100, 700, 500, { minimized: true })], "b")
        svc.present("m", "A")
        compare(mains(), { A: "m" })
        compare(rectOf("m"), fill)
        verify(stashed("b"))
        compare(Backend.focuses, ["m"])
    }

    function test_the_rail_only_shows_a_dialog() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("d", 600, 300, 500, 400, { dialog: true }))          // resizable, no maximize button
        svc.present("d", "A")
        compare(mains(), { A: "b" })
        compare(rectOf("d"), { x: 600, y: 300, w: 500, h: 400 })
        verify(!stashed("b") && !stashed("d"))
    }

    function test_a_dialog_stashed_by_hand_comes_back_at_its_size() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("d", 600, 300, 500, 400, { dialog: true }))
        svc.command("left", ["d"])
        verify(stashed("d"))
        svc.command("unstash", ["d"])
        verify(!stashed("d") && !stashed("b"))
        compare(rectOf("d"), { x: 600, y: 300, w: 500, h: 400 })
        compare(mains(), { A: "b" })
    }

    function test_a_main_window_moved_to_a_free_stage_owns_it() {
        start([win("a", 300, 100, 800, 600)], "a", {}, [mon("A", 0, true), mon("B", 1920)])
        compare(mains(), { A: "a" })
        var a = Backend.client("a")                      // Win+Shift+Right
        a.at = [2220, 100]; a.normal = { x: 2220, y: 100, w: 800, h: 600 }; a.monitor = "B"
        svc.pressed("")                                  // any event: tuck looks again
        compare(mains(), { B: "a" })
    }

    function test_mode_off_puts_everything_back() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "b")
        svc.setEnabled(false)
        compare(mains(), {})
        compare(svc.count, 0)
        compare(rectOf("a"), { x: 300, y: 100, w: 800, h: 600 })
    }

    // ── Tiling ────────────────────────────────────────────────────
    function tiles(m) {
        var t = svc.status().tiles[m]
        return t ? t.list.map(function(e) { return e.addr }) : []
    }

    function test_with_tiling_the_start_keeps_one_tile() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600), win("c", 900, 300, 800, 600)], "b",
              { tiling: true })
        compare(tiles("A"), ["b"])
        compare(mains(), {})
        verify(stashed("a") && stashed("c"))
        compare(rectOf("b"), fill)
    }

    function test_with_tiling_a_restart_keeps_its_tiles() {
        Backend.reset()
        var saved = { A: { splits: [0.5], list: [{ addr: "a", exe: "a.exe", pre: null }, { addr: "c", exe: "c.exe", pre: null }] } }
        var cl = [win("a", 109, 9, 849, 1022), win("b", 500, 200, 800, 600), win("c", 962, 9, 849, 1022),
                  win("d", 700, 300, 800, 600)]
        Backend.files = { "settings.json": { enabled: true, motionMs: 0, rail: false, tiling: true }, "stage-tiles.json": saved }
        Backend.monitors = [mon("A", 0, true)]
        Backend.clients = cl
        Backend.active = "b"
        svc = createTemporaryObject(svcC, tc)
        compare(tiles("A"), ["a", "c", "b"])
        verify(stashed("d") && !stashed("a") && !stashed("b") && !stashed("c"))
    }

    function test_with_tiling_nothing_is_stashed_for_a_new_window() {
        start([win("b", 500, 200, 800, 600)], "b", { tiling: true })
        open(win("n", 600, 300, 600, 400))
        Backend.windowOpened("n", 960, 500)
        wait(250)
        compare(tiles("A"), ["b", "n"])
        compare(svc.count, 0)
        compare(mains(), {})
        // Win+Alt+Return leaves it alone on the stage, with the whole tiling.
        svc.command("unstash", ["n"])
        compare(tiles("A"), ["n"])
        verify(stashed("b"))
        compare(rectOf("n"), fill)
    }

    function test_with_tiling_a_window_that_cant_be_resized_stashes_nothing() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "b", { tiling: true })
        svc.command("unstash", ["a"])                    // two tiles
        compare(tiles("A").length, 2)
        compare(svc.count, 0)
        open(win("n", 600, 300, 400, 300, { resizable: false }))
        Backend.windowOpened("n", 960, 500)
        wait(250)
        compare(tiles("A").length, 2)
        compare(svc.count, 0)
        compare(mains(), {})
        compare(Backend.client("n").size, [400, 300])
    }

    function test_with_tiling_the_start_spares_a_focused_window_that_cant_be_resized() {
        start([win("f", 600, 300, 400, 300, { resizable: false }), win("a", 300, 100, 800, 600),
               win("b", 500, 200, 800, 600)], "f", { tiling: true })
        verify(!stashed("f"))
        compare(tiles("A"), ["a"])
        verify(stashed("b"))
        compare(rectOf("f"), { x: 600, y: 300, w: 400, h: 300 })
    }

    function test_with_tiling_win_shift_arrow_takes_a_tile_to_the_other_stage() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600),
               win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", { tiling: true }, two)
        svc.command("unstash", ["b"])
        Backend.active = "a"
        compare(tiles("A").length, 2)
        compare(tiles("B"), ["c"])
        var r = rectOf("a")
        shiftTo("a", r.x + 1920, "B")
        compare(tiles("A"), ["b"])
        compare(tiles("B"), ["c", "a"])
        compare(rectOf("b"), fillOf("A"))                // the one left has A's stage
        compare(Backend.client("a").monitor, "B")
        verify(rectOf("a").x >= fillOf("B").x)
    }

    function test_with_tiling_win_shift_arrow_waits_for_a_tile_still_cloaked() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600),
               win("c", 2300, 100, 800, 600, { monitor: "B" })], "a", { tiling: true }, two)
        svc.command("unstash", ["b"])
        Backend.active = "a"
        var c = Backend.client("a"), r = rectOf("a")
        c.cloaked = true; c.eligible = false
        shiftTo("a", r.x + 1920, "B")
        c.cloaked = false; c.eligible = true
        wait(400)
        compare(tiles("A"), ["b"])
        compare(tiles("B"), ["c", "a"])
    }

    function test_with_tiling_fillNewWindows_off_still_makes_a_tile() {
        start([win("b", 500, 200, 800, 600)], "b", { tiling: true, fillNewWindows: false })
        open(win("n", 600, 300, 600, 400))
        Backend.windowOpened("n", 960, 500)
        wait(250)
        compare(tiles("A"), ["b", "n"])
        compare(svc.count, 0)
    }

    function test_tiling_off_leaves_one_main_window() {
        start([win("b", 500, 200, 800, 600)], "b", { tiling: true })
        open(win("n", 600, 300, 600, 400))
        Backend.windowOpened("n", 960, 500)
        wait(250)
        Backend.active = "n"
        svc.setValue("tiling", false)
        compare(mains(), { A: "n" })
        compare(rectOf("n"), fill)
        compare(tiles("A"), [])
    }

    // ── Dialogs ───────────────────────────────────────────────────
    function dialog(exe, extra) {
        return Object.assign({ x: 20, y: 30, w: 400, h: 200, exe: exe, monitor: "A", movable: true }, extra || {})
    }

    function test_a_dialog_opens_centred_on_its_owners_stage() {
        start([win("b", 500, 200, 800, 600)], "b")
        Backend.dialogs = { dd: dialog("b.exe") }
        Backend.dialogOpened("dd", "b", 5, 5)
        compare(Backend.moves, [{ hwnd: "dd", x: 760, y: 420 }])
        compare(mains(), { A: "b" })
        verify(!stashed("b"))
    }

    function test_a_dialog_is_centred_on_its_own_monitor_or_its_owners() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })],
              "a", {}, [mon("A", 0, true), mon("B", 1920)])
        // It opened on A; the window that owns it is on B.
        Backend.dialogs = { dd: dialog("c.exe") }
        Backend.dialogOpened("dd", "c", 5, 5)
        compare(Backend.moves, [{ hwnd: "dd", x: 2680, y: 420 }])
        // No owner: the monitor it opened on, wherever the pointer is. A
        // beat later, as any unowned one.
        Backend.dialogs = { ee: dialog("setup.exe") }
        Backend.dialogOpened("ee", "", 2000, 500)
        compare(Backend.moves.length, 1)
        wait(250)
        compare(Backend.moves[1], { hwnd: "ee", x: 760, y: 420 })
    }

    function test_a_dialog_on_a_monitor_tuck_is_off_on_is_left_alone() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })],
              "a", { disabledMonitors: ["kB"] }, [mon("A", 0, true), mon("B", 1920)])
        compare(mains(), { A: "a" })
        // On B, of a window on B; on B, of a window on A; on B, with no owner.
        Backend.dialogs = { d1: dialog("c.exe", { monitor: "B", x: 2000 }), d2: dialog("a.exe", { monitor: "B", x: 2000 }),
                            d3: dialog("setup.exe", { monitor: "B", x: 2000 }) }
        Backend.dialogOpened("d1", "c", 2100, 100)
        Backend.dialogOpened("d2", "a", 2100, 100)
        Backend.dialogOpened("d3", "", 960, 500)
        wait(250)
        compare(Backend.moves, [])
        // On A, of a window on B, which has no stage: A's.
        Backend.dialogs = { d4: dialog("c.exe") }
        Backend.dialogOpened("d4", "c", 5, 5)
        compare(Backend.moves, [{ hwnd: "d4", x: 760, y: 420 }])
    }

    function test_an_unowned_settings_window_is_centred_and_owns_nothing() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("s", 20, 30, 400, 200, { dialog: true, resizable: false, exe: "b.exe" }))
        Backend.dialogs = { s: dialog("b.exe") }
        Backend.dialogOpened("s", "", 960, 500)
        wait(250)
        compare(Backend.moves, [{ hwnd: "s", x: 760, y: 420 }])
        compare(mains(), { A: "b" })
        verify(!stashed("b") && !stashed("s"))
    }

    function test_a_window_that_gets_its_maximize_button_late_opens_as_a_window() {
        start([win("b", 500, 200, 800, 600)], "b")
        open(win("n", 600, 300, 600, 400))               // a window like any other by the time tuck looks
        Backend.dialogs = { n: dialog("n.exe") }
        Backend.dialogOpened("n", "", 960, 500)
        wait(250)
        compare(Backend.moves, [])
        compare(mains(), { A: "n" })
        compare(rectOf("n"), fill)
        verify(stashed("b"))
    }

    function test_a_stashed_owners_dialog_opens_on_its_stage() {
        start([win("a", 300, 100, 800, 600), win("b", 500, 200, 800, 600)], "b")
        verify(stashed("a"))
        Backend.dialogs = { dd: dialog("a.exe") }
        Backend.dialogOpened("dd", "a", 5, 5)
        compare(Backend.moves, [{ hwnd: "dd", x: 760, y: 420 }])
    }

    function test_some_dialogs_are_left_alone() {
        start([win("b", 500, 200, 800, 600), win("x", 200, 100, 800, 600)], "b", { exclude: ["x\\.exe"] })
        Backend.dialogs = { adm: dialog("b.exe", { movable: false }), ex: dialog("x.exe"),
                            there: dialog("b.exe", { x: 760, y: 420 }) }
        Backend.dialogOpened("adm", "b", 5, 5)           // its app runs as administrator
        Backend.dialogOpened("ex", "x", 5, 5)            // of an app that is never stashed
        Backend.dialogOpened("there", "b", 5, 5)         // centred already
        Backend.dialogOpened("gone", "b", 5, 5)          // closed again by now
        compare(Backend.moves, [])
    }

    function test_a_big_dialog_stays_on_the_screen() {
        start([win("b", 500, 200, 800, 600)], "b")
        Backend.dialogs = { dd: dialog("b.exe", { w: 1800, h: 1070 }) }
        Backend.dialogOpened("dd", "b", 5, 5)
        compare(Backend.moves, [{ hwnd: "dd", x: 60, y: 0 }])
    }

    // ── Window titles on spines ───────────────────────────────────
    function spineOf(a) {
        var l = svc.spines.filter(function(sp) { return sp.addr === a })
        return l.length ? l[0] : null
    }
    function test_spines_show_only_the_app_name_by_default() {
        start([win("b", 500, 200, 800, 600, { app: "Notepad", title: "notes.txt - Notepad" })], "b")
        svc.command("left", ["b"])
        tryVerify(function() { return spineOf("b") !== null })
        compare(spineOf("b").name, "Notepad")
        compare(spineOf("b").title, "")
    }
    function test_spine_titles_leave_out_a_repeat_of_the_app_name() {
        start([win("b", 500, 200, 800, 600, { app: "Notepad", title: "notes.txt - Notepad" })], "b", { spineTitles: true })
        svc.command("left", ["b"])
        tryVerify(function() { return spineOf("b") !== null })
        compare(spineOf("b").title, "notes.txt")
    }
    function test_a_spine_title_that_is_only_the_app_name_is_left_out() {
        start([win("b", 500, 200, 800, 600, { app: "Notepad", title: "Notepad" })], "b", { spineTitles: true })
        svc.command("left", ["b"])
        tryVerify(function() { return spineOf("b") !== null })
        compare(spineOf("b").title, "")
    }
    function test_a_spine_follows_its_windows_title_and_the_setting() {
        start([win("b", 500, 200, 800, 600, { app: "Mail", title: "Inbox" })], "b", { spineTitles: true })
        svc.command("left", ["b"])
        tryVerify(function() { return spineOf("b") !== null && spineOf("b").title === "Inbox" })
        Backend.client("b").title = "Drafts (2)"
        Backend.titleChanged("b", "Drafts (2)")
        tryVerify(function() { return spineOf("b").title === "Drafts (2)" })
        svc.setValue("spineTitles", false)
        tryVerify(function() { return spineOf("b").title === "" })
    }

    // ── Unread badges on spines ───────────────────────────────────
    readonly property var teams: ({ appId: "MSTeams_8wekyb3d8bbwe!MSTeams", name: "Microsoft Teams", badge: "1" })
    readonly property var outlook: ({ appId: "Microsoft.Office.OUTLOOK.EXE.15", name: "Outlook (classic)", badge: "5" })
    function badgeOf(a) { var sp = spineOf(a); return sp ? sp.badge : null }
    // A Teams window pair (packaged: its process names the id), Outlook
    // classic (named by nothing but its program) and Notepad, all stashed.
    function startBadged(settings) {
        start([win("m", 400, 100, 800, 600),
               win("t1", 500, 200, 800, 600, { exe: "ms-teams.exe", app: "Microsoft Teams", procAppId: teams.appId }),
               win("t2", 520, 220, 800, 600, { exe: "ms-teams.exe", app: "Microsoft Teams", procAppId: teams.appId }),
               win("o", 540, 240, 800, 600, { exe: "outlook.exe", app: "Microsoft Outlook" }),
               win("n", 560, 260, 800, 600, { exe: "notepad.exe", app: "Notepad", title: "notes.txt - Notepad" })],
              "m", settings)
        svc.command("left", ["t1"])
        svc.command("left", ["t2"])
        svc.command("right", ["o"])
        svc.command("right", ["n"])
        tryVerify(function() { return spineOf("t1") && spineOf("t2") && spineOf("o") && spineOf("n") })
    }
    function test_no_badges_with_the_setting_off() {
        startBadged({ badges: false })
        verify(!Backend.badgeWatch)
        Backend.taskbarBadges([teams, outlook])
        wait(250)
        compare(badgeOf("t1"), "")
        compare(badgeOf("o"), "")
    }
    function test_the_taskbar_is_read_only_while_something_is_stashed() {
        start([win("m", 400, 100, 800, 600)], "m", { badges: true })
        verify(!Backend.badgeWatch)
        open(win("b", 500, 200, 800, 600))
        svc.command("left", ["b"])
        tryVerify(function() { return Backend.badgeWatch })
        svc.setValue("badges", false)
        verify(!Backend.badgeWatch)
    }
    function test_a_taskbar_badge_shows_on_every_stash_of_its_app() {
        startBadged({ badges: true })
        verify(Backend.badgeWatch)
        Backend.taskbarBadges([teams, outlook, { appId: "Microsoft.WindowsTerminal_8wekyb3d8bbwe!App", name: "Terminal", badge: "" }])
        tryVerify(function() { return badgeOf("t1") === "1" })
        compare(badgeOf("t2"), "1")
        compare(badgeOf("o"), "5")         // by its program: OUTLOOK.EXE in the id
        compare(badgeOf("n"), "")
    }
    function test_a_badge_goes_when_its_count_does_and_when_the_setting_is_off() {
        startBadged({ badges: true })
        Backend.taskbarBadges([teams, outlook])
        tryVerify(function() { return badgeOf("t1") === "1" && badgeOf("o") === "5" })
        Backend.taskbarBadges([Object.assign({}, teams, { badge: "" }), outlook])
        tryVerify(function() { return badgeOf("t1") === "" })
        compare(badgeOf("t2"), "")
        compare(badgeOf("o"), "5")
        svc.setValue("badges", false)
        tryVerify(function() { return badgeOf("o") === "" })
        verify(!Backend.badgeWatch)
    }
    function test_buttons_are_matched_by_window_id_exe_path_and_name() {
        start([win("m", 400, 100, 800, 600),
               win("w", 500, 200, 800, 600, { exe: "helium.exe", app: "Helium", appId: "Helium._crx_abc" }),
               win("p", 520, 220, 800, 600, { exe: "app.exe", app: "Some App" }),
               win("e", 540, 240, 800, 600, { exe: "notes.exe", app: "notes" })],
              "m", { badges: true })
        svc.command("left", ["w"])
        svc.command("left", ["p"])
        svc.command("right", ["e"])
        tryVerify(function() { return spineOf("w") && spineOf("p") && spineOf("e") })
        Backend.taskbarBadges([
            { appId: "Helium.KA4NRU5X3QSIWLIKB7526FDRQI", name: "Helium", badge: "9" },
            { appId: "helium._crx_ABC", name: "Gmail", badge: "2" },
            { appId: "{6D809377-6AF0-444B-8957-A3773F02200E}\\Some\\App.exe", name: "Something", badge: "3" },
            { appId: "com.squirrel.notes.notes", name: "Notes", badge: "99+" }])
        tryVerify(function() { return badgeOf("w") === "2" })   // its own id, before the browser's name
        compare(badgeOf("p"), "3")                               // the exe path's tail
        compare(badgeOf("e"), "99+")                             // the button's name
    }
    function test_a_count_in_the_title_stands_in_for_a_silent_button() {
        startBadged({ badges: true })
        Backend.client("n").title = "Inbox (3) - Notepad"
        Backend.titleChanged("n", "Inbox (3) - Notepad")
        tryVerify(function() { return badgeOf("n") === "3" })
        // Per app: the other Teams window shows its sibling's title count,
        // and a badge from the button wins over a title.
        Backend.client("t1").title = "Chat (4)"
        Backend.titleChanged("t1", "Chat (4)")
        tryVerify(function() { return badgeOf("t2") === "4" })
        Backend.taskbarBadges([teams])
        tryVerify(function() { return badgeOf("t1") === "1" && badgeOf("t2") === "1" })
        Backend.client("n").title = "Inbox (0) - Notepad"
        Backend.titleChanged("n", "Inbox (0) - Notepad")
        tryVerify(function() { return badgeOf("n") === "" })
        Backend.client("n").title = "Inbox (1234) - Notepad"
        Backend.titleChanged("n", "Inbox (1234) - Notepad")
        tryVerify(function() { return badgeOf("n") === "99+" })
    }
}
