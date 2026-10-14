import QtQuick
import QtQuick.Window

// Pocket's window: the search box on top, the start page (empty box) or the
// search view (results and a fixed preview pane) in the middle, key hints at
// the bottom. One fixed size; nothing in it changes size while it is open.
// On the native surface (Surface.cpp) like wintuck's panels.
// Glyphs are Segoe Fluent Icons code points.
Window {
    id: win
    required property var pocket

    function px(v) { return Math.round(v * pocket.scale) }

    readonly property bool searching: input.text.length > 0
    property bool wasActive: false       // since this open: a focus loss before that is the open itself
    property real slide: 0               // the open and close motion, px

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
    color: "transparent"
    visible: false
    width: px(Theme.windowWidth)
    height: px(Theme.windowHeight)
    x: pocket.area.x + Math.round((pocket.area.width - width) / 2)
    y: pocket.area.y + Math.round(pocket.area.height * Theme.windowTop) + Math.round(slide)
    opacity: 0

    Connections {
        target: win.pocket
        function onOpenChanged() { win.pocket.open ? win.appear() : win.disappear() }
    }

    function appear() {
        motion.stop()
        wasActive = false
        input.selectAll()
        visible = true
        requestActivate()
        input.forceActiveFocus()
        if (pocket.motion) {
            slide = -px(8)
            opacity = 0
            motion.toOpen = true
            motion.start()
        } else {
            slide = 0
            opacity = 1
        }
    }

    function disappear() {
        motion.stop()
        if (pocket.motion && visible) {
            motion.toOpen = false
            motion.start()
        } else {
            visible = false
            opacity = 0
        }
    }

    onActiveChanged: {
        if (active) wasActive = true
        else if (wasActive && pocket.open) pocket.hide()
    }

    // 150 ms, ease-out: a fade and an 8 px slide down; closing is the reverse.
    ParallelAnimation {
        id: motion
        property bool toOpen: true
        NumberAnimation { target: win; property: "opacity"; to: motion.toOpen ? 1 : 0; duration: Theme.durFast; easing.type: Easing.OutCubic }
        NumberAnimation { target: win; property: "slide"; to: motion.toOpen ? 0 : -win.px(8); duration: Theme.durFast; easing.type: Easing.OutCubic }
        onFinished: if (!toOpen) win.visible = false
    }

    // Takes the pointer everywhere, and is solid when the surface is, for
    // crisp text (Theme.solid).
    Rectangle {
        anchors.fill: parent
        radius: win.pocket.transparency ? 0 : win.px(Theme.radiusSurface)
        color: win.pocket.transparency ? "#01000000" : Theme.solid
    }

    // ── Search box ───────────────────────────────────────────────────
    Item {
        id: header
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: win.px(56)

        Text {
            id: searchGlyph
            anchors { left: parent.left; leftMargin: win.px(18); verticalCenter: parent.verticalCenter }
            text: ""
            font.family: Theme.fontIcons
            font.pixelSize: win.px(16)
            color: Theme.textSecond
        }

        TextInput {
            id: input
            anchors {
                left: searchGlyph.right; leftMargin: win.px(12)
                right: hotkeyCap.visible ? hotkeyCap.left : parent.right; rightMargin: win.px(16)
                verticalCenter: parent.verticalCenter
            }
            font.family: Theme.fontDisplay
            font.pixelSize: win.px(20)
            color: Theme.text
            selectionColor: win.pocket.accent
            selectedTextColor: "#000000"
            selectByMouse: true
            clip: true
            focus: true

            Keys.onEscapePressed: {
                if (text.length > 0) clear()
                else win.pocket.hide()
            }

            Text {
                anchors.fill: parent
                verticalAlignment: Text.AlignVCenter
                visible: input.text.length === 0
                text: "Search apps, files, windows, settings, or type a sum"
                font: input.font
                color: Theme.textThird
                elide: Text.ElideRight
            }
        }

        KeyCap {
            id: hotkeyCap
            px: win.px
            anchors { right: parent.right; rightMargin: win.px(16); verticalCenter: parent.verticalCenter }
            text: win.pocket.hotkeyText
            visible: text.length > 0
        }

        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: Math.max(1, win.px(1))
            color: Theme.divider
        }
    }

    // ── Body ─────────────────────────────────────────────────────────
    Item {
        id: body
        anchors { left: parent.left; right: parent.right; top: header.bottom; bottom: footer.top }

        // The start page (step 3 fills it).
        Item {
            id: startPage
            anchors.fill: parent
            visible: !win.searching
        }

        // The search view: results on the left, the preview pane on the
        // right, always there while searching.
        Item {
            id: searchView
            anchors.fill: parent
            visible: win.searching

            Item {
                id: results
                anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: preview.left }
            }

            Item {
                id: preview
                anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                width: Math.round(win.width * Theme.previewShare)

                Rectangle {
                    anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
                    width: Math.max(1, win.px(1))
                    color: Theme.divider
                }
                Text {
                    anchors.centerIn: parent
                    text: "Nothing selected"
                    font.family: Theme.fontText
                    font.pixelSize: win.px(13)
                    color: Theme.textThird
                }
            }
        }
    }

    // ── Key hints ────────────────────────────────────────────────────
    Item {
        id: footer
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: win.px(34)

        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: Math.max(1, win.px(1))
            color: Theme.divider
        }

        component Hint: Row {
            property string key
            property string does
            spacing: win.px(4)
            Text { text: parent.key; font.family: Theme.fontText; font.pixelSize: win.px(11); color: Theme.textSecond }
            Text { text: parent.does; font.family: Theme.fontText; font.pixelSize: win.px(11); color: Theme.textThird }
        }

        Row {
            anchors { left: parent.left; leftMargin: win.px(16); verticalCenter: parent.verticalCenter }
            spacing: win.px(16)
            Hint { key: "↑↓"; does: "move" }
            Hint { key: "Enter"; does: "open" }
            Hint { key: "Tab"; does: "actions" }
        }
        Hint {
            anchors { right: parent.right; rightMargin: win.px(16); verticalCenter: parent.verticalCenter }
            key: "Esc"
            does: win.searching ? "clear" : "close"
        }
    }
}
