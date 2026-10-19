import QtQuick

// One JSON state file under %LOCALAPPDATA%\tuck-win (Backend's Store does
// the atomic write). Read once when its owner is created; save() before that
// is ignored, so built-in defaults never overwrite settings not yet read.
//
//   StateFile { name: "settings.json"; onLoaded: (d) => ... }
//   store.save(value)      debounced, and written at the latest on quit
QtObject {
    id: root

    property string name: ""
    property int delay: 250
    // Report edits made from outside (an editor opened from the tray).
    property bool watch: false

    signal loaded(var data)
    signal changedOutside(var data)

    function save(value) {
        if (!_ready) return
        _pending = value
        _dirty = true
        _timer.restart()
    }
    function flush() {
        _timer.stop()
        if (!_dirty) return
        _dirty = false
        if (!Backend.writeJson(name, _pending)) console.warn("[state] could not write", name)
    }

    property bool _ready: false
    property bool _dirty: false
    property var _pending: null
    property Timer _timer: Timer { interval: root.delay; onTriggered: root.flush() }
    // Quit tears the engine down without waiting for the timer, and a stash
    // made just before it would be gone from the records on the next start.
    property Connections _quit: Connections {
        target: Qt.application
        function onAboutToQuit() { root.flush() }
    }

    property Connections _files: Connections {
        target: Backend
        function onFileChanged(n) {
            if (n !== root.name || !root.watch) return
            var d = Backend.readJson(root.name)
            if (d !== undefined && d !== null) root.changedOutside(d)
        }
    }

    Component.onCompleted: {
        var d = Backend.readJson(name)
        _ready = true
        if (watch) Backend.watchJson(name)
        loaded(d === undefined ? null : d)
    }
}
