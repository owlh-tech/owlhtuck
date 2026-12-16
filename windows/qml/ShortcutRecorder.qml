pragma ComponentBehavior: Bound
import QtQuick
import "Settings.js" as Settings

// One shortcut on the Keyboard page, as a button: its keys as key caps
// (KeyCaps), "None" without one. A click (or Space, Enter) starts recording
// its new key, and the button says so until the key comes or the recording
// ends (SettingsPage.takeKey). Clicked again while recording, it stops.
Item {
    id: rec
    objectName: "recorder_" + binding
    required property var page
    required property string binding
    readonly property string combo: page.hotkey(binding)
    readonly property bool recording: page.recording === binding

    function px(v) { return Math.round(v * Theme.appScale) }
    function _start() { if (enabled) page.startRecording(binding) }

    implicitWidth: Math.max(px(96), (recording ? prompt.implicitWidth : combo === "" ? none.implicitWidth : caps.implicitWidth) + px(16))
    implicitHeight: px(34)
    activeFocusOnTab: enabled
    Accessible.role: Accessible.Button
    Accessible.name: recording ? qsTr("Press the new keys. Escape cancels, Backspace removes the key")
                               : combo === "" ? qsTr("No key. Press to change") : qsTr("%1. Press to change").arg(combo)
    Accessible.onPressAction: _start()
    Keys.onSpacePressed: _start()
    Keys.onReturnPressed: _start()
    Keys.onEnterPressed: _start()

    Rectangle {
        anchors.fill: parent
        radius: rec.px(Theme.radiusControl)
        color: area.pressed ? Theme.app.controlFillActive : area.containsMouse ? Theme.app.controlFillHover : Theme.app.controlFill
        border.width: rec.recording ? Math.max(2, rec.px(2)) : Math.max(1, rec.px(1))
        border.color: rec.recording ? Theme.app.accent : Theme.app.controlStroke
    }
    KeyCaps {
        id: caps
        visible: !rec.recording && rec.combo !== ""
        anchors.centerIn: parent
        keys: Settings.keyParts(rec.combo)
    }
    Text {
        id: none
        visible: !rec.recording && rec.combo === ""
        anchors.centerIn: parent
        text: qsTr("None")
        font.family: Theme.fontSans
        font.pixelSize: rec.px(14)
        color: Theme.app.winTextSecond
    }
    Text {
        id: prompt
        visible: rec.recording
        anchors.centerIn: parent
        text: qsTr("Press the keys")
        font.family: Theme.fontSans
        font.pixelSize: rec.px(14)
        color: Theme.app.winText
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: rec.enabled
        onPressed: { ring.byMouse(); rec.forceActiveFocus(Qt.MouseFocusReason) }
        onClicked: rec.page.startRecording(rec.binding)
    }

    FocusRing { id: ring }
}
