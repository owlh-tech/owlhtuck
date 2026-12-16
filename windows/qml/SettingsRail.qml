import QtQuick

// Settings, Rail: the bar across each stage, its Start button and the
// taskbar. Windows only: the Mac has no rail (docs/WINDOWS.md).
Column {
    id: pane
    required property var page
    readonly property string title: qsTr("Rail")
    readonly property string glyph: ""
    readonly property var keys: ["rail", "railPosition", "startButton", "pocketScreen", "startLogo", "hideTaskbar"]
    function px(v) { return Math.round(v * Theme.appScale) }
    spacing: px(3)

    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Rail")
        description: qsTr("Start, open windows, status and the clock")
        FluentToggle {
            objectName: "railToggle"
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("rail")
            onToggled: (on) => pane.page.put("rail", on)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Position")
        description: qsTr("Across the top or the bottom of the stage")
        FluentComboBox {
            objectName: "railCombo"
            anchors.verticalCenter: parent.verticalCenter
            model: [{ text: qsTr("Top"), value: "top" },
                    { text: qsTr("Bottom"), value: "bottom" }]
            currentValue: pane.page.val("railPosition")
            onActivated: (v) => pane.page.put("railPosition", v)
        }
    }

    // ── Start button ───────────────────────────────────────────
    SettingsHeader { width: parent.width; text: qsTr("Start button") }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Start button opens")
        FluentComboBox {
            objectName: "startCombo"
            anchors.verticalCenter: parent.verticalCenter
            model: [{ text: qsTr("Command Palette"), value: "palette" },
                    { text: qsTr("Windows Start"), value: "start" },
                    { text: "Pocket", value: "pocket" }]
            currentValue: pane.page.val("startButton")
            onActivated: (v) => pane.page.put("startButton", v)
        }
    }
    SettingsCard {
        width: parent.width
        visible: pane.page.multiMonitor && pane.page.val("startButton") === "pocket"
        glyph: ""
        title: qsTr("Pocket opens on")
        description: qsTr("For the Start button and Pocket's hotkey alike")
        FluentComboBox {
            objectName: "pocketScreenCombo"
            anchors.verticalCenter: parent.verticalCenter
            model: pane.page.pocketScreens
            currentValue: pane.page.val("pocketScreen")
            onActivated: (v) => pane.page.put("pocketScreen", v)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Start button colour")
        FluentComboBox {
            objectName: "logoCombo"
            anchors.verticalCenter: parent.verticalCenter
            model: [{ text: qsTr("Accent"), value: "accent" },
                    { text: qsTr("Colourful"), value: "colorful" }]
            currentValue: pane.page.val("startLogo")
            onActivated: (v) => pane.page.put("startLogo", v)
        }
    }

    // ── Taskbar ────────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: qsTr("Taskbar") }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Hide the taskbar")
        description: qsTr("While stash mode is on")
        FluentToggle {
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("hideTaskbar")
            onToggled: (on) => pane.page.put("hideTaskbar", on)
        }
    }
}
