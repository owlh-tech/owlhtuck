import QtQuick
import "Settings.js" as Settings

// Settings, Stashes: the preview again, a new stash's size, the stagger in
// the gutter and the sizes tuck remembers. As the Mac's Stashes tab.
Column {
    id: pane
    required property var page
    readonly property string title: "Stashes"
    readonly property string glyph: ""
    readonly property var keys: ["defaultWidth", "defaultHeight", "minHeight", "jitter"]
    function px(v) { return Math.round(v * Theme.appScale) }
    spacing: px(3)

    StashPreview {
        objectName: "stashesPreview"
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
                value: pane.page.val("defaultWidth")
                format: pane.page.percent
                onMoved: (v) => pane.page.put("defaultWidth", v)
            }
        }
        SettingsCard {
            width: parent.width
            sub: true
            title: "Height"
            FluentSlider {
                anchors.verticalCenter: parent.verticalCenter
                from: Settings.SPEC.defaultHeight[0]; to: Settings.SPEC.defaultHeight[1]; stepSize: 0.01
                value: pane.page.val("defaultHeight")
                format: pane.page.percent
                onMoved: (v) => pane.page.put("defaultHeight", v)
            }
        }
        SettingsCard {
            width: parent.width
            sub: true
            title: "Minimum height"
            FluentSlider {
                anchors.verticalCenter: parent.verticalCenter
                from: Settings.SPEC.minHeight[0]; to: Settings.SPEC.minHeight[1]; stepSize: 5
                value: pane.page.val("minHeight")
                format: pane.page.pxText
                onMoved: (v) => pane.page.put("minHeight", v)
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
            value: pane.page.val("jitter")
            format: pane.page.percent
            onMoved: (v) => pane.page.put("jitter", v)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: "Remembered sizes"
        description: pane.page.count(pane.page.service.rememberedCount, "app", "apps")
        FluentButton {
            anchors.verticalCenter: parent.verticalCenter
            text: "Forget"
            enabled: pane.page.service.rememberedCount > 0
            onClicked: pane.page.service.forgetSizes()
        }
    }
    SettingsNote {
        width: parent.width
        text: "Resize a stash and tuck remembers that size for its app, on screens of that size."
    }
}
