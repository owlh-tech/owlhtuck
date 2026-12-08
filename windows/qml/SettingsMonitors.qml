import QtQuick

// Settings, Monitors: on which tuck runs, picked on a drawing of them. With
// one monitor connected there is nothing to pick, and the page says so. As
// the Mac's Screens tab.
Column {
    id: pane
    required property var page
    readonly property string title: "Monitors"
    readonly property string glyph: ""
    readonly property var keys: ["disabledMonitors"]
    function px(v) { return Math.round(v * Theme.appScale) }
    spacing: px(3)

    MonitorPicker {
        objectName: "monitorPicker"
        width: parent.width
        visible: pane.page.multiMonitor
        monitors: pane.page.monitors
        enabledKeys: pane.page.monitorsOn
        note: pane.page.monitorsOn.length > 1
            ? "Click a monitor to turn tuck on or off there"
            : "Tuck stays on at least one monitor. Turn another one on first."
        onToggled: (key, on) => pane.page.putMonitor(key, on)
    }
    SettingsCard {
        objectName: "oneMonitor"
        width: parent.width
        visible: !pane.page.multiMonitor
        glyph: ""
        title: "One monitor"
        description: "Connect another monitor to choose where tuck runs"
    }
    SettingsNote {
        width: parent.width
        visible: pane.page.multiMonitor
        text: "The choice is kept per monitor, also while it's unplugged. Turning tuck off on a monitor puts its stashes back."
    }
}
