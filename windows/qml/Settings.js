.pragma library

// The settings tuck-win keeps in settings.json: what each one may hold, its
// default, and how an older file becomes today's. Pure functions only, so
// tests/tst_settings.qml can pin them; StashService holds the values.

// The plain settings, as `set <key> <value>`, settings.json and the settings
// window take them: a range for numbers, the choices for strings, or "bool".
// `enabled`, `exclude`, `disabledMonitors`, `monitorSides`, `borderColors`
// and the remembered sizes are kept apart.
var SPEC = {
    sides:           ["both", "left", "right"],
    ratio:           [0.10, 0.30],     // gutter width per side, of the usable width
    gutterMax:       [160, 800],       // ... capped here on a wide screen (logical px)
    stageMargin:     [50, 150],        // compact screens: what each side keeps (logical px)
    defaultWidth:    [0.15, 0.50],     // a new app's stash, of the usable width
    defaultHeight:   [0.20, 0.90],     // ... and height
    minHeight:       [80, 240],        // logical px
    jitter:          [0, 1],           // how far each stash steps out past the tuck line, of 18 % of the gutter
    hairline:        "bool",           // the line around the stage is drawn
    // Where a stash shows its app's colour: its window border, its spine's
    // background, or nowhere.
    stashColor:      ["border", "spine", "none"],
    spineTitles:     "bool",           // a spine shows its window's title after the app's name
    badges:          "bool",           // a spine shows its app's unread count (its taskbar button's, or "(3)" in the title)
    clickHold:       "bool",
    stashAppWindows: "bool",           // Win+Alt+H / L takes the app's other windows along
    shake:           "bool",           // a window shaken while dragged stashes the others
    fillNewWindows:  "bool",           // a new app window fills its stage; off, it keeps its app's size, centred there
    tiling:          "bool",           // the windows on a stage share it (dwindle), as on the Mac
    tileGap:         [0, 40],          // logical px between tiles
    motionMs:        [0, 500],         // 0: windows jump
    hideTaskbar:     "bool",
    rail:            "bool",
    railPosition:    ["top", "bottom"],
    startButton:     ["palette", "start", "pocket"],
    startLogo:       ["accent", "colorful"],  // the Start button's four squares
    // Where Pocket opens: "cursor" (the pointer's monitor), "primary", or
    // one monitor by its stable key (the primary while it isn't connected).
    pocketScreen:    "screen"
}

var DEFAULTS = {
    sides: "both", ratio: 0.16, gutterMax: 420, stageMargin: 100,
    defaultWidth: 0.30, defaultHeight: 0.40, minHeight: 120, jitter: 0, hairline: false, stashColor: "border", spineTitles: false, badges: true,
    clickHold: false, stashAppWindows: true, shake: true, fillNewWindows: true, tiling: false, tileGap: 4, motionMs: 500,
    hideTaskbar: false, rail: true, railPosition: "top", startButton: "pocket",
    startLogo: "accent", pocketScreen: "cursor"
}

// What "Reset to defaults" (on General) puts back: the gutters, stashes and
// behaviour settings, as the Mac's reset covers the same group. Not the mode, the
// hairline, the app colour, the rail's settings, the exclude list, the monitors tuck runs
// on or remembered sizes.
var RESET = ["sides", "ratio", "gutterMax", "stageMargin", "defaultWidth", "defaultHeight", "minHeight", "jitter",
             "clickHold", "stashAppWindows", "shake", "fillNewWindows", "motionMs"]

// Fractions are kept as given; motionMs goes in steps of 10; other numbers
// are whole.
var FRACTIONS = { ratio: true, defaultWidth: true, defaultHeight: true, jitter: true }

// Windows' own shell, never stashed. Always applied, never shown in the
// list and never saved.
var BUILTIN_EXCLUDE = ["searchhost\\.exe", "startmenuexperiencehost\\.exe", "shellexperiencehost\\.exe",
                       "textinputhost\\.exe", "lockapp\\.exe"]

function _bool(v) { return v === true || v === 1 || v === "1" || v === "true" }

