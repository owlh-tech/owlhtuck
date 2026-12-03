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
        compare(svc.records["a"].side, "left")           // the only side that stashes there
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
        Backend.picked("b", false)
        compare(Backend.ops.filter(function(o) { return o.hwnd === "b" }).length, 0)
        verify(Backend.ops.length > before)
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

    function test_with_openOnStage_off_a_new_window_is_left_alone() {
        start([win("b", 500, 200, 800, 600)], "b", { openOnStage: false })
        open(win("n", 600, 300, 600, 400))
        Backend.windowOpened("n", 960, 500)
        wait(250)
        compare(mains(), { A: "b" })
        compare(rectOf("n"), { x: 600, y: 300, w: 600, h: 400 })
        verify(!stashed("b"))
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
        compare(mains(), { B: "a" })
        compare(rectOf("a"), { x: 2400, y: 150, w: 800, h: 600 })     // where it was dropped
        verify(stashed("c"))
        compare(svc.records["c"].monitor, "B")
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

    function test_a_dialog_follows_its_app_to_another_monitor() {
        start([win("a", 300, 100, 800, 600), win("c", 2300, 100, 800, 600, { monitor: "B" })],
              "a", {}, [mon("A", 0, true), mon("B", 1920)])
        // Owned by a hidden window tuck doesn't know: its app's window says where.
        Backend.dialogs = { dd: dialog("c.exe") }
        Backend.dialogOpened("dd", "hidden", 5, 5)
        compare(Backend.moves, [{ hwnd: "dd", x: 2680, y: 420 }])
        // An app with no other window: the stage under the pointer. Unowned,
        // so a beat later.
        Backend.dialogs = { ee: dialog("setup.exe") }
        Backend.dialogOpened("ee", "", 2000, 500)
        compare(Backend.moves.length, 1)
        wait(250)
        compare(Backend.moves[1], { hwnd: "ee", x: 2680, y: 420 })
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
}
