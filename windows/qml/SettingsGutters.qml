import QtQuick
import "Settings.js" as Settings

// Settings, Gutters: the preview, which sides, how wide, and the line around
// the stage. As the Mac's Gutters tab.
Column {
    id: pane
    required property var page
    readonly property string title: qsTr("Gutters")
    readonly property string glyph: ""
    readonly property var keys: ["sides", "ratio", "gutterMax", "stageMargin", "hairline"]
    function px(v) { return Math.round(v * Theme.appScale) }
    spacing: px(3)

    StashPreview {
        objectName: "preview"
        width: parent.width
        values: pane.page.values
        monitors: pane.page.monitors
        disabled: pane.page.val("disabledMonitors") || []
        monitorSides: pane.page.val("monitorSides") || ({})
        stashes: pane.page.stashes
        taskbars: pane.page.taskbars
        applied: pane.page.applied
    }

    SettingsExpander {
        width: parent.width
        glyph: ""
        title: qsTr("Sides")
        description: pane.page.multiMonitor
            ? (pane.page.ownSides > 0
               ? (pane.page.ownSides === 1 ? qsTr("On every monitor, but 1 monitor has its own (Monitors)")
                  : qsTr("On every monitor, but %1 monitors have its own (Monitors)").arg(pane.page.ownSides))
               : qsTr("On every monitor. One monitor's own are set under Monitors"))
            : qsTr("Where stashed windows are kept")
        SettingsCard {
            width: parent.width
            sub: true
            title: qsTr("Left gutter")
            FluentToggle {
                id: leftToggle
                objectName: "leftToggle"
                anchors.verticalCenter: parent.verticalCenter
                checked: pane.page.val("sides") !== "right"
                // Both off is refused, as on the Mac: it springs back.
                onToggled: (on) => { if (!pane.page.putSide("left", on)) leftToggle.bounce() }
            }
        }
        SettingsCard {
            width: parent.width
            sub: true
            title: qsTr("Right gutter")
            FluentToggle {
                id: rightToggle
                objectName: "rightToggle"
                anchors.verticalCenter: parent.verticalCenter
                checked: pane.page.val("sides") !== "left"
                onToggled: (on) => { if (!pane.page.putSide("right", on)) rightToggle.bounce() }
            }
        }
    }

    SettingsExpander {
        width: parent.width
        glyph: ""
        title: qsTr("Width")
        description: qsTr("A small screen is up to 2560 px wide, like a laptop")
        SettingsCard {
            width: parent.width
            sub: true
            title: qsTr("Large screen")
            FluentSlider {
                objectName: "ratioSlider"
                anchors.verticalCenter: parent.verticalCenter
                from: Settings.SPEC.ratio[0]; to: Settings.SPEC.ratio[1]; stepSize: 0.01
                value: pane.page.val("ratio")
                format: pane.page.percent
                onMoved: (v) => pane.page.put("ratio", v)
            }
        }
        SettingsCard {
            width: parent.width
            sub: true
            title: qsTr("At most (large screen)")
            FluentSlider {
                anchors.verticalCenter: parent.verticalCenter
                from: Settings.SPEC.gutterMax[0]; to: Settings.SPEC.gutterMax[1]; stepSize: 10
                value: pane.page.val("gutterMax")
                format: pane.page.pxText
                onMoved: (v) => pane.page.put("gutterMax", v)
            }
        }
        SettingsCard {
            width: parent.width
            sub: true
            title: qsTr("Small screen")
            FluentSlider {
                anchors.verticalCenter: parent.verticalCenter
                from: Settings.SPEC.stageMargin[0]; to: Settings.SPEC.stageMargin[1]; stepSize: 5
                value: pane.page.val("stageMargin")
                format: pane.page.pxText
                onMoved: (v) => pane.page.put("stageMargin", v)
            }
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Line around the stage")
        description: qsTr("Stashes tuck behind it, drawn or not")
        FluentToggle {
            objectName: "hairlineToggle"
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("hairline")
            onToggled: (on) => pane.page.put("hairline", on)
        }
    }
}
