pragma ComponentBehavior: Bound
import QtQuick
import "Settings.js" as Settings
import "StashGeometry.js" as Geo

// The settings window's content, drawn as Windows 11 Settings: a
// navigation pane on the left (SettingsNav) and the chosen page on the
// right, with its name as the title. The pages are the Mac settings
// window's tabs, in its order and with its contents, plus Rail, which only
// Windows has: General, Gutters, Stashes, Monitors, Apps, Rail, Keyboard
// (SettingsGeneral.qml and so on). Each page reads and writes through this
// one (`page`).
//
// The settings (Settings.SPEC) are edited in one draft for every page: a
// control shows the draft's value if it has one, else the service's, and
// the previews follow the draft as it changes. Nothing reaches the shell
// until Apply, which hands the whole draft over in one go
// (StashService.setValues: one save, one relayout); Discard drops it. So a
// slider dragged across its range moves the preview, not every window on
// the screen. The Apply bar spans the window, and a page holding changes
// has a dot in the navigation pane. An edit to settings.json or
// `tuck-win.exe set` still shows at once for a setting the draft doesn't
// hold. The monitors without tuck (`disabledMonitors`) and the gutters of
// single monitors (`monitorSides`), kept apart from Settings.SPEC like the
// app list, are drafted and applied the same way, in the same setValues. The mode, Restore all, Forget, Start at sign-in and
// the app lists are actions, not settings, and still happen at once.
//
// Kept apart from SettingsWindow so a test can load it with a stand-in
// service (tests/tst_settingswindow.qml).
Item {
    id: shell
    required property var service
    // Start at sign-in (Backend.autostart); null leaves the toggle off.
    property var backend: null

    // key -> value: what the window holds that the service doesn't yet.
    property var draft: ({})
    readonly property int pending: Object.keys(draft).length
    function val(key) { return draft.hasOwnProperty(key) ? draft[key] : service[key] }
    // Every setting as the page shows it, for the preview.
    readonly property var values: {
        var o = {}
        for (var k in Settings.SPEC) o[k] = val(k)
        return o
    }
    function put(key, v) {
        v = Settings.valid(key, v)
        if (v === undefined) return false
        var d = Object.assign({}, draft)
        if (v === service[key]) delete d[key]
        else d[key] = v
        draft = d
        return true
    }
    // The two gutter toggles. Both off is refused (false), as on the Mac.
    function putSide(side, on) {
        var l = val("sides") !== "right", r = val("sides") !== "left"
        if (side === "left") l = !!on
        else r = !!on
        var v = Settings.sidesFor(l, r)
        return v !== null && put("sides", v)
    }
    // The monitors (Backend.monitors: id, key, label, x, y, w, h, primary),
    // for the per-monitor switch. A test sets them.
    property var monitors: backend ? backend.monitors : []
    readonly property bool multiMonitor: monitors.length > 1
    // Where Pocket opens: the pointer's monitor, the primary, or each
    // connected one by name (its stable key). A chosen monitor that isn't
    // connected stays listed, so the choice still shows.
    readonly property var pocketScreens: {
        var out = [{ text: qsTr("Follow the pointer"), value: "cursor" },
                   { text: qsTr("Primary monitor"), value: "primary" }]
        var cur = val("pocketScreen"), seen = cur === "cursor" || cur === "primary"
        for (var i = 0; i < monitors.length; i++) {
            var m = monitors[i], key = m.key || m.id
            if (key === cur) seen = true
            out.push({ text: m.label || m.id, value: key })
        }
        if (!seen) out.push({ text: qsTr("A monitor not connected now"), value: cur })
        return out
    }
    function _key(m) { return m.key || m.id }
    // Where tuck is on: every connected monitor not in disabledMonitors, or
    // the primary if that leaves none (the enabled ones were unplugged), as
    // the service counts them.
    readonly property var monitorsOn: {
        var off = val("disabledMonitors") || [], on = [], primary = null
        for (var i = 0; i < monitors.length; i++) {
            var k = _key(monitors[i])
            if (off.indexOf(k) < 0) on.push(k)
            if (monitors[i].primary) primary = k
        }
        if (!on.length && primary !== null) on.push(primary)
        return on
    }
    // Tuck on or off on one monitor, into the draft as `disabledMonitors`
    // (the keys of the monitors without tuck, those unplugged now kept as
    // they were). The last one on can't be turned off (false).
    function putMonitor(key, on) {
        var keys = monitors.map(_key)
        if (keys.indexOf(key) < 0) return false
        var now = monitorsOn.slice(), at = now.indexOf(key)
        if (!!on === (at >= 0)) return true
        if (on) now.push(key)
        else if (now.length <= 1) return false
        else now.splice(at, 1)
        var off = (val("disabledMonitors") || []).filter(function(k) { return keys.indexOf(k) < 0 })
        for (var i = 0; i < keys.length; i++) if (now.indexOf(keys[i]) < 0) off.push(keys[i])
        var d = Object.assign({}, draft), was = service.disabledMonitors || []
        var same = off.length === was.length && off.every(function(k) { return was.indexOf(k) >= 0 })
        if (same) delete d.disabledMonitors
        else d.disabledMonitors = off
        draft = d
        return true
    }

    // The gutters of the monitors tuck is on, as the settings in the window
    // give them, for the Monitors page's drawing: key -> { left, right (the
    // gutter is there, as the shell would lay it out: one too narrow for
    // two has one), leftFree, rightFree (it may be switched: off, or not
    // the monitor's last), share (a gutter's width, of the monitor's) }.
    // The shell's own numbers (StashService's constants, at the primary's
    // scale), so the drawing says what Apply gives.
    readonly property var gutters: {
        var ms = [], primary = null, out = {}
        for (var i = 0; i < monitors.length; i++) {
            var m = monitors[i]
            ms.push(m.work || m.base ? m : Object.assign({}, m, { work: { x: m.x, y: m.y, w: m.w, h: m.h } }))
            if (m.primary && !primary) primary = m
        }
        if (!ms.length) return out
        primary = primary || ms[0]
        var dpi = primary.dpi || 96, s = dpi / 96
        function q(v) { return Math.round(v * s) }
        var r = Geo.zonesFor(ms, {
            compactMaxWidth: q(2560), stageMargin: q(val("stageMargin")), ratio: val("ratio"), gutterMin: q(160),
            gutterMax: q(val("gutterMax")), sides: val("sides"), monitorSides: val("monitorSides") || {},
            minFocusWidth: q(900), inset: q(6), spinePad: q(8), spineW: q(16), castGap: q(3),
            gaps: { t: q(8), r: q(8), b: q(8), l: q(8) }, disabled: val("disabledMonitors") || [], dpi: dpi
        })
        if (!r) return out
        for (var k in r.zones) {
            var z = r.zones[k], set = Settings.sidesOfMonitor(val("monitorSides"), val("sides"), z.key)
            out[z.key] = { left: z.leftOn, right: z.rightOn, leftFree: !z.leftOn || set === "both",
                           rightFree: !z.rightOn || set === "both", share: z.G / Math.max(1, z.mw) }
        }
        return out
    }
    // ── The preview (Gutters, Stashes) ────────────────────────────
    // What it draws that isn't a setting: the windows stashed now
    // (StashService.previewStashes), Explorer's taskbars (Backend.taskbars)
    // and what the shell runs with (to tell the rail's and the taskbar's
    // part of a work area). Read when a page with a preview comes up, and
    // again a moment after the stashes change while one shows.
    property var stashes: []
    property var taskbars: []
    readonly property var applied: ({
        enabled: !!service.enabled, rail: !!service.rail, railPosition: service.railPosition || "top",
        hideTaskbar: !!service.hideTaskbar, zones: Object.keys(service.zones || {})
    })
    readonly property bool previewShown: (currentPane === guttersPane || currentPane === stashesPane)
                                         && !!Window.window && Window.window.visible
    function refreshPreview() {
        var st = service.previewStashes ? service.previewStashes() : []
        if (JSON.stringify(st) !== JSON.stringify(stashes)) stashes = st
        var tb = backend && backend.taskbars ? backend.taskbars() : []
        if (JSON.stringify(tb) !== JSON.stringify(taskbars)) taskbars = tb
    }
    onPreviewShownChanged: if (previewShown) refreshPreview()
    onMonitorsChanged: if (previewShown) previewT.restart()
    onAppliedChanged: if (previewShown) previewT.restart()
    Timer { id: previewT; interval: 250; onTriggered: if (shell.previewShown) shell.refreshPreview() }
    Connections {
        target: shell.service
        ignoreUnknownSignals: true
        function onRevisionChanged() { if (shell.previewShown) previewT.restart() }
    }

    // How many connected monitors have gutters of their own.
    readonly property int ownSides: {
        var own = val("monitorSides") || {}, n = 0
        for (var i = 0; i < monitors.length; i++) if (own[_key(monitors[i])] !== undefined) n++
        return n
    }
    // One gutter of one monitor on or off, into the draft as `monitorSides`
    // (Settings.withMonitorSide). The monitor's last gutter stays (false).
    function putMonitorSide(key, side, on) {
        if (monitors.map(_key).indexOf(key) < 0) return false
        var next = Settings.withMonitorSide(val("monitorSides") || {}, val("sides"), key, side, !!on)
        if (next === null) return false
        var d = Object.assign({}, draft)
        if (Settings.sameSides(next, service.monitorSides || {})) delete d.monitorSides
        else d.monitorSides = next
        draft = d
        return true
    }

    // ── Shortcuts (Keyboard) ──────────────────────────────────────
    // The draft's `hotkeys` is the whole map, as the service keeps it
    // (Settings.hotkeys): only the bindings that differ from their default.
    // How a refusal names the binding that has a key already. A binding, so
    // it follows the language.
    readonly property var hotkeyUses: ({
        left: qsTr("stashing to the left"), leftArrow: qsTr("stashing to the left"),
        right: qsTr("stashing to the right"), rightArrow: qsTr("stashing to the right"),
        unstash: qsTr("bringing the stash out"), others: qsTr("stashing the others"), swap: qsTr("swapping"),
        restoreAll: qsTr("putting all stashes back"), tileLeft: qsTr("moving a tile left"), tileDown: qsTr("moving a tile down"),
        tileUp: qsTr("moving a tile up"), tileRight: qsTr("moving a tile right")
    })
    function hotkey(id) { return Settings.hotkeyOf(val("hotkeys"), id) }
    function hotkeyChanged(id) { return hotkey(id) !== Settings.hotkeyOf({}, id) }
    readonly property bool hotkeysChanged: Object.keys(val("hotkeys") || {}).length > 0
    function putHotkey(id, c) {
        var next = Settings.withHotkey(val("hotkeys") || {}, id, c)
        var d = Object.assign({}, draft)
        if (Settings.sameHotkeys(next, service.hotkeys || {})) delete d.hotkeys
        else d.hotkeys = next
        draft = d
        _refuse(id, "")
    }
    function resetHotkeys() {
        var d = Object.assign({}, draft)
        if (Settings.sameHotkeys({}, service.hotkeys || {})) delete d.hotkeys
        else d.hotkeys = {}
        draft = d
        refused = ({})
    }
    // A binding's warning: why the last key pressed for it was refused,
    // else that Windows wouldn't register the key it has (another program
    // has it). The second only for the key the hooks were given.
    function hotkeyWarning(id) {
        if (refused[id]) return refused[id]
        var taken = backend && backend.hotkeysTaken ? backend.hotkeysTaken : []
        if (taken.indexOf(id) >= 0 && hotkey(id) === Settings.hotkeyOf(service.hotkeys, id))
            return qsTr("Another program has %1, so it does nothing. Record another key").arg(hotkey(id))
        return ""
    }

    // Recording: the binding whose new key is being waited for ("" for
    // none). The keys come from tuck's keyboard hook (Backend.recordKeys),
    // which keeps them from everything else, Windows' own shortcuts and
    // tuck's included; Qt would never see most of them.
    property string recording: ""
    property var refused: ({})
    function _refuse(id, why) {
        var r = Object.assign({}, refused)
        if (why) r[id] = why
        else delete r[id]
        refused = r
    }
    function startRecording(id) {
        if (recording === id) { stopRecording(); return }
        recording = id
        _refuse(id, "")
        if (backend) backend.recordKeys(true)
    }
    function stopRecording() {
        if (recording === "") return
        recording = ""
        if (backend) backend.recordKeys(false)
    }
    // A key pressed while recording, with the modifiers held (RegisterHotKey's
    // flags). Esc alone cancels, Backspace alone takes the key away. A key
    // that can't be a shortcut keeps the recording going; one refused ends
    // it, and the row says why and keeps its key.
    function takeKey(mods, vk) {
        var id = recording
        if (id === "") return
        if (mods === 0 && vk === 0x1B) { stopRecording(); return }
        if (mods === 0 && vk === 0x08) { putHotkey(id, ""); stopRecording(); return }
        var c = Settings.comboOf(mods, vk)
        if (c === "") {
            _refuse(id, qsTr("Hold Win, Ctrl or Alt with a letter, a digit, an F key, an arrow, Enter or Space"))
            return
        }
        var why = Settings.hotkeyRefusal(val("hotkeys"), id, c, hotkeyUses)
        // tuck's own keys are let go while recording, so a key Windows won't
        // give now is another program's.
        if (!why && backend && !backend.hotkeyFree(mods, vk)) why = qsTr("%1 is taken by another program").arg(c)
        stopRecording()
        if (why) {
            var now = hotkey(id)
            _refuse(id, now ? qsTr("%1. It stays %2").arg(why).arg(now) : qsTr("%1. It stays without a key").arg(why))
            return
        }
        putHotkey(id, c)
    }
    Connections {
        target: shell.backend
        ignoreUnknownSignals: true
        function onKeyRecorded(mods, vk) { shell.takeKey(mods, vk) }
        function onRecordingEnded() { shell.recording = "" }
    }
    // Recording swallows every key, so it never outlasts the window's
    // focus (onActiveChanged, below), the page (onCurrentChanged) or the
    // window itself.
    Component.onDestruction: stopRecording()

    // Reset to defaults: into the draft too, so it can be looked at first.
    function putDefaults() {
        for (var i = 0; i < Settings.RESET.length; i++) put(Settings.RESET[i], Settings.DEFAULTS[Settings.RESET[i]])
    }
    function apply() {
        if (!pending) return
        var d = draft
        draft = ({})
        service.setValues(d)
    }
    function discard() { draft = ({}) }

    function px(v) { return Math.round(v * Theme.appScale) }
    function percent(v) { return Math.round(v * 100) + " %" }
    function pxText(v) { return Math.round(v) + " px" }
    function msText(v) { return Math.round(v) + " ms" }

    // The programs open now, for the names and icons in "Never stashed".
    property var _apps: ({})
    function refreshApps() { if (service.runningApps) _apps = service.runningApps() }
    readonly property var excludeRows: Settings.excludeRows(service.exclude, _apps)
    readonly property var borderRows: Settings.borderRows(service.borderColors, _apps)
    function iconFor(addr, exe) { return addr ? "image://appicon/" + addr + "/" + exe + "/0" : "" }

    Component.onCompleted: refreshApps()
    Connections {
        target: shell.service
        function onExcludeChanged() { shell.refreshApps() }
        function onBorderColorsChanged() { shell.refreshApps() }
    }

    // Keyboard focus brings its control into view.
    Connections {
        target: shell.Window.window
        // Back from Windows' touchpad settings: the hint follows.
        function onActiveChanged() {
            if (!shell.Window.window.active) shell.stopRecording()
            else if (shell.backend) shell.backend.refreshTouchpad()
        }
        function onActiveFocusItemChanged() {
            var w = shell.Window.window, it = w ? w.activeFocusItem : null, up = it
            while (up && up !== flick.contentItem) up = up.parent
            if (!up) return
            var p = it.mapToItem(flick.contentItem, 0, 0), m = shell.px(16)
            if (p.y - m < flick.contentY) flick.contentY = Math.max(0, p.y - m)
            else if (p.y + it.height + m > flick.contentY + flick.height)
                flick.contentY = Math.min(flick.contentHeight - flick.height, p.y + it.height + m - flick.height)
        }
    }

    // The pages, in the navigation pane's order. All of them are made at
    // once and only the current one shows, so an expander stays as it was
    // left and the Apply bar can count every page's changes.
    readonly property var panes: [generalPane, guttersPane, stashesPane, monitorsPane, appsPane, railPane, keyboardPane]
    property int current: 0
    readonly property var currentPane: panes[current]
    // Shows the page by its title (a test, or a link from another page).
    function show(title) {
        for (var i = 0; i < panes.length; i++) if (panes[i].title === title) { current = i; return true }
        return false
    }
    onCurrentChanged: { flick.contentY = 0; stopRecording() }

    HoverHandler { onPointChanged: scroll.poke() }

    SettingsNav {
        id: nav
        objectName: "nav"
        width: shell.px(280)
        anchors.top: parent.top
        anchors.bottom: applyBar.top
        current: shell.current
        onPicked: (i) => shell.current = i
        items: shell.panes.map(function(p) {
            var dirty = false
            for (var i = 0; i < p.keys.length; i++) if (shell.draft.hasOwnProperty(p.keys[i])) dirty = true
            return { title: p.title, glyph: p.glyph, dirty: dirty }
        })
    }

    Flickable {
        id: flick
        anchors.left: nav.right
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: applyBar.top
        clip: true
        contentHeight: body.implicitHeight + shell.px(4) + shell.px(28)
        boundsBehavior: Flickable.StopAtBounds
        // The pointer and the scrollbar scroll it; touch has no say here.
        flickableDirection: Flickable.VerticalFlick

        Column {
            id: body
            x: shell.px(8)
            y: shell.px(4)
            width: flick.width - shell.px(8) - shell.px(32)
            spacing: shell.px(3)

            Item {
                width: parent.width
                height: title.implicitHeight + shell.px(10) + shell.px(15)
                Text {
                    id: title
                    objectName: "pageTitle"
                    y: shell.px(10)
                    text: shell.currentPane.title
                    font.family: Theme.fontDisplay
                    font.pixelSize: shell.px(28)
                    font.weight: Font.DemiBold
                    color: Theme.app.winText
                    Accessible.role: Accessible.Heading
                    Accessible.name: text
                }
            }

            SettingsGeneral { id: generalPane; page: shell; width: parent.width; visible: shell.currentPane === generalPane }
            SettingsGutters { id: guttersPane; page: shell; width: parent.width; visible: shell.currentPane === guttersPane }
            SettingsStashes { id: stashesPane; page: shell; width: parent.width; visible: shell.currentPane === stashesPane }
            SettingsMonitors { id: monitorsPane; page: shell; width: parent.width; visible: shell.currentPane === monitorsPane }
            SettingsApps { id: appsPane; page: shell; width: parent.width; visible: shell.currentPane === appsPane }
            SettingsRail { id: railPane; page: shell; width: parent.width; visible: shell.currentPane === railPane }
            SettingsKeyboard { id: keyboardPane; page: shell; width: parent.width; visible: shell.currentPane === keyboardPane }
        }
    }

    FluentScrollBar {
        id: scroll
        flick: flick
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: applyBar.top
    }

    // What the draft holds, and Apply / Discard: up from the bottom while
    // there is something to apply. Ctrl+S applies.
    Item {
        id: applyBar
        objectName: "applyBar"
        width: parent.width
        height: shell.px(64)
        y: shell.pending ? parent.height - height : parent.height
        visible: y < parent.height
        Behavior on y { enabled: Theme.appMotion; NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.fill: parent
            color: Theme.app.baseSolid
            Rectangle { width: parent.width; height: 1; color: Theme.app.winDivider }
        }
        // Clicks don't fall through to the page under it.
        MouseArea { anchors.fill: parent }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: shell.px(32)
            anchors.verticalCenter: parent.verticalCenter
            text: shell.pending === 1 ? qsTr("1 change not applied yet") : qsTr("%1 changes not applied yet").arg(shell.pending)
            font.family: Theme.fontSans
            font.pixelSize: shell.px(14)
            color: Theme.app.winText
        }
        Row {
            anchors.right: parent.right
            anchors.rightMargin: shell.px(32)
            anchors.verticalCenter: parent.verticalCenter
            spacing: shell.px(8)
            FluentButton {
                text: qsTr("Discard")
                onClicked: shell.discard()
            }
            FluentButton {
                objectName: "applyButton"
                accent: true
                text: qsTr("Apply")
                onClicked: shell.apply()
            }
        }
    }
    Shortcut {
        sequence: "Ctrl+S"
        enabled: shell.pending > 0
        onActivated: shell.apply()
    }
}
