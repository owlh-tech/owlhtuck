pragma Singleton
// QtQml, not QtQuick: QtQuick has a Palette type of its own, which would
// win over ours (Palette.qml) here.
import QtQml

// The few design tokens the overlays use, copied from tuck's quickshell/theme
// (Tokens, Anim, the top rail's palette). Sizes are logical px: multiply by
// the service's DPI scale (`service.px`).
QtObject {
    // Colours, light and dark (Palette.qml). Main.qml binds their mode:
    // the shell follows Windows mode, the settings window App mode.
    readonly property Palette shell: Palette {}
    readonly property Palette app: Palette {}

    // The settings window draws in physical px, as everything else does:
    // its monitor's DPI / 96. And whether Windows' animation effects are on.
    // SettingsWindow sets both.
    property real appScale: 1
    property bool appMotion: true

    readonly property int radiusHairline:  14
    readonly property int radiusWindow:    8      // Windows 11's own window corners

    readonly property string fontSans:     "Segoe UI Variable Text"
    readonly property int sizeCaption:     11
    readonly property int weightMedium:    600

    // ── The rail and its popovers ────────────────────────────────────
    // tuck's shape, Windows' materials: Fluent's metrics and colours, so the
    // rail sits with the system's own flyouts.
    readonly property int radiusSurface:    8      // the surface's own (DWM) corners
    readonly property string fontIcons:     "Segoe Fluent Icons"
    readonly property string fontDisplay:   "Segoe UI Variable Display"
    readonly property int railHeight:       40
    readonly property int railGap:          8
    readonly property int radiusControl:    4

    // Motion. Stash moves run on one long ease-out: it leaves at once and
    // spends the rest of its time settling (tuck's "tuckStash" curve). Its
    // length is the `motionMs` setting.
    readonly property var  stashCurve:     [0.23, 1.0, 0.32, 1.0, 1.0, 1.0]
    readonly property int  durFast:        150
    readonly property int  durSlow:        320
    readonly property int  durLong:        450
}
