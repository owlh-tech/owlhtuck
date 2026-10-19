import QtQuick

// Fluent's keyboard focus visual: a 2 px outer and 1 px inner stroke, 3 px
// outside the control. Shown only when focus came from the keyboard, as in
// WinUI: a control the pointer pressed calls byMouse() and stays plain until
// it loses focus.
Item {
    id: ring
    property real radius: 4          // the control's own, logical px
    property bool _mouse: false

    function px(v) { return Math.round(v * Theme.appScale) }
    function byMouse() { _mouse = true }

    anchors.fill: parent
    anchors.margins: -px(3)
    visible: parent && parent.activeFocus && !_mouse
    z: 10

    Connections {
        target: ring.parent
        function onActiveFocusChanged() { if (!ring.parent.activeFocus) ring._mouse = false }
    }

    Rectangle {
        anchors.fill: parent
        radius: ring.px(ring.radius + 3)
        color: "transparent"
        border.width: ring.px(2)
        border.color: Theme.app.focusOuter
    }
    Rectangle {
        anchors.fill: parent
        anchors.margins: ring.px(2)
        radius: ring.px(ring.radius + 1)
        color: "transparent"
        border.width: Math.max(1, ring.px(1))
        border.color: Theme.app.focusInner
    }
}
