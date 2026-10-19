pragma Singleton
import QtQuick

// Pocket's design tokens: wintuck's Theme.qml (Windows 11's Fluent palette
// on tuck's shapes), trimmed to what Pocket uses. Colours come in a dark and
// a light value, Fluent's (WinUI 3) theme resources; `light` and `accent`
// follow Pocket's (PocketWindow binds them to pocket.light and
// pocket.accent). Sizes are logical px: pass them through the window's px().
QtObject {
    property bool light: false
    property color accent: light ? "#005fb8" : "#60cdff"

    // Text: TextFillColorPrimary, Secondary, Tertiary.
    readonly property color text:          light ? Qt.rgba(0, 0, 0, 0.894) : "#ffffff"
    readonly property color textSecond:    light ? Qt.rgba(0, 0, 0, 0.62) : Qt.rgba(1, 1, 1, 0.786)
    readonly property color textThird:     light ? Qt.rgba(0, 0, 0, 0.447) : Qt.rgba(1, 1, 1, 0.544)
    // Text on accent fills: TextOnAccentFillColorPrimary.
    readonly property color onAccent:      light ? "#ffffff" : "#000000"
    // SubtleFillColorSecondary and Tertiary.
    readonly property color hover:         light ? Qt.rgba(0, 0, 0, 0.0373) : Qt.rgba(1, 1, 1, 0.0605)
    readonly property color pressed:       light ? Qt.rgba(0, 0, 0, 0.0241) : Qt.rgba(1, 1, 1, 0.0419)
    // DividerStrokeColorDefault.
    readonly property color divider:       light ? Qt.rgba(0, 0, 0, 0.0578) : Qt.rgba(1, 1, 1, 0.0837)
    // A flyout's outline: SurfaceStrokeColorDefault in light mode.
    readonly property color border:        light ? Qt.rgba(0.459, 0.459, 0.459, 0.4) : Qt.rgba(1, 1, 1, 0.16)
    // CardBackgroundFillColorDefault.
    readonly property color card:          light ? Qt.rgba(1, 1, 1, 0.7) : Qt.rgba(1, 1, 1, 0.04)
    // Start's search: a band darker than the body, a pill barely lifted
    // (light: ControlFillColorDefault and ControlStrokeColorDefault).
    readonly property color searchBand:    light ? Qt.rgba(0, 0, 0, 0.03) : Qt.rgba(0, 0, 0, 0.12)
    readonly property color searchFill:    light ? Qt.rgba(1, 1, 1, 0.7) : Qt.rgba(1, 1, 1, 0.005)
    readonly property color searchBorder:  light ? Qt.rgba(0, 0, 0, 0.0578) : Qt.rgba(1, 1, 1, 0.065)
    // The native surface's solid layer (Surface.cpp, DrawMode::solid()).
    // With transparency effects off the window paints it itself: text drawn
    // on clear pixels gets thin grey edges, on opaque ones ClearType.
    readonly property color solid:         light ? "#f9f9f9" : "#202020"
    // What covers the body while a system command asks first, over acrylic.
    readonly property color veil:          light ? Qt.rgba(0.976, 0.976, 0.976, 0.92) : Qt.rgba(0.08, 0.08, 0.08, 0.92)
    // A menu over the window (the power menu): SolidBackgroundFillColorQuarternary.
    readonly property color menu:          light ? "#ffffff" : "#2c2c2c"

    readonly property int radiusSurface:   8      // the surface's own (DWM) corners
    readonly property int radiusControl:   4

    readonly property string fontText:     "Segoe UI Variable Text"
    readonly property string fontDisplay:  "Segoe UI Variable Display"
    readonly property string fontIcons:    "Segoe Fluent Icons"
    readonly property string fontMono:     "Cascadia Mono"

    // The window, logical px.
    readonly property int windowWidth:     880
    readonly property int windowHeight:    560
    readonly property real windowTop:      0.18   // of the work area's height
    readonly property real previewShare:   0.42   // of the window's width

    readonly property int durFast:         150
    readonly property int durSlow:         320
    readonly property int durLong:         450
}
