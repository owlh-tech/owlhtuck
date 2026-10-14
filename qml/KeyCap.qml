import QtQuick

// A key or a chord as a small keycap: "Ctrl Shift Space".
Rectangle {
    id: cap
    required property var px
    property alias text: label.text

    implicitWidth: label.implicitWidth + px(10)
    implicitHeight: label.implicitHeight + px(4)
    radius: px(3)
    color: "transparent"
    border.width: Math.max(1, px(1))
    border.color: Theme.divider
    // The thicker bottom edge of a key.
    Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: cap.radius; rightMargin: cap.radius }
        height: Math.max(1, cap.px(1))
        color: Theme.divider
    }
    Text {
        id: label
        anchors.centerIn: parent
        font.family: Theme.fontText
        font.pixelSize: cap.px(11)
        color: Theme.textThird
    }
}
