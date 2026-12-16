pragma ComponentBehavior: Bound
import QtQuick

// The monitors in their arrangement, as Settings > Display draws them, for
// the per-monitor switch: each one a tile where it sits (scaled from
// Backend.monitors' x, y, w and h), with a check box next to its name. A
// click on a tile or its check box, or Space on a focused tile, asks to
// turn tuck on or off there (`toggled`); which are on comes from the
// owner (SettingsPage, `enabledKeys`), so a refused change never shows. The
// last one on can't be turned off: its check box is greyed and a click
// does nothing.
// A monitor without tuck looks off: no accent, its name greyed.
//
// A monitor with tuck also shows its gutters: a strip along its left and
// right edge, filled where that gutter is on and an outline where it is off
// (`gutters`, by monitor key). A click on a strip, or Space on a focused
// one, asks to turn that gutter on or off (`sideToggled`). A monitor's last
// gutter can't be turned off: its strip takes no click.
//
// Drawn in a card of its own, with a line under the tiles saying what a
// click does, or why the last monitor with tuck can't be turned off.
Item {
    id: mp
    // Backend.monitors' entries: { id, key, label, x, y, w, h, primary }.
    property var monitors: []
    // The keys of the monitors where tuck is on.
    property var enabledKeys: []
    property string note: ""
    signal toggled(string key, bool on)
    // key -> { left, right: the gutter takes stashes; leftFree, rightFree:
    // it may be switched; share: a gutter's width, of the monitor's }.
    property var gutters: ({})
    signal sideToggled(string key, string side, bool on)

    function px(v) { return Math.round(v * Theme.appScale) }
    function _tint(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

    // The monitors' bounding box, and the scale that fits it into the
    // card: as wide as there is room for, at most 160 px high.
    readonly property var bounds: {
        var x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity
        for (var i = 0; i < monitors.length; i++) {
            var m = monitors[i]
            x0 = Math.min(x0, m.x); y0 = Math.min(y0, m.y)
            x1 = Math.max(x1, m.x + m.w); y1 = Math.max(y1, m.y + m.h)
        }
        return monitors.length ? { x: x0, y: y0, w: x1 - x0, h: y1 - y0 } : { x: 0, y: 0, w: 1, h: 1 }
    }
    readonly property real k: Math.max(0, Math.min(stage.width / bounds.w, px(160) / bounds.h))

    implicitHeight: px(20) + stage.height + px(12) + noteText.implicitHeight + px(16)
    Accessible.role: Accessible.Grouping
    Accessible.name: qsTr("Monitors")

    Rectangle {
        anchors.fill: parent
        radius: mp.px(Theme.radiusControl)
        color: Theme.app.cardFill
        border.width: Math.max(1, mp.px(1))
        border.color: Theme.app.cardStroke
    }

    Item {
        id: stage
        x: mp.px(16)
        y: mp.px(20)
        width: Math.max(0, parent.width - 2 * mp.px(16))
        height: Math.round(mp.bounds.h * mp.k)

        // Centred, as Settings centres its arrangement.
        Item {
            x: Math.round((stage.width - mp.bounds.w * mp.k) / 2)
            width: Math.round(mp.bounds.w * mp.k)
            height: parent.height

            Repeater {
                model: mp.monitors
                Item {
                    id: tile
                    objectName: "monitorTile"
                    required property var modelData
                    readonly property string key: modelData.key || modelData.id
                    readonly property bool on: mp.enabledKeys.indexOf(key) >= 0
                    readonly property bool free: !on || mp.enabledKeys.length > 1
                    readonly property bool _hover: area.containsMouse && free
                    function flip() { if (free) mp.toggled(key, !on) }
                    readonly property var gut: mp.gutters[key] || null
                    // A gutter's strip: to scale, but wide enough to hit.
                    readonly property real stripW: !on || !gut ? 0
                        : Math.min(width / 4, Math.max(mp.px(12), Math.round(width * (gut.share || 0))))

                    // A little gap between neighbours, so two that touch
                    // read as two.
                    readonly property real gap: mp.px(2)
                    x: Math.round((modelData.x - mp.bounds.x) * mp.k) + gap
                    y: Math.round((modelData.y - mp.bounds.y) * mp.k) + gap
                    width: Math.max(0, Math.round(modelData.w * mp.k) - 2 * gap)
                    height: Math.max(0, Math.round(modelData.h * mp.k) - 2 * gap)

                    activeFocusOnTab: free
                    Accessible.role: Accessible.CheckBox
                    Accessible.checkable: true
                    Accessible.checked: on
                    Accessible.name: modelData.label || modelData.id
                    Accessible.onToggleAction: flip()
                    Accessible.onPressAction: flip()
                    Keys.onSpacePressed: flip()

                    Rectangle {
                        anchors.fill: parent
                        radius: mp.px(Theme.radiusControl)
                        readonly property var p: Theme.app
                        color: tile.on ? mp._tint(p.accent, area.pressed && tile.free ? 0.14 : tile._hover ? 0.28 : 0.22)
                             : area.pressed ? p.controlAltFillPressed
                             : tile._hover ? p.controlAltFillHover : p.controlAltFill
                        border.width: tile.on ? mp.px(2) : Math.max(1, mp.px(1))
                        border.color: tile.on ? p.accent : p.controlStrongStrokeDisabled
                        Behavior on color { enabled: Theme.appMotion; ColorAnimation { duration: Theme.durFast } }
                    }

                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        onPressed: { ring.byMouse(); if (tile.free) tile.forceActiveFocus(Qt.MouseFocusReason) }
                        onClicked: tile.flip()
                    }

                    // The check box and the name, centred; the name gives
                    // way (elided) on a small tile.
                    Row {
                        id: row
                        anchors.centerIn: parent
                        spacing: mp.px(8)

                        Rectangle {
                            id: box
                            objectName: "monitorCheck"
                            anchors.verticalCenter: parent.verticalCenter
                            width: mp.px(20)
                            height: width
                            radius: mp.px(Theme.radiusControl)
                            readonly property var p: Theme.app
                            color: tile.on ? (!tile.free ? p.accentDisabled : boxArea.pressed ? p.accentPressed
                                              : boxArea.containsMouse ? p.accentHover : p.accent)
                                           : boxArea.pressed ? p.controlAltFillPressed
                                           : boxArea.containsMouse ? p.controlAltFillHover : p.controlAltFill
                            border.width: tile.on ? 0 : Math.max(1, mp.px(1))
                            border.color: Theme.app.controlStrongStroke
                            Text {
                                anchors.centerIn: parent
                                visible: tile.on
                                text: ""     // CheckMark
                                font.family: Theme.fontIcons
                                font.pixelSize: mp.px(12)
                                color: tile.free ? Theme.app.textOnAccent : Theme.app.textOnAccentDisabled
                            }
                            MouseArea {
                                id: boxArea
                                anchors.fill: parent
                                anchors.margins: -mp.px(4)
                                hoverEnabled: true
                                enabled: tile.free
                                onPressed: { ring.byMouse(); tile.forceActiveFocus(Qt.MouseFocusReason) }
                                onClicked: tile.flip()
                            }
                        }
                        Text {
                            id: name
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(0, Math.min(Math.ceil(nameM.advanceWidth),
                                                        tile.width - 2 * tile.stripW - 2 * mp.px(8) - box.width - row.spacing))
                            text: tile.modelData.label || tile.modelData.id
                            elide: Text.ElideRight
                            font.family: Theme.fontSans
                            font.pixelSize: mp.px(14)
                            color: tile.on ? Theme.app.winText : Theme.app.textDisabled
                            TextMetrics { id: nameM; font: name.font; text: name.text }
                        }
                    }

                    FocusRing { id: ring; radius: Theme.radiusControl }

                    // The gutters, over the tile: one strip per side.
                    Repeater {
                        model: tile.stripW > 0 ? ["left", "right"] : []
                        Item {
                            id: strip
                            objectName: "gutterStrip"
                            required property string modelData
                            readonly property string side: modelData
                            readonly property bool on: !!tile.gut && !!tile.gut[side]
                            readonly property bool free: !!tile.gut && !!tile.gut[side + "Free"]
                            function flip() { if (free) mp.sideToggled(tile.key, side, !on) }

                            readonly property real inset: mp.px(4)
                            x: side === "left" ? inset : tile.width - width - inset
                            y: inset
                            width: Math.max(0, tile.stripW - inset)
                            height: Math.max(0, tile.height - 2 * inset)

                            activeFocusOnTab: free
                            Accessible.role: Accessible.CheckBox
                            Accessible.checkable: true
                            Accessible.checked: on
                            Accessible.name: (side === "left" ? qsTr("%1, left gutter") : qsTr("%1, right gutter"))
                                             .arg(tile.modelData.label || tile.modelData.id)
                            Accessible.onToggleAction: flip()
                            Accessible.onPressAction: flip()
                            Keys.onSpacePressed: flip()

                            Rectangle {
                                anchors.fill: parent
                                radius: mp.px(2)
                                readonly property var p: Theme.app
                                readonly property bool hot: stripArea.containsMouse && strip.free
                                color: strip.on ? (stripArea.pressed && strip.free ? p.accentPressed : hot ? p.accentHover : p.accent)
                                     : stripArea.pressed && strip.free ? p.controlAltFillPressed
                                     : hot ? p.controlAltFillHover : "transparent"
                                border.width: strip.on ? 0 : Math.max(1, mp.px(1))
                                border.color: p.controlStrongStroke
                                Behavior on color { enabled: Theme.appMotion; ColorAnimation { duration: Theme.durFast } }
                            }
                            MouseArea {
                                id: stripArea
                                anchors.fill: parent
                                // Easier to hit than it is wide, without
                                // reaching past the tile.
                                anchors.leftMargin: strip.side === "left" ? -strip.inset : -mp.px(4)
                                anchors.rightMargin: strip.side === "right" ? -strip.inset : -mp.px(4)
                                hoverEnabled: true
                                onPressed: { stripRing.byMouse(); if (strip.free) strip.forceActiveFocus(Qt.MouseFocusReason) }
                                onClicked: strip.flip()
                            }
                            FocusRing { id: stripRing; radius: 2 }
                        }
                    }
                }
            }
        }
    }

    Text {
        id: noteText
        x: mp.px(16)
        y: stage.y + stage.height + mp.px(12)
        width: Math.max(0, parent.width - 2 * mp.px(16))
        text: mp.note
        wrapMode: Text.Wrap
        font.family: Theme.fontSans
        font.pixelSize: mp.px(12)
        color: Theme.app.winTextSecond
    }
}
