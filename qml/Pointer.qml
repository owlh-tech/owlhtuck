pragma Singleton
import QtQuick

// Whether the mouse pointer is in use. Pocket opens under a pointer that is
// resting wherever it was, so it hides it (Pocket::pointerAwake) and draws no
// hover until the mouse moves, clicks or scrolls.
QtObject {
    property bool awake: true
}
