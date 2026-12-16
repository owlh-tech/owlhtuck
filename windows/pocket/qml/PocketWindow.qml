import QtQuick
import QtQuick.Window

// Pocket's window: key hints on top, the start page (empty box) or the
// search view (results and a fixed preview pane) in the middle, the search
// box at the bottom, right under the pinned tiles. One fixed size; nothing in it changes size while it is open,
// and moving the selection never changes the layout (SPEC "Layout rule").
// On the native surface (Surface.cpp) like wintuck's panels.
// Glyphs are Segoe Fluent Icons code points.
//
// Every key arrives at the search box, which keeps the focus throughout;
// handleKey() sends each one to whatever is showing.
Window {
    id: win
    required property var pocket

    function px(v) { return Math.round(v * pocket.scale) }
    // App icons at the sizes apps draw them at, so pixels land on pixels.
    function iconSize(v) {
        var want = v * pocket.scale
        var sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
        var best = sizes[0]
        for (var i = 0; i < sizes.length; i++) if (Math.abs(sizes[i] - want) < Math.abs(best - want)) best = sizes[i]
        return best
    }

    readonly property bool searching: input.text.length > 0
    // "emoji" ("e " in the box) or "clip" (":"), else "".
    readonly property string mode: searching ? pocket.mode : ""
    property bool allApps: false         // the start page's All apps list
    property bool actionsOpen: false
    property var actionList: []
    property string actionTitle
    property string actionsOn            // the list the actions belong to
    property int actionsIndex: -1
    property int actionCurrent: 0
    property bool powerOpen: false
    property int powerCurrent: 0
    property point powerAt              // the power button's bottom right, window px
    readonly property bool confirming: !!pocket.confirming.title
    readonly property bool renaming: start.renaming >= 0   // a tile's name field has the keys
    // A folder selected while browsing: Tab goes into it, Shift+Tab is
    // for its actions.
    readonly property bool onBrowsedFolder: searching && pocket.browsing && current >= 0
                                            && pocket.results.get(current).kind === "folder"

    property int current: -1             // the selected result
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

    // Hover shows only once the pointer is in use (Pointer.qml).
    Binding { target: Pointer; property: "awake"; value: win.pocket.pointerAwake }
    // Colours follow Windows mode and its accent (Pocket::place()).
    Binding { target: Theme; property: "light"; value: win.pocket.light }
    Binding { target: Theme; property: "accent"; value: win.pocket.accent }

    Connections {
        target: win.pocket
        function onOpenChanged() { win.pocket.open ? win.appear() : win.disappear() }
        // New results: the top hit (or the first row) is selected.
        function onResultsChanged() { win.selectResult(win.pocket.selectIndex) }
        function onQueryRequested(q) { input.text = q; input.cursorPosition = q.length }
    }

    function appear() {
        motion.stop()
        wasActive = false
        closeExtras()
        allApps = false
        start.reset()
        input.selectAll()
        if (searching) selectResult(pocket.results.first())
        if (pocket.passive) flags = flags | Qt.WindowDoesNotAcceptFocus
        visible = true
        if (!pocket.passive) requestActivate()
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

    // ── What the keys act on ─────────────────────────────────────────

    function selectResult(i) {
        current = i
        pocket.select("results", i)
    }
    function closeExtras() {
        actionsOpen = false
        powerOpen = false
        pocket.cancelConfirm()
    }
    // The list and row the keys act on right now.
    function target() {
        if (searching) return { list: "results", index: current }
        if (allApps) return { list: "apps", index: appsView.current }
        return { list: start.currentList(), index: start.index }
    }
    function openActions() {
        var t = target()
        if (t.index < 0 || !t.list) return
        var list = pocket.beginActions(t.list, t.index)
        if (list.length === 0) return
        actionList = list
        actionsOn = t.list
        actionsIndex = t.index
        actionCurrent = 0
        var m = t.list === "results" ? pocket.results : t.list === "pins" ? pocket.pins : t.list === "recent" ? pocket.recent : pocket.apps
        actionTitle = m.get(t.index).title
        actionsOpen = true
    }
    function runAction(i) {
        var a = actionList[i]
        actionsOpen = false
        if (!a) return
        // Rename edits the tile in place; the start page takes it from here.
        if (a.id === "rename") { start.beginRename(actionsIndex); return }
        // A moved tile stays selected.
        if (actionsOn === "pins" && a.id === "moveLeft") start.index = Math.max(0, start.index - 1)
        if (actionsOn === "pins" && a.id === "moveRight") start.index = Math.min(start.pinCount - 1, start.index + 1)
        pocket.runAction(a.id)
    }
    function runDefault() {
        var t = target()
        if (t.list && t.index >= 0) openItem(t.list, t.index)
    }
    // A pinned folder opens here, browsed in the box, rather than in
    // Explorer (its actions still offer Open in Explorer). Everything else
    // runs its default action.
    function openItem(list, index) {
        var q = list === "pins" ? pocket.browseQuery(list, index) : ""
        if (q) {
            input.text = q
            input.cursorPosition = q.length
            return
        }
        pocket.run(list, index, "")
    }
    readonly property var powerCommands: [
        { name: "lock", label: qsTr("Lock"), glyph: "E72E" },
        { name: "sleep", label: qsTr("Sleep"), glyph: "E708" },
        { name: "restart", label: qsTr("Restart"), glyph: "E777" },
        { name: "shutdown", label: qsTr("Shut down"), glyph: "E7E8" },
        { name: "signout", label: qsTr("Sign out"), glyph: "F3B1" },
    ]
    function runPower(i) {
        powerOpen = false
        pocket.runSystem(powerCommands[i].name)
    }
    // A folder selected in the results: its query, to browse it.
    function folderQuery() {
        return searching && current >= 0 ? pocket.browseQuery("results", current) : ""
    }
    // While browsing, a backslash goes into the selected folder only once a
    // name is being typed ("C:\Us", then \). Right after "C:", "~" or a
    // backslash, it is the next character of the path being typed.
    function backslashBrowses() {
        if (!pocket.browsing) return true
        var t = input.text
        return !/[\\\/]$/.test(t) && !/^\s*[A-Za-z]:$/.test(t) && !/^\s*~$/.test(t)
    }

    function handleKey(e) {
        var k = e.key
        var plain = !(e.modifiers & (Qt.ControlModifier | Qt.AltModifier))

        if (confirming) {
            if (k === Qt.Key_Return || k === Qt.Key_Enter) pocket.confirm()
            else if (k === Qt.Key_Escape) pocket.cancelConfirm()
            e.accepted = true
            return
        }
        if (powerOpen) {
            if (k === Qt.Key_Down) powerCurrent = Math.min(powerCurrent + 1, powerCommands.length - 1)
            else if (k === Qt.Key_Up) powerCurrent = Math.max(powerCurrent - 1, 0)
            else if (k === Qt.Key_Return || k === Qt.Key_Enter) runPower(powerCurrent)
            else if (k === Qt.Key_Escape || k === Qt.Key_Left || k === Qt.Key_Tab) powerOpen = false
            e.accepted = true
            return
        }
        if (actionsOpen) {
            if (k === Qt.Key_Down) actionCurrent = Math.min(actionCurrent + 1, actionList.length - 1)
            else if (k === Qt.Key_Up) actionCurrent = Math.max(actionCurrent - 1, 0)
            else if (k === Qt.Key_Return || k === Qt.Key_Enter) runAction(actionCurrent)
            else if (k === Qt.Key_Escape || k === Qt.Key_Tab || k === Qt.Key_Left || k === Qt.Key_Backtab) actionsOpen = false
            e.accepted = true
            return
        }

        if (k === Qt.Key_Escape) {
            if (searching) input.clear()
            else if (allApps) allApps = false
            else pocket.hide()
            e.accepted = true
            return
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            if (!searching && !allApps && start.zone === "allApps") start.enter()
            else runDefault()
            e.accepted = true
            return
        }
        if (k === Qt.Key_C && (e.modifiers & Qt.ControlModifier) && input.selectedText.length === 0) {
            if (searching && pocket.copyTopHit()) pocket.hide()
            e.accepted = true
            return
        }

        // Shift+Tab: the actions, wherever the selection is. (Tab on a folder
        // while browsing goes into it instead; Right at the end of the text
        // opens them too.)
        if (k === Qt.Key_Backtab) {
            openActions()
            e.accepted = true
            return
        }

        // The emoji grid: the arrows move by cell and by row.
        if (mode === "emoji") {
            var last = pocket.results.count - 1
            var to = -1
            if (k === Qt.Key_Right) to = Math.min(current + 1, last)
            else if (k === Qt.Key_Left) to = Math.max(current - 1, 0)
            else if (k === Qt.Key_Down) to = current + emojiView.columns <= last ? current + emojiView.columns : current
            else if (k === Qt.Key_Up) to = current - emojiView.columns >= 0 ? current - emojiView.columns : current
            else if (k === Qt.Key_Tab) { openActions(); e.accepted = true; return }
            if (to >= 0 || k === Qt.Key_Left || k === Qt.Key_Right || k === Qt.Key_Up || k === Qt.Key_Down) {
                if (to >= 0 && to !== current) selectResult(to)
                e.accepted = true
                return
            }
            return
        }

        if (searching) {
            if (k === Qt.Key_Down) { var n = pocket.results.next(current); if (n >= 0) selectResult(n); e.accepted = true; return }
            if (k === Qt.Key_Up) { var p = pocket.results.prev(current); if (p >= 0) selectResult(p); e.accepted = true; return }
            // By the character, not the key: on a Swedish or German keyboard
            // a backslash is AltGr+something, which Qt reports as Ctrl+Alt.
            var backslash = e.text === "\\"
            if (k === Qt.Key_Tab || backslash) {
                // Tab while browsing, or a backslash, on a folder: go into it.
                // Otherwise Tab opens the actions and a backslash is typed.
                var into = k === Qt.Key_Tab ? pocket.browsing : backslashBrowses()
                var q = into ? folderQuery() : ""
                if (q) { input.text = q; input.cursorPosition = q.length; e.accepted = true; return }
                if (k === Qt.Key_Tab) { openActions(); e.accepted = true }
                return
            }
            if (k === Qt.Key_Right && input.cursorPosition === input.text.length && input.selectedText.length === 0) {
                openActions()
                e.accepted = true
                return
            }
            if (k === Qt.Key_Backspace && pocket.browsing && input.selectedText.length === 0
                    && input.cursorPosition === input.text.length && /[\\\/]$/.test(input.text)) {
                var up = pocket.parentQuery(input.text)
                if (up && up !== input.text) {
                    input.text = up
                    input.cursorPosition = up.length
                    e.accepted = true
                }
                return
            }
            return
        }

        if (allApps) {
            if (k === Qt.Key_Down) { var an = pocket.apps.next(appsView.current); if (an >= 0) appsView.current = an }
            else if (k === Qt.Key_Up) { var ap = pocket.apps.prev(appsView.current); if (ap >= 0) appsView.current = ap }
            else if (k === Qt.Key_Left) allApps = false
            else if (k === Qt.Key_Tab) openActions()
            else return
            e.accepted = true
            return
        }

        // The start page.
        if (k === Qt.Key_Down) start.moveDown()
        else if (k === Qt.Key_Up) start.moveUp()
        else if (k === Qt.Key_Left) start.moveLeft()
        else if (k === Qt.Key_Right) start.moveRight()
        else if (k === Qt.Key_Tab) openActions()
        else if (k === Qt.Key_F2 && start.zone === "pins") start.beginRename(start.index)
        else return
        e.accepted = true
    }
    function endRename() {
        start.renaming = -1
        input.forceActiveFocus()
    }

    // Takes the pointer everywhere, and is solid when the surface is, for
    // crisp text (Theme.solid).
    Rectangle {
        anchors.fill: parent
        radius: win.pocket.transparency ? 0 : win.px(Theme.radiusSurface)
        color: win.pocket.transparency ? "#01000000" : Theme.solid
    }

    // ── Search box, at the bottom ────────────────────────────────────
    // As in Start: a band a shade darker than the body, holding a pill.
    Rectangle {
        id: header
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: win.px(56)
        color: Theme.searchBand
        bottomLeftRadius: win.pocket.transparency ? 0 : win.px(Theme.radiusSurface)
        bottomRightRadius: bottomLeftRadius

        Rectangle {
            id: pill
            anchors {
                left: parent.left; right: parent.right; leftMargin: win.px(16); rightMargin: win.px(16)
                verticalCenter: parent.verticalCenter
            }
            height: win.px(32)
            radius: height / 2
            color: Theme.searchFill
            border.width: Math.max(1, win.px(1))
            border.color: Theme.searchBorder
        }

        Text {
            textFormat: Text.PlainText
            id: searchGlyph
            anchors { left: pill.left; leftMargin: win.px(14); verticalCenter: pill.verticalCenter }
            text: ""
            font.family: Theme.fontIcons
            font.pixelSize: win.px(14)
            color: win.pocket.accent
        }

        TextInput {
            id: input
            anchors {
                left: searchGlyph.right; leftMargin: win.px(10)
                right: pill.right; rightMargin: win.px(14)
                verticalCenter: pill.verticalCenter
            }
            font.family: Theme.fontText
            font.pixelSize: win.px(14)
            color: Theme.text
            selectionColor: win.pocket.accent
            selectedTextColor: Theme.onAccent
            selectByMouse: true
            clip: true
            focus: true
            activeFocusOnTab: false

            onTextChanged: {
                win.actionsOpen = false
                win.pocket.cancelConfirm()
                win.pocket.search(text)
            }
            Keys.onPressed: (e) => win.handleKey(e)

            Text {
                textFormat: Text.PlainText
                anchors.fill: parent
                verticalAlignment: Text.AlignVCenter
                visible: input.text.length === 0
                text: qsTr("Search apps, files, windows, settings, or type a sum")
                font: input.font
                color: Theme.textThird
                elide: Text.ElideRight
            }
        }
    }

    // ── Body ─────────────────────────────────────────────────────────
    Item {
        id: body
        anchors { left: parent.left; right: parent.right; top: footer.bottom; bottom: header.top }

        StartPage {
            id: start
            anchors.fill: parent
            visible: !win.searching && !win.allApps && !win.actionsOpen
            pocket: win.pocket
            px: win.px
            iconSize: win.iconSize
            onActivated: (list, index) => win.openItem(list, index)
            onOpenAllApps: { win.allApps = true; appsView.current = win.pocket.apps.first() }
            onPowerMenu: (x, y) => { win.powerAt = Qt.point(x, y); win.powerCurrent = 0; win.powerOpen = true }
            onRenamed: (index, name) => { win.endRename(); win.pocket.renamePin(index, name) }
            onRenameEnded: win.endRename()
        }

        AllApps {
            id: appsView
            anchors.fill: parent
            visible: !win.searching && win.allApps && !win.actionsOpen
            pocket: win.pocket
            px: win.px
            iconSize: win.iconSize
            onActivated: (index) => win.pocket.run("apps", index, "")
            onBack: win.allApps = false
        }

        // Actions take the place of whatever list they came from; on the
        // start page they take the whole body.
        ActionsList {
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: win.searching ? preview.left : parent.right }
            visible: win.actionsOpen
            px: win.px
            actions: win.actionList
            title: win.actionTitle
            current: win.actionCurrent
            onActivated: (i) => win.runAction(i)
        }

        EmojiGrid {
            id: emojiView
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: preview.left }
            visible: win.mode === "emoji" && !win.actionsOpen
            pocket: win.pocket
            px: win.px
            current: win.current
            onActivated: (i) => { win.selectResult(i); win.pocket.run("results", i, "") }
        }

        // Why there is nothing to show (no emoji by that name, nothing copied).
        Text {
            textFormat: Text.PlainText
            anchors { left: parent.left; right: preview.left; top: parent.top; topMargin: win.px(48); margins: win.px(24) }
            visible: win.searching && !win.actionsOpen && win.pocket.results.count === 0 && text.length > 0
            text: win.pocket.note
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font.family: Theme.fontText
            font.pixelSize: win.px(13)
            color: Theme.textThird
        }

        ResultsView {
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: preview.left }
            visible: win.searching && win.mode !== "emoji" && !win.actionsOpen
            pocket: win.pocket
            px: win.px
            iconSize: win.iconSize
            current: win.current
            onActivated: (i) => { win.selectResult(i); win.pocket.run("results", i, "") }
        }

        PreviewPane {
            id: preview
            anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
            width: Math.round(win.width * Theme.previewShare)
            visible: win.searching
            pocket: win.pocket
            px: win.px
            iconSize: win.iconSize
        }

        // A system command that asks first.
        Rectangle {
            anchors.fill: parent
            visible: win.confirming
            color: win.pocket.transparency ? Theme.veil : Theme.solid
            MouseArea { anchors.fill: parent }
            Column {
                anchors.centerIn: parent
                spacing: win.px(16)
                ItemIcon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    size: win.iconSize(48)
                    source: win.pocket.confirming.icon || ""
                }
                Text {
                    textFormat: Text.PlainText
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: qsTr("%1?").arg(win.pocket.confirming.title || "")
                    font.family: Theme.fontDisplay
                    font.pixelSize: win.px(20)
                    font.weight: Font.DemiBold
                    color: Theme.text
                }
                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: win.px(8)
                    Rectangle {
                        // As wide as its text needs (a translation runs longer).
                        width: Math.max(win.px(120), yesText.implicitWidth + win.px(24)); height: win.px(32)
                        radius: win.px(Theme.radiusControl)
                        color: yesMouse.pressed ? Qt.darker(win.pocket.accent, 1.15) : win.pocket.accent
                        Text { id: yesText; anchors.centerIn: parent; text: win.pocket.confirming.title || ""; font.family: Theme.fontText; font.pixelSize: win.px(13); color: Theme.onAccent }
                        MouseArea { id: yesMouse; anchors.fill: parent; onClicked: win.pocket.confirm() }
                    }
                    Rectangle {
                        width: Math.max(win.px(120), noText.implicitWidth + win.px(24)); height: win.px(32)
                        radius: win.px(Theme.radiusControl)
                        color: noMouse.pressed ? Theme.pressed : Theme.hover
                        border.width: Math.max(1, win.px(1)); border.color: Theme.divider
                        Text { id: noText; anchors.centerIn: parent; text: qsTr("Cancel"); font.family: Theme.fontText; font.pixelSize: win.px(13); color: Theme.text }
                        MouseArea { id: noMouse; anchors.fill: parent; onClicked: win.pocket.cancelConfirm() }
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: qsTr("Enter confirms, Esc cancels")
                    font.family: Theme.fontText
                    font.pixelSize: win.px(11)
                    color: Theme.textThird
                }
            }
        }
    }

    // The power menu, under the card's power button.
    MouseArea {
        anchors.fill: parent
        visible: win.powerOpen
        onClicked: win.powerOpen = false
        Rectangle {
            id: powerMenu
            x: Math.round(win.powerAt.x - width)
            y: Math.round(win.powerAt.y + win.px(4))
            width: win.px(180)
            height: powerColumn.height + win.px(8)
            radius: win.px(Theme.radiusSurface)
            color: Theme.menu
            border.width: Math.max(1, win.px(1))
            border.color: Theme.border
            Column {
                id: powerColumn
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: win.px(4) }
                Repeater {
                    model: win.powerCommands
                    delegate: Item {
                        id: prow
                        required property var modelData
                        required property int index
                        width: parent.width
                        height: win.px(34)
                        Selection {
                            anchors.fill: parent
                            px: win.px
                            accent: win.pocket.accent
                            selected: win.powerCurrent === prow.index
                            hovered: pmouse.containsMouse
                            pressed: pmouse.pressed
                        }
                        Text {
                            textFormat: Text.PlainText
                            id: pglyph
                            anchors { left: parent.left; leftMargin: win.px(12); verticalCenter: parent.verticalCenter }
                            text: String.fromCodePoint(parseInt(prow.modelData.glyph, 16))
                            font.family: Theme.fontIcons
                            font.pixelSize: win.px(14)
                            color: Theme.textSecond
                        }
                        Text {
                            textFormat: Text.PlainText
                            anchors { left: pglyph.right; leftMargin: win.px(12); verticalCenter: parent.verticalCenter }
                            text: prow.modelData.label
                            font.family: Theme.fontText
                            font.pixelSize: win.px(13)
                            color: Theme.text
                        }
                        MouseArea { id: pmouse; anchors.fill: parent; hoverEnabled: true; onClicked: win.runPower(prow.index) }
                    }
                }
            }
        }
    }

    // ── Key hints ────────────────────────────────────────────────────
    Item {
        id: footer
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: win.px(34)

        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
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
            Hint { visible: win.renaming; key: "Enter"; does: qsTr("save name") }
            Hint { visible: win.renaming; key: "Esc"; does: qsTr("cancel") }
            Hint { visible: win.renaming; key: qsTr("Empty"); does: qsTr("back to its own name") }
            Hint { visible: !win.renaming; key: win.mode === "emoji" && !win.actionsOpen ? "←→↑↓" : "↑↓"; does: qsTr("move") }
            Hint { visible: !win.renaming; key: "Enter"; does: win.actionsOpen ? qsTr("run") : win.mode !== "" ? qsTr("copy") : qsTr("open") }
            Hint { visible: !win.renaming; key: "Tab"; does: win.actionsOpen ? qsTr("back") : win.onBrowsedFolder ? qsTr("into folder") : qsTr("actions") }
            Hint { visible: win.onBrowsedFolder && !win.actionsOpen; key: "Shift+Tab"; does: qsTr("actions") }
            Hint { visible: win.searching && win.mode === "" && !win.actionsOpen; key: "\\"; does: qsTr("after a folder browses it") }
        }
    }
}
