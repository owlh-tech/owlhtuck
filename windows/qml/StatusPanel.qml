import QtQuick
import QtQuick.Window

// The status panel, under the rail's status group: what Quick Settings holds,
// opening from the rail instead of the bottom of the screen. On the same
// native surface as the rail and the calendar.
//   main      Wi-Fi and Bluetooth tiles, brightness, volume, power mode, and
//             a footer with the battery, Settings and Windows' own panel
//   wifi      the networks in range: join (a password asked for here),
//             disconnect, the radio's switch
//   outputs   the playback devices; a click makes one the default
// A click anywhere else closes it, and so does Esc.
// Glyphs are Segoe Fluent Icons code points.
Window {
    id: win
    required property var service
    property bool open: false
    property rect anchorRect: Qt.rect(0, 0, 0, 0)   // the status group, on screen
    property real anchorRight: 0
    property real anchorEdge: 0          // the rail's edge it opens from
    // The monitor whose rail opened it: a click on another rail's button
    // moves it there instead of closing it.
    property string monitor: ""
    property real minX: 0
    property string page: ""            // "" | wifi | outputs
    property string joining: ""         // the network whose password is asked for
    property string failed: ""          // the network that did not take its password

    // At the scale of the monitor it opened on.
    function px(v) { return service.zonePx(service.zoneById(monitor), v) }
    function toggle(right, edge, monitorId) {
        // Open from another rail: closed there first, then opened here.
        if (open) { var same = monitorId === monitor; close(); if (same) return }
        anchorRight = right
        anchorEdge = edge
        monitor = monitorId
        page = ""
        joining = ""
        failed = ""
        Sys.refreshPanel()
        open = true
    }
    function close() {
        if (!open) return
        open = false
        joining = ""
        Backend.allowFocus(win, false)
    }
    // Keyboard input (a Wi-Fi password) needs the window active; it is not
    // otherwise, so clicks on it leave focus where it was.
    function takeKeys(item) {
        Backend.allowFocus(win, true)
        win.requestActivate()
        item.forceActiveFocus()
    }
    // A row that was asking gave its keys back; Esc still closes.
    onJoiningChanged: if (!joining) keys.forceActiveFocus()

    // The work area of the monitor whose rail opened it (the primary's
    // until one has): the panel stays inside it.
    readonly property var work: {
        var ms = Backend.monitors, primary = null
        for (var i = 0; i < ms.length; i++) {
            if (ms[i].id === monitor) return ms[i].work
            if (ms[i].primary) primary = ms[i].work
        }
        return primary
    }

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
    color: "transparent"
    visible: open && service.enabled
    width: px(360)
    height: body.implicitHeight + px(32)
    x: Math.max(minX, work ? work.x : 0, anchorRight - width)
    // Under the rail, or above it when the rail is at the bottom.
    y: service.railPosition === "bottom" ? anchorEdge - px(Theme.railGap) - height : anchorEdge + px(Theme.railGap)

    Component.onCompleted: { Backend.initOverlay(win, false); Backend.attachSurface(win); syncNetworks() }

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
    Connections {
        target: Sys
        function onWifiResult(ssid, ok) {
            if (ok) { if (win.joining === ssid) win.joining = ""; win.failed = "" }
            else win.failed = ssid
        }
        function onNetworksChanged() { win.syncNetworks() }
    }

    // The networks, updated in place row by row: Windows rescans every so
    // often while the page is open, and a fresh list each time would build
    // every row anew, taking a password half typed with it.
    ListModel { id: networks }
    function syncNetworks() {
        var list = Sys.networks
        for (var i = networks.count - 1; i >= 0; i--) {
            var gone = networks.get(i).ssid
            if (!list.some(function(n) { return n.ssid === gone })) networks.remove(i)
        }
        for (var j = 0; j < list.length; j++) {
            var n = list[j]
            var row = { ssid: n.ssid, strength: n.signal, secure: n.secure, known: n.known,
                        connected: n.connected, joinable: n.joinable }
            var k = j
            while (k < networks.count && networks.get(k).ssid !== n.ssid) k++
            if (k === networks.count) { networks.insert(j, row); continue }
            if (k !== j) networks.move(k, j, 1)
            networks.set(j, row)
        }
    }

    // Takes the pointer everywhere, and is solid when the surface is, for
    // crisp text (Theme.shell.winSolid).
    Rectangle {
        anchors.fill: parent
        radius: Sys.transparency ? 0 : win.px(Theme.radiusSurface)
        color: Sys.transparency ? "#01000000" : Theme.shell.winSolid
    }

    Item {
        id: keys
        focus: true
        Keys.onEscapePressed: win.close()
    }

    Item {
        id: body
        x: win.px(16); y: win.px(16)
        width: win.width - win.px(32)
        implicitHeight: win.page === "wifi" ? wifiPage.implicitHeight
                      : win.page === "outputs" ? outputsPage.implicitHeight : mainPage.implicitHeight

        // ── Main ───────────────────────────────────────────────────
        Column {
            id: mainPage
            width: parent.width
            visible: win.page === ""
            spacing: win.px(16)

            Row {
                spacing: win.px(8)
                readonly property real tileW: (mainPage.width - spacing) / 2
                Tile {
                    width: parent.tileW
                    visible: Sys.wifiRadio >= 0
                    glyph: ""
                    label: Sys.wifiRadio !== 1 ? qsTr("Wi-Fi") : Sys.network === "wifi" ? Sys.ssid : qsTr("Not connected")
                    active: Sys.wifiRadio === 1
                    onToggled: Sys.setWifiRadio(!active)
                    onMore: win.page = "wifi"
                }
                Tile {
                    width: parent.tileW
                    visible: Sys.wifiRadio < 0
                    glyph: Sys.network === "ethernet" ? "" : ""
                    label: Sys.network === "ethernet" ? qsTr("Ethernet") : qsTr("No internet")
                    active: Sys.network !== "none"
                    onToggled: Backend.openSettings("network")
                    onMore: Backend.openSettings("network")
                }
                Tile {
                    width: parent.tileW
                    enabledTile: Sys.bluetooth >= 0
                    glyph: ""
                    label: qsTr("Bluetooth")
                    active: Sys.bluetooth === 1
                    onToggled: Sys.setBluetooth(!active)
                    onMore: Backend.openSettings("bluetooth")
                }
            }

            Row {
                visible: Sys.brightness >= 0
                width: parent.width
                spacing: win.px(4)
                IconButton { glyph: ""; onClicked: Backend.openSettings("display") }
                FluentSlider {
                    width: parent.width - win.px(36)
                    value: Sys.brightness
                    onMoved: (v) => Sys.setBrightness(v)
                }
            }

            Row {
                width: parent.width
                spacing: win.px(4)
                opacity: Sys.volume >= 0 ? 1 : 0.4
                IconButton { glyph: win.volumeGlyph(); onClicked: Sys.toggleMute() }
                FluentSlider {
                    width: parent.width - win.px(36) * (Sys.outputs.length > 1 ? 2 : 1)
                    value: Math.max(0, Sys.volume)
                    dim: Sys.muted
                    onMoved: (v) => Sys.setVolume(v)
                }
                IconButton {
                    visible: Sys.outputs.length > 1
                    glyph: ""
                    small: true
                    onClicked: win.page = "outputs"
                }
            }

            // Power mode, as Settings > Power has it.
            Column {
                visible: Sys.powerMode !== ""
                width: parent.width
                spacing: win.px(8)
                Caption { text: qsTr("Power mode") }
                Row {
                    width: parent.width
                    spacing: win.px(4)
                    Repeater {
                        model: [["efficiency", qsTr("Efficiency")], ["balanced", qsTr("Balanced")], ["performance", qsTr("Performance")]]
                        Segment {
                            required property var modelData
                            width: (parent.width - 2 * win.px(4)) / 3
                            text: modelData[1]
                            active: Sys.powerMode === modelData[0]
                            onClicked: Sys.setPowerMode(modelData[0])
                        }
                    }
                }
            }

            Divider {}

            Item {
                width: parent.width
                height: win.px(32)
                Pressable {
                    visible: Sys.batteryPresent
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    width: batteryRow.implicitWidth + win.px(16)
                    onClicked: Backend.openSettings("batterysaver")
                    Row {
                        id: batteryRow
                        anchors.centerIn: parent
                        spacing: win.px(8)
                        Glyph { text: win.batteryGlyph() }
                        Caption {
                            anchors.verticalCenter: parent.verticalCenter
                            text: win.batteryText()
                        }
                    }
                }
                Row {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    spacing: win.px(2)
                    // Windows' own Quick Settings, for what is not here
                    // (airplane mode, cast, accessibility...).
                    IconButton { glyph: ""; onClicked: { win.close(); Backend.openShell("quick") } }
                    IconButton { glyph: ""; onClicked: { win.close(); Backend.openSettings("") } }
                }
            }
        }

        // ── Wi-Fi ──────────────────────────────────────────────────
        Column {
            id: wifiPage
            width: parent.width
            visible: win.page === "wifi"
            spacing: win.px(8)

            PageHeader {
                id: wifiHeader
                title: qsTr("Wi-Fi")
                Switch {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    active: Sys.wifiRadio === 1
                    onClicked: Sys.setWifiRadio(!active)
                }
            }

            Caption {
                visible: Sys.wifiRadio !== 1 || networks.count === 0
                topPadding: win.px(8); bottomPadding: win.px(8)
                text: Sys.wifiRadio !== 1 ? qsTr("Wi-Fi is turned off") : qsTr("Looking for networks...")
            }

            // Scrolls once the list is longer than the screen has room for
            // (eight networks and a password at 175% on a 1080p screen).
            Flickable {
                id: netList
                // What the rest of the page takes: header, divider, link and
                // the gaps between them.
                readonly property real room: win.work
                    ? win.work.y + win.work.h - win.y - win.px(32 + 12)
                      - wifiHeader.height - wifiLink.height - 1 - 3 * wifiPage.spacing
                    : contentHeight
                width: parent.width
                height: Math.min(contentHeight, Math.max(win.px(96), room))
                visible: Sys.wifiRadio === 1
                contentHeight: netColumn.implicitHeight
                interactive: contentHeight > height
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                // Brings a row that just opened (its password or its
                // disconnect) fully into view.
                function reveal(top, h) {
                    Qt.callLater(function() {
                        var bottom = Math.min(top + h, contentHeight)
                        if (top < contentY) contentY = top
                        else if (bottom > contentY + height) contentY = Math.min(top, bottom - height)
                    })
                }

                Column {
                    id: netColumn
                    width: netList.width
                    spacing: win.px(2)
                    Repeater {
                        model: networks
                        NetworkRow { required property var model; net: model }
                    }
                }
            }

            Divider {}
            LinkButton { id: wifiLink; text: qsTr("More Wi-Fi settings"); onClicked: { win.close(); Backend.openSettings("network-wifi") } }
        }

        // ── Sound output ───────────────────────────────────────────
        Column {
            id: outputsPage
            width: parent.width
            visible: win.page === "outputs"
            spacing: win.px(8)

            PageHeader { title: qsTr("Sound output") }
            Column {
                width: parent.width
                spacing: win.px(2)
                Repeater {
                    model: Sys.outputs
                    Pressable {
                        required property var modelData
                        width: parent.width
                        height: win.px(40)
                        selected: modelData.current
                        onClicked: Sys.setOutput(modelData.id)
                        Glyph { x: win.px(12); text: "" }
                        Text {
                            x: win.px(44)
                            width: parent.width - x - win.px(36)
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.name
                            elide: Text.ElideRight
                            font.family: Theme.fontSans
                            font.pixelSize: win.px(13)
                            color: Theme.shell.winText
                        }
                        Glyph {
                            visible: modelData.current
                            anchors { right: parent.right; rightMargin: win.px(12) }
                            text: ""
                            font.pixelSize: win.px(12)
                        }
                    }
                }
            }
            Divider {}
            LinkButton { text: qsTr("More volume settings"); onClicked: { win.close(); Backend.openSettings("sound") } }
        }
    }

    // ── Helpers ────────────────────────────────────────────────────

    function volumeGlyph() {
        var v = Sys.volume
        if (Sys.muted || v < 0) return ""
        return v === 0 ? "" : v < 34 ? "" : v < 67 ? "" : ""
    }
    function batteryGlyph() {
        var i = Math.max(0, Math.min(10, Math.round(Sys.batteryPercent / 10)))
        return String.fromCharCode((Sys.charging || Sys.pluggedIn ? 0xEBAB : 0xEBA0) + i)   // as the rail's
    }
    // The battery line, one whole text per case for the translator.
    function batteryText() {
        var p = Sys.batteryPercent
        if (Sys.charging) return qsTr("%1%  ·  Charging").arg(p)
        if (Sys.pluggedIn) return qsTr("%1%  ·  Plugged in").arg(p)
        var m = Sys.batteryMinutes
        if (m < 0) return p + "%"
        if (m >= 60) return qsTr("%1%  ·  %2 h %3 min left").arg(p).arg(Math.floor(m / 60)).arg(m % 60)
        return qsTr("%1%  ·  %2 min left").arg(p).arg(m)
    }
    function signalGlyph(s) {
        return s >= 75 ? "" : s >= 50 ? "" : s >= 25 ? "" : ""
    }

    // ── Components ─────────────────────────────────────────────────
    component Glyph: Text {
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        font.family: Theme.fontIcons
        font.pixelSize: win.px(16)
        color: Theme.shell.winText
    }

    component Caption: Text {
        font.family: Theme.fontSans
        font.pixelSize: win.px(12)
        color: Theme.shell.winTextSecond
    }

    component Divider: Rectangle {
        width: parent ? parent.width : 0
        height: 1
        color: Theme.shell.winDivider
    }

    // A control's fill: the accent when it is on, a faint one when off,
    // each Fluent's hover shade under the pointer.
    component Fill: Rectangle {
        property bool on
        property bool hot
        anchors.fill: parent
        radius: win.px(Theme.radiusControl)
        color: on ? (hot ? Theme.shell.accentHover : Theme.shell.accent)
                  : (hot ? Theme.shell.controlFillHover : Theme.shell.controlFill)
        border.width: on ? 0 : 1
        border.color: Theme.shell.controlStroke
        Behavior on color { ColorAnimation { duration: Theme.durFast } }
    }

    // A surface that answers the pointer the Fluent way: no fill at rest, a
    // faint one on hover, fainter while pressed.
    component Pressable: Item {
        id: p
        signal clicked()
        property bool selected: false
        property alias hovered: pma.containsMouse
        height: win.px(36)
        Rectangle {
            anchors.fill: parent
            radius: win.px(Theme.radiusControl)
            color: pma.pressed ? Theme.shell.winPressed : pma.containsMouse || p.selected ? Theme.shell.winHover : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.durFast } }
        }
        MouseArea { id: pma; anchors.fill: parent; hoverEnabled: true; onClicked: p.clicked() }
    }

    component IconButton: Pressable {
        id: ib
        property string glyph
        property bool small: false
        width: win.px(32); height: win.px(32)
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        Glyph {
            anchors.centerIn: parent
            text: ib.glyph
            font.pixelSize: win.px(ib.small ? 12 : 16)
        }
    }

    component LinkButton: Pressable {
        id: lb
        property string text
        width: parent ? parent.width : 0
        Text {
            x: win.px(12)
            anchors.verticalCenter: parent.verticalCenter
            text: lb.text
            font.family: Theme.fontSans
            font.pixelSize: win.px(13)
            color: Theme.shell.winText
        }
        Glyph { anchors { right: parent.right; rightMargin: win.px(12) } text: ""; font.pixelSize: win.px(12) }
    }

    component PageHeader: Item {
        id: ph
        property string title
        width: parent ? parent.width : 0
        height: win.px(36)
        IconButton { glyph: ""; small: true; onClicked: { win.page = ""; win.joining = "" } }
        Text {
            x: win.px(40)
            anchors.verticalCenter: parent.verticalCenter
            text: ph.title
            font.family: Theme.fontDisplay
            font.pixelSize: win.px(15)
            font.weight: Font.DemiBold
            color: Theme.shell.winText
        }
    }

    // Quick Settings' tile: the face toggles, the chevron opens more.
    component Tile: Column {
        id: tile
        property string glyph
        property string label
        property bool active
        property bool enabledTile: true
        signal toggled()
        signal more()
        spacing: win.px(6)
        opacity: enabledTile ? 1 : 0.4

        Item {
            width: parent.width
            height: win.px(48)
            Fill { on: tile.active; hot: faceMa.containsMouse || moreMa.containsMouse }

            MouseArea {
                id: faceMa
                width: parent.width - win.px(40); height: parent.height
                hoverEnabled: true
                enabled: tile.enabledTile
                onClicked: tile.toggled()
                Text {
                    anchors.centerIn: parent
                    text: tile.glyph
                    font.family: Theme.fontIcons
                    font.pixelSize: win.px(16)
                    color: tile.active ? Theme.shell.textOnAccent : Theme.shell.winText
                }
            }
            Rectangle {
                x: faceMa.width; y: win.px(12)
                width: 1; height: parent.height - win.px(24)
                color: tile.active ? Theme.shell.dividerOnAccent : Theme.shell.winDivider
            }
            MouseArea {
                id: moreMa
                x: faceMa.width + 1
                width: parent.width - x; height: parent.height
                hoverEnabled: true
                enabled: tile.enabledTile
                onClicked: tile.more()
                Text {
                    anchors.centerIn: parent
                    text: ""
                    font.family: Theme.fontIcons
                    font.pixelSize: win.px(12)
                    color: tile.active ? Theme.shell.textOnAccent : Theme.shell.winText
                }
            }
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: tile.label
            elide: Text.ElideRight
            font.family: Theme.fontSans
            font.pixelSize: win.px(12)
            color: Theme.shell.winText
        }
    }

    // Fluent's slider: a thin track, the accent up to the thumb, and the
    // thumb's accent dot that grows under the pointer. The thumb follows the
    // hand, not `value`, while dragging or turning the wheel and for a
    // moment after: the value comes back from Windows a beat later
    // (brightness from WMI, tens of milliseconds), and would pull the thumb
    // back meanwhile.
    component FluentSlider: Item {
        id: sl
        property real value
        property bool dim: false
        property real local: 0
        readonly property real shown: drag.pressed || settle.running ? local : value
        signal moved(int v)
        height: win.px(32)
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined

        function at(mx) { return Math.max(0, Math.min(100, (mx - track.x) / track.width * 100)) }

        Timer { id: settle; interval: 600 }

        Rectangle {
            id: track
            x: win.px(10); width: parent.width - win.px(20)
            height: win.px(4); radius: height / 2
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.shell.controlStrongFill
        }
        Rectangle {
            x: track.x; width: track.width * sl.shown / 100
            height: track.height; radius: track.radius
            anchors.verticalCenter: parent.verticalCenter
            color: sl.dim ? Theme.shell.winTextThird : Theme.shell.accent
        }
        Rectangle {
            width: win.px(20); height: width; radius: width / 2
            x: track.x + track.width * sl.shown / 100 - width / 2
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.shell.controlSolid
            border.width: 1; border.color: Theme.shell.controlSolidStroke
            Rectangle {
                anchors.centerIn: parent
                width: win.px(drag.pressed ? 10 : drag.containsMouse ? 14 : 12); height: width; radius: width / 2
                color: sl.dim ? Theme.shell.winTextThird : Theme.shell.accent
                Behavior on width { NumberAnimation { duration: Theme.durFast } }
            }
        }
        MouseArea {
            id: drag
            anchors.fill: parent
            hoverEnabled: true
            onPressed: (m) => { sl.local = sl.at(m.x); sl.moved(Math.round(sl.local)) }
            onPositionChanged: (m) => {
                if (!pressed) return
                var v = sl.at(m.x)
                if (Math.round(v) !== Math.round(sl.local)) sl.moved(Math.round(v))
                sl.local = v
            }
            onReleased: settle.restart()
            onWheel: (w) => {
                if (!w.angleDelta.y) return
                var base = settle.running ? sl.local : sl.value
                sl.local = Math.max(0, Math.min(100, Math.round(base) + (w.angleDelta.y > 0 ? 2 : -2)))
                settle.restart()
                sl.moved(sl.local)
            }
        }
    }

    component Segment: Pressable {
        id: seg
        property string text
        property bool active
        height: win.px(32)
        Fill { on: seg.active; hot: seg.hovered }
        // A longer word (a translation) is drawn smaller, then cut, rather
        // than over the button beside it.
        Text {
            anchors.centerIn: parent
            width: parent.width - win.px(8)
            horizontalAlignment: Text.AlignHCenter
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: win.px(9)
            elide: Text.ElideRight
            text: seg.text
            font.family: Theme.fontSans
            font.pixelSize: win.px(12)
            font.weight: seg.active ? Font.DemiBold : Font.Normal
            color: seg.active ? Theme.shell.textOnAccent : Theme.shell.winText
        }
    }

    // Fluent's toggle switch.
    component Switch: Item {
        id: sw
        property bool active
        signal clicked()
        width: win.px(40); height: win.px(20)
        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: sw.active ? Theme.shell.accent : "transparent"
            border.width: sw.active ? 0 : 1
            border.color: Theme.shell.winTextSecond
            Rectangle {
                width: win.px(swMa.pressed ? 14 : 12); height: win.px(12); radius: height / 2
                anchors.verticalCenter: parent.verticalCenter
                x: sw.active ? parent.width - width - win.px(4) : win.px(4)
                color: sw.active ? Theme.shell.textOnAccent : Theme.shell.winTextSecond
                Behavior on x { NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
            }
        }
        MouseArea { id: swMa; anchors.fill: parent; onClicked: sw.clicked() }
    }

    // One network: a click joins it (a password asked for first if it is
    // new and locked); the connected one offers to disconnect. `net` is
    // the row's model entry: ssid, strength, secure, known, connected,
    // joinable.
    component NetworkRow: Column {
        id: row
        property var net
        readonly property bool asking: win.joining === net.ssid
        readonly property bool busy: Sys.connecting === net.ssid
        width: parent ? parent.width : 0

        // The row outlives a rescan, so a password is dropped here once the
        // row stops asking for it (another row, the panel closing).
        onAskingChanged: {
            if (!asking) { password.text = ""; return }
            netList.reveal(y, win.px(48) + (net.connected ? win.px(44) : win.px(84)))
            if (!net.connected) Qt.callLater(function() { win.takeKeys(password) })
        }

        Connections {
            target: Sys
            // A refused password is selected, so typing replaces it.
            function onWifiResult(ssid, ok) {
                if (!ok && row.asking && ssid === row.net.ssid) { password.selectAll(); password.forceActiveFocus() }
            }
        }

        Pressable {
            width: parent.width
            height: win.px(48)
            selected: row.net.connected || row.asking
            onClicked: {
                win.failed = ""
                if (row.net.connected || (row.net.joinable && !row.net.known && row.net.secure))
                    win.joining = row.asking ? "" : row.net.ssid
                else if (row.net.joinable) Sys.connectWifi(row.net.ssid)
                else { win.close(); Backend.openSettings("network-wifi") }
            }
            Glyph { x: win.px(12); text: win.signalGlyph(row.net.strength) }
            Glyph {
                visible: row.net.secure
                x: win.px(22); y: win.px(26)
                anchors.verticalCenter: undefined
                text: ""
                font.pixelSize: win.px(9)
            }
            Column {
                x: win.px(44)
                width: parent.width - x - win.px(12)
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    width: parent.width
                    text: row.net.ssid
                    elide: Text.ElideRight
                    font.family: Theme.fontSans
                    font.pixelSize: win.px(13)
                    color: Theme.shell.winText
                }
                Caption {
                    text: row.busy ? qsTr("Connecting...")
                        : win.failed === row.net.ssid ? qsTr("Couldn't connect")
                        : row.net.connected ? (row.net.secure ? qsTr("Connected, secured") : qsTr("Connected"))
                        : row.net.secure ? qsTr("Secured") : qsTr("Open", "network without a password")
                }
            }
        }

        // The connected network: disconnect.
        Item {
            visible: row.asking && row.net.connected
            width: parent.width
            height: visible ? win.px(44) : 0
            ActionButton {
                anchors { right: parent.right; rightMargin: win.px(4); verticalCenter: parent.verticalCenter }
                text: qsTr("Disconnect")
                onClicked: { win.joining = ""; Sys.disconnectWifi() }
            }
        }

        // A new locked network: its password. A pre-shared key is 8 to 63
        // characters, so neither Enter nor Connect sends a shorter one.
        Item {
            id: ask
            visible: row.asking && !row.net.connected
            width: parent.width
            height: visible ? win.px(84) : 0
            readonly property bool ready: password.text.length >= 8 && !row.busy
            Rectangle {
                x: win.px(4); y: win.px(4)
                width: parent.width - win.px(8); height: win.px(32)
                radius: win.px(Theme.radiusControl)
                color: password.activeFocus ? Theme.shell.controlFillActive : Theme.shell.controlFill
                border.width: 1
                border.color: Theme.shell.controlStroke
                Rectangle {
                    visible: password.activeFocus
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                    height: win.px(2)
                    color: Theme.shell.accent
                }
                TextInput {
                    id: password
                    anchors { fill: parent; leftMargin: win.px(10); rightMargin: win.px(10) }
                    verticalAlignment: TextInput.AlignVCenter
                    echoMode: TextInput.Password
                    maximumLength: 63
                    font.family: Theme.fontSans
                    font.pixelSize: win.px(13)
                    color: Theme.shell.winText
                    selectionColor: Theme.shell.accent
                    selectedTextColor: Theme.shell.textOnAccent
                    selectByMouse: true
                    clip: true
                    onAccepted: if (ask.ready) Sys.connectWifi(row.net.ssid, text)
                    Keys.onEscapePressed: win.close()
                    Text {
                        visible: !password.text.length
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("Password")
                        font: password.font
                        color: Theme.shell.winTextThird
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.IBeamCursor
                        onPressed: (m) => { win.takeKeys(password); m.accepted = false }
                    }
                }
            }
            ActionButton {
                anchors { right: parent.right; rightMargin: win.px(4); bottom: parent.bottom; bottomMargin: win.px(4) }
                text: qsTr("Connect")
                accent: true
                enabled: ask.ready
                onClicked: Sys.connectWifi(row.net.ssid, password.text)
            }
        }
    }

    component ActionButton: Item {
        id: ab
        property string text
        property bool accent: false
        signal clicked()
        width: Math.max(win.px(96), label.implicitWidth + win.px(24))
        height: win.px(32)
        opacity: enabled ? 1 : 0.5
        Fill { on: ab.accent; hot: abMa.containsMouse }
        Text {
            id: label
            anchors.centerIn: parent
            text: ab.text
            font.family: Theme.fontSans
            font.pixelSize: win.px(13)
            color: ab.accent ? Theme.shell.textOnAccent : Theme.shell.winText
        }
        MouseArea { id: abMa; anchors.fill: parent; hoverEnabled: true; onClicked: ab.clicked() }
    }
}
