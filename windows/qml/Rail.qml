import QtQuick
import QtQuick.Window

// The rail: tuck's top rail, as a Windows cousin (at the top of the stage,
// or its bottom: `railPosition`). One per monitor tuck runs on, across that
// monitor's stage (Main.qml makes them). Same shape (a floating
// strip across the stage that narrows with the hairline when the gutters
// change), Windows 11's materials (the native surface beneath, Segoe UI
// Variable and Fluent icons, Fluent's quiet hover fills). It takes over what
// the hidden taskbar held that matters day to day:
//   left    Start (Command Palette, Windows' Start or Pocket: setting
//           `startButton`)
//   middle  every program with a window on this monitor, one icon each, in
//           the order they opened; a click puts its window on this
//           monitor's stage, filling it, whether it was stashed, minimized
//           or behind (with several, the one used last, or the next);
//           hovering lists its windows here by title
//   right   network, sound and battery (opens the status panel; the wheel
//           sets the volume), then the date and time (opens the calendar)
Window {
    id: win
    required property var service
    // The monitor this rail is on (its runtime id, as `zones` and the
    // snapshot's clients name it).
    required property string monitorId
    // `edge`: the rail's side its panels open from (its bottom, or its top
    // when it sits at the bottom of the screen).
    signal clockClicked(real right, real edge)
    signal statusClicked(real right, real edge)
    signal trayClicked(real center, real edge)
    property bool trayOpen: false
    // The clock's place on screen, so a click there can be told apart from a
    // click outside the calendar.
    readonly property rect clockRect: Qt.rect(win.x + clock.x + right.x, win.y + clock.y + right.y, clock.width, clock.height)
    readonly property rect statusRect: Qt.rect(win.x + status.x + right.x, win.y + status.y + right.y, status.width, status.height)
    readonly property rect trayRect: Qt.rect(win.x + tray.x + right.x, win.y + tray.y + right.y, tray.width, tray.height)

    // At its own monitor's scale, as the strip reserved for it (setTopBars).
    function px(v) { return service.zonePx(zone, v) }
    // The app icons' size: 20 px scaled, moved to the nearest size icons are
    // drawn at (125% gives 24 rather than 25, 175% 36 rather than 35), so the
    // app's own pixels land on the screen's instead of a rescale of them.
    readonly property int iconSize: {
        var want = px(20), sizes = [16, 20, 24, 30, 32, 36, 40, 48, 64, 72, 80, 96], best = sizes[0]
        for (var i = 1; i < sizes.length; i++)
            if (Math.abs(sizes[i] - want) < Math.abs(best - want)) best = sizes[i]
        return Math.abs(best - want) <= Math.max(1, want / 16) ? best : want
    }

    readonly property var zone: { service.zones; return service.zoneById(monitorId) }
    property var bar: Backend.topBar(monitorId)
    Connections {
        target: Backend
        function onMonitorsChanged() { win.bar = Backend.topBar(win.monitorId) }
    }

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    visible: service.enabled && service.rail && zone !== null && bar.h > 0 && !service.isFullscreen(monitorId)

    // Across the stage, hairline to hairline, moving with it.
    x: zone ? zone.fl : 0
    width: zone ? zone.fr - zone.fl : 1
    readonly property bool atBottom: service.railPosition === "bottom"
    readonly property real panelEdge: atBottom ? win.y : win.y + win.height
    // In its strip with the gap at the screen's edge.
    y: atBottom ? bar.y + bar.h - px(Theme.railGap) - height : bar.y + px(Theme.railGap)
    height: px(Theme.railHeight)
    Behavior on x     { NumberAnimation { duration: Theme.durLong; easing.type: Easing.InOutCubic } }
    Behavior on width { NumberAnimation { duration: Theme.durLong; easing.type: Easing.InOutCubic } }

    Component.onCompleted: { Backend.initOverlay(win, false); Backend.attachSurface(win); refreshTasks() }

    // Not quite clear, so the whole strip takes the pointer (a layered
    // window lets clicks through where it is fully transparent). Solid when
    // the surface is, for crisp text (Theme.shell.winSolid).
    Rectangle {
        anchors.fill: parent
        radius: Sys.transparency ? 0 : win.px(Theme.radiusSurface)
        color: Sys.transparency ? "#01000000" : Theme.shell.winSolid
    }

    // ── Left: Start ────────────────────────────────────────────────
    RailButton {
        id: start
        anchors { left: parent.left; leftMargin: win.px(4); verticalCenter: parent.verticalCenter }
        width: win.px(36)
        // Pocket opens on this rail's monitor (the others ignore it).
        onClicked: Backend.openShell(service.startButton, win.monitorId)
        Grid {
            anchors.centerIn: parent
            columns: 2
            spacing: win.px(1.5)
            // The accent colour, or Windows' own four colours (setting
            // `startLogo`): red, green, blue, yellow, row by row.
            Repeater {
                model: 4
                Rectangle {
                    required property int index
                    width: win.px(7); height: win.px(7)
                    radius: win.px(1)
                    color: win.service.startLogo === "colorful"
                           ? ["#f25022", "#7fba00", "#00a4ef", "#ffb900"][index]
                           : Theme.shell.accent
                }
            }
        }
    }

    // ── Middle: the open programs ──────────────────────────────────
    // One button per program (groupKey), its windows on this monitor behind
    // it: a program with windows on two monitors shows on both rails, each
    // with its own. A window that moves here counts as new. A program's
    // place in the row is kept from when its first window showed up, and a
    // window's place among its program's from when it did, so focusing one
    // doesn't shuffle them. Only programs that came or went are added or
    // removed, so the other buttons (and their icons) stay as they are.
    ListModel { id: taskModel }
    property var taskInfo: ({})
    property var winOrder: []            // every window, in the order it showed up
    property var groups: ({})            // key: its windows, in that order
    property var lastFront: ({})         // window: when it was last in front
    property int frontStamp: 0
    property string activeAddr: ""

    function refreshTasks() {
        if (!visible) return
        var snap = Backend.snapshot(), info = {}, fresh = []
        for (var i = 0; i < snap.clients.length; i++) {
            var c = snap.clients[i]
            if (c.cloaked || !c.exe || c.monitor !== monitorId || service.excluded(c.exe)) continue
            info[c.addr] = { exe: c.exe, app: c.app, minimized: c.minimized, title: c.title, key: groupKey(c) }
            fresh.push(c.addr)
        }
        var order = [], known = {}
        for (var w = 0; w < winOrder.length; w++)
            if (info[winOrder[w]] !== undefined) { order.push(winOrder[w]); known[winOrder[w]] = true }
        // New windows come in on top of the z-order; walk it bottom up so
        // several at once (a fresh start) keep their stacking as their order.
        for (var j = fresh.length - 1; j >= 0; j--) if (!known[fresh[j]]) order.push(fresh[j])

        var g = {}, keys = []
        for (var o = 0; o < order.length; o++) {
            var key = info[order[o]].key
            if (!g[key]) { g[key] = []; keys.push(key) }
            g[key].push(order[o])
        }
        var kept = {}
        for (var k = taskModel.count - 1; k >= 0; k--) {
            var mk = taskModel.get(k).key
            if (g[mk] === undefined) taskModel.remove(k)
            else kept[mk] = true
        }
        for (var n = 0; n < keys.length; n++) if (!kept[keys[n]]) taskModel.append({ key: keys[n] })

        var fronts = {}
        for (var a in lastFront) if (info[a] !== undefined) fronts[a] = lastFront[a]
        if (snap.active && info[snap.active] !== undefined && snap.active !== activeAddr) fronts[snap.active] = ++frontStamp

        winOrder = order
        groups = g
        taskInfo = info
        lastFront = fronts
        activeAddr = snap.active
        windowList.sync()
    }
    onVisibleChanged: { if (!visible) windowList.dismiss(); refreshTasks() }

    // A click on a program: its one window; with several, the one used last,
    // or, when one of them is in front already, the next (so clicks go round
    // them all).
    function openGroup(key) {
        var ws = groups[key] || []
        if (!ws.length) return
        var at = ws.indexOf(activeAddr), pick = ws[0]
        if (at >= 0) pick = ws[(at + 1) % ws.length]
        else for (var i = 1; i < ws.length; i++) if ((lastFront[ws[i]] || 0) > (lastFront[pick] || 0)) pick = ws[i]
        service.present(pick, monitorId)
    }

    // One program, for the window list: its exe, so a browser's profiles
    // (each its own app id) count as one. Where one exe stands for several
    // apps the app id tells them apart: a browser's web apps (`_crx_`) and
    // Store apps (`package!app`, all under one frame host).
    function groupKey(c) {
        var id = c.appId || ""
        return id.indexOf("_crx_") >= 0 || id.indexOf("!") >= 0 ? id : c.exe
    }

    // A program's windows, in order, by title (the program's name when a
    // window has none).
    function windowsOf(key) {
        var ws = groups[key] || [], out = []
        for (var i = 0; i < ws.length; i++) {
            var t = taskInfo[ws[i]]
            if (t) out.push({ addr: ws[i], title: t.title || t.app || t.exe })
        }
        return out
    }

    // Hovering a program's icon lists its windows by title.
    WindowList {
        id: windowList
        service: win.service
        rail: win
    }
    Connections {
        target: Backend
        function onWindowsChanged() { win.refreshTasks() }
        function onAppsResolved() { win.refreshTasks() }       // an app's name came late
    }

    Row {
        id: tasks
        readonly property int lo: start.x + start.width + win.px(12)
        readonly property int hi: right.x - win.px(12)
        readonly property int slot: taskModel.count
            ? Math.max(win.px(24), Math.min(win.px(40), Math.floor((hi - lo + spacing) / taskModel.count) - spacing))
            : 0
        spacing: win.px(2)
        anchors.verticalCenter: parent.verticalCenter
        x: Math.max(lo, Math.min(hi - width, Math.round((win.width - width) / 2)))
        clip: width > hi - lo

        Repeater {
            model: taskModel
            RailButton {
                id: task
                required property string key
                readonly property var windows: win.groups[key] || []
                // The icon is the program's first window's.
                readonly property string addr: windows.length ? windows[0] : ""
                readonly property var info: win.taskInfo[addr] || ({})
                readonly property bool active: windows.indexOf(win.activeAddr) >= 0
                width: tasks.slot
                onClicked: { windowList.dismiss(); win.openGroup(key) }
                onHoveredChanged: hovered ? windowList.point(task, key) : windowList.leave(key)

                // At its own size, one image pixel to a screen pixel. Asked
                // again a moment after the window shows up (some set their
                // icon only once they are on screen), and again if it failed.
                property int asks: 0
                Timer {
                    interval: task.asks === 0 ? 2000 : 4000
                    repeat: true
                    running: task.asks === 0 || (icon.status === Image.Error && task.asks < 3)
                    onTriggered: task.asks++
                }
                Image {
                    id: icon
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -win.px(1)
                    width: win.iconSize; height: width
                    sourceSize: Qt.size(width, height)
                    source: "image://appicon/" + task.addr + "/" + (task.info.exe || "") + "/" + task.asks
                    // Read off the UI thread (AppIcons); a fresh ask keeps
                    // showing the icon it has until the new one is in.
                    asynchronous: true
                    retainWhileLoading: true
                    smooth: true
                    scale: task.down ? 0.86 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
                }
                // No icon to be had: the program's initial.
                Text {
                    anchors.centerIn: icon
                    visible: icon.status === Image.Error || icon.status === Image.Null
                    text: (task.info.app || task.info.exe || "?").charAt(0).toUpperCase()
                    font.family: Theme.fontDisplay
                    font.pixelSize: win.px(14)
                    font.weight: Font.DemiBold
                    color: Theme.shell.winTextSecond
                }
                // Windows 11's running mark: a short grey dash, a longer
                // accent one under the window in front.
                Rectangle {
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: win.px(1) }
                    height: win.px(3); radius: height / 2
                    width: task.active ? win.px(16) : win.px(6)
                    color: task.active ? Theme.shell.accent : Theme.shell.winTextThird
                    Behavior on width { NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
                }
            }
        }
    }

    // ── Right: status, then the clock ──────────────────────────────
    Row {
        id: right
        anchors { right: parent.right; rightMargin: win.px(4); verticalCenter: parent.verticalCenter }
        spacing: win.px(2)

        RailButton {
            id: status
            width: statusRow.implicitWidth + win.px(20)
            onClicked: win.statusClicked(win.x + right.x + status.x + status.width, win.panelEdge)
            onWheel: (steps) => {
                if (Sys.volume < 0) return
                Sys.setVolume(Sys.volume + steps * 2)
                volumeFlash.restart()
            }

            Row {
                id: statusRow
                anchors.centerIn: parent
                spacing: win.px(12)

                Glyph { text: win.networkGlyph() }
                Row {
                    spacing: win.px(6)
                    Glyph { text: win.volumeGlyph() }
                    // Shown for a moment while the wheel turns it.
                    Text {
                        id: volumeText
                        anchors.verticalCenter: parent.verticalCenter
                        visible: opacity > 0
                        opacity: volumeFlash.running ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: Theme.durFast } }
                        text: Sys.volume + "%"
                        font.family: Theme.fontSans
                        font.pixelSize: win.px(12)
                        font.features: { "tnum": 1 }
                        color: Theme.shell.winTextSecond
                        Timer { id: volumeFlash; interval: 1200 }
                    }
                }
                Row {
                    visible: Sys.batteryPresent
                    spacing: win.px(6)
                    Glyph { text: win.batteryGlyph() }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Sys.batteryPercent + "%"
                        font.family: Theme.fontSans
                        font.pixelSize: win.px(12)
                        font.features: { "tnum": 1 }
                        color: Theme.shell.winTextSecond
                    }
                }
            }
        }

        // The tray's chevron: apps' notification icons open below it.
        RailButton {
            id: tray
            visible: Tray.count > 0
            width: win.px(28)
            onClicked: win.trayClicked(win.x + right.x + tray.x + tray.width / 2, win.panelEdge)
            Text {
                anchors.centerIn: parent
                text: ""
                font.family: Theme.fontIcons
                font.pixelSize: win.px(12)
                color: Theme.shell.winText
                rotation: win.trayOpen ? 180 : 0
                Behavior on rotation { NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
            }
        }

        RailButton {
            id: clock
            width: clockRow.implicitWidth + win.px(20)
            onClicked: win.clockClicked(win.x + right.x + clock.x + clock.width, win.panelEdge)
            Row {
                id: clockRow
                // Centred on whole pixels, and drawn by DirectWrite (hinted)
                // rather than Qt's distance fields, which left the digits'
                // stems uneven at this size.
                x: Math.round((parent.width - width) / 2)
                y: Math.round((parent.height - height) / 2)
                spacing: win.px(8)
                Text {
                    id: dateText
                    y: Math.round((clockRow.height - height) / 2)
                    font.hintingPreference: Font.PreferNoHinting
                    font.family: Theme.fontSans
                    font.pixelSize: win.px(12)
                    color: Theme.shell.winTextSecond
                }
                Text {
                    id: timeText
                    y: Math.round((clockRow.height - height) / 2)
                    font.hintingPreference: Font.PreferNoHinting
                    font.family: Theme.fontSans
                    font.pixelSize: win.px(12)
                    font.weight: Font.DemiBold
                    font.features: { "tnum": 1 }
                    color: Theme.shell.winText
                }
            }
            Timer {
                interval: 1000; running: true; repeat: true; triggeredOnStart: true
                onTriggered: {
                    var d = new Date()
                    // Day and month names in the app's language; the time
                    // has no words, so it stays with the system's.
                    var lang = Backend.i18n ? Backend.i18n.language : "en"
                    dateText.text = d.toLocaleDateString(Qt.locale(lang), "ddd d MMM")
                    timeText.text = d.toLocaleTimeString(Qt.locale(), "HH:mm")
                }
            }
        }
    }

    // ── Glyphs (Segoe Fluent Icons) ────────────────────────────────
    function networkGlyph() {
        if (Sys.network === "ethernet") return ""
        if (Sys.network !== "wifi") return ""
        var s = Sys.wifiSignal
        return s >= 75 ? "" : s >= 50 ? "" : s >= 25 ? "" : ""
    }
    function volumeGlyph() {
        var v = Sys.volume
        if (Sys.muted || v < 0) return ""
        return v === 0 ? "" : v < 34 ? "" : v < 67 ? "" : ""
    }
    // The full-size batteries (Windows 11's taskbar set), not E850's small
    // ones: at 16 px those leave a plug and a fill a few pixels across.
    function batteryGlyph() {
        var i = Math.max(0, Math.min(10, Math.round(Sys.batteryPercent / 10)))
        return String.fromCharCode((Sys.charging || Sys.pluggedIn ? 0xEBAB : 0xEBA0) + i)
    }

    component Glyph: Text {
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        font.family: Theme.fontIcons
        font.pixelSize: win.px(16)
        color: Theme.shell.winText
    }

    // A Fluent "subtle" button: no fill at rest, a faint one on hover, a
    // fainter one while pressed.
    component RailButton: Item {
        id: btn
        signal clicked()
        signal wheel(int steps)
        readonly property bool down: area.pressed
        readonly property bool hovered: area.containsMouse
        height: win.px(32)
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        Rectangle {
            anchors.fill: parent
            radius: win.px(Theme.radiusControl)
            color: area.pressed ? Theme.shell.winPressed : area.containsMouse ? Theme.shell.winHover : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.durFast } }
        }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            onClicked: btn.clicked()
            onWheel: (w) => btn.wheel(w.angleDelta.y > 0 ? 1 : w.angleDelta.y < 0 ? -1 : 0)
        }
    }
}
