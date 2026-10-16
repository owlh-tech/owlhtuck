import QtQuick

// The emoji picker ("e " in the box): the results as a grid of emoji, the
// selected one named in the preview pane. The arrow keys move by cell
// (PocketWindow asks for `columns` to go up and down a row). The selection is
// drawn in place, as in the results list.
Item {
    id: view
    required property var pocket
    required property var px
    property int current: -1
    signal activated(int index)

    readonly property int cell: px(44)
    readonly property int columns: Math.max(1, Math.floor(grid.width / cell))

    function positionAt(i) { if (i >= 0) grid.positionViewAtIndex(i, GridView.Contain) }
    onCurrentChanged: positionAt(current)

    GridView {
        id: grid
        anchors { fill: parent; margins: view.px(8) }
        // Only while it shows: hidden, it would still make a cell per result
        // and lay out every app name and path in the emoji font.
        model: view.visible ? view.pocket.results : null
        cellWidth: Math.floor(width / view.columns)
        cellHeight: view.cell
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        highlightFollowsCurrentItem: false
        currentIndex: view.current
        reuseItems: true

        delegate: Item {
            id: cellItem
            required property int index
            required property string target
            width: GridView.view.cellWidth
            height: GridView.view.cellHeight

            Selection {
                anchors { fill: parent; margins: view.px(2) }
                px: view.px
                accent: view.pocket.accent
                bottomPill: true
                selected: view.current === cellItem.index
                hovered: mouse.containsMouse
                pressed: mouse.pressed
            }
            Image {
                anchors.centerIn: parent
                width: view.px(28)
                height: width
                source: "image://pocket-emoji/" + encodeURIComponent(cellItem.target)
                sourceSize: Qt.size(width, height)
                asynchronous: true
                cache: true
            }
            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                onClicked: view.activated(cellItem.index)
            }
        }
    }
}
