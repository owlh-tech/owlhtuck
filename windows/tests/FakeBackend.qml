pragma Singleton
import QtQml

// A stand-in for Backend (the C++ side) for the tests that run the real
// StashService (tst_service.qml): a made-up desktop of windows and monitors
// that it reads through snapshot() and changes through apply(), state files
// kept in memory, and Backend's signals to send by hand. `build.cmd test`
// lists it in the test copy of the TuckWin module as the singleton
// `Backend`, the name StashService knows the real one by.
QtObject {
    id: fake

    property bool debug: false
    // The desktop: clients as Windows::snapshot lists them (without
    // `order`: the list is front first), and the monitors.
    property var clients: []
    property var monitors: []
    property string active: ""
    // name -> what the state file holds.
    property var files: ({})
    // What was asked: every op of apply and animate, every moveWindow
    // ({ hwnd, x, y }) and every focus.
    property var ops: []
    property var moves: []
    property var focuses: []
    // hwnd -> what dialogInfo answers.
    property var dialogs: ({})
    property var tracking: ({})
    // As Motion moves a window: with `lag` an animated op gives it its new
    // size at once, around its centre, and only land() takes it to its
    // place. Without, animate lands at once.
    property bool lag: false
    property var flying: []
    // Whether the taskbar's buttons are being read (watchBadges).
    property bool badgeWatch: false
    // The language asked for (setLanguage), and what Backend.i18n says.
    property string languageSetting: "system"
    property var i18n: ({ language: "en", systemLanguage: function() { return "en" },
                          languages: [{ code: "en", name: "English", verified: true },
                                      { code: "sv", name: "Svenska", verified: true },
                                      { code: "pt-BR", name: "Português (Brasil)", verified: false }] })
    function setLanguage(l) { languageSetting = l }

    signal pointer(var h, var where)
    signal pressed(var h)
    signal released()
    signal dragHover(var zone, var x, var y, var h, var cx, var cy, var armed)
    signal dragIdle()
    signal dropped(var d)
    signal shaken(var h)
    signal hotkey(var n)
    signal command(var n, var args)
    signal stageWindow(var h)
    signal touchSwipe(var dir, var dx, var dy)
    signal swap(var h)
    signal titleChanged(var h, var title)
    // What the taskbar's buttons say: [{ appId, name, badge }].
    signal taskbarBadges(var buttons)
    signal foreground(var h)
    signal minimized(var h)
    signal tileResizing(var h, var x, var y, var w, var ht)
    signal maximized(var h)
    signal picked(var h, var restored)
    signal windowOpened(var h, var x, var y)
    signal monitorChanged(var h)
    signal dialogOpened(var h, var owner, var x, var y)
    signal windowGone(var h, var destroyed)
    signal fullscreen(var m)
    signal displaysChanging()
    signal displaysChanged()
    signal fileChanged(var n)
    signal appsResolved()

    function reset() {
        clients = []; monitors = []; active = ""; files = ({})
        ops = []; moves = []; focuses = []; dialogs = ({}); tracking = ({})
        lag = false; flying = []; badgeWatch = false; clips = ({}); hotkeyList = []; hotkeysTaken = []
    }
    function client(h) {
        for (var i = 0; i < clients.length; i++) if (clients[i].addr === h) return clients[i]
        return null
    }
    // A window comes to the front (and, with `key`, gets the keyboard).
    function raise(h, key) {
        var c = client(h)
        if (!c) return
        clients = [c].concat(clients.filter(function(o) { return o !== c }))
        if (key) active = h
    }

    // The monitor a window moved by tuck is on now: the one its middle is on.
    function settle(c) {
        var x = c.at[0] + c.size[0] / 2, y = c.at[1] + c.size[1] / 2
        for (var i = 0; i < monitors.length; i++) {
            var m = monitors[i]
            if (x >= m.x && x < m.x + m.w && y >= m.y && y < m.y + m.h) { c.monitor = m.id; return }
        }
    }

    // ── What StashService calls ───────────────────────────────────
    function snapshot() {
        var out = JSON.parse(JSON.stringify({ clients: clients, monitors: monitors, active: active }))
        for (var i = 0; i < out.clients.length; i++) out.clients[i].order = i
        return out
    }
    // As Windows::apply: a move of a minimized or maximized window is its
    // restored rect; `show` brings it back to normal first.
    function apply(list) {
        for (var i = 0; i < list.length; i++) {
            var op = list[i], c = client(op.hwnd)
            ops.push(op)
            if (!c) continue
            if (op.show && !op.keep) { c.minimized = false; c.maximized = false }
            if (op.x !== undefined) {
                c.normal = { x: op.x, y: op.y, w: op.w, h: op.h }
                if (!c.minimized && !c.maximized) { c.at = [op.x, op.y]; c.size = [op.w, op.h]; settle(c) }
            }
            if (op.maximize) c.maximized = true
        }
    }
    function animate(list, ms) {
        if (!lag) { apply(list); return }
        for (var i = 0; i < list.length; i++) {
            var op = list[i], c = client(op.hwnd)
            ops.push(op)
            if (!c) continue
            if (op.show && !op.keep) { c.minimized = false; c.maximized = false }
            if (op.x === undefined) continue
            if (c.minimized || c.maximized) { c.normal = { x: op.x, y: op.y, w: op.w, h: op.h }; continue }
            c.at = [Math.round(c.at[0] + (c.size[0] - op.w) / 2), Math.round(c.at[1] + (c.size[1] - op.h) / 2)]
            c.size = [op.w, op.h]
            c.normal = { x: c.at[0], y: c.at[1], w: op.w, h: op.h }
            flying.push(op)
        }
    }
    // Every window in flight arrives.
    function land() {
        var list = flying
        flying = []
        for (var i = 0; i < list.length; i++) {
            var op = list[i], c = client(op.hwnd)
            if (!c) continue
            c.normal = { x: op.x, y: op.y, w: op.w, h: op.h }
            if (!c.minimized && !c.maximized) { c.at = [op.x, op.y]; c.size = [op.w, op.h]; settle(c) }
        }
    }
    function moveWindow(h, x, y) {
        moves.push({ hwnd: h, x: x, y: y })
        if (dialogs[h]) { dialogs[h].x = x; dialogs[h].y = y }
    }
    function dialogInfo(h) { return dialogs[h] || ({}) }
    function focus(h) { focuses.push(h); raise(h, true); return true }
    function setTracking(t) { tracking = t }
    // The shortcuts as last handed over (Settings.hotkeyList), and the ones
    // a test says Windows refused.
    property var hotkeyList: []
    property var hotkeysTaken: []
    function setHotkeys(list) { hotkeyList = JSON.parse(JSON.stringify(list)) }
    // The stashes shown as a strip at a shared edge, as last asked: hwnd -> [l, r, x, right].
    property var clips: ({})
    function setClips(c, ms) { clips = JSON.parse(JSON.stringify(c)) }
    function setGutters(list) {}
    function setTopBars(list, bottom) {}
    function topBar(id) { return { x: 0, y: 0, w: 0, h: 0 } }
    function resetPointer() {}
    function carryPointer(h, x, y) {}
    function stashColor(h) { return "#808080" }
    function setTrayState(enabled, count) {}
    function suppressSnap(on) {}
    function suppressTaskbar(on) {}
    function watchBadges(on) { badgeWatch = on }
    function setPocketScreen(s) {}
    function hostPocket(on, motion, enabled) {}
    function showSettings() {}
    function quit() {}
    function readJson(name) { return files[name] === undefined ? null : JSON.parse(JSON.stringify(files[name])) }
    function hasJson(name) { return files[name] !== undefined }
    function writeJson(name, v) { files[name] = JSON.parse(JSON.stringify(v)); return true }
    function watchJson(name) {}
}
