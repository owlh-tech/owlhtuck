import QtQuick

// Every app, alphabetically, from the start page's "All apps" button. Esc or
// Left goes back.
Item {
    id: view
    required property var pocket
    required property var px
    required property var iconSize
    property int current: 0
    signal activated(int index)
    signal back()

    function positionAt(i) { if (i >= 0) list.positionViewAtIndex(i, ListView.Contain) }
    onCurrentChanged: positionAt(current)

    Item {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: view.px(10); topMargin: view.px(10) }
        height: view.px(30)
        Item {
            width: backLabel.implicitWidth + view.px(16)
            height: parent.height
            Selection { anchors.fill: parent; px: view.px; hovered: backMouse.containsMouse; pressed: backMouse.pressed }
            Text {
                textFormat: Text.PlainText
                id: backLabel
                anchors.centerIn: parent
                text: "‹  " + qsTr("All apps")
                font.family: Theme.fontText
                font.pixelSize: view.px(12)
                font.weight: Font.DemiBold
                color: Theme.textSecond
            }
            MouseArea { id: backMouse; anchors.fill: parent; hoverEnabled: true; onClicked: view.back() }
        }
    }

    ListView {
        id: list
        anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom; margins: view.px(8) }
        model: view.pocket.apps
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        reuseItems: true
        delegate: Item {
            id: row
            required property int index
            required property string title
            required property string icon
            width: ListView.view.width
            height: view.px(40)
            Selection {
                anchors.fill: parent
                px: view.px
                accent: view.pocket.accent
                selected: view.current === row.index
                hovered: mouse.containsMouse
                pressed: mouse.pressed
            }
            ItemIcon {
                id: ic
                anchors { left: parent.left; leftMargin: view.px(10); verticalCenter: parent.verticalCenter }
                size: view.iconSize(24)
                source: row.icon
            }
            Text {
                textFormat: Text.PlainText
                anchors { left: ic.right; leftMargin: view.px(12); right: parent.right; rightMargin: view.px(12); verticalCenter: parent.verticalCenter }
                text: row.title
                elide: Text.ElideRight
                font.family: Theme.fontText
                font.pixelSize: view.px(14)
                color: Theme.text
            }
            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                onClicked: { view.current = row.index; view.activated(row.index) }
            }
        }
    }
}
