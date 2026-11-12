import QtQuick
import QtQuick.Window

// Under a program's icon on the rail, after a short rest: its windows by
// title (its windows on the rail's monitor; a browser's title is its active
// tab, Explorer's its folder), in the order
// they showed up, the one in front marked. The windows of one program share
// an icon; this tells them apart. A click on a title puts that window on the
// rail's monitor's stage. Once it shows, moving along the rail switches it at
// once, with no rest and no animation, and the titles follow the windows
// while it is open.
Window {
    id: list
    required property var service
    required property var rail           // the Rail: windowsOf(), activeAddr, panelEdge, monitorId
    property string key: ""              // the program under the pointer
    property var rows: []                // [{ addr, title }]
    property real anchorCenter: 0
    property bool shown: false
    property bool overIcon: false
    // The row under the pointer: a row takes the hover from the list's own
    // HoverHandler under it, so both count as inside.
    property string overRow: ""
    readonly property bool overList: inside.hovered || overRow !== ""
    onOverListChanged: if (overList) leaving.stop(); else leaving.restart()

    function px(v) { return rail.px(v) }

    // The pointer came onto a program's icon (item, on the rail).
    function point(item, k) {
        anchorCenter = item.mapToGlobal(item.width / 2, 0).x
        key = k
        overIcon = true
        leaving.stop()
        rows = rail.windowsOf(k)
        if (!shown) rest.restart()
    }
    // It left one; ignored when it is already on another.
    function leave(k) {
        if (k !== key) return
        overIcon = false
        rest.stop()
        leaving.restart()
    }
    // A click on the rail or a title: gone until the pointer comes back.
    function dismiss() {
        rest.stop(); leaving.stop()
        shown = false; overIcon = false; overRow = ""; key = ""
    }
    // The rail's windows changed: the rows follow, and it goes with the last.
    function sync() {
        if (!key) return
        rows = rail.windowsOf(key)
        if (!rows.length) dismiss()
    }

    Timer { id: rest; interval: 400; onTriggered: list.shown = list.rows.length > 0 }
    // Room to cross the gap between the rail and the list, or the one
    // between two icons, without it closing.
    Timer {
        id: leaving
        interval: 250
        onTriggered: if (!list.overIcon && !list.overList) { list.shown = false; list.key = ""; list.overRow = "" }
    }
    // Titles change (a tab, a folder) while it is open.
    Timer {
        interval: 500; repeat: true; running: list.visible
        onTriggered: {
            var r = list.rows, changed = false, next = []
            for (var i = 0; i < r.length; i++) {
                var t = Backend.titleOf(r[i].addr) || r[i].title
                if (t !== r[i].title) changed = true
                next.push({ addr: r[i].addr, title: t })
            }
            if (changed) list.rows = next
        }
    }

    // The rail's monitor's work area: the list stays inside it.
    readonly property var work: {
        var ms = Backend.monitors
        for (var i = 0; i < ms.length; i++) if (ms[i].id === list.rail.monitorId) return ms[i].work
        return null
    }

    readonly property real rowH: px(32)
    readonly property real pad: px(4)
    readonly property real maxText: px(360)

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    // Only a program with several windows has a list: one window is its icon.
    visible: shown && rows.length > 1 && rail.visible && service.enabled
    width: Math.ceil(Math.min(widest, maxText)) + px(24) + 2 * pad
    height: rows.length * rowH + 2 * pad
    x: {
        var left = work ? work.x : 0, right = work ? work.x + work.w : 1e6
        return Math.max(left, Math.min(right - width, Math.round(anchorCenter - width / 2)))
    }
    // Under the rail, or above it when the rail is at the bottom.
    y: service.railPosition === "bottom" ? rail.panelEdge - px(Theme.railGap) - height : rail.panelEdge + px(Theme.railGap)

    Component.onCompleted: { Backend.initOverlay(list, false); Backend.attachSurface(list) }

    // The widest title, so the list is as wide as it needs and no wider.
    FontMetrics { id: metrics; font.family: Theme.fontSans; font.pixelSize: list.px(14) }
    // Measured again when the font changes (another monitor's scale):
    // reading `font` is what ties the binding to it.
    readonly property real widest: {
        var w = 0, f = metrics.font
        for (var i = 0; i < rows.length; i++) w = Math.max(w, metrics.advanceWidth(rows[i].title))
        return w
    }

    // Takes the pointer everywhere, and is solid when the surface is.
    Rectangle {
        anchors.fill: parent
        radius: Sys.transparency ? 0 : list.px(Theme.radiusSurface)
        color: Sys.transparency ? "#01000000" : Theme.shell.winSolid
        HoverHandler { id: inside }
    }

    Column {
        x: list.pad; y: list.pad
        Repeater {
            model: list.rows
            Item {
                id: row
                required property var modelData
                readonly property bool marked: modelData.addr === list.rail.activeAddr
                width: list.width - 2 * list.pad
                height: list.rowH

                Rectangle {
                    anchors.fill: parent
                    anchors.topMargin: list.px(1)
                    anchors.bottomMargin: list.px(1)
                    radius: list.px(Theme.radiusControl)
                    color: rowArea.pressed ? Theme.shell.subtlePressed
                         : rowArea.containsMouse || row.marked ? Theme.shell.subtleFill : "transparent"

                    // The window in front.
                    Rectangle {
                        visible: row.marked
                        anchors.verticalCenter: parent.verticalCenter
                        width: list.px(3)
                        height: list.px(rowArea.pressed ? 10 : 16)
                        radius: width / 2
                        color: Theme.shell.accent
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        x: list.px(12)
                        width: parent.width - list.px(24)
                        text: row.modelData.title
                        elide: Text.ElideRight
                        font.family: Theme.fontSans
                        font.pixelSize: list.px(14)
                        color: Theme.shell.winText
                    }
                }
                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    onContainsMouseChanged: {
                        if (containsMouse) list.overRow = row.modelData.addr
                        else if (list.overRow === row.modelData.addr) list.overRow = ""
                    }
                    Component.onDestruction: if (list.overRow === row.modelData.addr) list.overRow = ""
                    onClicked: {
                        var a = row.modelData.addr
                        list.dismiss()
                        list.service.present(a, list.rail.monitorId)
                    }
                }
            }
        }
    }
}
