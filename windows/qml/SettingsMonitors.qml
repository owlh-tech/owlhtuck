import QtQuick

// Settings, Monitors: on which tuck runs, and which gutters each one has,
// picked on a drawing of them: a click on a monitor turns tuck on or off
// there, a click on one of its gutters that gutter. With one monitor
// connected there is nothing to pick, and the page says so. As the Mac's
// Screens tab, which has no gutters of its own.
Column {
    id: pane
    required property var page
    readonly property string title: qsTr("Monitors")
    readonly property string glyph: ""
    readonly property var keys: ["disabledMonitors", "monitorSides"]
    function px(v) { return Math.round(v * Theme.appScale) }
    spacing: px(3)

    MonitorPicker {
        objectName: "monitorPicker"
        width: parent.width
        visible: pane.page.multiMonitor
        monitors: pane.page.monitors
        enabledKeys: pane.page.monitorsOn
        gutters: pane.page.gutters
        note: pane.page.monitorsOn.length > 1
              ? qsTr("Click a monitor to turn tuck on or off there. The strips are its gutters: click one to turn it on or off.")
              : qsTr("Tuck stays on at least one monitor. Turn another one on first. The strips are its gutters: click one to turn it on or off.")
        onToggled: (key, on) => pane.page.putMonitor(key, on)
        onSideToggled: (key, side, on) => pane.page.putMonitorSide(key, side, on)
    }
    SettingsCard {
        objectName: "oneMonitor"
        width: parent.width
        visible: !pane.page.multiMonitor
        glyph: ""
        title: qsTr("One monitor")
        description: qsTr("Connect another monitor to choose where tuck runs")
    }
    SettingsNote {
        width: parent.width
        visible: pane.page.multiMonitor
        text: qsTr("The choice is kept per monitor, also while it's unplugged. Turning tuck off on a monitor puts its stashes back. A monitor keeps at least one gutter; Gutters sets them for every monitor at once.")
    }
}
