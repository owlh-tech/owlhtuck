import QtQuick
import "Settings.js" as Settings

// Settings, General: the mode, start at sign-in, the pointer, the stage and
// how stashes look. As the Mac's General tab.
Column {
    id: pane
    required property var page
    readonly property string title: "General"
    readonly property string glyph: ""
    // The settings on this page, for the dot in the navigation pane.
    readonly property var keys: ["clickHold", "shake", "fillNewWindows", "tiling", "tileGap",
                                 "spineTitles", "badges", "stashColor", "motionMs"]
    function px(v) { return Math.round(v * Theme.appScale) }
    spacing: px(3)
    // The keys that stash left and right, as applied (Windows sends the
    // real ones): "Win+Alt+H / L".
    readonly property string sideKeys: Settings.pairText(Settings.hotkeyOf(page.service.hotkeys, "left"),
                                                         Settings.hotkeyOf(page.service.hotkeys, "right"))

    // ── About ──────────────────────────────────────────────────
    // The version (Version.h, from CMakeLists.txt) and the update check
    // (Updates.h): it asks GitHub only when the button is pressed.
    readonly property string releasesUrl: "https://github.com/owlh-tech/owlhtuck/releases"
    readonly property var updates: pane.page.backend ? pane.page.backend.updates : null
    readonly property string updateState: updates ? updates.state : "idle"

    SettingsHeader { width: parent.width; text: "About" }

    SettingsCard {
        objectName: "aboutCard"
        width: parent.width
        glyph: "\ue946"
        title: pane.page.backend ? "OwlhTuck " + pane.page.backend.version : "OwlhTuck"
        description: {
            switch (pane.updateState) {
            case "checking": return "Checking for updates..."
            case "current":  return "Up to date"
            case "newer":    return "OwlhTuck " + pane.updates.latest + " is available"
            case "failed":   return "Could not check for updates. " + pane.updates.error
            default:         return "Checks for updates only when you ask"
            }
        }
        FluentButton {
            objectName: "updateOpenButton"
            anchors.verticalCenter: parent.verticalCenter
            visible: pane.updateState === "newer"
            accent: true
            text: "Open release page"
            onClicked: Qt.openUrlExternally(pane.updates.url)
        }
        FluentButton {
            objectName: "updateCheckButton"
            anchors.verticalCenter: parent.verticalCenter
            enabled: pane.updates !== null && pane.updateState !== "checking"
            text: "Check for updates"
            onClicked: pane.updates.check()
        }
    }
    SettingsCard {
        width: parent.width
        glyph: "\ue8a7"
        title: "Releases"
        description: "Every version, with what changed in it"
        FluentButton {
            anchors.verticalCenter: parent.verticalCenter
            text: "Open releases"
            onClicked: Qt.openUrlExternally(pane.releasesUrl)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: "\ue8a5"
        title: "Licence"
        description: "MIT. Copyright (c) 2026 Lucas Halvarsson and Oliwer Weber"
        FluentButton {
            anchors.verticalCenter: parent.verticalCenter
            text: "Open licence"
            onClicked: Qt.openUrlExternally("https://github.com/owlh-tech/owlhtuck/blob/main/LICENSE")
        }
    }

    // ── Mode ───────────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: "Mode" }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: "Stash mode"
        description: pane.page.count(pane.page.service.count, "window stashed", "windows stashed")
        FluentButton {
            anchors.verticalCenter: parent.verticalCenter
            text: "Restore all"
            enabled: pane.page.service.enabled && pane.page.service.count > 0
            onClicked: pane.page.service.restoreAll()
        }
        FluentToggle {
            objectName: "enabledToggle"
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.service.enabled
            onToggled: (on) => pane.page.service.setEnabled(on)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: "Start at sign-in"
        FluentToggle {
            anchors.verticalCenter: parent.verticalCenter
            enabled: pane.page.backend !== null
            checked: pane.page.backend ? pane.page.backend.autostart : false
            onToggled: (on) => pane.page.backend.autostart = on
        }
    }

    // ── Pointer and drag ───────────────────────────────────────
    SettingsHeader { width: parent.width; text: "Pointer and drag" }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: "Keep a stash out after a click"
        description: "Until you click somewhere else"
        FluentToggle {
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("clickHold")
            onToggled: (on) => pane.page.put("clickHold", on)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: "Shake a window to stash the others"
        description: "By its title bar, or anywhere with AltSnap"
        FluentToggle {
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("shake")
            onToggled: (on) => pane.page.put("shake", on)
        }
    }
    // Windows' own setting is the switch (Touchpad.h): tuck can't take a
    // swipe Windows also acts on.
    SettingsCard {
        width: parent.width
        visible: pane.page.backend !== null && pane.page.backend.touchpad
        glyph: ""
        title: "Touchpad swipes"
        description: pane.page.backend && pane.page.backend.threeFingerFree
            ? "Swipe with 3 fingers toward a side to stash the focused window, back to bring it out"
            : "Set Three-finger gestures > Swipes to Nothing in Windows' touchpad settings to use them, or have Windows send "
              + (pane.sideKeys || "tuck's keys for stashing to a side")
        FluentButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: pane.page.backend !== null && !pane.page.backend.threeFingerFree
            text: "Open touchpad settings"
            onClicked: pane.page.backend.openSettings("devices-touchpad")
        }
    }

    // ── Stage ──────────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: "Stage" }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: "New windows fill the stage"
        description: "The window before goes to the stash"
        FluentToggle {
            objectName: "fillNewWindowsToggle"
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("fillNewWindows")
            onToggled: (on) => pane.page.put("fillNewWindows", on)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: "Tiling"
        description: "The windows on the stage share it"
        FluentToggle {
            objectName: "tilingToggle"
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("tiling")
            onToggled: (on) => pane.page.put("tiling", on)
        }
    }
    SettingsCard {
        width: parent.width
        sub: true
        visible: pane.page.val("tiling")
        title: "Gap between tiles"
        FluentSlider {
            anchors.verticalCenter: parent.verticalCenter
            from: Settings.SPEC.tileGap[0]; to: Settings.SPEC.tileGap[1]; stepSize: 1
            value: pane.page.val("tileGap")
            format: pane.page.pxText
            onMoved: (v) => pane.page.put("tileGap", v)
        }
    }
    SettingsNote {
        width: parent.width
        text: "A new window opens on the stage of the monitor the pointer is on. With filling off it keeps the size its app gives it, centred on the stage. "
            + "With tiling, each new window splits the last one's tile instead, and nothing is stashed for it. "
            + "Drag a window onto another to trade places, or the edge between two to resize them. The keys are under Keyboard."
    }

    // ── Appearance ─────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: "Appearance" }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: "Window title on spines"
        description: "After the app's name, as the window's title changes"
        FluentToggle {
            objectName: "spineTitlesToggle"
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("spineTitles")
            onToggled: (on) => pane.page.put("spineTitles", on)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: "Unread badges on spines"
        description: "A red count from the app's taskbar button, or from its window's title"
        FluentToggle {
            objectName: "badgesToggle"
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("badges")
            onToggled: (on) => pane.page.put("badges", on)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: "App colour"
        description: "Taken from the app's icon, or your own under Apps"
        FluentComboBox {
            objectName: "stashColorCombo"
            anchors.verticalCenter: parent.verticalCenter
            model: [{ text: "Window border", value: "border" },
                    { text: "Spine", value: "spine" },
                    { text: "Off", value: "none" }]
            currentValue: pane.page.val("stashColor")
            onActivated: (v) => pane.page.put("stashColor", v)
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
            value: pane.page.val("motionMs")
            format: pane.page.msText
            onMoved: (v) => pane.page.put("motionMs", v)
        }
    }

    Item {
        width: parent.width
        height: reset.height + pane.px(19)
        FluentButton {
            id: reset
            objectName: "resetButton"
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            text: "Reset to defaults"
            onClicked: pane.page.putDefaults()
        }
    }

}
