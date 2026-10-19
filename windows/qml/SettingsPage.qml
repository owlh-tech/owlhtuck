pragma ComponentBehavior: Bound
import QtQuick
import "Settings.js" as Settings

// The settings window's one page, in the Mac settings window's order and
// names, drawn as Windows 11 Settings: a title, groups of cards, expanders
// for rows that belong together. Every control shows the service's value
// and asks the service to change it (StashService.setValue and friends),
// so an edit to settings.json or `tuck-win.exe set` shows here at once, and
// a refused change never shows. Kept apart from SettingsWindow so a test
// can load it with a stand-in service (tests/tst_settingswindow.qml).
Item {
    id: page
    required property var service
    // Start at sign-in (Backend.autostart); null leaves the toggle off.
    property var backend: null

    function px(v) { return Math.round(v * Theme.appScale) }
    function count(n, one, many) { return n === 1 ? "1 " + one : n + " " + many }
    function percent(v) { return Math.round(v * 100) + " %" }
    function pxText(v) { return Math.round(v) + " px" }
    function msText(v) { return Math.round(v) + " ms" }

    // The programs open now, for the names and icons in "Never stashed".
    property var _apps: ({})
    function refreshApps() { if (service.runningApps) _apps = service.runningApps() }
    readonly property var excludeRows: Settings.excludeRows(service.exclude, _apps)
    function iconFor(addr, exe) { return addr ? "image://appicon/" + addr + "/" + exe + "/0" : "" }

    Component.onCompleted: refreshApps()
    Connections {
        target: page.service
        function onExcludeChanged() { page.refreshApps() }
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

            // ── Gutters ────────────────────────────────────────────
            SettingsHeader { width: parent.width; text: "Gutters" }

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
                        checked: page.service.sides !== "right"
                        // Both off is refused, as on the Mac: it springs back.
                        onToggled: (on) => { if (!page.service.setSide("left", on)) leftToggle.bounce() }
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
                        checked: page.service.sides !== "left"
                        onToggled: (on) => { if (!page.service.setSide("right", on)) rightToggle.bounce() }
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
                        value: page.service.ratio
                        format: page.percent
                        onMoved: (v) => page.service.setValue("ratio", v)
                    }
                }
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "At most (large screen)"
                    FluentSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.gutterMax[0]; to: Settings.SPEC.gutterMax[1]; stepSize: 10
                        value: page.service.gutterMax
                        format: page.pxText
                        onMoved: (v) => page.service.setValue("gutterMax", v)
                    }
                }
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Small screen"
                    FluentSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.stageMargin[0]; to: Settings.SPEC.stageMargin[1]; stepSize: 5
                        value: page.service.stageMargin
                        format: page.pxText
                        onMoved: (v) => page.service.setValue("stageMargin", v)
                    }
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
                        value: page.service.defaultWidth
                        format: page.percent
                        onMoved: (v) => page.service.setValue("defaultWidth", v)
                    }
                }
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Height"
                    FluentSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.defaultHeight[0]; to: Settings.SPEC.defaultHeight[1]; stepSize: 0.01
                        value: page.service.defaultHeight
                        format: page.percent
                        onMoved: (v) => page.service.setValue("defaultHeight", v)
                    }
                }
                SettingsCard {
                    width: parent.width
                    sub: true
                    title: "Minimum height"
                    FluentSlider {
                        anchors.verticalCenter: parent.verticalCenter
                        from: Settings.SPEC.minHeight[0]; to: Settings.SPEC.minHeight[1]; stepSize: 5
                        value: page.service.minHeight
                        format: page.pxText
                        onMoved: (v) => page.service.setValue("minHeight", v)
                    }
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
                    checked: page.service.clickHold
                    onToggled: (on) => page.service.setValue("clickHold", on)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Win+Alt+H / L takes all the app's windows"
                FluentToggle {
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.service.stashAppWindows
                    onToggled: (on) => page.service.setValue("stashAppWindows", on)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Shake a window to stash the others"
                description: "Grab it by its title bar, or anywhere with AltSnap, and shake it side to side"
                FluentToggle {
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.service.shake
                    onToggled: (on) => page.service.setValue("shake", on)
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
                    : "Set Three-finger gestures > Swipes to Nothing in Windows' touchpad settings to use them"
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
                    value: page.service.motionMs
                    format: page.msText
                    onMoved: (v) => page.service.setValue("motionMs", v)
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
                    checked: page.service.rail
                    onToggled: (on) => page.service.setValue("rail", on)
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
                    currentValue: page.service.railPosition
                    onActivated: (v) => page.service.setValue("railPosition", v)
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
                    currentValue: page.service.startButton
                    onActivated: (v) => page.service.setValue("startButton", v)
                }
            }
            SettingsCard {
                width: parent.width
                glyph: ""
                title: "Hide the taskbar"
                description: "While stash mode is on"
                FluentToggle {
                    anchors.verticalCenter: parent.verticalCenter
                    checked: page.service.hideTaskbar
                    onToggled: (on) => page.service.setValue("hideTaskbar", on)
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
                    onClicked: page.service.resetDefaults()
                }
            }
        }
    }

    FluentScrollBar {
        id: scroll
        flick: flick
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
    }
}
