import QtQuick

// Fluent's list selection: the hover fill, and a 3 x 16 px accent pill on the
// left edge (rows) or along the bottom (grid tiles).
Rectangle {
    id: sel
    required property var px
    property bool selected: false
    property bool hovered: false
    property bool pressed: false
    property bool bottomPill: false
    property color accent: Theme.accent

    radius: px(Theme.radiusControl)
    color: pressed ? Theme.pressed : (selected || (hovered && Pointer.awake)) ? Theme.hover : "transparent"

    Rectangle {
        visible: sel.selected
        color: sel.accent
        radius: sel.px(2)
        width: sel.bottomPill ? sel.px(16) : sel.px(3)
        height: sel.bottomPill ? sel.px(3) : sel.px(16)
        x: sel.bottomPill ? Math.round((sel.width - width) / 2) : 0
        y: sel.bottomPill ? sel.height - height - sel.px(3) : Math.round((sel.height - height) / 2)
    }
}
