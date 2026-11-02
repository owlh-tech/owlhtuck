pragma ComponentBehavior: Bound
import QtQuick

// tuck-win's root: the service, one backdrop per monitor (hairline and
// spines), the ghost of an armed stash on the stage, a rail on every monitor
// tuck runs on, and the one calendar, status panel and tray they share.
QtObject {
    id: app

    property StashService stash: StashService {}

    // The palettes' modes and accents: the shell follows Windows mode (as
    // the taskbar does), the settings window App mode (as Settings does).
    property list<Binding> _palettes: [
        Binding { target: Theme.shell; property: "light"; value: Sys.lightSystem },
        Binding { target: Theme.app; property: "light"; value: Sys.lightApps },
        Binding { target: Theme.shell; property: "accentDarkMode"; value: Sys.accentDarkMode },
        Binding { target: Theme.shell; property: "accentLightMode"; value: Sys.accentLightMode },
        Binding { target: Theme.app; property: "accentDarkMode"; value: Sys.accentDarkMode },
        Binding { target: Theme.app; property: "accentLightMode"; value: Sys.accentLightMode }
    ]

    property Instantiator _backdrops: Instantiator {
        model: Backend.monitors
        delegate: Backdrop {
            required property var modelData
            service: app.stash
            mon: modelData
        }
    }

    property Ghost _ghost: Ghost { service: app.stash }

    // One rail per zone (the monitors tuck runs on). The ids are kept in a
    // model changed only where a monitor came or went: `zones` is replaced
    // whenever any zone moves (a gutter's width), and a fresh model each
    // time would build every rail anew, its icons and animations with it.
    property ListModel _railIds: ListModel {}
    function _syncRails() {
        var want = {}
        for (var id in app.stash.zones) want[id] = true
        for (var i = app._railIds.count - 1; i >= 0; i--) {
            var mon = app._railIds.get(i).mon
            if (want[mon]) delete want[mon]
            else app._railIds.remove(i)
        }
        for (var n in want) app._railIds.append({ mon: n })
    }
    property Connections _zonesWatch: Connections {
        target: app.stash
        function onZonesChanged() { app._syncRails() }
    }
    Component.onCompleted: _syncRails()

    property Instantiator _rails: Instantiator {
        model: app._railIds
        delegate: Rail {
            id: rail
            required property string mon
            service: app.stash
            monitorId: mon
            trayOpen: app._tray.open && app._trayRail === rail
            onClockClicked: (right, edge) => app._openCalendar(rail, right, edge)
            onStatusClicked: (right, edge) => app._openPanel(rail, right, edge)
            onTrayClicked: (center, edge) => app._openTray(rail, center, edge)
        }
        // A rail going with its monitor takes what it opened along.
        onObjectRemoved: (index, object) => {
            if (app._calRail === object) { app._calendar.open = false; app._calRail = null }
            if (app._panelRail === object) { app._panel.close(); app._panelRail = null }
            if (app._trayRail === object) { app._tray.close(); app._trayRail = null }
        }
    }

    // The rail each panel opened from: its anchor (the button a click on
    // which toggles it rather than closing it from outside) and its monitor.
    // There is one of each panel; a click on another rail moves it there.
    property Rail _calRail: null
    property Rail _panelRail: null
    property Rail _trayRail: null
    function _openCalendar(rail, right, edge) {
        _panel.close(); _tray.close()
        _calRail = rail
        _calendar.toggle(right, edge, rail.monitorId)
    }
    function _openPanel(rail, right, edge) {
        _calendar.open = false; _tray.close()
        _panelRail = rail
        _panel.toggle(right, edge, rail.monitorId)
    }
    function _openTray(rail, center, edge) {
        _calendar.open = false; _panel.close()
        _trayRail = rail
        _tray.toggle(center, edge, rail.monitorId)
    }

    property StatusPanel _panel: StatusPanel {
        service: app.stash
        anchorRect: app._panelRail ? app._panelRail.statusRect : Qt.rect(0, 0, 0, 0)
        minX: app._panelRail ? app._panelRail.x : 0
    }
    property Calendar _calendar: Calendar {
        service: app.stash
        anchorRect: app._calRail ? app._calRail.clockRect : Qt.rect(0, 0, 0, 0)
    }
    property TrayPanel _tray: TrayPanel {
        service: app.stash
        anchorRect: app._trayRail ? app._trayRail.trayRect : Qt.rect(0, 0, 0, 0)
    }
    // The settings window: made the first time it is asked for (the tray's
    // Settings, a double click on the tray icon, `tuck-win.exe settings`),
    // then kept, hidden while closed, so there is only ever one.
    property SettingsWindow _settings: null
    property Component _settingsWindow: Component { SettingsWindow { service: app.stash } }
    property Connections _showSettings: Connections {
        target: Backend
        function onShowSettings() {
            if (!app._settings) app._settings = app._settingsWindow.createObject(null)
            app._settings.present()
        }
    }

    // Apps' tray icons come to the rail while it shows (Tray.h).
    property Binding _trayOn: Binding {
        target: Tray
        property: "active"
        value: app.stash.enabled && app.stash.rail
    }
}
