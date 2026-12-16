pragma ComponentBehavior: Bound
import QtQuick

// A Fluent flyout menu, drawn over the window's own content (a popup window
// would need a backdrop of its own): the flyout's solid colour, 8 px corners,
// a soft shadow, rows with an optional icon, and the accent pill on the
// selected row (a combo box's list). The pointer or the keys pick a row: Up
// and Down move, Enter or Space picks, Esc and Tab close, and so does a
// click anywhere else or the window losing focus.
//
// open(anchor, byMouse): under the anchor, its right edges lined up (above
// it when there is no room below); with `over` set, the selected row sits
// on the anchor, as a combo box opens. Focus goes back to the anchor after,
// through its focusBack(byMouse) if it has one.
Item {
    id: menu
    // [{ text, glyph, icon, tag, enabled, selected }]: `icon` an image url,
    // `glyph` a Segoe Fluent Icons character, `tag` a remark shown as a pill
    // after the text (Tag.qml); each may be left out.
    property var items: []
    property bool over: false
    property string emptyText: ""
    signal picked(int index)

    property bool shown: false
    property int current: -1
    property var _anchor: null     // an Item, maybe with focusBack()
    property bool _byMouse: false

    function px(v) { return Math.round(v * Theme.appScale) }

    function open(anchor, byMouse) {
        if (!anchor || !anchor.Window.contentItem) return
        _anchor = anchor
        _byMouse = !!byMouse
        parent = anchor.Window.contentItem
        current = -1
        for (var i = 0; i < items.length; i++) if (items[i].selected) current = i
        if (current < 0 && !byMouse) current = _next(-1, 1)
        _place()
        shown = true
        panel.forceActiveFocus(Qt.PopupFocusReason)
        _reveal(current)
    }
    function close() {
        if (!shown) return
        shown = false
        var a = _anchor
        if (a) {
            if (a.focusBack) a.focusBack(_byMouse)
            else a.forceActiveFocus()
        }
    }
    function _pick(i) {
        if (i < 0 || i >= items.length || items[i].enabled === false) return
        close()
        picked(i)
    }
    function _next(from, dir) {
        for (var i = from + dir; i >= 0 && i < items.length; i += dir)
            if (items[i].enabled !== false) return i
        return from
    }
    function _reveal(i) {
        if (i < 0) return
        var top = i * rowH, bottom = top + rowH
        if (top < list.contentY) list.contentY = top
        else if (bottom > list.contentY + list.height) list.contentY = bottom - list.height
    }

    readonly property real rowH: px(36)
    readonly property real pad: px(2)
    readonly property real edge: px(8)

    function _place() {
        var W = parent.width, H = parent.height, a = _anchor
        var p = a.mapToItem(parent, 0, 0)
        var n = Math.max(1, items.length)
        var w = Math.min(W - 2 * edge, Math.max(over ? a.width : px(200), contentW + px(8)))
        var h = Math.min(H - 2 * edge, n * rowH + 2 * pad)
        var x, y
        if (over) {
            x = p.x
            y = p.y + a.height / 2 - pad - (Math.max(0, current) + 0.5) * rowH
        } else {
            x = p.x + a.width - w
            y = p.y + a.height + px(4)
            if (y + h > H - edge && p.y - px(4) - h >= edge) y = p.y - px(4) - h
        }
        panel.x = Math.max(edge, Math.min(W - edge - w, x))
        panel.y = Math.max(edge, Math.min(H - edge - h, y))
        panel.width = w
        panel.height = h
    }

    // The widest row, for the flyout's width.
    // Measured again when the font changes (the scale), not only the items:
    // reading `font` is what ties the binding to it.
    readonly property real contentW: {
        var m = 0, f = metrics.font
        for (var i = 0; i < items.length; i++) {
            var iconW = items[i].icon || items[i].glyph ? px(16) + px(12) : 0
            var tagW = items[i].tag ? px(8) + sizer.widthOf(items[i].tag) : 0
            m = Math.max(m, metrics.advanceWidth(items[i].text) + iconW + tagW + px(24))
        }
        if (!items.length) m = metrics.advanceWidth(emptyText) + px(24)
        return Math.ceil(m)
    }
    FontMetrics { id: metrics; font.family: Theme.fontSans; font.pixelSize: menu.px(14) }
    Tag { id: sizer; visible: false }

    anchors.fill: parent
    visible: shown || fade.running
    z: 1000

    Connections {
        target: menu.Window.window
        function onActiveChanged() { if (menu.Window.window && !menu.Window.window.active) menu.close() }
    }

    // A click outside closes it, and goes no further.
    MouseArea {
        anchors.fill: parent
        enabled: menu.shown
        acceptedButtons: Qt.AllButtons
        onPressed: menu.close()
        onWheel: (w) => w.accepted = true
    }

    Item {
        id: panel
        opacity: menu.shown ? 1 : 0
        Behavior on opacity { enabled: Theme.appMotion; NumberAnimation { id: fade; duration: Theme.durFast } }
        transform: Translate {
            y: menu.shown || !Theme.appMotion ? 0 : -menu.px(8)
            Behavior on y { enabled: Theme.appMotion; NumberAnimation { duration: Theme.durSlow; easing.type: Easing.OutCubic } }
        }

        Keys.onUpPressed: { menu.current = menu._next(menu.current < 0 ? menu.items.length : menu.current, -1); menu._reveal(menu.current) }
        Keys.onDownPressed: { menu.current = menu._next(menu.current, 1); menu._reveal(menu.current) }
        Keys.onReturnPressed: menu._pick(menu.current)
        Keys.onEnterPressed: menu._pick(menu.current)
        Keys.onSpacePressed: menu._pick(menu.current)
        Keys.onEscapePressed: menu.close()
        Keys.onTabPressed: menu.close()
        Keys.onBacktabPressed: menu.close()

        // A soft shadow: a few faint layers, wider and lower each time.
        Repeater {
            model: 4
            Rectangle {
                required property int index
                anchors.fill: parent
                anchors.margins: -menu.px(index + 1)
                anchors.topMargin: -menu.px(index)
                anchors.bottomMargin: -menu.px(2 * index + 3)
                radius: menu.px(8 + index + 1)
                color: Qt.rgba(0, 0, 0, Theme.app.shadow.a / (index + 2))
            }
        }
        Rectangle {
            anchors.fill: parent
            radius: menu.px(8)
            color: Theme.app.flyoutSolid
            border.width: Math.max(1, menu.px(1))
            border.color: Theme.app.flyoutStroke
        }

        Text {
            visible: menu.items.length === 0
            anchors.verticalCenter: parent.verticalCenter
            x: menu.px(12)
            text: menu.emptyText
            font.family: Theme.fontSans
            font.pixelSize: menu.px(14)
            color: Theme.app.winTextSecond
        }

        Flickable {
            id: list
            anchors.fill: parent
            anchors.topMargin: menu.pad
            anchors.bottomMargin: menu.pad
            contentHeight: rows.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Column {
                id: rows
                width: list.width
                Repeater {
                    model: menu.items
                    Item {
                        id: row
                        required property var modelData
                        required property int index
                        readonly property bool on: modelData.enabled !== false
                        width: rows.width
                        height: menu.rowH

                        Rectangle {
                            anchors.fill: parent
                            anchors.leftMargin: menu.px(4)
                            anchors.rightMargin: menu.px(4)
                            anchors.topMargin: menu.px(2)
                            anchors.bottomMargin: menu.px(2)
                            radius: menu.px(4)
                            color: !row.on ? "transparent"
                                 : rowArea.pressed ? Theme.app.subtlePressed
                                 : menu.current === row.index || row.modelData.selected ? Theme.app.subtleFill : "transparent"

                            Rectangle {
                                visible: !!row.modelData.selected
                                anchors.verticalCenter: parent.verticalCenter
                                width: menu.px(3)
                                height: menu.px(rowArea.pressed ? 10 : 16)
                                radius: width / 2
                                color: Theme.app.accent
                            }

                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                x: menu.px(12)
                                spacing: menu.px(12)
                                Image {
                                    visible: !!row.modelData.icon
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: menu.px(16)
                                    height: width
                                    sourceSize: Qt.size(width, height)
                                    source: row.modelData.icon || ""
                                    asynchronous: true
                                }
                                Text {
                                    visible: !row.modelData.icon && !!row.modelData.glyph
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: menu.px(16)
                                    horizontalAlignment: Text.AlignHCenter
                                    text: row.modelData.glyph || ""
                                    font.family: Theme.fontIcons
                                    font.pixelSize: menu.px(16)
                                    color: row.on ? Theme.app.winText : Theme.app.textDisabled
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    // Elided if the flyout is held narrower
                                    // than its widest row (a small window).
                                    width: Math.max(0, Math.min(implicitWidth, row.width - menu.px(24)
                                        - (row.modelData.icon || row.modelData.glyph ? menu.px(28) : 0)
                                        - (row.modelData.tag ? menu.px(12) + sizer.widthOf(row.modelData.tag) : 0)))
                                    elide: Text.ElideRight
                                    text: row.modelData.text
                                    font.family: Theme.fontSans
                                    font.pixelSize: menu.px(14)
                                    color: row.on ? Theme.app.winText : Theme.app.textDisabled
                                }
                                Tag {
                                    visible: !!row.modelData.tag
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: row.modelData.tag || ""
                                }
                            }
                        }

                        MouseArea {
                            id: rowArea
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: row.on
                            onContainsMouseChanged: if (containsMouse) menu.current = row.index
                            onClicked: menu._pick(row.index)
                        }
                    }
                }
            }
        }
    }
}
