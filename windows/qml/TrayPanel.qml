import QtQuick
import QtQuick.Window

// The tray flyout, under the rail's chevron: every app's notification icon
// (Tray.h), in a grid like Windows 11's hidden-icons flyout, on the same
// native surface as the rail. The icons are the apps' own, at the size they
// send. A click goes to the app as Explorer would send it: left, double and
// right (its menu). Hovering shows the app's tooltip. A click anywhere else
// closes it.
Window {
    id: win
    required property var service
    property bool open: false
    property rect anchorRect: Qt.rect(0, 0, 0, 0)   // the chevron, on screen
    property real anchorCenter: 0
    property real anchorEdge: 0          // the rail's edge it opens from
    // The monitor whose rail opened it: a click on another rail's button
    // moves it there instead of closing it.
    property string monitor: ""

    // At the scale of the monitor it opened on.
    function px(v) { return service.zonePx(service.zoneById(monitor), v) }
    function toggle(center, edge, monitorId) {
        // Open from another rail: closed there first, then opened here.
        if (open) { var same = monitorId === monitor; close(); if (same) return }
        anchorCenter = center
        anchorEdge = edge
        monitor = monitorId
        Tray.prune()
        open = Tray.count > 0
    }
    function close() {
        open = false
        hoverTip.addr = ""
    }

    // The work area of the monitor whose rail opened it (the primary's
    // until one has): the flyout stays inside it.
    readonly property var work: {
        var ms = Backend.monitors, primary = null
        for (var i = 0; i < ms.length; i++) {
            if (ms[i].id === monitor) return ms[i].work
            if (ms[i].primary) primary = ms[i].work
        }
        return primary
    }

    readonly property int cell: px(40)
    // A tray icon is 16 px scaled, the size Windows asks apps for; whole
    // pixels so it lands on the screen's.
    readonly property int iconSize: Math.round(px(16))
    readonly property int columns: Math.max(1, Tray.count <= 4 ? Tray.count : Math.min(6, Math.ceil(Math.sqrt(Tray.count))))

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    visible: open && service.enabled
    width: grid.width + px(16)
    height: grid.height + px(16)
    x: {
        var left = work ? work.x : 0, right = work ? work.x + work.w : 1e6
        return Math.max(left, Math.min(right - width, Math.round(anchorCenter - width / 2)))
    }
    // Under the rail, or above it when the rail is at the bottom.
    y: service.railPosition === "bottom" ? anchorEdge - px(Theme.railGap) - height : anchorEdge + px(Theme.railGap)

    Component.onCompleted: { Backend.initOverlay(win, false); Backend.attachSurface(win) }

    // The last icon went while it was open.
    Connections {
        target: Tray
        function onCountChanged() { if (Tray.count === 0) win.close() }
    }
    Connections {
        target: Backend
        function onAnyPress(x, y) {
            if (!win.open) return
            var inSelf = x >= win.x && x < win.x + win.width && y >= win.y && y < win.y + win.height
            var a = win.anchorRect
            var onAnchor = x >= a.x && x < a.x + a.width && y >= a.y && y < a.y + a.height
            if (!inSelf && !onAnchor) win.close()
        }
    }

    // Takes the pointer everywhere, and is solid when the surface is.
    Rectangle {
        anchors.fill: parent
        radius: Sys.transparency ? 0 : win.px(Theme.radiusSurface)
        color: Sys.transparency ? "#01000000" : Theme.shell.winSolid
    }

    Grid {
        id: grid
        x: win.px(8); y: win.px(8)
        columns: win.columns

        Repeater {
            model: Tray
            Item {
                id: slot
                required property string key
                required property string tip
                required property int serial
                required property bool shown
                visible: shown
                width: win.cell; height: win.cell

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: win.px(2)
                    radius: win.px(Theme.radiusControl)
                    color: area.pressed ? Theme.shell.winPressed : area.containsMouse ? Theme.shell.winHover : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durFast } }
                }
                Image {
                    anchors.centerIn: parent
                    width: win.iconSize; height: width
                    sourceSize: Qt.size(width, height)
                    // An animated icon changes often: each frame is read
                    // once and not kept.
                    source: "image://trayicon/" + slot.key + "/" + slot.serial
                    cache: false
                    smooth: true
                    scale: area.pressed ? 0.86 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onContainsMouseChanged: {
                        if (containsMouse) hoverTip.show(slot.key, slot.tip, slot)
                        else if (hoverTip.addr === slot.key) hoverTip.addr = ""
                    }
                    // A left click waits out the double-click time before the
                    // flyout closes, so a double click reaches the app whole.
                    onClicked: (m) => {
                        hoverTip.addr = ""
                        if (m.button === Qt.RightButton) { win.close(); Tray.click(slot.key, "right") }
                        else { Tray.click(slot.key, "left"); closeSoon.restart() }
                    }
                    onDoubleClicked: (m) => {
                        if (m.button !== Qt.LeftButton) return
                        closeSoon.stop()
                        win.close()
                        Tray.click(slot.key, "double")
                    }
                }
            }
        }
    }
    Timer { id: closeSoon; interval: Qt.styleHints.mouseDoubleClickInterval; onTriggered: win.close() }

    // The app's tooltip, under its icon after a short rest, as the taskbar's
    // would be above it.
    Window {
        id: hoverTip
        property string addr: ""
        property string text: ""
        property real cx: 0
        property real top: 0
        function show(addr, text, item) {
            if (!text) { hoverTip.addr = ""; return }
            var p = item.mapToGlobal(item.width / 2, item.height)
            hoverTip.cx = p.x; hoverTip.top = p.y + win.px(6)
            hoverTip.text = text
            hoverTip.addr = addr
        }
        flags: Qt.ToolTip | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
        color: "transparent"
        visible: win.visible && addr !== "" && rest.done
        width: label.width + win.px(16)
        height: label.implicitHeight + win.px(10)
        x: {
            var left = win.work ? win.work.x : 0, right = win.work ? win.work.x + win.work.w : 1e6
            return Math.max(left, Math.min(right - width, Math.round(cx - width / 2)))
        }
        y: top
        Component.onCompleted: Backend.initOverlay(hoverTip, false)
        onAddrChanged: { rest.done = false; if (addr) rest.restart(); else rest.stop() }

        Timer { id: rest; property bool done: false; interval: 500; onTriggered: done = true }
        Rectangle {
            anchors.fill: parent
            radius: win.px(Theme.radiusControl)
            color: Theme.shell.flyoutSolid
            border.width: 1
            border.color: Theme.shell.winDivider
        }
        Text {
            id: label
            anchors.centerIn: parent
            width: Math.min(implicitWidth, win.px(320))
            text: hoverTip.text
            wrapMode: Text.Wrap
            font.family: Theme.fontSans
            font.pixelSize: win.px(12)
            color: Theme.shell.winText
        }
    }
}
