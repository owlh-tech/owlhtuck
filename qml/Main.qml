pragma ComponentBehavior: Bound
import QtQuick

// tuck-win's root: the service, one backdrop per monitor (hairline, gutter
// tint, spines), the drag ghost, and the rail with its calendar and status
// panel.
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
        onClockClicked: (right, bottom) => { app._panel.close(); app._calendar.toggle(right, bottom) }
        onStatusClicked: (right, bottom) => { app._calendar.open = false; app._panel.toggle(right, bottom) }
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
}
