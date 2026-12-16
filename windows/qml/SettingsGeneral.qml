import QtQuick
import "Settings.js" as Settings

// Settings, General: the mode, start at sign-in, the pointer, the stage and
// how stashes look. As the Mac's General tab.
Column {
    id: pane
    required property var page
    readonly property string title: qsTr("General")
    readonly property string glyph: ""
    // The settings on this page, for the dot in the navigation pane.
    readonly property var keys: ["clickHold", "shake", "fillNewWindows", "tiling", "tileGap",
                                 "spineTitles", "badges", "stashColor", "motionMs", "language"]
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

    SettingsHeader { width: parent.width; text: qsTr("About") }

    SettingsCard {
        objectName: "aboutCard"
        width: parent.width
        glyph: "\ue946"
        title: pane.page.backend ? "OwlhTuck " + pane.page.backend.version : "OwlhTuck"
        description: {
            switch (pane.updateState) {
            case "checking": return qsTr("Checking for updates...")
            case "current":  return qsTr("Up to date")
            case "newer":    return qsTr("OwlhTuck %1 is available").arg(pane.updates.latest)
            case "failed":   return qsTr("Could not check for updates. %1").arg(pane.updates.error)
            default:         return qsTr("Checks for updates only when you ask")
            }
        }
        FluentButton {
            objectName: "updateOpenButton"
            anchors.verticalCenter: parent.verticalCenter
            visible: pane.updateState === "newer"
            accent: true
            text: qsTr("Open release page")
            onClicked: Qt.openUrlExternally(pane.updates.url)
        }
        FluentButton {
            objectName: "updateCheckButton"
            anchors.verticalCenter: parent.verticalCenter
            enabled: pane.updates !== null && pane.updateState !== "checking"
            text: qsTr("Check for updates")
            onClicked: pane.updates.check()
        }
    }
    SettingsCard {
        width: parent.width
        glyph: "\ue8a7"
        title: qsTr("Releases")
        description: qsTr("Every version, with what changed in it")
        FluentButton {
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("Open releases")
            onClicked: Qt.openUrlExternally(pane.releasesUrl)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: "\ue8a5"
        title: qsTr("Licence")
        description: qsTr("MIT. Copyright (c) 2026 Lucas Halvarsson and Oliwer Weber")
        FluentButton {
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("Open licence")
            onClicked: Qt.openUrlExternally("https://github.com/owlh-tech/owlhtuck/blob/main/LICENSE")
        }
    }

    // ── Language ───────────────────────────────────────────────
    // The languages come from i18n/languages.json (Translations.h), each
    // under its own name. One nobody has checked yet says so, in the list
    // and on the box. Like every setting here it takes effect on Apply.
    readonly property var i18n: pane.page.backend ? pane.page.backend.i18n : null
    readonly property var languageChoices: {
        var langs = pane.i18n ? pane.i18n.languages : [{ code: "en", name: "English", verified: true }]
        var note = qsTr("Needs verification")
        var sys = pane.i18n ? pane.i18n.systemLanguage() : "en", sysLang = null, seen = false
        var cur = pane.page.val("language")
        var out = []
        for (var i = 0; i < langs.length; i++) {
            if (langs[i].code === sys) sysLang = langs[i]
            if (langs[i].code === cur) seen = true
            out.push({ text: langs[i].name, value: langs[i].code, tag: langs[i].verified ? "" : note })
        }
        out.unshift({ text: sysLang ? qsTr("System (%1)").arg(sysLang.name) : qsTr("System"), value: "system",
                      tag: sysLang && !sysLang.verified ? note : "" })
        // A code from a newer build's settings file: shown as it is.
        if (!seen && cur !== "system") out.push({ text: cur, value: cur })
        return out
    }

    SettingsHeader { width: parent.width; text: qsTr("Language") }

    SettingsCard {
        objectName: "languageCard"
        width: parent.width
        glyph: "\uf2b7"
        title: qsTr("Language")
        description: qsTr("Of the settings, the rail, the menus and Pocket")
        FluentComboBox {
            objectName: "languageCombo"
            anchors.verticalCenter: parent.verticalCenter
            model: pane.languageChoices
            currentValue: pane.page.val("language")
            onActivated: (v) => pane.page.put("language", v)
        }
    }

    // ── Mode ───────────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: qsTr("Mode") }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Stash mode")
        description: pane.page.service.count === 1 ? qsTr("1 window stashed")
                                                   : qsTr("%1 windows stashed").arg(pane.page.service.count)
        FluentButton {
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("Restore all")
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
        title: qsTr("Start at sign-in")
        FluentToggle {
            anchors.verticalCenter: parent.verticalCenter
            enabled: pane.page.backend !== null
            checked: pane.page.backend ? pane.page.backend.autostart : false
            onToggled: (on) => pane.page.backend.autostart = on
        }
    }

    // ── Pointer and drag ───────────────────────────────────────
    SettingsHeader { width: parent.width; text: qsTr("Pointer and drag") }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Keep a stash out after a click")
        description: qsTr("Until you click somewhere else")
        FluentToggle {
            anchors.verticalCenter: parent.verticalCenter
            checked: pane.page.val("clickHold")
            onToggled: (on) => pane.page.put("clickHold", on)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Shake a window to stash the others")
        description: qsTr("By its title bar, or anywhere with AltSnap")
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
        title: qsTr("Touchpad swipes")
        description: pane.page.backend && pane.page.backend.threeFingerFree
            ? qsTr("Swipe with 3 fingers toward a side to stash the focused window, back to bring it out")
            : pane.sideKeys
              ? qsTr("Set Three-finger gestures > Swipes to Nothing in Windows' touchpad settings to use them, or have Windows send %1").arg(pane.sideKeys)
              : qsTr("Set Three-finger gestures > Swipes to Nothing in Windows' touchpad settings to use them, or have Windows send tuck's keys for stashing to a side")
        FluentButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: pane.page.backend !== null && !pane.page.backend.threeFingerFree
            text: qsTr("Open touchpad settings")
            onClicked: pane.page.backend.openSettings("devices-touchpad")
        }
    }

    // ── Stage ──────────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: qsTr("Stage") }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("New windows fill the stage")
        description: qsTr("The window before goes to the stash")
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
        title: qsTr("Tiling")
        description: qsTr("The windows on the stage share it")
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
        title: qsTr("Gap between tiles")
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
        text: qsTr("A new window opens on the stage of the monitor the pointer is on. With filling off it keeps the size its app gives it, centred on the stage. With tiling, each new window splits the last one's tile instead, and nothing is stashed for it. Drag a window onto another to trade places, or the edge between two to resize them. The keys are under Keyboard.")
    }

    // ── Appearance ─────────────────────────────────────────────
    SettingsHeader { width: parent.width; text: qsTr("Appearance") }

    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Window title on spines")
        description: qsTr("After the app's name, as the window's title changes")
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
        title: qsTr("Unread badges on spines")
        description: qsTr("A red count from the app's taskbar button, or from its window's title")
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
        title: qsTr("App colour")
        description: qsTr("Taken from the app's icon, or your own under Apps")
        FluentComboBox {
            objectName: "stashColorCombo"
            anchors.verticalCenter: parent.verticalCenter
            model: [{ text: qsTr("Window border"), value: "border" },
                    { text: qsTr("Spine"), value: "spine" },
                    { text: qsTr("Off"), value: "none" }]
            currentValue: pane.page.val("stashColor")
            onActivated: (v) => pane.page.put("stashColor", v)
        }
    }
    SettingsCard {
        width: parent.width
        glyph: ""
        title: qsTr("Animation time")
        description: qsTr("0 makes windows jump")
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
            text: qsTr("Reset to defaults")
            onClicked: pane.page.putDefaults()
        }
    }

}
