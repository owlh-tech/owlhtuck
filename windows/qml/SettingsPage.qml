pragma ComponentBehavior: Bound
import QtQuick
import "Settings.js" as Settings

// The settings window's one page, in the Mac settings window's order and
// names, drawn as Windows 11 Settings: a title, groups of cards, expanders
// for rows that belong together, and the preview (StashPreview) at the top
// of the gutters.
//
// The settings (Settings.SPEC) are edited in a draft: a control shows the
// draft's value if it has one, else the service's, and the preview follows
// the draft as it changes. Nothing reaches the shell until Apply, which
// hands the whole draft over in one go (StashService.setValues: one save,
// one relayout); Discard drops it. So a slider dragged across its range
// moves the preview, not every window on the screen. An edit to
// settings.json or `tuck-win.exe set` still shows at once for a setting the
// draft doesn't hold. The monitors without tuck (`disabledMonitors`, kept
// apart from Settings.SPEC like the app list) are drafted and applied the
// same way, in the same setValues. The mode, Restore all, Forget, Start at
// sign-in and the app list are actions, not settings, and still happen at
// once.
//
// Kept apart from SettingsWindow so a test can load it with a stand-in
// service (tests/tst_settingswindow.qml).
Item {
    id: page
    required property var service
    // Start at sign-in (Backend.autostart); null leaves the toggle off.
    property var backend: null

    // key -> value: what the window holds that the service doesn't yet.
    property var draft: ({})
    readonly property int pending: Object.keys(draft).length
    function val(key) { return draft.hasOwnProperty(key) ? draft[key] : service[key] }
    // Every setting as the page shows it, for the preview.
    readonly property var values: {
        var o = {}
        for (var k in Settings.SPEC) o[k] = val(k)
        return o
    }
    function put(key, v) {
        v = Settings.valid(key, v)
        if (v === undefined) return false
        var d = Object.assign({}, draft)
        if (v === service[key]) delete d[key]
        else d[key] = v
        draft = d
        return true
    }
    // The two gutter toggles. Both off is refused (false), as on the Mac.
    function putSide(side, on) {
        var l = val("sides") !== "right", r = val("sides") !== "left"
        if (side === "left") l = !!on
        else r = !!on
        var v = Settings.sidesFor(l, r)
        return v !== null && put("sides", v)
    }
    // The monitors (Backend.monitors: id, key, label, x, y, w, h, primary),
    // for the per-monitor switch. A test sets them.
    property var monitors: backend ? backend.monitors : []
    readonly property bool multiMonitor: monitors.length > 1
    // Where Pocket opens: the pointer's monitor, the primary, or each
    // connected one by name (its stable key). A chosen monitor that isn't
    // connected stays listed, so the choice still shows.
    readonly property var pocketScreens: {
        var out = [{ text: "Follow the pointer", value: "cursor" },
                   { text: "Primary monitor", value: "primary" }]
        var cur = val("pocketScreen"), seen = cur === "cursor" || cur === "primary"
        for (var i = 0; i < monitors.length; i++) {
            var m = monitors[i], key = m.key || m.id
            if (key === cur) seen = true
            out.push({ text: m.label || m.id, value: key })
        }
        if (!seen) out.push({ text: "A monitor not connected now", value: cur })
        return out
    }
    function _key(m) { return m.key || m.id }
    // Where tuck is on: every connected monitor not in disabledMonitors, or
    // the primary if that leaves none (the enabled ones were unplugged), as
    // the service counts them.
    readonly property var monitorsOn: {
        var off = val("disabledMonitors") || [], on = [], primary = null
        for (var i = 0; i < monitors.length; i++) {
            var k = _key(monitors[i])
            if (off.indexOf(k) < 0) on.push(k)
            if (monitors[i].primary) primary = k
        }
        if (!on.length && primary !== null) on.push(primary)
        return on
    }
    // Tuck on or off on one monitor, into the draft as `disabledMonitors`
    // (the keys of the monitors without tuck, those unplugged now kept as
    // they were). The last one on can't be turned off (false).
    function putMonitor(key, on) {
        var keys = monitors.map(_key)
        if (keys.indexOf(key) < 0) return false
        var now = monitorsOn.slice(), at = now.indexOf(key)
        if (!!on === (at >= 0)) return true
        if (on) now.push(key)
        else if (now.length <= 1) return false
        else now.splice(at, 1)
        var off = (val("disabledMonitors") || []).filter(function(k) { return keys.indexOf(k) < 0 })
        for (var i = 0; i < keys.length; i++) if (now.indexOf(keys[i]) < 0) off.push(keys[i])
        var d = Object.assign({}, draft), was = service.disabledMonitors || []
        var same = off.length === was.length && off.every(function(k) { return was.indexOf(k) >= 0 })
        if (same) delete d.disabledMonitors
        else d.disabledMonitors = off
        draft = d
        return true
    }

    // Reset to defaults: into the draft too, so it can be looked at first.
    function putDefaults() {
        for (var i = 0; i < Settings.RESET.length; i++) put(Settings.RESET[i], Settings.DEFAULTS[Settings.RESET[i]])
    }
    function apply() {
        if (!pending) return
        var d = draft
        draft = ({})
        service.setValues(d)
    }
    function discard() { draft = ({}) }

    function px(v) { return Math.round(v * Theme.appScale) }
    function count(n, one, many) { return n === 1 ? "1 " + one : n + " " + many }
    function percent(v) { return Math.round(v * 100) + " %" }
    function pxText(v) { return Math.round(v) + " px" }
    function msText(v) { return Math.round(v) + " ms" }

    // The programs open now, for the names and icons in "Never stashed".
    property var _apps: ({})
    function refreshApps() { if (service.runningApps) _apps = service.runningApps() }
    readonly property var excludeRows: Settings.excludeRows(service.exclude, _apps)
    readonly property var borderRows: Settings.borderRows(service.borderColors, _apps)
    function iconFor(addr, exe) { return addr ? "image://appicon/" + addr + "/" + exe + "/0" : "" }

    Component.onCompleted: refreshApps()
    Connections {
        target: page.service
        function onExcludeChanged() { page.refreshApps() }
        function onBorderColorsChanged() { page.refreshApps() }
    }

    // Keyboard focus brings its control into view.
    Connections {
        target: page.Window.window
        // Back from Windows' touchpad settings: the hint follows.
        function onActiveChanged() { if (page.backend && page.Window.window.active) page.backend.refreshTouchpad() }
        function onActiveFocusItemChanged() {
            var w = page.Window.window, it = w ? w.activeFocusItem : null, up = it
            while (up && up !== flick.contentItem) up = up.parent
            if (!up) return
            var p = it.mapToItem(flick.contentItem, 0, 0), m = page.px(16)
            if (p.y - m < flick.contentY) flick.contentY = Math.max(0, p.y - m)
            else if (p.y + it.height + m > flick.contentY + flick.height)
                flick.contentY = Math.min(flick.contentHeight - flick.height, p.y + it.height + m - flick.height)
        }
    }

    HoverHandler { onPointChanged: scroll.poke() }

    Flickable {
        id: flick
        anchors.fill: parent
        anchors.bottomMargin: parent.height - applyBar.y
        contentHeight: body.implicitHeight + page.px(4) + page.px(28)
        boundsBehavior: Flickable.StopAtBounds
        // The pointer and the scrollbar scroll it; touch has no say here.
        flickableDirection: Flickable.VerticalFlick

        Column {
            id: body
            x: page.px(32)
            y: page.px(4)
            width: flick.width - 2 * page.px(32)
            spacing: page.px(3)

            Item {
                width: parent.width
                height: title.implicitHeight + page.px(10) + page.px(15)
                Text {
                    id: title
                    y: page.px(10)
                    text: "OwlhTuck"
                    font.family: Theme.fontDisplay
                    font.pixelSize: page.px(28)
                    font.weight: Font.DemiBold
                    color: Theme.app.winText
                    Accessible.role: Accessible.Heading
                }
            }

            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Stash mode"
                description: page.count(page.service.count, "window stashed", "windows stashed")
                FluentButton {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Restore all"
                    enabled: page.service.enabled && page.service.count > 0
                    onClicked: page.service.restoreAll()
                }
                FluentToggle {
                    objectName: "enabledToggle"
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.service.enabled
                    onToggled: (on) => page.service.setEnabled(on)
                }
            }

            // ── Monitors ───────────────────────────────────────────
            // With more than one connected: on which tuck runs.
            SettingsHeader { width: parent.width; visible: page.multiMonitor; text: "Monitors" }

            MonitorPicker {
                objectName: "monitorPicker"
                width: parent.width
                visible: page.multiMonitor
                monitors: page.monitors
                enabledKeys: page.monitorsOn
                note: page.monitorsOn.length > 1
                    ? "Click a monitor to turn tuck on or off there"
                    : "Tuck stays on at least one monitor. Turn another one on first."
                onToggled: (key, on) => page.putMonitor(key, on)
            }

            // ── Gutters ────────────────────────────────────────────
            SettingsHeader { width: parent.width; text: "Gutters" }

            StashPreview {
                objectName: "preview"
                width: parent.width
                values: page.values
                monitors: page.monitors
            }

            SettingsExpander {
                width: parent.width
                glyph: ""
                title: "Sides"
                description: "Where stashed windows are kept"
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Left gutter"
                    FluentToggle {
                        id: leftToggle
                        objectName: "leftToggle"
                        anchors.verticalCenter: parent.verticalCenter
                        checked: page.val("sides") !== "right"
                        // Both off is refused, as on the Mac: it springs back.
                        onToggled: (on) => { if (!page.putSide("left", on)) leftToggle.bounce() }
                    }
                }
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Right gutter"
                    FluentToggle {
                        id: rightToggle
                        objectName: "rightToggle"
                        anchors.verticalCenter: parent.verticalCenter
                        checked: page.val("sides") !== "left"
                        onToggled: (on) => { if (!page.putSide("right", on)) rightToggle.bounce() }
                    }
                }
            }

            SettingsExpander {
                width: parent.width
                glyph: ""
                title: "Width"
                description: "A small screen is up to 2560 px wide, like a laptop"
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Large screen"
                    FluentSlider {
                        objectName: "ratioSlider"
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.ratio[0]; to: Settings.SPEC.ratio[1]; stepSize: 0.01
                        value: page.val("ratio")
                        format: page.percent
                        onMoved: (v) => page.put("ratio", v)
                    }
                }
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "At most (large screen)"
                    FluentSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.gutterMax[0]; to: Settings.SPEC.gutterMax[1]; stepSize: 10
                        value: page.val("gutterMax")
                        format: page.pxText
                        onMoved: (v) => page.put("gutterMax", v)
                    }
                }
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Small screen"
                    FluentSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.stageMargin[0]; to: Settings.SPEC.stageMargin[1]; stepSize: 5
                        value: page.val("stageMargin")
                        format: page.pxText
                        onMoved: (v) => page.put("stageMargin", v)
                    }
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Line around the stage"
                description: "Stashes tuck behind it, drawn or not"
                FluentToggle {
                    objectName: "hairlineToggle"
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("hairline")
                    onToggled: (on) => page.put("hairline", on)
                }
            }

            // ── Stage ──────────────────────────────────────────────
            SettingsHeader { width: parent.width; text: "Stage" }

            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Tiling"
                description: "Windows on the stage share it, each new one splitting the last one's tile. Win+Alt+Shift+H / J / K / L or a drag onto another trades tiles; drag the edge between two to resize"
                FluentToggle {
                    objectName: "tilingToggle"
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("tiling")
                    onToggled: (on) => page.put("tiling", on)
                }
            }
            SettingsCard {
                width: parent.width
                sub: true
                visible: page.val("tiling")
                title: "Gap between tiles"
                FluentSlider {
                    anchors.verticalCenter: parent.verticalCenter
                    from: Settings.SPEC.tileGap[0]; to: Settings.SPEC.tileGap[1]; stepSize: 1
                    value: page.val("tileGap")
                    format: page.pxText
                    onMoved: (v) => page.put("tileGap", v)
                }
            }

            // ── Stashes ────────────────────────────────────────────
            SettingsHeader { width: parent.width; text: "Stashes" }

            SettingsExpander {
                width: parent.width
                glyph: ""
                title: "Default size"
                description: "For apps that don't have a remembered size yet"
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Width"
                    FluentSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.defaultWidth[0]; to: Settings.SPEC.defaultWidth[1]; stepSize: 0.01
                        value: page.val("defaultWidth")
                        format: page.percent
                        onMoved: (v) => page.put("defaultWidth", v)
                    }
                }
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Height"
                    FluentSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.defaultHeight[0]; to: Settings.SPEC.defaultHeight[1]; stepSize: 0.01
                        value: page.val("defaultHeight")
                        format: page.percent
                        onMoved: (v) => page.put("defaultHeight", v)
                    }
                }
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Minimum height"
                    FluentSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.minHeight[0]; to: Settings.SPEC.minHeight[1]; stepSize: 5
                        value: page.val("minHeight")
                        format: page.pxText
                        onMoved: (v) => page.put("minHeight", v)
                    }
                }
            }

            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Stagger"
                description: "How far each stash steps out from the line, by its own amount. 0 lines the pile up"
                FluentSlider {
                    objectName: "jitterSlider"
                    anchors.verticalCenter: parent.verticalCenter
                    from: Settings.SPEC.jitter[0]; to: Settings.SPEC.jitter[1]; stepSize: 0.05
                    value: page.val("jitter")
                    format: page.percent
                    onMoved: (v) => page.put("jitter", v)
                }
            }

            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Remembered sizes"
                description: page.count(page.service.rememberedCount, "app", "apps")
                FluentButton {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Forget"
                    enabled: page.service.rememberedCount > 0
                    onClicked: page.service.forgetSizes()
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Window title on spines"
                description: "After the app's name, as the window's title changes"
                FluentToggle {
                    objectName: "spineTitlesToggle"
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("spineTitles")
                    onToggled: (on) => page.put("spineTitles", on)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Unread badges on spines"
                description: "A red count from the app's taskbar button, or from its window's title"
                FluentToggle {
                    objectName: "badgesToggle"
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("badges")
                    onToggled: (on) => page.put("badges", on)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "App colour"
                description: "Taken from the app's icon, on a stash's window border or on its spine"
                FluentComboBox {
                    objectName: "stashColorCombo"
                    anchors.verticalCenter: parent.verticalCenter
                    model: [{ text: "Window border", value: "border" },
                            { text: "Spine", value: "spine" },
                            { text: "Off", value: "none" }]
                    currentValue: page.val("stashColor")
                    onActivated: (v) => page.put("stashColor", v)
                }
            }
            // Applied at once, as the "Never stashed" list is.
            SettingsExpander {
                width: parent.width
                glyph: ""
                title: "App colours"
                description: "Your own colour for an app, in place of its icon's"
                collapsible: false
                trailing: FluentButton {
                    id: addColour
                    objectName: "addColourButton"
                    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                    text: "Add app"
                    onClicked: {
                        page.refreshApps()
                        var c = page.service.borderCandidates()
                        colourMenu.candidates = c
                        colourMenu.items = c.map(function(a) {
                            var icon = page.iconFor(a.addr, a.exe)
                            return { text: a.name, icon: icon, glyph: icon ? "" : "" }
                        })
                        colourMenu.open(addColour, addColour.viaMouse)
                    }
                    FluentMenu {
                        id: colourMenu
                        objectName: "colourMenu"
                        property var candidates: []
                        emptyText: "No other apps have a window open"
                        onPicked: (i) => page.service.setBorderColor(colourMenu.candidates[i].exe,
                                                                     Settings.nextSwatch(page.service.borderColors))
                    }
                }

                Repeater {
                    model: page.borderRows
                    SettingsCard {
                        id: colourRow
                        required property var modelData
                        width: parent ? parent.width : 0
                        sub: true
                        title: modelData.name
                        icon: page.iconFor(modelData.addr, modelData.exe)
                        glyph: ""
                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: page.px(12)
                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: page.px(6)
                                Repeater {
                                    model: Settings.SWATCHES
                                    Item {
                                        id: swatch
                                        required property string modelData
                                        readonly property bool chosen: colourRow.modelData.color === modelData
                                        objectName: "swatch_" + modelData
                                        width: page.px(24); height: width
                                        activeFocusOnTab: true
                                        Accessible.role: Accessible.RadioButton
                                        Accessible.name: modelData
                                        Accessible.checked: chosen
                                        Accessible.onPressAction: pick()
                                        Keys.onSpacePressed: pick()
                                        Keys.onReturnPressed: pick()
                                        function pick() { page.service.setBorderColor(colourRow.modelData.exe, modelData) }
                                        // The chosen one wears a ring.
                                        Rectangle {
                                            anchors.fill: parent
                                            radius: width / 2
                                            color: "transparent"
                                            border.width: page.px(2)
                                            border.color: Theme.app.winText
                                            visible: swatch.chosen
                                        }
                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: parent.width - page.px(swatch.chosen ? 8 : 4); height: width
                                            radius: width / 2
                                            color: swatch.modelData
                                            border.width: 1
                                            border.color: Theme.app.controlStrokeSecondary
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: { ring.byMouse(); swatch.forceActiveFocus(); swatch.pick() }
                                        }
                                        FocusRing { id: ring; radius: 12 }
                                    }
                                }
                            }
                            FluentButton {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Remove"
                                onClicked: page.service.setBorderColor(colourRow.modelData.exe, "")
                            }
                        }
                    }
                }
            }

            // ── Behaviour ──────────────────────────────────────────
            SettingsHeader { width: parent.width; text: "Behaviour" }

            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Start at sign-in"
                FluentToggle {
                    anchors.verticalCenter: parent.verticalCenter
                    enabled: page.backend !== null
                    checked: page.backend ? page.backend.autostart : false
                    onToggled: (on) => page.backend.autostart = on
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Keep a stash out after a click"
                description: "Until you click somewhere else"
                FluentToggle {
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("clickHold")
                    onToggled: (on) => page.put("clickHold", on)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Win+Alt+H / L takes all the app's windows"
                description: "Win+Alt+Left / Right too"
                FluentToggle {
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("stashAppWindows")
                    onToggled: (on) => page.put("stashAppWindows", on)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "New windows fill the stage"
                description: "A new window opens on the stage of the monitor the pointer is on, as its main window: the one before is stashed. Off, it keeps the size its app gives it, centred on the stage"
                FluentToggle {
                    objectName: "fillNewWindowsToggle"
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("fillNewWindows")
                    onToggled: (on) => page.put("fillNewWindows", on)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Shake a window to stash the others"
                description: "Grab it by its title bar, or anywhere with AltSnap, and shake it side to side"
                FluentToggle {
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("shake")
                    onToggled: (on) => page.put("shake", on)
                }
            }
            // Windows' own setting is the switch (Touchpad.h): tuck can't
            // take a swipe Windows also acts on.
            SettingsCard {
                width: parent.width
                visible: page.backend !== null && page.backend.touchpad
                glyph: ""
                title: "Touchpad swipes"
                description: page.backend && page.backend.threeFingerFree
                    ? "Swipe with 3 fingers toward a side to stash the focused window, back to bring it out"
                    : "Set Three-finger gestures > Swipes to Nothing in Windows' touchpad settings to use them, or have Windows send Win+Alt+H / L"
                FluentButton {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: page.backend !== null && !page.backend.threeFingerFree
                    text: "Open touchpad settings"
                    onClicked: page.backend.openSettings("devices-touchpad")
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Animation time"
                description: "0 makes windows jump"
                FluentSlider {
                    anchors.verticalCenter: parent.verticalCenter
                    from: Settings.SPEC.motionMs[0]; to: Settings.SPEC.motionMs[1]; stepSize: 10
                    value: page.val("motionMs")
                    format: page.msText
                    onMoved: (v) => page.put("motionMs", v)
                }
            }

            // ── Rail ───────────────────────────────────────────────
            SettingsHeader { width: parent.width; text: "Rail" }

            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Rail"
                description: "Start, open windows, status and the clock"
                FluentToggle {
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("rail")
                    onToggled: (on) => page.put("rail", on)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Position"
                description: "Across the top or the bottom of the stage"
                FluentComboBox {
                    objectName: "railCombo"
                    anchors.verticalCenter: parent.verticalCenter
                    model: [{ text: "Top", value: "top" },
                            { text: "Bottom", value: "bottom" }]
                    currentValue: page.val("railPosition")
                    onActivated: (v) => page.put("railPosition", v)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Start button opens"
                FluentComboBox {
                    objectName: "startCombo"
                    anchors.verticalCenter: parent.verticalCenter
                    model: [{ text: "Command Palette", value: "palette" },
                            { text: "Windows Start", value: "start" },
                            { text: "Pocket", value: "pocket" }]
                    currentValue: page.val("startButton")
                    onActivated: (v) => page.put("startButton", v)
                }
            }
            SettingsCard {
                width: parent.width
                visible: page.multiMonitor && page.val("startButton") === "pocket"
                glyph: ""
                title: "Pocket opens on"
                description: "For the Start button and Pocket's hotkey alike"
                FluentComboBox {
                    objectName: "pocketScreenCombo"
                    anchors.verticalCenter: parent.verticalCenter
                    model: page.pocketScreens
                    currentValue: page.val("pocketScreen")
                    onActivated: (v) => page.put("pocketScreen", v)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Start button colour"
                FluentComboBox {
                    objectName: "logoCombo"
                    anchors.verticalCenter: parent.verticalCenter
                    model: [{ text: "Accent", value: "accent" },
                            { text: "Colourful", value: "colorful" }]
                    currentValue: page.val("startLogo")
                    onActivated: (v) => page.put("startLogo", v)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Hide the taskbar"
                description: "While stash mode is on"
                FluentToggle {
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.val("hideTaskbar")
                    onToggled: (on) => page.put("hideTaskbar", on)
                }
            }

            // ── Never stashed ──────────────────────────────────────
            SettingsHeader { width: parent.width; text: "Never stashed" }

            SettingsExpander {
                width: parent.width
                glyph: ""
                title: "Apps left alone"
                description: "Their stashes are put back. Windows' own shell is always left alone."
                collapsible: false
                trailing: FluentButton {
                    id: addApp
                    objectName: "addAppButton"
                    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                    text: "Add app"
                    onClicked: {
                        page.refreshApps()
                        var c = page.service.excludeCandidates()
                        addMenu.candidates = c
                        addMenu.items = c.map(function(a) {
                            var icon = page.iconFor(a.addr, a.exe)
                            return { text: a.name, icon: icon, glyph: icon ? "" : "" }
                        })
                        addMenu.open(addApp, addApp.viaMouse)
                    }
                    FluentMenu {
                        id: addMenu
                        objectName: "addMenu"
                        property var candidates: []
                        emptyText: "No other apps have a window open"
                        onPicked: (i) => page.service.addExclude(addMenu.candidates[i].exe)
                    }
                }

                Repeater {
                    model: page.excludeRows
                    SettingsCard {
                        id: appRow
                        required property var modelData
                        width: parent ? parent.width : 0
                        sub: true
                        title: modelData.name
                        // A plain exe is an app: its icon, or a generic one
                        // while it has no window open. A pattern has neither.
                        icon: modelData.plain ? page.iconFor(modelData.addr, modelData.exe) : ""
                        glyph: modelData.plain ? "" : ""
                        FluentButton {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Remove"
                            onClicked: page.service.removeExclude(appRow.modelData.entry)
                        }
                    }
                }
            }

            Item {
                width: parent.width
                height: reset.height + page.px(19)
                FluentButton {
                    id: reset
                    objectName: "resetButton"
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    text: "Reset to defaults"
                    onClicked: page.putDefaults()
                }
            }
        }
    }

    FluentScrollBar {
        id: scroll
        flick: flick
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: applyBar.top
    }

    // What the draft holds, and Apply / Discard: up from the bottom while
    // there is something to apply. Ctrl+S applies.
    Item {
        id: applyBar
        objectName: "applyBar"
        width: parent.width
        height: page.px(64)
        y: page.pending ? parent.height - height : parent.height
        visible: y < parent.height
        Behavior on y { enabled: Theme.appMotion; NumberAnimation { duration: Theme.durFast; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.fill: parent
            color: Theme.app.baseSolid
            Rectangle { width: parent.width; height: 1; color: Theme.app.winDivider }
        }
        // Clicks don't fall through to the page under it.
        MouseArea { anchors.fill: parent }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: page.px(32)
            anchors.verticalCenter: parent.verticalCenter
            text: page.count(page.pending, "change", "changes") + " not applied yet"
            font.family: Theme.fontSans
            font.pixelSize: page.px(14)
            color: Theme.app.winText
        }
        Row {
            anchors.right: parent.right
            anchors.rightMargin: page.px(32)
            anchors.verticalCenter: parent.verticalCenter
            spacing: page.px(8)
            FluentButton {
                text: "Discard"
                onClicked: page.discard()
            }
            FluentButton {
                objectName: "applyButton"
                accent: true
                text: "Apply"
                onClicked: page.apply()
            }
        }
    }
    Shortcut {
        sequence: "Ctrl+S"
        enabled: page.pending > 0
        onActivated: page.apply()
    }
}
