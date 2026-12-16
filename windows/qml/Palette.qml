import QtQuick

// Every colour tuck-win draws, in a light and a dark version. Theme holds two:
// `shell` (the rail, its panels and the overlays) follows Windows mode, as
// the taskbar and its flyouts do; `app` (the settings window) follows App
// mode, as Settings does. Main.qml feeds them the mode and the accent.
//
// The values are WinUI 3's (Fluent) theme resources, named after them where
// the name says more than ours would.
QtObject {
    property bool light: false
    // AccentPalette's shades (Sys.accentDarkMode, Sys.accentLightMode).
    property color accentDarkMode: "#60cdff"
    property color accentLightMode: "#005fb8"

    function _ink(a) { return light ? Qt.rgba(0, 0, 0, a) : Qt.rgba(1, 1, 1, a) }
    function _alpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

    // ── Accent ───────────────────────────────────────────────────────
    // AccentFillColorDefault: the light shade on dark, the dark one on light.
    readonly property color accent:          light ? accentLightMode : accentDarkMode
    readonly property color accentHover:     _alpha(accent, 0.9)       // AccentFillColorSecondary
    readonly property color accentPressed:   _alpha(accent, 0.8)       // AccentFillColorTertiary
    // Not "onAccent": QML reads a name starting with "on" as a handler.
    readonly property color textOnAccent:    light ? "#ffffff" : "#000000"   // TextOnAccentFillColorPrimary
    readonly property color dividerOnAccent: light ? Qt.rgba(1, 1, 1, 0.24) : Qt.rgba(0, 0, 0, 0.18)

    // ── Text ─────────────────────────────────────────────────────────
    readonly property color winText:         light ? Qt.rgba(0, 0, 0, 0.894) : "#ffffff"   // TextFillColorPrimary
    readonly property color winTextSecond:   light ? Qt.rgba(0, 0, 0, 0.62) : Qt.rgba(1, 1, 1, 0.786)
    readonly property color winTextThird:    light ? Qt.rgba(0, 0, 0, 0.447) : Qt.rgba(1, 1, 1, 0.544)
    readonly property color textDisabled:    light ? Qt.rgba(0, 0, 0, 0.361) : Qt.rgba(1, 1, 1, 0.363)
    readonly property color textCaution:     light ? "#9d5d00" : "#fce100"   // SystemFillColorCaution

    // ── Fills and strokes ────────────────────────────────────────────
    // SubtleFillColorSecondary / Tertiary: a list row or icon button under
    // the pointer, and pressed.
    readonly property color subtleFill:      light ? Qt.rgba(0, 0, 0, 0.0373) : Qt.rgba(1, 1, 1, 0.0605)
    readonly property color subtlePressed:   light ? Qt.rgba(0, 0, 0, 0.0241) : Qt.rgba(1, 1, 1, 0.0419)
    readonly property color winHover:        subtleFill
    readonly property color winPressed:      subtlePressed
    readonly property color winDivider:      light ? Qt.rgba(0, 0, 0, 0.0803) : Qt.rgba(1, 1, 1, 0.0837)   // DividerStrokeColorDefault
    // ControlFillColorDefault / Secondary / Tertiary: a button or text
    // box at rest, under the pointer, and pressed or focused.
    readonly property color controlFill:       light ? Qt.rgba(1, 1, 1, 0.7) : Qt.rgba(1, 1, 1, 0.0605)
    readonly property color controlFillHover:  light ? Qt.rgba(0.976, 0.976, 0.976, 0.5) : Qt.rgba(1, 1, 1, 0.0837)
    readonly property color controlFillActive: light ? Qt.rgba(0.976, 0.976, 0.976, 0.3) : Qt.rgba(1, 1, 1, 0.0326)
    readonly property color controlStroke:     light ? Qt.rgba(0, 0, 0, 0.0578) : Qt.rgba(1, 1, 1, 0.0698)   // ControlStrokeColorDefault
    // ControlStrongFillColorDefault: a slider's track, a switch's outline.
    readonly property color controlStrongFill: light ? Qt.rgba(0, 0, 0, 0.447) : Qt.rgba(1, 1, 1, 0.544)
    // ControlSolidFillColorDefault: a slider's thumb, and its rim.
    readonly property color controlSolid:       light ? "#ffffff" : "#454545"
    readonly property color controlSolidStroke: light ? Qt.rgba(0, 0, 0, 0.0578) : Qt.rgba(1, 1, 1, 0.094)
    // CardBackgroundFillColorDefault / CardStrokeColorDefault.
    readonly property color cardFill:        light ? Qt.rgba(1, 1, 1, 0.7) : Qt.rgba(1, 1, 1, 0.0512)
    readonly property color cardStroke:      light ? Qt.rgba(0, 0, 0, 0.0578) : Qt.rgba(0, 0, 0, 0.1)

    // ── The settings window's controls ───────────────────────────────
    // CardBackgroundFillColorSecondary: an expander's rows.
    readonly property color cardFillSecondary: light ? Qt.rgba(0.965, 0.965, 0.965, 0.5) : Qt.rgba(1, 1, 1, 0.0326)
    // ControlFillColorDisabled.
    readonly property color controlFillDisabled: light ? Qt.rgba(0.976, 0.976, 0.976, 0.3) : Qt.rgba(1, 1, 1, 0.0419)
    // ControlStrokeColorSecondary: the darker edge of a button (its bottom
    // on light, its top on dark).
    readonly property color controlStrokeSecondary: light ? Qt.rgba(0, 0, 0, 0.1622) : Qt.rgba(1, 1, 1, 0.093)
    // ControlStrokeColorOnAccentDefault / Secondary: an accent button's edges.
    readonly property color accentStroke:       Qt.rgba(1, 1, 1, 0.08)
    readonly property color accentStrokeBottom: light ? Qt.rgba(0, 0, 0, 0.4) : Qt.rgba(0, 0, 0, 0.14)
    // ControlStrongStrokeColorDefault / Disabled: a switch's outline when off.
    readonly property color controlStrongStroke:         light ? Qt.rgba(0, 0, 0, 0.447) : Qt.rgba(1, 1, 1, 0.544)
    readonly property color controlStrongStrokeDisabled: light ? Qt.rgba(0, 0, 0, 0.217) : Qt.rgba(1, 1, 1, 0.157)
    // ControlStrongFillColorDisabled: a switch's knob when off and disabled.
    readonly property color controlStrongFillDisabled: light ? Qt.rgba(0, 0, 0, 0.317) : Qt.rgba(1, 1, 1, 0.247)
    // ControlAltFillColorSecondary / Tertiary / Quarternary: a switch that is
    // off, at rest, under the pointer, and pressed.
    readonly property color controlAltFill:        light ? Qt.rgba(0, 0, 0, 0.0241) : Qt.rgba(0, 0, 0, 0.1)
    readonly property color controlAltFillHover:   light ? Qt.rgba(0, 0, 0, 0.0578) : Qt.rgba(1, 1, 1, 0.0419)
    readonly property color controlAltFillPressed: light ? Qt.rgba(0, 0, 0, 0.0924) : Qt.rgba(1, 1, 1, 0.0698)
    // AccentFillColorDisabled, and TextOnAccentFillColorSecondary /
    // Disabled: an accent fill that can't be used, text on a pressed one.
    readonly property color accentDisabled:       light ? Qt.rgba(0, 0, 0, 0.217) : Qt.rgba(1, 1, 1, 0.158)
    readonly property color textOnAccentPressed:  light ? Qt.rgba(1, 1, 1, 0.7) : Qt.rgba(0, 0, 0, 0.5)
    readonly property color textOnAccentDisabled: light ? "#ffffff" : Qt.rgba(1, 1, 1, 0.53)
    // FocusStrokeColorOuter / Inner: the keyboard focus ring.
    readonly property color focusOuter: light ? Qt.rgba(0, 0, 0, 0.894) : "#ffffff"
    readonly property color focusInner: light ? "#ffffff" : Qt.rgba(0, 0, 0, 0.7)
    // SurfaceStrokeColorFlyout, and the shadow under a flyout.
    readonly property color flyoutStroke: light ? Qt.rgba(0, 0, 0, 0.0578) : Qt.rgba(0, 0, 0, 0.2)
    readonly property color shadow:       light ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(0, 0, 0, 0.26)

    // ── Solid surfaces ───────────────────────────────────────────────
    // SolidBackgroundFillColorBase: a window (Settings) with no Mica.
    readonly property color baseSolid:       light ? "#f3f3f3" : "#202020"
    // A shell flyout's solid colour (a tooltip, a menu).
    readonly property color flyoutSolid:     light ? "#f9f9f9" : "#2c2c2c"
    // The native surface's solid layer (Surface.cpp's kSolid). With
    // transparency effects off, the overlays paint it themselves: text drawn
    // on clear pixels gets thin grey edges, on opaque ones ClearType.
    readonly property color winSolid:        light ? "#f9f9f9" : "#202020"

    // ── On the wallpaper ─────────────────────────────────────────────
    // The hairline and the spines (tuck's glass palette), drawn straight on
    // the desktop with no surface under them.
    readonly property color border:          _ink(0.16)
    readonly property color borderStrong:    _ink(0.42)
    readonly property color ghostFill:       _ink(0.06)
    readonly property color plate:           light ? Qt.rgba(0.976, 0.976, 0.976, 0.72 * 0.85)
                                                   : Qt.rgba(0.11, 0.11, 0.12, 0.72 * 0.85)
    readonly property color textPrimary:     light ? Qt.rgba(0, 0, 0, 0.894) : Qt.rgba(1, 1, 1, 0.92)
    readonly property color textTertiary:    light ? Qt.rgba(0, 0, 0, 0.52) : Qt.rgba(1, 1, 1, 0.52)
}
