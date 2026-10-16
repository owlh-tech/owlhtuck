import QtQuick

// What Tab offers on an item, in place of the results. The first action is
// what Enter does without Tab.
Item {
    id: view
    required property var px
    property var actions: []
    property string title
    property int current: 0
    signal activated(int index)

    Text {
        textFormat: Text.PlainText
        id: heading
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: view.px(16); rightMargin: view.px(16); topMargin: view.px(14) }
        text: view.title
        elide: Text.ElideRight
        font.family: Theme.fontText
        font.pixelSize: view.px(12)
        font.weight: Font.DemiBold
        color: Theme.textSecond
    }

    Column {
        anchors { left: parent.left; right: parent.right; top: heading.bottom; margins: view.px(8); topMargin: view.px(8) }
        Repeater {
            model: view.actions
            delegate: Item {
                id: row
                required property var modelData
                required property int index
                width: parent.width
                height: view.px(40)
                Selection {
                    anchors.fill: parent
                    px: view.px
                    accent: Theme.text
                    selected: view.current === row.index
                    hovered: mouse.containsMouse
                    pressed: mouse.pressed
                }
                Text {
                    textFormat: Text.PlainText
                    id: glyph
                    anchors { left: parent.left; leftMargin: view.px(14); verticalCenter: parent.verticalCenter }
                    text: String.fromCodePoint(parseInt(row.modelData.glyph, 16))
                    font.family: Theme.fontIcons
                    font.pixelSize: view.px(16)
                    color: Theme.textSecond
                }
                Text {
                    textFormat: Text.PlainText
                    anchors { left: glyph.right; leftMargin: view.px(14); verticalCenter: parent.verticalCenter }
                    text: row.modelData.label
                    font.family: Theme.fontText
                    font.pixelSize: view.px(14)
                    color: Theme.text
                }
                Text {
                    textFormat: Text.PlainText
                    visible: row.index === 0
                    anchors { right: parent.right; rightMargin: view.px(12); verticalCenter: parent.verticalCenter }
                    text: "Enter"
                    font.family: Theme.fontText
                    font.pixelSize: view.px(11)
                    color: Theme.textThird
                }
                MouseArea {
                    id: mouse
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: view.activated(row.index)
                }
            }
        }
    }
}
