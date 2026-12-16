pragma ComponentBehavior: Bound
import QtQuick
import "Settings.js" as Settings

// Settings, Keyboard: the one setting about tuck's keys, and every key it
// listens to, from the setting `hotkeys` (Settings.HOTKEYS has the defaults).
// Each key is a recorder (ShortcutRecorder): click it, press the new keys,
// Apply. A row whose key differs from the default can be reset, and so can
// all of them. A key Windows or another program keeps is refused, or said
// on its row. As the Mac's Keys tab.
Column {
    id: pane
    required property var page
    readonly property string title: "Keyboard"
    readonly property string glyph: "\ue765"
    readonly property var keys: ["stashAppWindows", "hotkeys"]
    function px(v) { return Math.round(v * Theme.appScale) }
    spacing: px(3)

    readonly property string sideKeys: Settings.pairText(page.hotkey("left"), page.hotkey("right"))
    readonly property string arrowKeys: Settings.pairText(page.hotkey("leftArrow"), page.hotkey("rightArrow"))

    SettingsCard {
        width: parent.width
        glyph: "\ue8a5"
        title: (pane.sideKeys || "Stashing to a side") + " takes all the app's windows"
        description: "Its other windows on the same stage go to the same side." + (pane.arrowKeys ? " " + pane.arrowKeys + " too" : "")
        FluentToggle {
            objectName: "stashAppWindowsToggle"
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("stashAppWindows")
            onToggled: (on) => pane.page.put("stashAppWindows", on)
        }
    }

    // ── Shortcuts ──────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: "Shortcuts" }

    component ShortcutRow: SettingsCard {
        id: row
        required property var modelData
        width: parent ? parent.width : 0
        title: modelData.title
        description: pane.page.recording !== "" && modelData.ids.indexOf(pane.page.recording) >= 0
                     ? "Esc cancels, Backspace removes the key" : (modelData.description || "")
        warning: modelData.ids.map(function(id) { return pane.page.hotkeyWarning(id) })
                              .filter(function(w) { return w !== "" }).join(". ")
        FluentButton {
            objectName: "reset_" + row.modelData.ids[0]
            anchors.verticalCenter: parent.verticalCenter
            visible: row.modelData.ids.some(function(id) { return pane.page.hotkeyChanged(id) })
            text: "Reset"
            onClicked: row.modelData.ids.forEach(function(id) { pane.page.putHotkey(id, Settings.hotkeyOf({}, id)) })
        }
        Repeater {
            model: row.modelData.ids
            ShortcutRecorder {
                required property string modelData
                anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                page: pane.page
                binding: modelData
            }
        }
    }

    Repeater {
        model: [
            { title: "Stash to the left", ids: ["left", "leftArrow"] },
            { title: "Stash to the right", ids: ["right", "rightArrow"] },
            { title: "Bring the stash out, or leave the window alone on its stage", ids: ["unstash"] },
            { title: "Stash all the others", ids: ["others"] },
            { title: "Swap a stash and the stage", description: "The focused stash, or the one under the pointer", ids: ["swap"] },
            { title: "Put all stashes back", ids: ["restoreAll"] }
        ]
        ShortcutRow {}
    }
    SettingsCard {
        width: parent.width
        title: "Swap the stash you click and the stage"
        KeyCaps {
            anchors.verticalCenter: parent.verticalCenter
            keys: ["Win", "Alt", "Click"]
        }
    }

    // ── Tiling ─────────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: "Tiling" }

    Repeater {
        model: [
            { title: "Move a tile left", description: "While tiling is on (General)", ids: ["tileLeft"] },
            { title: "Move a tile down", ids: ["tileDown"] },
            { title: "Move a tile up", ids: ["tileUp"] },
            { title: "Move a tile right", ids: ["tileRight"] }
        ]
        ShortcutRow {}
    }

    SettingsCard {
        width: parent.width
        title: "Reset all shortcuts"
        description: "Back to Win+Alt and the keys tuck came with"
        FluentButton {
            objectName: "resetHotkeys"
            anchors.verticalCenter: parent.verticalCenter
            enabled: pane.page.hotkeysChanged
            text: "Reset all"
            onClicked: pane.page.resetHotkeys()
        }
    }
}