// A value for `key` from outside, or undefined if it isn't one.
function valid(key, v) {
    var spec = SPEC.hasOwnProperty(key) ? SPEC[key] : undefined
    if (spec === undefined || v === undefined || v === null) return undefined
    if (spec === "bool") return _bool(v)
    if (spec === "screen") return typeof v === "string" && v.trim() !== "" ? v.trim() : undefined
    if (typeof spec[0] === "string") return spec.indexOf(v) >= 0 ? v : undefined
    if (typeof v === "string" && v.trim() === "") return undefined
    v = Number(v)
    if (isNaN(v)) return undefined
    v = Math.max(spec[0], Math.min(spec[1], v))
    if (FRACTIONS[key]) return v
    if (key === "motionMs") return Math.round(v / 10) * 10
    return Math.round(v)
}

// The sides setting from the window's two toggles; null when both are off,
// which is refused.
function sidesFor(left, right) {
    return left && right ? "both" : left ? "left" : right ? "right" : null
}

// The monitors tuck is switched off on (`disabledMonitors`), by their
// stable keys, from settings.json (an array), `set disabledMonitors` (JSON,
// or keys separated by commas; empty or "[]" for none) or the settings
// window. Each key once, in the order given; undefined if `v` isn't a list.
function monitorKeys(v) {
    if (v === undefined || v === null) return undefined
    if (typeof v === "string") {
        var t = v.trim()
        if (t === "") return []
        if (t.charAt(0) === "[") {
            try { v = JSON.parse(t) } catch (e) { return undefined }
        } else {
            v = t.split(",")
        }
    }
    if (!Array.isArray(v)) return undefined
    var out = [], seen = {}
    for (var i = 0; i < v.length; i++) {
        if (typeof v[i] !== "string") continue
        var k = v[i].trim()
        if (k === "" || seen[k]) continue
        seen[k] = true
        out.push(k)
    }
    return out
}

// The last connected monitor tuck runs on can't be switched off: a list
// that leaves none of `connected` (their keys) enabled is refused (false).
// With nothing connected (no snapshot yet) anything goes.
function monitorsAllowed(disabled, connected) {
    if (!connected || !connected.length) return true
    for (var i = 0; i < connected.length; i++) if (disabled.indexOf(connected[i]) < 0) return true
    return false
}

// Two disabled lists with the same keys, in any order.
function sameMonitors(a, b) {
    if (!a || !b || a.length !== b.length) return false
    for (var i = 0; i < a.length; i++) if (b.indexOf(a[i]) < 0) return false
    return true
}

// One monitor switched on or off in a disabled list: the new list.
function withMonitor(disabled, key, on) {
    var out = (disabled || []).filter(function(k) { return k !== key })
    if (!on && key) out.push(key)
    return out
}

// The gutters of single monitors (`monitorSides`): monitor key -> "both",
// "left" or "right", for the monitors whose gutters differ from `sides`.
// From settings.json (an object), `set monitorSides` (JSON) or the settings
// window; what isn't a key and one of the three is left out. Undefined if
// `v` isn't a map at all.
function monitorSides(v) {
    if (v === undefined || v === null) return undefined
    if (typeof v === "string") {
        var t = v.trim()
        if (t === "") return {}
        try { v = JSON.parse(t) } catch (e) { return undefined }
    }
    if (!v || typeof v !== "object" || Array.isArray(v)) return undefined
    var out = {}
    for (var k in v) {
        var key = ("" + k).trim()
        if (key !== "" && SPEC.sides.indexOf(v[k]) >= 0) out[key] = v[k]
    }
    return out
}

// Two such maps that say the same.
function sameSides(a, b) {
    if (!a || !b) return false
    var ka = Object.keys(a), kb = Object.keys(b)
    if (ka.length !== kb.length) return false
    for (var i = 0; i < ka.length; i++) if (a[ka[i]] !== b[ka[i]]) return false
    return true
}

// The gutters monitor `key` has: its own in `map`, else `sides`.
function sidesOfMonitor(map, sides, key) {
    var own = map ? map[key] : undefined
    return SPEC.sides.indexOf(own) >= 0 ? own : sides
}

