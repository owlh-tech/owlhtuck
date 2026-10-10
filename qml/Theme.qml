pragma Singleton
import QtQuick

// The few design tokens the overlays use, copied from tuck's quickshell/theme
// (Tokens, Anim, the top rail's palette). Sizes are logical px: multiply by
// the service's DPI scale (`service.px`).
QtObject {
    // Lines and fills (the top rail's dark glass palette).
    readonly property color border:        Qt.rgba(1, 1, 1, 0.16)
    readonly property color borderStrong:  Qt.rgba(1, 1, 1, 0.42)
    readonly property color gutterTint:    Qt.rgba(1, 1, 1, 0.035)
    readonly property color ghostFill:     Qt.rgba(1, 1, 1, 0.06)
    readonly property color plate:         Qt.rgba(0.11, 0.11, 0.12, 0.72 * 0.85)
    readonly property color textPrimary:   Qt.rgba(1, 1, 1, 0.92)
    readonly property color textTertiary:  Qt.rgba(1, 1, 1, 0.52)

    readonly property int radiusHairline:  14
    readonly property int radiusWindow:    8      // Windows 11's own window corners

    readonly property string fontSans:     "Segoe UI Variable Text"
    readonly property int sizeCaption:     11
    readonly property int weightMedium:    600

    // Motion. Stash moves run on one long ease-out: it leaves at once and
    // spends the rest of its time settling (tuck's "tuckStash" curve).
    readonly property var  stashCurve:     [0.23, 1.0, 0.32, 1.0, 1.0, 1.0]
    readonly property int  stashMs:        500
    readonly property int  durFast:        150
    readonly property int  durSlow:        320
    readonly property int  durLong:        450
}
