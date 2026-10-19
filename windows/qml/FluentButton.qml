import QtQuick

// A WinUI 3 button, standard or accent: 32 px high, 4 px corners, 12 px
// either side of the label. The edge is a little stronger at the bottom on
// light and at the top on dark, as Fluent's elevation border is.
Item {
    id: b
    property string text: ""
    property bool accent: false
    signal clicked()
    // The last click came from the pointer, not the keys: a menu it opens
    // highlights nothing, and focus coming back shows no ring.
    property bool viaMouse: false

    function px(v) { return Math.round(v * Theme.appScale) }
    function _key() { if (enabled) { viaMouse = false; clicked() } }
    function focusBack(byMouse) { if (byMouse) ring.byMouse(); forceActiveFocus() }
    readonly property bool _down: area.pressed && area.containsMouse

    implicitWidth: Math.max(px(64), label.implicitWidth + px(24))
    implicitHeight: px(32)
    activeFocusOnTab: enabled
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: _key()

    Keys.onSpacePressed: _key()
    Keys.onReturnPressed: _key()
    Keys.onEnterPressed: _key()

    Rectangle {
        id: bg
        anchors.fill: parent
        radius: b.px(Theme.radiusControl)
        readonly property var p: Theme.app
        color: b.accent ? (!b.enabled ? p.accentDisabled : b._down ? p.accentPressed
                           : area.containsMouse ? p.accentHover : p.accent)
                        : (!b.enabled ? p.controlFillDisabled : b._down ? p.controlFillActive
                           : area.containsMouse ? p.controlFillHover : p.controlFill)
        border.width: b.accent ? 0 : Math.max(1, b.px(1))
        border.color: Theme.app.controlStroke
    }
    // The stronger edge, inside the corners.
    Rectangle {
        visible: b.enabled && !b._down
        x: bg.radius; width: parent.width - 2 * bg.radius
        height: Math.max(1, b.px(1))
        y: b.accent || Theme.app.light ? parent.height - height : 0
        color: b.accent ? Theme.app.accentStrokeBottom : Theme.app.controlStrokeSecondary
    }

    Text {
        id: label
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -b.px(1) / 2
        text: b.text
        font.family: Theme.fontSans
        font.pixelSize: b.px(14)
        color: b.accent ? (!b.enabled ? Theme.app.textOnAccentDisabled : b._down ? Theme.app.textOnAccentPressed
                                                                                : Theme.app.textOnAccent)
                        : (!b.enabled ? Theme.app.textDisabled : b._down ? Theme.app.winTextSecond : Theme.app.winText)
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: b.enabled
        onPressed: { ring.byMouse(); b.forceActiveFocus(Qt.MouseFocusReason) }
        onClicked: { b.viaMouse = true; b.clicked() }
    }

    FocusRing { id: ring }
}
