import QtQuick
import QtQuick.Window

// Drag feedback, as in tuck's StashGhost: the outline of where a dragged
// window will land if let go now. An outline rather than a live shrink:
// content goes unreadable mid-morph, and a ghost answers "where" without
// that cost. A topmost, click-through, never-activated window the size of
// the slot, so it reads over the dragged window and can never eat a click.
Window {
    id: root
    required property var service
    readonly property var g: service.ghost

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
         | Qt.WindowTransparentForInput | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    visible: g !== null && service.enabled

    // Hold the last slot through a re-target instead of snapping to 0,0.
    // A ghost that appears starts on its slot; only a shown one glides
    // (otherwise it would slide in from where the last drag left it).
    property var last: ({ x: 0, y: 0, w: 1, h: 1 })
    property bool glide: false
    onGChanged: {
        if (!g) { glide = false; return }
        last = g
        glide = true
    }

    x: last.x
    y: last.y
    width: Math.max(1, last.w)
    height: Math.max(1, last.h)
    // Follows the pointer's slot: short, arriving curve, re-targetable.
    Behavior on y      { enabled: root.glide; NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }
    Behavior on height { enabled: root.glide; NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }

    Component.onCompleted: Backend.initOverlay(root, false)

    Rectangle {
        anchors.fill: parent
        radius: root.service.px(Theme.radiusWindow)
        color: Theme.ghostFill
        border.width: 1
        border.color: Theme.borderStrong
    }
}
