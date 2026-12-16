import QtQuick
import QtQuick.Window

// The calendar popover, under the rail's clock: today's date, the month with
// today in the accent colour, and arrows to page through months. On the same
// native surface as the rail. A click anywhere else closes it.
Window {
    id: win
    required property var service
    property bool open: false
    property rect anchorRect: Qt.rect(0, 0, 0, 0)   // the clock, on screen
    property real anchorRight: 0
    property real anchorEdge: 0          // the rail's edge it opens from
    // The monitor whose rail opened it: a click on another rail's button
    // moves it there instead of closing it.
    property string monitor: ""

    // At the scale of the monitor it opened on.
    function px(v) { return service.zonePx(service.zoneById(monitor), v) }
    function toggle(right, edge, monitorId) {
        if (open && monitorId === monitor) { open = false; return }
        anchorRight = right
        anchorEdge = edge
        monitor = monitorId
        // Today first: the month on show follows it, and the app may have
        // been running since another month.
        today = new Date()
        shown = new Date(today.getFullYear(), today.getMonth(), 1)
        open = true
    }

    // The work area of the monitor whose rail opened it (the primary's
    // until one has): the calendar stays inside it.
    readonly property var work: {
        var ms = Backend.monitors, primary = null
        for (var i = 0; i < ms.length; i++) {
            if (ms[i].id === monitor) return ms[i].work
            if (ms[i].primary) primary = ms[i].work
        }
        return primary
    }

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    visible: open && service.enabled
    width: px(348)
    height: col.implicitHeight + px(32)
    x: Math.max(work ? work.x : 0, anchorRight - width)
    // Under the rail, or above it when the rail is at the bottom.
    y: service.railPosition === "bottom" ? anchorEdge - px(Theme.railGap) - height : anchorEdge + px(Theme.railGap)

    Component.onCompleted: { Backend.initOverlay(win, false); Backend.attachSurface(win) }

    Connections {
        target: Backend
        function onAnyPress(x, y) {
            if (!win.open) return
            var inSelf = x >= win.x && x < win.x + win.width && y >= win.y && y < win.y + win.height
            var a = win.anchorRect
            var onClock = x >= a.x && x < a.x + a.width && y >= a.y && y < a.y + a.height
            if (!inSelf && !onClock) win.open = false
        }
    }

    // Day and month names come in the app's language; the week's first day
    // stays the system's.
    readonly property var names: Qt.locale(Backend.i18n ? Backend.i18n.language : "en")
    property date today: new Date()
    property date shown: new Date(today.getFullYear(), today.getMonth(), 1)

    // The 42 days on show: from the week's first day on or before the 1st.
    readonly property var days: {
        var first = Qt.locale().firstDayOfWeek          // 0 = Sunday ... 6 = Saturday, as Date.getDay()
        var d1 = new Date(shown.getFullYear(), shown.getMonth(), 1)
        var lead = (d1.getDay() - first + 7) % 7
        var out = []
        for (var i = 0; i < 42; i++) out.push(new Date(d1.getFullYear(), d1.getMonth(), 1 - lead + i))
        return out
    }

    // ISO 8601 week numbers, one per row: the week its Thursday falls in
    // (a row starting on Sunday spans two ISO weeks; Thursday picks one).
    readonly property var weeks: {
        var thu = (4 - Qt.locale().firstDayOfWeek + 7) % 7
        var out = []
        for (var r = 0; r < 6; r++) {
            var d = days[r * 7 + thu]
            var jan4 = new Date(d.getFullYear(), 0, 4)
            out.push(1 + Math.round(((d - jan4) / 86400000 - 3 + (jan4.getDay() + 6) % 7) / 7))
        }
        return out
    }

    // Takes the pointer everywhere, and is solid when the surface is, for
    // crisp text (Theme.shell.winSolid).
    Rectangle {
        anchors.fill: parent
        radius: Sys.transparency ? 0 : win.px(Theme.radiusSurface)
        color: Sys.transparency ? "#01000000" : Theme.shell.winSolid
    }

    Column {
        id: col
        x: win.px(16); y: win.px(16)
        width: win.width - win.px(32)
        spacing: win.px(12)

        Text {
            text: win.today.toLocaleDateString(win.names, "dddd d MMMM")
            font.family: Theme.fontDisplay
            font.pixelSize: win.px(15)
            font.weight: Font.DemiBold
            color: Theme.shell.winText
        }

        Rectangle { width: parent.width; height: 1; color: Theme.shell.winDivider }

        Item {
            width: parent.width
            height: win.px(32)
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: win.shown.toLocaleDateString(win.names, "MMMM yyyy")
                font.family: Theme.fontSans
                font.pixelSize: win.px(14)
                font.weight: Font.DemiBold
                color: Theme.shell.winText
            }
            Row {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                spacing: win.px(4)
                Arrow { glyph: ""; onClicked: win.shown = new Date(win.shown.getFullYear(), win.shown.getMonth() - 1, 1) }
                Arrow { glyph: ""; onClicked: win.shown = new Date(win.shown.getFullYear(), win.shown.getMonth() + 1, 1) }
            }
        }

        Row {
            width: parent.width

            // Week numbers, quieter than the days.
            Column {
                id: wkCol
                width: win.px(28)
                Item { width: 1; height: win.px(28) }
                Repeater {
                    model: win.weeks
                    Text {
                        required property var modelData
                        width: wkCol.width; height: win.px(38)
                        horizontalAlignment: Text.AlignLeft
                        verticalAlignment: Text.AlignVCenter
                        text: modelData
                        font.family: Theme.fontSans
                        font.pixelSize: win.px(11)
                        color: Theme.shell.winTextThird
                    }
                }
            }

            // Divides the week numbers from the days, below the initials.
            Item {
                id: wkRule
                width: 1; height: grid.height
                Rectangle { y: win.px(28); width: 1; height: parent.height - y; color: Theme.shell.winDivider }
            }

            Grid {
                id: grid
                columns: 7
                readonly property real cell: width / 7
                width: parent.width - wkCol.width - wkRule.width

                // Weekday initials, in the locale's order.
                Repeater {
                    model: 7
                    Text {
                        width: grid.cell; height: win.px(28)
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: win.days[index].toLocaleDateString(win.names, "ddd").slice(0, 2)
                        font.family: Theme.fontSans
                        font.pixelSize: win.px(12)
                        color: Theme.shell.winTextSecond
                    }
                }
                Repeater {
                    model: win.days
                    Item {
                        required property var modelData
                        readonly property bool isToday: modelData.toDateString() === win.today.toDateString()
                        readonly property bool inMonth: modelData.getMonth() === win.shown.getMonth()
                        width: grid.cell; height: win.px(38)
                        Rectangle {
                            anchors.centerIn: parent
                            width: win.px(34); height: width
                            radius: width / 2
                            color: isToday ? Theme.shell.accent : "transparent"
                        }
                        Text {
                            anchors.centerIn: parent
                            text: modelData.getDate()
                            font.family: Theme.fontSans
                            font.pixelSize: win.px(13)
                            font.weight: isToday ? Font.DemiBold : Font.Normal
                            color: isToday ? Theme.shell.textOnAccent : inMonth ? Theme.shell.winText : Theme.shell.winTextThird
                        }
                    }
                }
            }
        }
    }

    component Arrow: Item {
        id: arrow
        property string glyph
        signal clicked()
        width: win.px(32); height: win.px(32)
        Rectangle {
            anchors.fill: parent
            radius: win.px(Theme.radiusControl)
            color: ma.pressed ? Theme.shell.winPressed : ma.containsMouse ? Theme.shell.winHover : "transparent"
        }
        Text {
            anchors.centerIn: parent
            text: arrow.glyph
            font.family: Theme.fontIcons
            font.pixelSize: win.px(12)
            color: Theme.shell.winTextSecond
        }
        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; onClicked: arrow.clicked() }
    }
}
