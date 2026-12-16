import QtQml
import "../qml/Settings.js" as Settings

// A stand-in for StashService, as much of it as the settings page uses:
// the settings with their defaults, checked as the real one checks them,
// and a log of what was asked (`calls`).
QtObject {
    id: svc
    property bool enabled: true
    property string sides: "both"
    property real ratio: 0.16
    property int gutterMax: 420
    property int stageMargin: 100
    property real defaultWidth: 0.30
    property real defaultHeight: 0.40
    property int minHeight: 120
    property real jitter: 0
    property bool clickHold: false
    property bool stashAppWindows: true
    property bool shake: true
    property bool fillNewWindows: true
    property bool tiling: false
    property int tileGap: 4
    property int motionMs: 500
    property bool hideTaskbar: false
    property bool hairline: false
    property string stashColor: "border"
    property bool spineTitles: false
    property bool badges: true
    property var borderColors: ({})
    property bool rail: true
    property string railPosition: "top"
    property string startButton: "pocket"
    property string startLogo: "accent"
    property string pocketScreen: "cursor"
    property string language: "system"
    property var disabledMonitors: []
    property var monitorSides: ({})
    property var hotkeys: ({})
    property var exclude: ["steam\\.exe", "xboxgamebar\\.exe", "^game.*"]
    property int count: 3
    property int rememberedCount: 7
    property real s: 1
    property var calls: []
    // What previewStashes answers (the settings window's preview).
    property var stashList: []
    function previewStashes() { return stashList }
    property var candidates: [{ exe: "code.exe", name: "Visual Studio Code", addr: "" },
                              { exe: "notepad.exe", name: "Notepad", addr: "" }]

    function _log(name, a, b) { calls = calls.concat([[name, a, b]]) }
    function setEnabled(on) { _log("setEnabled", on); enabled = on }
    function setValue(key, v) {
        _log("setValue", key, v)
        v = Settings.valid(key, v)
        if (v === undefined || svc[key] === v) return false
        svc[key] = v
        return true
    }
    // A plain setting, or the monitors without tuck (a list of keys, kept
    // apart like `exclude`).
    function _valid(k, v) {
        if (k === "disabledMonitors")
            return Array.isArray(v) ? v.filter(function(x) { return typeof x === "string" }) : undefined
        if (k === "monitorSides") return Settings.monitorSides(v)
        if (k === "hotkeys") return Settings.hotkeys(v)
        return Settings.valid(k, v)
    }
    function setValues(values) {
        _log("setValues", values)
        var any = false
        for (var k in values) {
            var v = _valid(k, values[k])
            if (v === undefined || svc[k] === v) continue
            svc[k] = v
            any = true
        }
        return any
    }
    function setSide(side, on) {
        _log("setSide", side, on)
        var l = sides !== "right", r = sides !== "left"
        if (side === "left") l = on; else r = on
        var v = Settings.sidesFor(l, r)
        if (v === null) return false
        sides = v
        return true
    }
    function resetDefaults() { _log("resetDefaults") }
    function forgetSizes() { _log("forgetSizes"); rememberedCount = 0 }
    function restoreAll() { _log("restoreAll"); count = 0 }
    function addExclude(exe) { _log("addExclude", exe); exclude = exclude.concat([Settings.excludeFor(exe)]); return true }
    function removeExclude(entry) { _log("removeExclude", entry); exclude = exclude.filter(function(x) { return x !== entry }); return true }
    function excludeCandidates() { return candidates }
    function borderCandidates() { return candidates.filter(function(a) { return !svc.borderColors[a.exe] }) }
    function setBorderColor(exe, color) {
        _log("setBorderColor", exe, color)
        var next = {}
        for (var k in borderColors) if (k !== exe) next[k] = borderColors[k]
        if (color) next[exe] = color
        borderColors = next
        return true
    }
    function runningApps() { return { "xboxgamebar.exe": { name: "Xbox Game Bar", addr: "" } } }
}
