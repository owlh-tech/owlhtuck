pragma ComponentBehavior: Bound
import QtQuick

// Settings, Keyboard: the one setting about tuck's keys, and every key it
// listens to (Hooks.cpp, kHotkeys and kTileHotkeys), drawn as key caps.
// As the Mac's Keys tab.
Column {
    id: pane
    required property var page
    readonly property string title: "Keyboard"
    readonly property string glyph: ""
    readonly property var keys: ["stashAppWindows"]
    function px(v) { return Math.round(v * Theme.appScale) }
    spacing: px(3)

    SettingsCard {
        width: parent.width
        glyph: ""
        title: "Win+Alt+H / L takes all the app's windows"
        description: "Its other windows on the same stage go to the same side. Win+Alt+Left / Right too"
        FluentToggle {
            objectName: "stashAppWindowsToggle"
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("stashAppWindows")
            onToggled: (on) => pane.page.put("stashAppWindows", on)
        }
    }

    // ── Shortcuts ──────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: "Shortcuts" }

    Repeater {
        model: [
            { title: "Stash to the left / right", description: "Win+Alt+Left / Right too",
              keys: ["Win", "Alt", "H", "/", "L"] },
            { title: "Bring the stash out, or leave the window alone on its stage", description: "",
              keys: ["Win", "Alt", "Enter"] },
            { title: "Stash all the others", description: "", keys: ["Win", "Alt", "Space"] },
            { title: "Swap a stash and the stage", description: "The focused stash, or the one under the pointer",
              keys: ["Win", "Alt", "J"] },
            { title: "Put all stashes back", description: "", keys: ["Win", "Alt", "U"] },
            { title: "Swap the stash you click and the stage", description: "", keys: ["Win", "Alt", "Click"] }
        ]
        SettingsCard {
            id: shortcut
            required property var modelData
            width: parent ? parent.width : 0
            title: modelData.title
            description: modelData.description
            KeyCaps {
                anchors.verticalCenter: parent.verticalCenter
                keys: shortcut.modelData.keys
            }
        }
    }

    // ── Tiling ─────────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: "Tiling" }

    SettingsCard {
        width: parent.width
        title: "Move a tile left, down, up or right"
        description: "While tiling is on (General)"
        KeyCaps {
            anchors.verticalCenter: parent.verticalCenter
            keys: ["Win", "Alt", "Shift", "H", "/", "J", "/", "K", "/", "L"]
        }
    }
}
