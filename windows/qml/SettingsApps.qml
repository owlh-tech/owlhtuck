pragma ComponentBehavior: Bound
import QtQuick
import "Settings.js" as Settings

// Settings, Apps: the apps that are never stashed, and your own colours for
// apps. Both lists apply at once (they move no windows). As the Mac's Apps
// tab.
Column {
    id: pane
    required property var page
    readonly property string title: qsTr("Apps")
    readonly property string glyph: ""
    readonly property var keys: []
    function px(v) { return Math.round(v * Theme.appScale) }
    spacing: px(3)

    SettingsExpander {
        width: parent.width
        glyph: ""
        title: qsTr("Apps left alone")
        description: qsTr("Never stashed: their stashes are put back. Windows' own shell is always left alone.")
        collapsible: false
        trailing: FluentButton {
            id: addApp
            objectName: "addAppButton"
            anchors.verticalCenter: parent ? parent.verticalCenter : undefined
            text: qsTr("Add app")
            onClicked: {
                pane.page.refreshApps()
                var c = pane.page.service.excludeCandidates()
                addMenu.candidates = c
                addMenu.items = c.map(function(a) {
                    var icon = pane.page.iconFor(a.addr, a.exe)
                    return { text: a.name, icon: icon, glyph: icon ? "" : "" }
                })
                addMenu.open(addApp, addApp.viaMouse)
            }
            FluentMenu {
                id: addMenu
                objectName: "addMenu"
                property var candidates: []
                emptyText: qsTr("No other apps have a window open")
                onPicked: (i) => pane.page.service.addExclude(addMenu.candidates[i].exe)
            }
        }

        Repeater {
            model: pane.page.excludeRows
            SettingsCard {
                id: appRow
                required property var modelData
                width: parent ? parent.width : 0
                sub: true
                title: modelData.name
                // A plain exe is an app: its icon, or a generic one while it
                // has no window open. A pattern has neither.
                icon: modelData.plain ? pane.page.iconFor(modelData.addr, modelData.exe) : ""
                glyph: modelData.plain ? "" : ""
                FluentButton {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Remove")
                    onClicked: pane.page.service.removeExclude(appRow.modelData.entry)
                }
            }
        }
    }

    SettingsExpander {
        width: parent.width
        glyph: ""
        title: qsTr("App colours")
        description: qsTr("Your own colour for an app, in place of its icon's. Shown while App colour (General) is on")
        collapsible: false
        trailing: FluentButton {
            id: addColour
            objectName: "addColourButton"
            anchors.verticalCenter: parent ? parent.verticalCenter : undefined
            text: qsTr("Add app")
            onClicked: {
                pane.page.refreshApps()
                var c = pane.page.service.borderCandidates()
                colourMenu.candidates = c
                colourMenu.items = c.map(function(a) {
                    var icon = pane.page.iconFor(a.addr, a.exe)
                    return { text: a.name, icon: icon, glyph: icon ? "" : "" }
                })
                colourMenu.open(addColour, addColour.viaMouse)
            }
            FluentMenu {
                id: colourMenu
                objectName: "colourMenu"
                property var candidates: []
                emptyText: qsTr("No other apps have a window open")
                onPicked: (i) => pane.page.service.setBorderColor(colourMenu.candidates[i].exe,
                                                                  Settings.nextSwatch(pane.page.service.borderColors))
            }
        }

        Repeater {
            model: pane.page.borderRows
            SettingsCard {
                id: colourRow
                required property var modelData
                width: parent ? parent.width : 0
                sub: true
                title: modelData.name
                icon: pane.page.iconFor(modelData.addr, modelData.exe)
                glyph: ""
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: pane.px(12)
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: pane.px(6)
                        Repeater {
                            model: Settings.SWATCHES
                            Item {
                                id: swatch
                                required property string modelData
                                readonly property bool chosen: colourRow.modelData.color === modelData
                                objectName: "swatch_" + modelData
                                width: pane.px(24); height: width
                                activeFocusOnTab: true
                                Accessible.role: Accessible.RadioButton
                                Accessible.name: modelData
                                Accessible.checked: chosen
                                Accessible.onPressAction: pick()
                                Keys.onSpacePressed: pick()
                                Keys.onReturnPressed: pick()
                                function pick() { pane.page.service.setBorderColor(colourRow.modelData.exe, modelData) }
                                // The chosen one wears a ring.
                                Rectangle {
                                    anchors.fill: parent
                                    radius: width / 2
                                    color: "transparent"
                                    border.width: pane.px(2)
                                    border.color: Theme.app.winText
                                    visible: swatch.chosen
                                }
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: parent.width - pane.px(swatch.chosen ? 8 : 4); height: width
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
                        text: qsTr("Remove")
                        onClicked: pane.page.service.setBorderColor(colourRow.modelData.exe, "")
                    }
                }
            }
        }
    }
}
