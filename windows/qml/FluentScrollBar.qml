import QtQuick

// Settings' thin overlay scrollbar: a 2 px line while the page moves or the
// pointer is on it, a 6 px bar to drag when the pointer comes close, gone
// again after a moment. It sits over the page's right edge.
Item {
    id: bar
    required property Flickable flick
    function px(v) { return Math.round(v * Theme.appScale) }
    // The pointer moved over the page: show the line for a while.
    function poke() { recent.restart() }

    readonly property bool wide: hover.hovered || drag.pressed
    readonly property bool active: flick.moving || wide || recent.running
    readonly property real track: height - px(8)
    readonly property real ratio: flick.contentHeight > 0 ? Math.min(1, flick.height / flick.contentHeight) : 1
    readonly property real thumbH: Math.max(px(32), track * ratio)
    readonly property real maxY: Math.max(1, flick.contentHeight - flick.height)

    width: px(16)
    visible: ratio < 1
    z: 5

    Timer { id: recent; interval: 1500 }

    HoverHandler { id: hover }

    Rectangle {
        id: thumb
        x: parent.width - width - bar.px(bar.wide ? 4 : 5)
        y: bar.px(4) + (bar.track - bar.thumbH) * Math.max(0, Math.min(1, bar.flick.contentY / bar.maxY))
        width: bar.px(bar.wide ? 6 : 2)
        height: bar.thumbH
        radius: width / 2
        color: Theme.app.controlStrongFill
        opacity: bar.active ? 1 : 0
        Behavior on opacity { enabled: Theme.appMotion; NumberAnimation { duration: Theme.durSlow } }
        Behavior on width { enabled: Theme.appMotion; NumberAnimation { duration: Theme.durFast } }
    }

    MouseArea {
        id: drag
        anchors.fill: parent
        preventStealing: true
        property real grab: -1
        onPressed: (m) => {
            if (m.y >= thumb.y && m.y < thumb.y + thumb.height) { grab = m.y - thumb.y; return }
            // On the track: a page that way.
            grab = -1
            var d = m.y < thumb.y ? -bar.flick.height : bar.flick.height
            bar.flick.contentY = Math.max(0, Math.min(bar.maxY, bar.flick.contentY + d))
        }
        onPositionChanged: (m) => {
            if (grab < 0) return
            var f = (m.y - grab - bar.px(4)) / Math.max(1, bar.track - bar.thumbH)
            bar.flick.contentY = Math.max(0, Math.min(1, f)) * bar.maxY
        }
        onReleased: grab = -1
    }
}