// One gutter (`side`: left | right) of one monitor switched on or off: the
// new map. A monitor's last gutter can't be switched off (null), as `sides`
// can't be neither. A choice that says what `sides` says is not kept, so
// that monitor follows `sides` again.
function withMonitorSide(map, sides, key, side, on) {
    if (!key || (side !== "left" && side !== "right")) return null
    var now = sidesOfMonitor(map, sides, key)
    var l = now !== "right", r = now !== "left"
    if (side === "left") l = !!on
    else r = !!on
    var v = sidesFor(l, r)
    if (v === null) return null
    var out = {}
    for (var k in (map || {})) if (k !== key) out[k] = map[k]
    if (v !== sides) out[key] = v
    return out
}

// An older settings.json as today's. Safe to run on its own output.
//   motion (bool)     -> motionMs: 0 when it was off, else 500
//   openOnStage       -> fillNewWindows (a new window always opens on the
//                     stage now; the setting only says whether it fills it)
//   gutterTint        dropped
//   innerEdges        dropped (a gutter on an inner edge is like any other
//                     now: its stashes are clipped to their strip)
//   sizes {rw, rh}    handed back as legacySizes (gutter units: only the
//                     service knows the screen to convert them with)
//   exclude           without the built-ins, the rest once each
// Returns { settings, legacySizes }; `d` is left as it was.
function migrate(d) {
    var s = {}
    if (d && typeof d === "object") for (var k in d) s[k] = d[k]
    if (s.motionMs === undefined) s.motionMs = s.motion === undefined || s.motion === null || _bool(s.motion) ? 500 : 0
    delete s.motion
    if (s.openOnStage !== undefined && s.fillNewWindows === undefined) s.fillNewWindows = _bool(s.openOnStage)
    delete s.openOnStage
    delete s.gutterTint
    // `borders` (on | off) from before the colour could go on the spine.
    if (s.borders !== undefined && s.stashColor === undefined) s.stashColor = _bool(s.borders) ? "border" : "none"
    delete s.borders
    delete s.innerEdges
    var legacy = null
    if (s.sizes !== undefined) {
        if (s.sizes && typeof s.sizes === "object") {
            for (var e in s.sizes) {
                var m = s.sizes[e]
                if (m && m.rw !== undefined) { legacy = s.sizes; break }
            }
        }
        delete s.sizes
    }
    if (Array.isArray(s.exclude)) {
        var out = [], seen = {}
        for (var i = 0; i < s.exclude.length; i++) {
            var x = s.exclude[i]
            if (typeof x !== "string" || x === "") continue
            var low = x.toLowerCase()
            if (seen[low] || BUILTIN_EXCLUDE.indexOf(low) >= 0) continue
            seen[low] = true
            out.push(x)
        }
        s.exclude = out
    }
    return { settings: s, legacySizes: legacy }
}

// Remembered sizes in gutter units (`unit` px, the gutter of the screen
// they were made on) as fractions of the usable width and height.
function convertSizes(legacy, unit, uw, uh) {
    var out = {}
    if (!legacy || !(unit > 0) || !(uw > 0) || !(uh > 0)) return out
    for (var exe in legacy) {
        var m = legacy[exe]
        if (!m || !(m.rw > 0) || !(m.rh > 0)) continue
        out[exe] = { fw: +(m.rw * unit / uw).toFixed(4), fh: +(m.rh * unit / uh).toFixed(4) }
    }
    return out
}

// Remembered sizes as settings.json has them, without anything broken.
function shares(o) {
    var out = {}
    if (!o || typeof o !== "object" || Array.isArray(o)) return out
    for (var exe in o) {
        var m = o[exe]
        if (m && typeof m.fw === "number" && typeof m.fh === "number" && m.fw > 0 && m.fh > 0)
            out[exe] = { fw: m.fw, fh: m.fh }
    }
    return out
}

// Sizes remembered per screen size ({ app: { "3440x1440": { w, h } } }, px)
// as settings.json has them, without anything broken.
function sizesByScreen(o) {
    var out = {}
    if (!o || typeof o !== "object" || Array.isArray(o)) return out
    for (var app in o) {
        var by = o[app], keep = null
        if (!by || typeof by !== "object" || Array.isArray(by)) continue
        for (var screen in by) {
            var m = by[screen]
            if (!/^[0-9]+x[0-9]+$/.test(screen) || !m || !(m.w > 0) || !(m.h > 0)) continue
            keep = keep || {}
            keep[screen] = { w: Math.round(m.w), h: Math.round(m.h) }
        }
        if (keep) out[app] = keep
    }
    return out
}

