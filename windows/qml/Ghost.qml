import QtQuick
import QtQuick.Window

// Drag feedback for a stash dragged over the stage: once it is armed (80 px of travel), the
// outline of where it will land if let go now (filling the stage of the
// monitor under the pointer, as a rule). With tiling, also for a tile
// dragged over a stage: the tile it would trade places with, or its own;
// without it, for a normal window over another monitor's stage: that stage
// filled, as letting go there fills it.
// A window dragged into a stash gets no outline of its slot.
// A topmost, click-through, never-activated window the size of the landing
// rect, so it reads over the dragged window and can never eat a click.
Window {
    id: root
    required property var service
    readonly property var g: service.ghost

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
         | Qt.WindowTransparentForInput | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    visible: shown || plate.opacity > 0

    // Hold the last rect through the fade out instead of snapping to 0,0.
    readonly property bool shown: g !== null && service.enabled
    property var last: ({ x: 0, y: 0, w: 1, h: 1 })
    onGChanged: if (g) last = g

    x: last.x
    y: last.y
    width: Math.max(1, last.w)
    height: Math.max(1, last.h)

    Component.onCompleted: Backend.initOverlay(root, false)

    Rectangle {
        id: plate
        anchors.fill: parent
        // At the scale of the monitor it lands on (the ghost carries it).
        radius: root.last.scale > 0 ? Math.round(Theme.radiusWindow * root.last.scale) : root.service.px(Theme.radiusWindow)
        color: Theme.shell.ghostFill
        border.width: 1
        border.color: Theme.shell.borderStrong
        // Arms in: a short grow from just inside the rect, and a fade.
        opacity: root.shown ? 1 : 0
        scale: root.shown ? 1 : 0.97
        Behavior on opacity { NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
    }
}
