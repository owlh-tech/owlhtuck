import QtQuick
import QtQuick.Window

// One per monitor, under every window (Backend keeps it at the bottom of the
// z-order), click-through and never activated. It draws what tuck draws on
// its Bottom layer:
//   · the hairline around the stage, on the primary: its sides step inward
//     by the gutter widths, and it brightens for a moment when a drag
//     crosses into or out of a gutter (tuck's bar/Hairline.qml)
//   · the optional gutter tint
//   · the spines on compact screens: a deeply tucked window shows only a
//     strip at the screen edge, and its spine is the app's name and title
//     running down just past that strip (tuck's bar/StashSpines.qml)
Window {
    id: win
    required property var service
    required property var mon

    readonly property var zone: { service.zones; return service.zoneById(mon.id) }
    readonly property bool primary: !!mon.primary

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowTransparentForInput | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    x: mon.x
    y: mon.y
    width: mon.w
    height: mon.h
    visible: service.enabled && zone !== null

    Component.onCompleted: Backend.initOverlay(win, true)

    function px(v) { return service.px(v) }
    readonly property real ox: mon.x
    readonly property real oy: mon.y

    // ── Hairline ───────────────────────────────────────────────────
    // A drag crossing the stage edge brightens the line one step: the
    // confirmation that letting go here will stash (or unstash).
    property bool flash: false
    property int crossings: service.crossings
    onCrossingsChanged: { flash = true; flashT.restart() }
    Timer { id: flashT; interval: Theme.durSlow; onTriggered: win.flash = false }

    readonly property int stageTop: zone ? zone.uy + service.inset - oy : 0
    readonly property int stageBottom: zone ? zone.y1 + service.edgeGap - service.inset - oy : 0

    Repeater {
        model: [ { left: true }, { left: false } ]
        delegate: Rectangle {
            required property var modelData
            readonly property int g: modelData.left ? win.service.hairLeft : win.service.hairRight
            visible: opacity > 0
            opacity: win.primary && win.service.gutterTint && g > 0 ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.durLong; easing.type: Easing.InOutCubic } }
            y: win.stageTop
            height: win.stageBottom - win.stageTop
            width: Math.max(0, g - win.service.inset)
            x: !win.zone ? 0 : modelData.left ? win.zone.fl - win.service.inset - g + win.service.inset - win.ox
                                               : win.zone.fr + win.service.inset - win.ox
            radius: win.px(Theme.radiusHairline)
            color: Theme.gutterTint
        }
    }

    Rectangle {
        visible: win.primary && win.zone !== null
        x: win.zone ? win.zone.fl - win.ox : 0
        width: win.zone ? win.zone.fr - win.zone.fl : 0
        y: win.stageTop
        height: win.stageBottom - win.stageTop
        Behavior on x     { NumberAnimation { duration: Theme.durLong; easing.type: Easing.InOutCubic } }
        Behavior on width { NumberAnimation { duration: Theme.durLong; easing.type: Easing.InOutCubic } }
        color: "transparent"
        border.color: win.flash ? Theme.borderStrong : Theme.border
        Behavior on border.color { ColorAnimation { duration: win.flash ? Theme.durFast : Theme.durSlow } }
        border.width: 1
        radius: win.px(Theme.radiusHairline)
    }

    // ── Spines ─────────────────────────────────────────────────────
    // StashGeometry.tidy decides every spine's run; this only draws it.
    // Keyed by address so a spine keeps its delegate (and its animations)
    // while its run or title changes.
    ListModel { id: rows }
    readonly property var mine: win.service.spines.filter(function(sp) { return sp.monitor === win.mon.id })
    onMineChanged: _sync()
    function _sync() {
        var want = {}
        for (var i = 0; i < mine.length; i++) want[mine[i].addr] = mine[i]
        for (var r = rows.count - 1; r >= 0; r--) if (!want[rows.get(r).addr]) rows.remove(r)
        var have = {}
        for (var j = 0; j < rows.count; j++) {
            var row = rows.get(j), sp = want[row.addr]
            have[row.addr] = true
            if (row.sy !== sp.y) rows.setProperty(j, "sy", sp.y)
            if (row.sh !== sp.h) rows.setProperty(j, "sh", sp.h)
            if (row.side !== sp.side) rows.setProperty(j, "side", sp.side)
            if (row.edge !== sp.edge) rows.setProperty(j, "edge", sp.edge)
            if (row.name !== sp.name) rows.setProperty(j, "name", sp.name)
            if (row.title !== sp.title) rows.setProperty(j, "title", sp.title)
        }
        for (var k = 0; k < mine.length; k++) {
            var m = mine[k]
            if (!have[m.addr]) rows.append({ addr: m.addr, name: m.name, title: m.title, side: m.side, edge: m.edge, sy: m.y, sh: m.h })
        }
    }

    Repeater {
        model: rows
        delegate: Spine {}
    }

    component Spine: Item {
        id: sp
        required property string addr
        required property string name
        required property string title
        required property string side
        required property real edge
        required property real sy
        required property real sh

        readonly property bool onLeft: side === "left"
        readonly property bool formed: { win.service.revision; return !win.service.isPeeking(addr) }
        readonly property var bez: Theme.stashCurve
        readonly property int dur: Theme.stashMs

        x: (onLeft ? edge + win.service.castGap : edge - win.service.castGap - win.service.spineW) - win.ox
        y: sy - win.oy
        width: win.service.spineW
        height: sh
        Behavior on y      { NumberAnimation { duration: sp.dur; easing.type: Easing.BezierSpline; easing.bezierCurve: sp.bez } }
        Behavior on height { NumberAnimation { duration: sp.dur; easing.type: Easing.BezierSpline; easing.bezierCurve: sp.bez } }

        // Fades out at once as its window starts to slide in, and forms again
        // only once the window is most of the way home, drifting the last
        // few pixels out of the window's edge so it reads as coming from it.
        property real form: 0
        SequentialAnimation {
            id: formIn
            PauseAnimation { duration: Math.round(sp.dur * 0.6) }
            NumberAnimation { target: sp; property: "form"; to: 1; duration: sp.dur
                              easing.type: Easing.BezierSpline; easing.bezierCurve: sp.bez }
        }
        NumberAnimation { id: formOut; target: sp; property: "form"; to: 0; duration: Math.round(sp.dur * 0.35)
                          easing.type: Easing.BezierSpline; easing.bezierCurve: sp.bez }
        function _reform() {
            if (formed) { formOut.stop(); formIn.restart() }
            else { formIn.stop(); formOut.restart() }
        }
        onFormedChanged: _reform()
        Component.onCompleted: _reform()
        opacity: form
        transform: Translate { x: (1 - sp.form) * (sp.onLeft ? -4 : 4) }

        // A quiet capsule behind the name, just long enough for it: there
        // for legibility over a busy wallpaper, not as a container.
        readonly property int padEnd: win.px(8)
        readonly property real textLen: padEnd * 2 + nameText.implicitWidth
                                        + (sp.title !== "" ? row.spacing + titleText.implicitWidth : 0)
        Rectangle {
            id: plate
            width: parent.width
            height: Math.min(parent.height, sp.textLen)
            radius: width / 2
            color: Theme.plate
        }

        Item {
            id: letters
            width: plate.width; height: plate.height
            Row {
                id: row
                // Laid out horizontally, then turned a quarter clockwise so
                // it reads top to bottom.
                width: letters.height; height: letters.width
                anchors.centerIn: parent
                rotation: 90
                spacing: win.px(6)
                leftPadding: sp.padEnd
                Text {
                    id: nameText
                    anchors.verticalCenter: parent.verticalCenter
                    text: sp.name
                    font.family: Theme.fontSans
                    font.pixelSize: win.px(Theme.sizeCaption)
                    font.weight: Theme.weightMedium
                    color: Theme.textPrimary
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, Math.max(0, row.width - 2 * sp.padEnd))
                }
                Text {
                    id: titleText
                    anchors.verticalCenter: parent.verticalCenter
                    visible: width > win.px(24)
                    text: sp.title
                    font.family: Theme.fontSans
                    font.pixelSize: win.px(Theme.sizeCaption)
                    color: Theme.textTertiary
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, Math.max(0, row.width - 2 * sp.padEnd - nameText.width - row.spacing))
                }
            }
        }
    }
}
