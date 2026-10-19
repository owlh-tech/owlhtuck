import QtQuick

// A WinUI 3 slider with its value to the right (Settings' style): a 4 px
// track, a 20 px thumb whose accent centre grows under the pointer and
// shrinks while pressed. `value` is bound by the owner. A drag shows its own
// value and hands it on (`moved`) at most every 150 ms and on release, so a
// setting that relays the screen out isn't asked to on every pixel. Arrow
// keys step, Page Up / Down take ten steps, Home and End the ends.
Item {
    id: s
    property real from: 0
    property real to: 1
    property real stepSize: 0.01
    property real value: 0
    property var format: function(v) { return "" + v }
    signal moved(real value)

    function px(v) { return Math.round(v * Theme.appScale) }
    function _snap(v) {
        v = from + Math.round((Math.max(from, Math.min(to, v)) - from) / stepSize) * stepSize
        return +Math.max(from, Math.min(to, v)).toFixed(6)
    }
    function _at(x) { return _snap(from + (x - thumb.width / 2) / (track.width - thumb.width) * (to - from)) }
    function _send(v) { if (v !== _sent) { _sent = v; moved(v) } }
    function _key(steps) {
        if (!enabled) return
        var v = _snap((_dragging ? _local : value) + steps * stepSize)
        _sent = value
        _send(v)
    }

    property bool _dragging: false
    property real _local: 0
    property real _sent: NaN
    readonly property real shown: _dragging ? _local : value
    readonly property real _frac: to > from ? (Math.max(from, Math.min(to, shown)) - from) / (to - from) : 0

    implicitWidth: px(150) + px(12) + px(52)
    implicitHeight: px(32)
    activeFocusOnTab: enabled
    Accessible.role: Accessible.Slider
    Accessible.name: format(shown)

    Keys.onLeftPressed: _key(-1)
    Keys.onDownPressed: _key(-1)
    Keys.onRightPressed: _key(1)
    Keys.onUpPressed: _key(1)
    Keys.onPressed: (e) => {
        if (e.key === Qt.Key_PageUp) _key(10)
        else if (e.key === Qt.Key_PageDown) _key(-10)
        else if (e.key === Qt.Key_Home) _key(-1e9)
        else if (e.key === Qt.Key_End) _key(1e9)
        else return
        e.accepted = true
    }

    Timer {
        id: throttle
        interval: 150
        repeat: true
        running: s._dragging
        onTriggered: s._send(s._local)
    }

    Item {
        id: track
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: s.px(150)
        height: s.px(20)

        // The rail, then the part up to the thumb in the accent.
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            x: thumb.width / 2
            width: parent.width - thumb.width
            height: s.px(4)
            radius: height / 2
            color: s.enabled ? Theme.app.controlStrongFill : Theme.app.controlStrongFillDisabled
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            x: thumb.width / 2
            width: thumb.x
            height: s.px(4)
            radius: height / 2
            color: s.enabled ? Theme.app.accent : Theme.app.accentDisabled
        }

        Rectangle {
            id: thumb
            width: s.px(20)
            height: width
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            x: s._frac * (parent.width - width)
            color: Theme.app.controlSolid
            border.width: Math.max(1, s.px(1))
            border.color: Theme.app.controlSolidStroke
            Rectangle {
                property real d: s.px(!s.enabled ? 12 : area.pressed ? 10 : area.containsMouse ? 14 : 12)
                anchors.centerIn: parent
                width: d
                height: d
                radius: d / 2
                color: s.enabled ? Theme.app.accent : Theme.app.accentDisabled
                Behavior on d { enabled: Theme.appMotion; NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
            }
        }

        MouseArea {
            id: area
            anchors.fill: parent
            anchors.topMargin: -s.px(6)
            anchors.bottomMargin: -s.px(6)
            hoverEnabled: true
            enabled: s.enabled
            preventStealing: true
            onPressed: (m) => {
                ring.byMouse()
                s.forceActiveFocus(Qt.MouseFocusReason)
                s._local = s._at(m.x)
                s._sent = s.value
                s._dragging = true
            }
            onPositionChanged: (m) => { if (s._dragging) s._local = s._at(m.x) }
            onReleased: { s._send(s._local); s._dragging = false }
            onCanceled: { s._send(s._local); s._dragging = false }
        }
    }

    Text {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: s.px(52)
        horizontalAlignment: Text.AlignRight
        text: s.format(s.shown)
        font.family: Theme.fontSans
        font.pixelSize: s.px(14)
        font.features: { "tnum": 1 }
        color: s.enabled ? Theme.app.winTextSecond : Theme.app.textDisabled
    }

    FocusRing { id: ring; anchors.fill: track; radius: 10 }
}
