import QtQuick

// A WinUI 3 toggle switch with its "On" / "Off" to the left, as Settings
// shows it: a 40 x 20 track, a 12 px knob that grows to 14 under the pointer
// and stretches while pressed. `checked` is bound by the owner; a click or
// Space only asks (`toggled`), so a refused change never shows. bounce()
// shows a refused flip going over and coming back.
Item {
    id: t
    property bool checked: false
    signal toggled(bool on)

    function px(v) { return Math.round(v * Theme.appScale) }
    function bounce() { if (Theme.appMotion) { _bounced = true; bounceT.restart() } }
    function _flip() { if (enabled) toggled(!checked) }

    property bool _bounced: false
    readonly property bool _on: _bounced ? !checked : checked
    readonly property bool _down: area.pressed
    readonly property bool _hover: area.containsMouse

    implicitWidth: label.width + px(12) + track.width
    implicitHeight: px(32)
    activeFocusOnTab: enabled
    Accessible.role: Accessible.CheckBox
    Accessible.checkable: true
    Accessible.checked: checked
    Accessible.name: checked ? qsTr("On") : qsTr("Off")
    Accessible.onToggleAction: _flip()

    Keys.onSpacePressed: _flip()

    Timer { id: bounceT; interval: Theme.durFast + 60; onTriggered: t._bounced = false }

    Text {
        id: label
        anchors.verticalCenter: parent.verticalCenter
        // As wide as the wider word, so the switch never moves.
        width: Math.max(onM.advanceWidth, offM.advanceWidth)
        horizontalAlignment: Text.AlignRight
        text: t._on ? qsTr("On") : qsTr("Off")
        font.family: Theme.fontSans
        font.pixelSize: t.px(14)
        color: t.enabled ? Theme.app.winText : Theme.app.textDisabled
        TextMetrics { id: onM; font: label.font; text: qsTr("On") }
        TextMetrics { id: offM; font: label.font; text: qsTr("Off") }
    }

    Rectangle {
        id: track
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: t.px(40)
        height: t.px(20)
        radius: height / 2
        readonly property var p: Theme.app
        color: t._on ? (!t.enabled ? p.accentDisabled : t._down ? p.accentPressed : t._hover ? p.accentHover : p.accent)
                     : (!t.enabled ? "transparent" : t._down ? p.controlAltFillPressed
                        : t._hover ? p.controlAltFillHover : p.controlAltFill)
        border.width: t._on ? 0 : Math.max(1, t.px(1))
        border.color: t.enabled ? p.controlStrongStroke : p.controlStrongStrokeDisabled
        Behavior on color { enabled: Theme.appMotion; ColorAnimation { duration: Theme.durFast } }

        Rectangle {
            id: knob
            readonly property real w: t.px(t._down && t.enabled ? 17 : t._hover && t.enabled ? 14 : 12)
            readonly property real h: t.px(t._down && t.enabled ? 14 : t._hover && t.enabled ? 14 : 12)
            width: w
            height: h
            radius: h / 2
            anchors.verticalCenter: parent.verticalCenter
            // Centred 10 px in from the end it rests at, pressed or not.
            x: t._on ? parent.width - t.px(10) - (t._down ? w - h / 2 : w / 2)
                     : t.px(10) - (t._down ? h / 2 : w / 2)
            color: t._on ? (t.enabled ? Theme.app.textOnAccent : Theme.app.textOnAccentDisabled)
                         : (t.enabled ? Theme.app.winTextSecond : Theme.app.controlStrongFillDisabled)
            Behavior on x { enabled: Theme.appMotion; NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
            Behavior on width { enabled: Theme.appMotion; NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
            Behavior on height { enabled: Theme.appMotion; NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: t.enabled
        onPressed: { ring.byMouse(); t.forceActiveFocus(Qt.MouseFocusReason) }
        onClicked: t._flip()
    }

    FocusRing { id: ring; anchors.fill: track; radius: 10 }
}
