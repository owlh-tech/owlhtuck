import QtQuick

// tuck-win's root: the service, one backdrop per monitor (hairline, gutter
// tint, spines) and the drag ghost.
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
}
