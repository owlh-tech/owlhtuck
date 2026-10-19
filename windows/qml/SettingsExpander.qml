import QtQuick

// A settings expander: a header card with a chevron, and rows under it
// (SettingsCard with `sub`), sharing one frame. A click on the header, or
// Space and Enter, opens and closes it; it slides only with Windows'
// animation effects on. Not `collapsible`: a card with a list that always
// shows (the header then holds controls of its own, through `trailing`).
Item {
    id: ex
    property string glyph: ""
    property string title: ""
    property string description: ""
    property bool expanded: true
    property bool collapsible: true
    default property alias rows: list.data
    property alias trailing: head.content

    function px(v) { return Math.round(v * Theme.appScale) }
    // Square corners between the rows, round ones under the last.
    function _shape() {
        var cards = []
        for (var i = 0; i < list.children.length; i++) {
            var c = list.children[i]
            if (c.sub !== undefined && c.visible) cards.push(c)
        }
        for (var j = 0; j < cards.length; j++) {
            cards[j].roundTop = false
            cards[j].roundBottom = j === cards.length - 1
        }
    }

    implicitHeight: head.height + box.height

    SettingsCard {
        id: head
        width: parent.width
        glyph: ex.glyph
        title: ex.title
        description: ex.description
        clickable: ex.collapsible
        framed: false
        roundBottom: box.height < 1
        Accessible.role: ex.collapsible ? Accessible.Button : Accessible.Grouping
        onClicked: ex.expanded = !ex.expanded

        Item {
            visible: ex.collapsible
            width: ex.px(32)
            height: ex.px(32)
            Text {
                anchors.centerIn: parent
                text: ""      // ChevronDown, turned up while open
                rotation: ex.expanded ? 180 : 0
                Behavior on rotation { enabled: Theme.appMotion; NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
                font.family: Theme.fontIcons
                font.pixelSize: ex.px(12)
                color: Theme.app.winText
            }
        }
    }

    Item {
        id: box
        y: head.height
        width: parent.width
        height: ex.expanded || !ex.collapsible ? list.implicitHeight : 0
        clip: true
        Behavior on height { enabled: Theme.appMotion; NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }

        Column {
            id: list
            width: parent.width
            // Rows come and go (the app list): the corners follow.
            onChildrenChanged: Qt.callLater(ex._shape)
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: ex.px(Theme.radiusControl)
        color: "transparent"
        border.width: Math.max(1, ex.px(1))
        border.color: Theme.app.cardStroke
    }

    Component.onCompleted: _shape()
}
