import QtQuick
import QtQuick.Window

// The settings window: a real top-level window with Windows' own title bar
// (the exe's owl, minimize and close), Mica behind it (Backend, Mica.h) and
// the page on top (SettingsPage). It follows App mode, as Settings does
// (Theme.app). 960 px wide (the navigation pane and a page), as tall as
// fits up to 760, centred on the primary monitor whenever it opens.
// Main.qml keeps one: present() brings it back to the front, and closing it
// only hides it.
//
// Everything is in physical px, as in the rest of tuck-win: the page scales
// by its monitor's DPI (Theme.appScale), and Backend tells it when that
// changes.
Window {
    id: win
    required property var service
    // From Backend.initSettingsWindow: its monitor's DPI / 96, and whether
    // Mica is behind it (else it paints itself solid, as Settings does with
    // transparency effects off).
    property real dpiScale: 1
    property bool micaOn: false

    title: qsTr("OwlhTuck settings")
    flags: Qt.Window | Qt.CustomizeWindowHint | Qt.WindowTitleHint | Qt.WindowSystemMenuHint
         | Qt.WindowMinimizeButtonHint | Qt.WindowCloseButtonHint
    color: "transparent"
    visible: false
    width: Math.round(960 * dpiScale)
    minimumWidth: width
    maximumWidth: width
    minimumHeight: Math.round(360 * dpiScale)

    Binding { target: Theme; property: "appScale"; value: win.dpiScale }
    Binding { target: Theme; property: "appMotion"; value: Sys.animations }

    // Shown and in front: centred on the primary's work area if it was
    // closed, as it was if it is open (restored if minimized).
    function present() {
        if (!visible) {
            var work = null, dpi = 96, ms = Backend.monitors
            for (var i = 0; i < ms.length; i++) if (ms[i].primary) { work = ms[i].work; dpi = ms[i].dpi || 96 }
            // It opens on the primary, so at its DPI (Backend corrects it if
            // Windows thinks otherwise).
            dpiScale = dpi / 96
            if (work) {
                // x and y place the client area; the title bar is above it.
                var bar = Math.round(32 * dpiScale), room = work.h - bar - Math.round(32 * dpiScale)
                height = Math.min(Math.round(760 * dpiScale), room)
                x = work.x + Math.round((work.w - width) / 2)
                y = work.y + bar + Math.round((work.h - bar - height) / 2)
            }
            // Every time it opens: closing it destroys its native window, and
            // the new one needs Mica and the title bar's mode again.
            Backend.initSettingsWindow(win)
            page.refreshApps()
        }
        Backend.presentWindow(win)
    }

    // Back from another app: the names and icons of what is open may have
    // changed.
    onActiveChanged: if (active) page.refreshApps()

    Rectangle {
        anchors.fill: parent
        visible: !win.micaOn
        color: Theme.app.baseSolid
    }

    SettingsPage {
        id: page
        anchors.fill: parent
        service: win.service
        backend: Backend
    }
}
