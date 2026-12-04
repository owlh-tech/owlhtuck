pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window

// One per monitor, under every window (Backend keeps it at the bottom of the
// z-order), click-through and never activated. It draws what tuck draws on
// its Bottom layer:
//   · the hairline around the stage, on every monitor tuck runs on: its
//     sides step inward by that monitor's own gutter widths, and it
//     brightens for a moment when a drag crosses into or out of a gutter
//     (tuck's bar/Hairline.qml)
//   · the spines: a stash in its pile shows only a strip, and its spine is
//     the app's name running down beside that strip, between the
//     window and the hairline (tuck's bar/StashSpines.qml); with the
//     setting `stashColor` on "spine", on a solid plate of the app's colour;
//     with the setting `badges`, the app's unread count on a red badge
// The hairline is left out with the setting `hairline` off.
// A monitor tuck is switched off on has no zone, and its backdrop hides.
// Everything is drawn at this monitor's own scale (zone.scale).
Window {
    id: win
    required property var service
    required property var mon

    readonly property var zone: { service.zones; return service.zoneById(mon.id) }

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowTransparentForInput | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    x: mon.x
    y: mon.y
    width: mon.w
    height: mon.h
    visible: service.enabled && zone !== null

    Component.onCompleted: Backend.initOverlay(win, true)

    function px(v) { return zone ? service.zonePx(zone, v) : service.px(v) }
    readonly property int spineW: zone ? zone.spineW : service.spineW
    readonly property int castGap: zone ? zone.castGap : service.castGap
    readonly property real ox: mon.x
    readonly property real oy: mon.y

    // ── Hairline ───────────────────────────────────────────────────
    // A drag crossing the stage edge brightens the line one step: the
    // confirmation that letting go here will stash (or unstash).
    property bool flash: false
    property int crossings: service.crossings
    onCrossingsChanged: if (service.crossingMonitor === mon.id) { flash = true; flashT.restart() }
    Timer { id: flashT; interval: Theme.durSlow; onTriggered: win.flash = false }

    readonly property var hair: zone ? service.hairlineRect(zone) : null
    readonly property int stageTop: hair ? hair.y - oy : 0
    readonly property int stageBottom: hair ? hair.y + hair.h - oy : 0

    Rectangle {
        visible: win.zone !== null && win.service.hairline
        x: win.zone ? win.zone.fl - win.ox : 0
        width: win.zone ? win.zone.fr - win.zone.fl : 0
        y: win.stageTop
        height: win.stageBottom - win.stageTop
        Behavior on x     { NumberAnimation { duration: Theme.durLong; easing.type: Easing.InOutCubic } }
        Behavior on width { NumberAnimation { duration: Theme.durLong; easing.type: Easing.InOutCubic } }
        color: "transparent"
        border.color: win.flash ? Theme.shell.borderStrong : Theme.shell.border
        Behavior on border.color { ColorAnimation { duration: win.flash ? Theme.durFast : Theme.durSlow } }
        border.width: 1
        radius: win.px(Theme.radiusHairline)
    }

    // ── Spines ─────────────────────────────────────────────────────
    // StashService._pile decides every spine's run; this only draws it.
    // Keyed by address so a spine keeps its delegate (and its animations)
    // while its run changes.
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
            if (row.title !== (sp.title || "")) rows.setProperty(j, "title", sp.title || "")
            if (row.badge !== (sp.badge || "")) rows.setProperty(j, "badge", sp.badge || "")
            if (row.tint !== sp.color) rows.setProperty(j, "tint", sp.color)
        }
        for (var k = 0; k < mine.length; k++) {
            var m = mine[k]
            if (!have[m.addr]) rows.append({ addr: m.addr, name: m.name, title: m.title || "", badge: m.badge || "", tint: m.color || "", side: m.side, edge: m.edge, sy: m.y, sh: m.h })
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
        // The window's title after the name ("" for none: setting
        // spineTitles), lighter, and the first to be cut short.
        required property string title
        // The app's unread count ("" for none: setting badges), on a red
        // badge at the spine's top corner toward the stage.
        required property string badge
        // "" (the plain plate) or the app's colour, "#rrggbb": then the plate
        // is that colour, solid, and the name black or white, whichever
        // stands out more against it (WCAG contrast).
        required property string tint
        readonly property bool tinted: tint !== ""
        readonly property color tintColor: tinted ? tint : "transparent"
        readonly property real tintLum: {
            function lin(v) { return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(tintColor.r) + 0.7152 * lin(tintColor.g) + 0.0722 * lin(tintColor.b)
        }
        required property string side
        required property real edge
        required property real sy
        required property real sh

        readonly property bool onLeft: side === "left"
        readonly property bool formed: { win.service.revision; return !win.service.isPeeking(addr) }
        readonly property var bez: Theme.stashCurve
        readonly property int dur: win.service.motionMs

        x: (onLeft ? edge + win.castGap : edge - win.castGap - win.spineW) - win.ox
        y: sy - win.oy
        width: win.spineW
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
                                        + (title !== "" ? row.spacing + titleText.implicitWidth : 0)
        Rectangle {
            id: plate
            width: parent.width
            height: Math.round(Math.min(parent.height, sp.textLen))
            radius: width / 2
            color: sp.tinted ? sp.tintColor : Theme.shell.plate
        }

        // Laid out horizontally into a texture, then the texture is turned a
        // quarter clockwise so it reads top to bottom. Turning the text
        // itself rendered every glyph on its own pixel grid and left them
        // blotchy; a quarter turn of a pixel-aligned texture is exact. The
        // turn is about the top-left corner, then shifted back by the plate's
        // width, so everything stays on whole pixels.
        Item {
            id: letters
            width: plate.height; height: plate.width
            layer.enabled: true
            layer.smooth: false
            transform: [
                Rotation { angle: 90 },
                Translate { x: plate.width }
            ]
            Row {
                id: row
                width: letters.width; height: letters.height
                spacing: win.px(6)
                leftPadding: sp.padEnd
                Text {
                    id: nameText
                    y: Math.round((row.height - height) / 2)
                    text: sp.name
                    font.family: Theme.fontSans
                    font.pixelSize: win.px(Theme.sizeCaption)
                    font.weight: Theme.weightMedium
                    color: !sp.tinted ? Theme.shell.textPrimary : sp.tintLum > 0.179 ? "#000000" : "#ffffff"
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, Math.max(0, row.width - 2 * sp.padEnd))
                }
                Text {
                    id: titleText
                    // What is left after the name; hidden when that isn't
                    // room for a few letters.
                    readonly property real room: row.width - 2 * sp.padEnd - nameText.width - row.spacing
                    visible: sp.title !== "" && room >= win.px(24)
                    y: Math.round((row.height - height) / 2)
                    text: sp.title
                    font.family: Theme.fontSans
                    font.pixelSize: win.px(Theme.sizeCaption)
                    color: nameText.color
                    opacity: 0.65
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, Math.max(0, room))
                }
            }
        }

        // The unread count, as on the Mac: a red pill (round for one digit)
        // centred on the plate's top corner toward the stage, half over it,
        // so the spine itself keeps its place and length.
        Rectangle {
            id: badgePill
            visible: sp.badge !== ""
            readonly property real cx: sp.onLeft ? plate.width - 1 : 1
            height: win.px(16)
            width: Math.max(height, Math.ceil(badgeText.implicitWidth) + win.px(8))
            radius: height / 2
            x: Math.round(cx - width / 2)
            y: Math.round(1 - height / 2)
            color: "#d13438"
            Text {
                id: badgeText
                anchors.centerIn: parent
                text: sp.badge
                color: "#ffffff"
                font.family: Theme.fontSans
                font.pixelSize: win.px(10)
                font.weight: Font.Bold
            }
        }
    }
}
