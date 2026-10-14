import QtQuick

// The search results: the top hit (larger), then the sections in their fixed
// order, each under a quiet header. While browsing a folder, a breadcrumb
// sits on top and the rows are the folder's contents. The selection is drawn
// in place: nothing moves or resizes when it changes.
Item {
    id: view
    required property var pocket
    required property var px
    required property var iconSize
    property int current: -1
    signal activated(int index)
    signal hovered(int index)

    readonly property var model: pocket.results

    function positionAt(i) { if (i >= 0) list.positionViewAtIndex(i, ListView.Contain) }
    onCurrentChanged: positionAt(current)

    // Where the folder is, while browsing.
    Row {
        id: crumbs
        visible: view.pocket.browsing
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: view.px(16); topMargin: view.px(10) }
        height: visible ? view.px(22) : 0
        spacing: view.px(4)
        clip: true
        Repeater {
            model: view.pocket.breadcrumb
            delegate: Row {
                required property string modelData
                required property int index
                spacing: view.px(4)
                Text {
                    textFormat: Text.PlainText
                    visible: index > 0
                    text: ""
                    font.family: Theme.fontIcons
                    font.pixelSize: view.px(9)
                    color: Theme.textThird
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    textFormat: Text.PlainText
                    text: modelData
                    font.family: Theme.fontText
                    font.pixelSize: view.px(12)
                    color: index === view.pocket.breadcrumb.length - 1 ? Theme.textSecond : Theme.textThird
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }
    }

    ListView {
        id: list
        anchors { left: parent.left; right: parent.right; top: crumbs.bottom; bottom: parent.bottom
                  margins: view.px(8); topMargin: crumbs.visible ? view.px(4) : view.px(8) }
        model: view.model
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        highlightFollowsCurrentItem: false
        currentIndex: view.current
        reuseItems: true

        delegate: Item {
            id: row
            required property int index
            required property string kind
            required property string title
            required property string titleHtml
            required property string subtitle
            required property string icon
            required property bool topHit
            required property bool header

            readonly property bool numeric: kind === "calculation" || kind === "conversion"
            width: ListView.view.width
            height: header ? view.px(30) : topHit ? (numeric ? view.px(84) : view.px(68)) : view.px(44)

            // A section header.
            Text {
                textFormat: Text.PlainText
                visible: row.header
                anchors { left: parent.left; leftMargin: view.px(8); bottom: parent.bottom; bottomMargin: view.px(6) }
                text: row.title
                font.family: Theme.fontText
                font.pixelSize: view.px(12)
                font.weight: Font.DemiBold
                color: Theme.textSecond
            }

            Selection {
                visible: !row.header
                anchors.fill: parent
                px: view.px
                accent: view.pocket.accent
                selected: view.current === row.index
                hovered: mouse.containsMouse
                pressed: mouse.pressed
            }

            ItemIcon {
                id: rowIcon
                visible: !row.header && !row.numeric
                anchors { left: parent.left; leftMargin: row.topHit ? view.px(14) : view.px(10); verticalCenter: parent.verticalCenter }
                size: row.topHit ? view.iconSize(40) : view.iconSize(24)
                source: row.icon
            }

            Column {
                visible: !row.header
                anchors {
                    left: row.numeric ? parent.left : rowIcon.right
                    leftMargin: row.numeric ? view.px(14) : row.topHit ? view.px(16) : view.px(12)
                    right: parent.right; rightMargin: view.px(12)
                    verticalCenter: parent.verticalCenter
                }
                spacing: row.topHit ? view.px(3) : view.px(1)
                Text {
                    width: parent.width
                    text: row.numeric ? row.title : row.titleHtml
                    textFormat: row.numeric ? Text.PlainText : Text.StyledText
                    elide: Text.ElideRight
                    font.family: row.topHit ? Theme.fontDisplay : Theme.fontText
                    font.pixelSize: row.numeric ? view.px(30) : row.topHit ? view.px(18) : view.px(14)
                    font.weight: row.topHit ? Font.DemiBold : Font.Normal
                    font.features: row.numeric ? { "tnum": 1 } : {}
                    color: Theme.text
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    visible: text.length > 0
                    text: row.subtitle
                    elide: Text.ElideMiddle
                    font.family: Theme.fontText
                    font.pixelSize: view.px(12)
                    color: Theme.textThird
                }
            }

            MouseArea {
                id: mouse
                anchors.fill: parent
                enabled: !row.header
                hoverEnabled: true
                onClicked: view.activated(row.index)
                onPositionChanged: view.hovered(row.index)
            }
        }
    }
}