// The entry for a program, as the settings window adds it (`code\.exe`).
function excludeFor(exe) { return ("" + exe).toLowerCase().replace(/[.*+?^${}()|[\]\\]/g, "\\$&") }
// The program an entry names, read back.
function exeOf(pattern) { return ("" + pattern).replace(/\\(.)/g, "$1").toLowerCase() }
// An entry that names exactly one program: the window shows it as that app.
// Anything else (a pattern typed by hand) is shown as written.
function isPlainExe(pattern) {
    var exe = exeOf(pattern)
    return /\.exe$/.test(exe) && excludeFor(exe) === ("" + pattern).toLowerCase()
}

// A program's name when nothing better is known (it has no window open):
// its file name, capitalised, without ".exe".
function appNameOf(exe) {
    var n = ("" + exe).replace(/\.exe$/i, "")
    return n.length ? n.charAt(0).toUpperCase() + n.slice(1) : ""
}

// The "Never stashed" list as the window shows it, in the order it was made:
// [{ entry, plain, exe, name, addr }]. A plain entry is shown as its app,
// named and drawn from a window it has open now (`apps`: exe -> { name,
// addr }) or else by its file name; any other pattern as written.
function excludeRows(exclude, apps) {
    var out = []
    for (var i = 0; i < (exclude || []).length; i++) {
        var e = exclude[i]
        if (!isPlainExe(e)) { out.push({ entry: e, plain: false, exe: "", name: e, addr: "" }); continue }
        var exe = exeOf(e), a = apps ? apps[exe] : undefined
        out.push({ entry: e, plain: true, exe: exe, name: a ? a.name : appNameOf(exe), addr: a ? a.addr : "" })
    }
    return out
}

// The apps the window offers to leave alone: the programs with an eligible
// window open now, one entry each (its frontmost window), not excluded
// already and not tuck-win, sorted by name.
function candidates(clients, isExcluded, nameOf) {
    var by = {}, out = []
    for (var i = 0; i < clients.length; i++) {
        var c = clients[i]
        if (!c.exe || !c.eligible || c.cloaked || by[c.exe] || c.exe === "tuck-win.exe" || isExcluded(c.exe)) continue
        by[c.exe] = true
        out.push({ exe: c.exe, name: nameOf(c), addr: c.addr })
    }
    out.sort(function(p, q) { return p.name.localeCompare(q.name) || p.exe.localeCompare(q.exe) })
    return out
}

// ── Border colours ────────────────────────────────────────────────────
// `borderColors` in settings.json: program (lowercase exe) -> "#rrggbb", the
// user's own colour for that app's stash border in place of its icon's.

// What the settings window offers: strong enough for a 1 px line.
var SWATCHES = ["#e74856", "#f7630c", "#ffb900", "#16c60c", "#00b7c3",
                "#0078d4", "#8764b8", "#e3008c", "#c8c8c8", "#ffffff"]

// A borderColors map from outside, with what isn't a program and a colour
// left out; undefined if `v` isn't a map at all.
function borderColors(v) {
    if (v === undefined || v === null || typeof v !== "object" || Array.isArray(v)) return undefined
    var out = {}
    for (var k in v) {
        var exe = ("" + k).trim().toLowerCase(), c = v[k]
        if (exe === "" || typeof c !== "string" || !/^#[0-9a-f]{6}$/i.test(c.trim())) continue
        out[exe] = c.trim().toLowerCase()
    }
    return out
}

// The settings window's rows: [{ exe, name, addr, color }], by name. `apps`
// as runningApps gives it, for names and icons of the programs open now.
function borderRows(map, apps) {
    var out = []
    for (var exe in (map || {})) {
        var a = apps ? apps[exe] : undefined
        out.push({ exe: exe, name: a ? a.name : appNameOf(exe), addr: a ? a.addr : "", color: map[exe] })
    }
    out.sort(function(p, q) { return p.name.localeCompare(q.name) || p.exe.localeCompare(q.exe) })
    return out
}

// The colour a newly added app starts with: the first swatch nobody has yet.
function nextSwatch(map) {
    var used = {}
    for (var k in (map || {})) used[map[k]] = true
    for (var i = 0; i < SWATCHES.length; i++) if (!used[SWATCHES[i]]) return SWATCHES[i]
    return SWATCHES[0]
}
