pragma Singleton
import QtQuick

// Pocket's design tokens: wintuck's Theme.qml (Windows 11's dark Fluent
// palette on tuck's shapes), trimmed to what Pocket uses. Sizes are logical
// px: pass them through the window's px().
QtObject {
    readonly property color text:          "#ffffff"
    readonly property color textSecond:    Qt.rgba(1, 1, 1, 0.786)
    readonly property color textThird:     Qt.rgba(1, 1, 1, 0.544)
    readonly property color hover:         Qt.rgba(1, 1, 1, 0.0605)
    readonly property color pressed:       Qt.rgba(1, 1, 1, 0.0419)
    readonly property color divider:       Qt.rgba(1, 1, 1, 0.0837)
    readonly property color border:        Qt.rgba(1, 1, 1, 0.16)
    readonly property color card:          Qt.rgba(1, 1, 1, 0.04)
    // Start's search: a band darker than the body, a pill barely lifted.
    readonly property color searchBand:    Qt.rgba(0, 0, 0, 0.12)
    readonly property color searchFill:    Qt.rgba(1, 1, 1, 0.005)
    readonly property color searchBorder:  Qt.rgba(1, 1, 1, 0.065)
    // The native surface's solid layer (Surface.cpp's kSolid). With
    // transparency effects off the window paints it itself: text drawn on
    // clear pixels gets thin grey edges, on opaque ones ClearType.
    readonly property color solid:         "#202020"

    readonly property int radiusSurface:   8      // the surface's own (DWM) corners
    readonly property int radiusControl:   4

    readonly property string fontText:     "Segoe UI Variable Text"
    readonly property string fontDisplay:  "Segoe UI Variable Display"
    readonly property string fontIcons:    "Segoe Fluent Icons"
    readonly property string fontMono:     "Cascadia Mono"
    readonly property string fontEmoji:    "Segoe UI Emoji"

    // The window, logical px.
    readonly property int windowWidth:     880
    readonly property int windowHeight:    560
    readonly property real windowTop:      0.18   // of the work area's height
    readonly property real previewShare:   0.42   // of the window's width

    readonly property int durFast:         150
    readonly property int durSlow:         320
    readonly property int durLong:         450
}
