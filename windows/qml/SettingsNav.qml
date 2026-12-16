pragma ComponentBehavior: Bound
import QtQuick

// The settings window's navigation pane, as Windows 11 Settings draws it:
// a column of pages, each a glyph and a name, the chosen one on a subtle
// fill with the accent's pill at its left edge. A dot after a page's name
// says it holds changes not applied yet.
//
// One tab stop, as WinUI's NavigationView: Up and Down (Home, End) go from
// page to page, the focus ring on the chosen one.
Item {
    id: nav
    // { title, glyph, dirty } per page.
    property var items: []
    property int current: 0
    signal picked(int index)
    function px(v) { return Math.round(v * Theme.appScale) }
    function pick(i) { if (i >= 0 && i < items.length && i !== current) picked(i) }

    activeFocusOnTab: true
    Accessible.role: Accessible.PageTabList
    Accessible.name: qsTr("Settings pages")
    Keys.onUpPressed: pick(current - 1)
    Keys.onDownPressed: pick(current + 1)
    Keys.onPressed: (e) => {
        if (e.key === Qt.Key_Home) { pick(0); e.accepted = true }
        else if (e.key === Qt.Key_End) { pick(items.length - 1); e.accepted = true }
    }

    Column {
        id: list
        x: nav.px(8)
        y: nav.px(8)
        width: parent.width - nav.px(16)
        spacing: nav.px(4)

        // By count, so a dot coming or going doesn't make the entries
        // again (a click or the keyboard on one would be lost).
        Repeater {
            model: nav.items.length
            Item {
                id: entry
                required property int index
                readonly property var modelData: nav.items[index] || ({})
                readonly property bool chosen: index === nav.current
                objectName: "nav_" + modelData.title
                width: list.width
                height: nav.px(36)
                Accessible.role: Accessible.PageTab
                Accessible.name: modelData.title
                Accessible.selected: chosen
                Accessible.onPressAction: nav.pick(index)

                Rectangle {
                    anchors.fill: parent
                    radius: nav.px(Theme.radiusControl)
                    color: area.pressed ? Theme.app.subtlePressed
                         : entry.chosen || area.containsMouse ? Theme.app.subtleFill
                         : "transparent"
                }
                // The pill: 3 by 16 px, the accent, on the chosen page.
                Rectangle {
                    visible: entry.chosen
                    anchors.verticalCenter: parent.verticalCenter
                    width: nav.px(3)
                    height: nav.px(16)
                    radius: width / 2
                    color: Theme.app.accent
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    x: nav.px(16)
                    text: entry.modelData.glyph
                    font.family: Theme.fontIcons
                    font.pixelSize: nav.px(16)
                    color: Theme.app.winText
                }
                Text {
                    id: name
                    anchors.verticalCenter: parent.verticalCenter
                    x: nav.px(48)
                    width: Math.min(implicitWidth, parent.width - x - nav.px(24))
                    elide: Text.ElideRight
                    text: entry.modelData.title
                    font.family: Theme.fontSans
                    font.pixelSize: nav.px(14)
                    color: Theme.app.winText
                }
                Rectangle {
                    objectName: "navDot"
                    visible: !!entry.modelData.dirty
                    anchors.verticalCenter: parent.verticalCenter
                    x: name.x + name.width + nav.px(8)
                    width: nav.px(6)
                    height: width
                    radius: width / 2
                    color: Theme.app.accent
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    onPressed: { ring.byMouse(); nav.forceActiveFocus(Qt.MouseFocusReason) }
                    onClicked: nav.pick(entry.index)
                }
            }
        }
    }

    // Around the chosen page, while the pane has the keyboard.
    Item {
        x: list.x
        y: list.y + nav.current * (nav.px(36) + list.spacing)
        width: list.width
        height: nav.px(36)
        FocusRing {
            id: ring
            radius: Theme.radiusControl
            visible: nav.activeFocus && !ring._mouse
            Connections {
                target: nav
                function onActiveFocusChanged() { if (!nav.activeFocus) ring._mouse = false }
            }
        }
    }
}
