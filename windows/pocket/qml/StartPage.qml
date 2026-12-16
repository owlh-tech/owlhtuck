import QtQuick

// The start page, shown while the box is empty. From the top: "This PC" and
// Recent side by side, then the pinned tiles, right above the search box at
// the bottom of the window. Calm on purpose (SPEC "Start page"): no tags or
// paths on rows, no stats outside the card, generous spacing.
//
// The arrow keys move through it like a menu, in the order things sit on
// screen: zone "recent" (the list, top right), "allApps" (the button on the
// Pinned header), "pins" (the grid; Up/Down by row, Left/Right by tile).
// It opens on the first tile, the one nearest the box.
//
// Rename (F2, or the actions) edits a tile's name in place: the field takes
// the focus from the search box until Enter saves or Esc gives up.
Item {
    id: page
    required property var pocket
    required property var px
    required property var iconSize
    signal activated(string list, int index)
    signal openAllApps()
    signal powerMenu(real x, real y)
    signal renamed(int index, string name)   // Enter in a tile's name field
    signal renameEnded()                     // Esc, or the tiles changed under it

    property string zone: "pins"
    property int index: 0
    property int renaming: -1            // the tile whose name is being edited
    readonly property int columns: 8
    readonly property int tileHeight: px(84)
    readonly property int pinCount: pocket.pins.count
    readonly property int recentCount: pocket.recent.count
    readonly property int pinRows: Math.ceil(pinCount / columns)

    function beginRename(i) {
        if (i < 0 || i >= pinCount) return
        zone = "pins"
        index = i
        renaming = i
    }
    function reset() {
        renaming = -1
        if (pinCount > 0) { zone = "pins"; index = 0 }
        else if (recentCount > 0) { zone = "recent"; index = recentCount - 1 }
        else { zone = "allApps"; index = 0 }
    }
    function currentList() { return zone === "pins" ? "pins" : zone === "recent" ? "recent" : "" }

    function moveDown() {
        if (zone === "recent") {
            if (index + 1 < recentCount) index++
            else zone = "allApps"
        } else if (zone === "allApps") {
            if (pinCount > 0) { zone = "pins"; index = 0 }
        } else if (zone === "pins") {
            // The next row, same column; a shorter last row takes its last tile.
            if (Math.floor(index / columns) + 1 < pinRows) index = Math.min(index + columns, pinCount - 1)
        }
    }
    function moveUp() {
        if (zone === "pins") {
            if (index >= columns) index -= columns
            else zone = "allApps"
        } else if (zone === "allApps") {
            if (recentCount > 0) { zone = "recent"; index = recentCount - 1 }
        } else if (zone === "recent" && index > 0) index--
    }
    function moveLeft() { if (zone === "pins" && index > 0) index-- }
    function moveRight() { if (zone === "pins" && index + 1 < pinCount) index++ }
    function enter() {
        if (zone === "allApps") openAllApps()
        else if (zone === "pins" || zone === "recent") activated(zone, index)
    }
    onPinCountChanged: {
        if (renaming >= 0) renameEnded()
        if (zone === "pins" && index >= pinCount) { if (pinCount > 0) index = pinCount - 1; else reset() }
    }
    onRecentCountChanged: if (zone === "recent" && index >= recentCount) { if (recentCount > 0) index = recentCount - 1; else reset() }

    component SectionTitle: Text {
        textFormat: Text.PlainText
        font.family: Theme.fontText
        font.pixelSize: page.px(12)
        font.weight: Font.DemiBold
        color: Theme.textSecond
    }

    // ── This PC and Recent ───────────────────────────────────────────
    Item {
        id: infoRow
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: page.px(16); rightMargin: page.px(12); topMargin: page.px(14) }
        height: page.px(212)

        ProfileCard {
            id: card
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
            width: Math.round((parent.width - page.px(16)) / 2)
            pocket: page.pocket
            px: page.px
            onPowerMenu: (x, y) => page.powerMenu(x, y)
        }

        Item {
            anchors { left: card.right; leftMargin: page.px(16); right: parent.right; top: parent.top; bottom: parent.bottom }
            SectionTitle { id: recentTitle; text: qsTr("Recent"); x: page.px(4); y: page.px(4) }
            Column {
                anchors { left: parent.left; right: parent.right; top: recentTitle.bottom; topMargin: page.px(8) }
                Repeater {
                    model: page.pocket.recent
                    delegate: Item {
                        id: rrow
                        required property int index
                        required property string title
                        required property string icon
                        required property string when
                        width: parent.width
                        height: page.px(36)
                        Selection {
                            anchors.fill: parent
                            px: page.px
                            accent: page.pocket.accent
                            selected: page.zone === "recent" && page.index === rrow.index
                            hovered: rmouse.containsMouse
                            pressed: rmouse.pressed
                        }
                        ItemIcon {
                            id: ricon
                            anchors { left: parent.left; leftMargin: page.px(10); verticalCenter: parent.verticalCenter }
                            size: page.iconSize(20)
                            source: rrow.icon
                        }
                        Text {
                            textFormat: Text.PlainText
                            anchors { left: ricon.right; leftMargin: page.px(12); right: rwhen.left; rightMargin: page.px(8); verticalCenter: parent.verticalCenter }
                            text: rrow.title
                            elide: Text.ElideRight
                            font.family: Theme.fontText
                            font.pixelSize: page.px(13)
                            color: Theme.text
                        }
                        Text {
                            id: rwhen
                            textFormat: Text.PlainText
                            anchors { right: parent.right; rightMargin: page.px(10); verticalCenter: parent.verticalCenter }
                            text: rrow.when
                            font.family: Theme.fontText
                            font.pixelSize: page.px(11)
                            color: Theme.textThird
                        }
                        MouseArea {
                            id: rmouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: { page.zone = "recent"; page.index = rrow.index; page.activated("recent", rrow.index) }
                        }
                    }
                }
            }
            Text {
                textFormat: Text.PlainText
                visible: page.recentCount === 0
                x: page.px(4)
                anchors { top: recentTitle.bottom; topMargin: page.px(10) }
                text: qsTr("Nothing opened recently")
                font.family: Theme.fontText
                font.pixelSize: page.px(12)
                color: Theme.textThird
            }
        }
    }

    // ── Pinned, right above the search box ───────────────────────────
    // Up to two rows show, sitting on the bottom edge; with more pins the
    // grid scrolls by whole rows to keep the selected tile in view.
    Item {
        id: gridFrame
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: page.px(12); rightMargin: page.px(12); bottomMargin: page.px(8) }
        height: page.tileHeight * Math.max(1, Math.min(2, page.pinRows))
        clip: true

        Grid {
            id: grid
            width: parent.width
            columns: page.columns
            readonly property int selectedRow: page.zone === "pins" ? Math.floor(page.index / page.columns) : 0
            readonly property int tileW: Math.floor(width / page.columns)
            y: -Math.max(0, selectedRow - 1) * page.tileHeight
            Repeater {
                model: page.pocket.pins
                delegate: Item {
                    id: tile
                    required property int index
                    required property string title
                    required property string icon
                    width: grid.tileW
                    height: page.tileHeight
                    Selection {
                        anchors { fill: parent; margins: page.px(1) }
                        px: page.px
                        accent: page.pocket.accent
                        bottomPill: true
                        selected: page.zone === "pins" && page.index === tile.index
                        hovered: tileMouse.containsMouse
                        pressed: tileMouse.pressed
                    }
                    ItemIcon {
                        id: tileIcon
                        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: page.px(14) }
                        size: page.iconSize(32)
                        source: tile.icon
                    }
                    readonly property bool editing: page.renaming === tile.index
                    Text {
                        textFormat: Text.PlainText
                        visible: !tile.editing
                        anchors { left: parent.left; right: parent.right; top: tileIcon.bottom; topMargin: page.px(8); leftMargin: page.px(6); rightMargin: page.px(6) }
                        horizontalAlignment: Text.AlignHCenter
                        text: tile.title
                        elide: Text.ElideRight
                        font.family: Theme.fontText
                        font.pixelSize: page.px(12)
                        color: Theme.text
                    }
                    // The name field while renaming: the same place and size
                    // as the name, so nothing moves.
                    Rectangle {
                        visible: tile.editing
                        anchors { fill: nameEdit; leftMargin: -page.px(4); rightMargin: -page.px(4); topMargin: -page.px(2); bottomMargin: -page.px(2) }
                        radius: page.px(Theme.radiusControl)
                        color: Theme.searchFill
                        border.width: Math.max(1, page.px(1))
                        border.color: page.pocket.accent
                    }
                    TextInput {
                        id: nameEdit
                        visible: tile.editing
                        anchors { left: parent.left; right: parent.right; top: tileIcon.bottom; topMargin: page.px(8); leftMargin: page.px(6); rightMargin: page.px(6) }
                        horizontalAlignment: TextInput.AlignHCenter
                        clip: true
                        selectByMouse: true
                        activeFocusOnTab: false
                        font.family: Theme.fontText
                        font.pixelSize: page.px(12)
                        color: Theme.text
                        selectionColor: page.pocket.accent
                        selectedTextColor: Theme.onAccent
                        onVisibleChanged: if (visible) { text = tile.title; selectAll(); forceActiveFocus() }
                        Keys.onPressed: (e) => {
                            if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) page.renamed(tile.index, text)
                            else if (e.key === Qt.Key_Escape) page.renameEnded()
                            else if (e.key === Qt.Key_Tab || e.key === Qt.Key_Backtab || e.key === Qt.Key_Up || e.key === Qt.Key_Down) {}
                            else return
                            e.accepted = true
                        }
                        // Emptied: the name it goes back to.
                        Text {
                            textFormat: Text.PlainText
                            anchors.fill: parent
                            horizontalAlignment: Text.AlignHCenter
                            visible: nameEdit.text.length === 0
                            text: tile.editing ? page.pocket.pinOwnTitle(tile.index) : ""
                            elide: Text.ElideRight
                            font: nameEdit.font
                            color: Theme.textThird
                        }
                    }
                    MouseArea {
                        id: tileMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !tile.editing
                        onClicked: {
                            if (page.renaming >= 0) page.renameEnded()
                            page.zone = "pins"; page.index = tile.index; page.activated("pins", tile.index)
                        }
                    }
                }
            }
        }

        Text {
            textFormat: Text.PlainText
            visible: page.pinCount === 0
            anchors { left: parent.left; leftMargin: page.px(4); verticalCenter: parent.verticalCenter }
            text: qsTr("Nothing pinned yet. Shift+Tab on any result offers Pin.")
            font.family: Theme.fontText
            font.pixelSize: page.px(12)
            color: Theme.textThird
        }
    }

    Item {
        id: pinnedHead
        anchors { left: parent.left; right: parent.right; bottom: gridFrame.top; leftMargin: page.px(16); rightMargin: page.px(12); bottomMargin: page.px(4) }
        height: page.px(28)
        SectionTitle { text: qsTr("Pinned"); anchors.verticalCenter: parent.verticalCenter }
        Item {
            id: allAppsButton
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: allAppsLabel.implicitWidth + page.px(20)
            height: page.px(26)
            Selection {
                anchors.fill: parent
                px: page.px
                accent: page.pocket.accent
                selected: page.zone === "allApps"
                hovered: allAppsMouse.containsMouse
                pressed: allAppsMouse.pressed
            }
            Text {
                id: allAppsLabel
                textFormat: Text.PlainText
                anchors.centerIn: parent
                text: qsTr("All apps") + "  ›"
                font.family: Theme.fontText
                font.pixelSize: page.px(12)
                color: Theme.text
            }
            MouseArea { id: allAppsMouse; anchors.fill: parent; hoverEnabled: true; onClicked: page.openAllApps() }
        }
    }
}
