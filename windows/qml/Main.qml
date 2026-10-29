pragma ComponentBehavior: Bound
import QtQuick

// tuck-win's root: the service, one backdrop per monitor (hairline and
// spines), the ghost of an armed stash on the stage, and the rail with its
// calendar, status panel and tray.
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

    property Rail _rail: Rail {
        service: app.stash
        trayOpen: app._tray.open
        onClockClicked: (right, edge) => { app._panel.close(); app._tray.close(); app._calendar.toggle(right, edge) }
        onStatusClicked: (right, edge) => { app._calendar.open = false; app._tray.close(); app._panel.toggle(right, edge) }
        onTrayClicked: (center, edge) => { app._calendar.open = false; app._panel.close(); app._tray.toggle(center, edge) }
    }
    property StatusPanel _panel: StatusPanel {
        service: app.stash
        anchorRect: app._rail.statusRect
        minX: app._rail.x
    }
    property Calendar _calendar: Calendar {
        service: app.stash
        anchorRect: app._rail.clockRect
    }
    property TrayPanel _tray: TrayPanel {
        service: app.stash
        anchorRect: app._rail.trayRect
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
