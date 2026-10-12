pragma ComponentBehavior: Bound
import QtQuick

// tuck-win's root: the service, one backdrop per monitor (hairline, gutter
// tint, spines), the drag ghost, and the rail with its calendar, status
// panel and tray.
QtObject {
    id: app

    property StashService stash: StashService {}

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
        onClockClicked: (right, bottom) => { app._panel.close(); app._tray.close(); app._calendar.toggle(right, bottom) }
        onStatusClicked: (right, bottom) => { app._calendar.open = false; app._tray.close(); app._panel.toggle(right, bottom) }
        onTrayClicked: (center, bottom) => { app._calendar.open = false; app._panel.close(); app._tray.toggle(center, bottom) }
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
    // Apps' tray icons come to the rail while it shows (Tray.h).
    property Binding _trayOn: Binding {
        target: Tray
        property: "active"
        value: app.stash.enabled && app.stash.rail
    }
}
