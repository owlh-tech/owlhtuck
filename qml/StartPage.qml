import QtQuick

// The start page, shown while the box is empty: the pinned tiles, then "This
// PC" and Recent side by side. Calm on purpose (SPEC "Start page"): no tags
// or paths on rows, no stats outside the card, generous spacing.
//
// The arrow keys move through it like a menu: zone "allApps" (the button on
// the Pinned header), "pins" (the grid; Up/Down by row, Left/Right by tile),
// "recent" (the list).
Item {
    id: page
    required property var pocket
    required property var px
    required property var iconSize
    signal activated(string list, int index)
    signal openAllApps()
    signal powerMenu(real x, real y)

    property string zone: "pins"
    property int index: 0
    readonly property int columns: 8
    readonly property int pinCount: pocket.pins.count
    readonly property int recentCount: pocket.recent.count

    function reset() {
        if (pinCount > 0) { zone = "pins"; index = 0 }
        else if (recentCount > 0) { zone = "recent"; index = 0 }
        else { zone = "allApps"; index = 0 }
    }
    function currentList() { return zone === "pins" ? "pins" : zone === "recent" ? "recent" : "" }

    function moveDown() {
        if (zone === "allApps") { if (pinCount > 0) { zone = "pins"; index = 0 } else if (recentCount > 0) { zone = "recent"; index = 0 } }
        else if (zone === "pins") {
            if (index + columns < pinCount) index += columns
            else if (Math.floor(index / columns) < Math.floor((pinCount - 1) / columns)) index = pinCount - 1
            else if (recentCount > 0) { zone = "recent"; index = 0 }
        } else if (zone === "recent" && index + 1 < recentCount) index++
    }
    function moveUp() {
        if (zone === "recent") {
            if (index > 0) index--
            else if (pinCount > 0) { zone = "pins"; index = Math.floor((pinCount - 1) / columns) * columns }
            else zone = "allApps"
        } else if (zone === "pins") {
            if (index >= columns) index -= columns
            else zone = "allApps"
        }
    }
    function moveLeft() { if (zone === "pins" && index > 0) index-- }
    function moveRight() { if (zone === "pins" && index + 1 < pinCount) index++ }
    function enter() {
        if (zone === "allApps") openAllApps()
        else if (zone === "pins" || zone === "recent") activated(zone, index)
    }
    onPinCountChanged: if (zone === "pins" && index >= pinCount) { if (pinCount > 0) index = pinCount - 1; else reset() }
    onRecentCountChanged: if (zone === "recent" && index >= recentCount) { if (recentCount > 0) index = recentCount - 1; else reset() }

    component SectionTitle: Text {
        font.family: Theme.fontText
        font.pixelSize: page.px(12)
        font.weight: Font.DemiBold
        color: Theme.textSecond
    }

    // ── Pinned ───────────────────────────────────────────────────────
    Item {
        id: pinnedHead
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: page.px(16); rightMargin: page.px(12); topMargin: page.px(14) }
        height: page.px(28)
        SectionTitle { text: "Pinned"; anchors.verticalCenter: parent.verticalCenter }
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
                textFormat: Text.PlainText
                id: allAppsLabel
                anchors.centerIn: parent
                text: "All apps  ›"
                font.family: Theme.fontText
                font.pixelSize: page.px(12)
                color: Theme.text
            }
            MouseArea { id: allAppsMouse; anchors.fill: parent; hoverEnabled: true; onClicked: page.openAllApps() }
        }
    }

    // Two rows show; with more pins the grid scrolls by whole rows to keep
    // the selected tile in view.
    Item {
        id: gridFrame
        anchors { left: parent.left; right: parent.right; top: pinnedHead.bottom; leftMargin: page.px(12); rightMargin: page.px(12); topMargin: page.px(4) }
        height: page.px(84) * 2
        clip: true
    Grid {
        id: grid
        width: parent.width
        columns: page.columns
        readonly property int selectedRow: page.zone === "pins" ? Math.floor(page.index / page.columns) : 0
        y: -Math.max(0, selectedRow - 1) * page.px(84)
        readonly property int tileW: Math.floor(width / page.columns)
        Repeater {
            model: page.pocket.pins
            delegate: Item {
                id: tile
                required property int index
                required property string title
                required property string icon
                width: grid.tileW
                height: page.px(84)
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
                Text {
                    textFormat: Text.PlainText
                    anchors { left: parent.left; right: parent.right; top: tileIcon.bottom; topMargin: page.px(8); leftMargin: page.px(6); rightMargin: page.px(6) }
                    horizontalAlignment: Text.AlignHCenter
                    text: tile.title
                    elide: Text.ElideRight
                    font.family: Theme.fontText
                    font.pixelSize: page.px(12)
                    color: Theme.text
                }
                MouseArea {
                    id: tileMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: { page.zone = "pins"; page.index = tile.index; page.activated("pins", tile.index) }
                }
            }
        }
    }
    }
    Text {
        textFormat: Text.PlainText
        visible: page.pinCount === 0
        anchors { left: parent.left; top: pinnedHead.bottom; leftMargin: page.px(16); topMargin: page.px(10) }
        text: "Nothing pinned yet. Tab on any result offers Pin."
        font.family: Theme.fontText
        font.pixelSize: page.px(12)
        color: Theme.textThird
    }

    // ── This PC and Recent ───────────────────────────────────────────
    Item {
        id: columns
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: page.px(16); rightMargin: page.px(12); bottomMargin: page.px(14) }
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
            SectionTitle { id: recentTitle; text: "Recent"; x: page.px(4); y: page.px(4) }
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
                            textFormat: Text.PlainText
                            id: rwhen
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
                text: "Nothing opened recently"
                font.family: Theme.fontText
                font.pixelSize: page.px(12)
                color: Theme.textThird
            }
        }
    }
}
