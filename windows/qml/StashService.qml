import QtQuick
import "StashGeometry.js" as Geo
import "Settings.js" as Settings

// Stash Mode on Windows: on every monitor it runs on, a stage in the middle
// and two side gutters where windows rest, stay live, and come forward when
// the pointer reaches them. Each monitor is its own stage (a zone, see
// StashGeometry.zonesFor): its own gutter width, compact or wide variant,
// sides and stashes. Monitors can be switched off one by one
// (`disabledMonitors`); a switched-off one is left to Windows. Ported from tuck's services/StashService.qml; the
// design notes are tuck's docs/stash-first.md and docs/windows-stash.md.
//
// THE MODEL. The stage is the work area: one AppBar per stashing side
// reserves the gutters of each zone, so maximized and snapped windows keep to
// the middle.
// Windows doesn't tile, so a stashed window is simply one we placed in a
// gutter and keep a record of, and unstashing puts it back where it was
// before (`pre`), or fills the stage with it if it was maximized. Filling
// is not maximizing (see Fill): Windows 11 squares a maximized window.
// One normal window owns each stage, its main window: when another takes
// the stage, what lay there goes to the stash (see The main window). With
// `tiling` the tiles together are the stage instead.
//
// THREE PARTS, as in tuck.
//   StashGeometry.js  pure numbers: zones, sizes, and `place`
//   StashModel        the records, the pose machine and their state file
//   this file         the facade: commands, settings, and the one channel to
//                     Windows (Backend). After every event it diffs where
//                     each window should be against where it is and sends
//                     only the difference, as one batch.
//
// ONE OWNER. Nothing else moves a stashed window. Backend's hooks only
// report (pointer, clicks, drags, hotkeys, window lifecycle); Backend only
// does what it is told. Every snapshot is synchronous, so each handler sees
// the world as it is now and runs start to finish.
QtObject {
    id: root

    // ── Settings (persisted in settings.json) ─────────────────────
    property bool   enabled:     false
    property string sides:       "both"       // both | left | right
    property real   ratio:       0.16         // gutter width per side, of usable width
    // ... at most this on a wide screen (logical px), as on the Mac.
    property int    gutterMax:   420
    // App -> { "3440x1440": { w, h } }: the size (px) you last gave that
    // app's stash by hand on a screen of that size (Geo.screenKey), which
    // its stashes get there until you give another. Saved as
    // `sizesByScreen`. An app is its exe, or "exe|appid" for one that names
    // itself on its window (_sizeKeys).
    property var    sizeByScreen: ({})
    // App -> { fw, fh }: what was remembered before sizes were kept per
    // screen size, as shares of the usable width and height (`sizeShares`).
    // Only read: it counts for an app on a screen size where no size has
    // been given yet.
    property var    sizeMemory:  ({})
    readonly property int rememberedCount: Object.keys(Object.assign({}, sizeMemory, sizeByScreen)).length
    // A new app's stash, as shares of the usable width and height.
    property real   defaultWidth:  0.30
    property real   defaultHeight: 0.40
    // A click inside a stash keeps it out after the pointer leaves, until you
    // click somewhere else. Off: it is held only while the button is down.
    property bool   clickHold:   false
    property int    minHeight:   120          // logical px (scaled by DPI)
    // How far each stash steps out past the tuck line, its own stable
    // amount (StashGeometry.pileX): 0 lines the pile up, 1 is up to 18 %
    // of the gutter.
    property real   jitter:      0
    // Compact screens: how much of each side the stash keeps (logical px).
    property int    stageMargin: 100
    // Win+Alt+H / L takes the focused window's app along: its other windows
    // on the same monitor's stage go to the same side.
    property bool   stashAppWindows: true
    // A window from the stage shaken while dragged (by its title bar, or
    // anywhere with AltSnap) stashes every other one, as Win+Alt+Space.
    property bool   shake:       true
    // A new app window (not a dialog or a popup) opens filling the stage of
    // the monitor under the pointer; one that can't be resized, centred on
    // it (Opening).
    property bool   fillNewWindows: true
    // The windows on a stage share it in tiles (Tiling), and how far apart
    // they sit (logical px).
    property bool   tiling:      false
    property int    tileGap:     4
    onTilingChanged: if (_loaded && enabled) _query(function(st) { root._tilingToggled(st) })
    onTileGapChanged: if (_loaded && _tilingOn()) _query(function(st) { root._layoutTiles(st) })
    // Windows travel to their places on one long ease-out of this many ms
    // (0: they jump).
    property int    motionMs:    500
    // The taskbar is hidden outright while the mode is on (a top bar such as
    // PowerToys' carries what it held). Off: Windows' own setting stands.
    property bool   hideTaskbar: false
    // The hairline around the stage (Backdrop.qml) is drawn. Off: the stage
    // has no outline, though stashes still tuck behind where it would be.
    property bool   hairline:    false
    // Where a stash shows its app's own colour, from its icon
    // (StashBorders.h): "border" (its window border), "spine" (its spine's
    // background, solid; Backdrop.qml) or "none" (Windows' own border, the
    // plain spine).
    property string stashColor:  "border"
    // A spine shows its window's title after the app's name (Backdrop.qml),
    // following the title as it changes. Off: only the app's name.
    property bool   spineTitles: false
    // A spine shows its app's unread count as a red badge (Backdrop.qml):
    // what the app's taskbar button says (Backend.watchBadges), else a
    // "(3)" in the window's title. Per app, as on the Mac.
    property bool   badges: true
    // What the taskbar's buttons say, while badges are read:
    // [{ appId, name, badge }] (Backend.taskbarBadges).
    property var    taskbarButtons: []
    // The buttons are read every 2 s, and only while there is a spine to
    // show a badge on.
    readonly property bool badgePolling: enabled && badges && count > 0
    onBadgePollingChanged: {
        Backend.watchBadges(badgePolling)
        if (!badgePolling) taskbarButtons = []
    }
    // The user's own colour per program (lowercase exe -> "#rrggbb"), in
    // place of the one from its icon (Settings.borderColors).
    property var    borderColors: ({})
    // addr -> "#rrggbb": the colours the spines have, asked for once per
    // stash (_pile) and again when the user's colours change.
    property var    _spineColors: ({})
    onBorderColorsChanged: _spineColors = ({})
    // The rail across the stage (Rail.qml), while the mode is on, at its top
    // or its bottom.
    property bool   rail:        true
    property string railPosition: "top"
    // What the rail's Start button opens: "palette" (PowerToys Command
    // Palette, centred on screen; Windows' Start if it is not installed),
    // "start" (Windows' Start, which opens where the taskbar would be) or
    // "pocket" (Pocket, hosted in tuck-win; a standalone pocket.exe that
    // already runs is used instead). Only with "pocket" is Pocket made, so
    // its hotkey is taken only then.
    property string startButton: "pocket"
    property string startLogo: "accent"
    // Where Pocket opens with more than one monitor: "cursor", "primary" or
    // a monitor's stable key (Settings.js, PocketHosting::setScreen).
    property string pocketScreen: "cursor"
    onPocketScreenChanged: Backend.setPocketScreen(pocketScreen)
    // The language of the texts: "system" or a language's code (Settings.js,
    // Translations.h). The app starts in the system's until this is read.
    property string language: "system"
    onLanguageChanged: Backend.setLanguage(language)
    // Process names (regular expressions, case-insensitive) never stashed,
    // as the user listed them. Windows' own shell (Settings.BUILTIN_EXCLUDE)
    // is left alone on top of these.
    property var    exclude:     []
    // The monitors tuck leaves alone, by their stable `key` (so the choice
    // holds when one is plugged in again). Kept apart like `exclude`; the
    // last connected enabled monitor can't be switched off (setValue).
    property var    disabledMonitors: []
    // The gutters of single monitors, where they differ from `sides`:
    // monitor key -> both | left | right (Settings.monitorSides). A monitor
    // not named has `sides`. Kept for unplugged monitors too.
    property var    monitorSides: ({})
    // The shortcuts that differ from their defaults: binding -> key
    // combination, "" for none (Settings.hotkeys). Registered by the hooks
    // (_pushHotkeys).
    property var    hotkeys: ({})
    // What each plain setting may hold, and its default: Settings.js.

    // ── Constants, in logical px; px() scales by the primary's DPI ──
    // What is drawn or reserved on one monitor goes by that zone's own
    // scale instead (zonePx; zonesFor scales the gutters, inset and gaps
    // it works out). px() is for whoever has no zone in hand.
    property real s: 1                         // primary DPI / 96
    function px(v) { return Math.round(v * s) }
    function zonePx(z, v) { return Math.round(v * (z && z.scale > 0 ? z.scale : s)) }
    readonly property int minFocusWidth:   px(900)   // below this, stash one side only
    readonly property int gutterMin:       px(160)   // a wide screen's gutter is never narrower
    readonly property int clickSlop:       px(6)
    // A monitor this wide or narrower (usable, at its own scale) is compact: deep tucks with
    // spines instead of a fifth of the screen per side.
    readonly property int compactMaxWidth: px(2560)
    readonly property int spineW:          px(16)
    readonly property int castGap:         px(3)
    readonly property int spinePad:        px(8)
    readonly property int inset:           px(6)     // the hairline's distance from the stage edge
    readonly property int edgeGap:         px(8)     // what a peek keeps clear of the work area's edges
    readonly property int fillGap:         px(3)     // a fill's clearance inside the hairline (a zone: zonePx(z, 3))

    // ── State ─────────────────────────────────────────────────────
    property StashModel _model: StashModel { onReady: root._loadDone() }
    readonly property var records: _model.records
    readonly property int count: _model.count
    readonly property int revision: _model.revision

    // The main zone's (the primary's, or the first zone while the primary
    // is switched off), for status and anyone asking about "the" screen.
    // Every decision about a stash uses its own zone's flags instead.
    property bool compact: false
    property bool leftOn:  false
    property bool rightOn: false
    property bool narrowFallback: false
    // The main zone's gutter widths. Zero while the mode is off.
    property int hairLeft:  0
    property int hairRight: 0
    // Monitor id -> zone (StashGeometry.zonesFor), only the monitors tuck
    // runs on. Each has its own compact, leftOn, rightOn, inner* and scale.
    property var zones: ({})
    // The primary monitor, even when it is switched off (then it has no zone).
    property string primaryId: ""
    // Every connected monitor, id -> monitor, as of the last snapshot: what
    // tells a switched-off monitor from an unplugged one.
    property var _monById: ({})
    property string _zoneSig: ""
    // spines: [{ addr, name, title ("" unless spineTitles), badge ("" for none, "3", "99+"), color ("" or "#rrggbb"), monitor, mx, my, side, edge, y, h }]
    property var spines: []

    // Drag state, streamed by the drag tracker while a title-bar drag runs.
    property bool   dragging: false
    property string dragZone: ""
    property string dragAddr: ""
    property bool   dragArmed: false  // held still over the stage
    property int    crossings: 0      // bumped when a drop would change sides; the hairline flashes
    property string crossingMonitor: "" // ... on this monitor (the drag's)
    property var    ghost: null       // { x, y, w, h, scale }: where an armed stash lands on a stage (at that monitor's scale), or null
    property var    _ghostClient: null // the dragged stash as of arming (none is taken while dragging)
    // A normal window in the hand, as its drag began (taken with the drag's
    // first word, which comes at once), and the monitor its middle was on
    // then ("" for none): what _stageGhost shows is told from these.
    property var    _dragClient: null
    property string _dragFrom: ""

    // Where the pointer is: { addr, where: on|stage|edge }.
    property var _ptr: ({ addr: "", where: "" })
    // Windows filling a stage: addr -> { rect: where it was before, at: the
    // fill it was given, mon: the zone it fills }. Saved (_saveFills), so a
    // restart doesn't lose the size a fill goes back to.
    property var _fills: ({})
    // Monitor id -> the window that owns its stage (The main window). Not
    // saved: at start the window in focus gets the stage (_takeOver).
    property var _mains: ({})
    // addr -> true: a main window that was fullscreen when another window
    // took its stage, so it could not be sent to the stash then. It goes
    // once it is a window again (_syncMains).
    property var _owed: ({})
    // Monitor id -> its stable key, for every monitor seen: a monitor that
    // is gone can still be named. And key -> { addr }: the main window a
    // monitor had when it was unplugged, which gets that stage back when
    // the monitor does (_relayout).
    property var _keys: ({})
    // addr -> { key, fill }: a main window whose monitor was unplugged, and
    // that monitor's stable key. One home per window, kept while the window
    // stands in elsewhere (main of another stage, or stashed there), however
    // many monitors come and go meanwhile; when its monitor is back it takes
    // that stage again before anything else can (_relayout). Forgotten once
    // you put the window somewhere yourself (_forgetHome).
    property var _homeOf: ({})
    function _forgetHome(a) {
        if (!_homeOf[a]) return
        _dbg("home of", a, "forgotten: placed by hand")
        delete _homeOf[a]
    }
    // addr -> when (ms) a new window was reported shown (Opening, Dialogs):
    // for a moment after, it is the open path's alone (_justShown).
    property var _shown: ({})
    // The monitor showing a fullscreen foreground window, or "".
    // The monitors showing a fullscreen window (Hooks: focused or not).
    property var _fsMons: []
    function isFullscreen(mon) { return _fsMons.indexOf(mon) >= 0 }

    onEnabledChanged: { _tray(); _hostPocket() }
    onCountChanged: _tray()
    // Pocket lives while the Start button is its (PocketHosting.h), and
    // moves while windows do (motionMs above 0).
    onStartButtonChanged: _hostPocket()
    onMotionMsChanged: if ((motionMs > 0) !== _pocketMotion) _hostPocket()
    property bool _pocketMotion: true
    function _hostPocket() {
        _pocketMotion = motionMs > 0
        Backend.setPocketScreen(pocketScreen)
        Backend.hostPocket(startButton === "pocket", _pocketMotion, enabled)
    }
    function _tray() { Backend.setTrayState(enabled, count) }
    function _dbg() {
        if (Backend.debug) console.log("[stash] " + Array.prototype.slice.call(arguments).join(" "))
    }

    // ── Public API ────────────────────────────────────────────────
    function setEnabled(on) {
        if (enabled === on) return
        enabled = on
        _save()
        _query(on ? _enable : _disable)
    }

    // A plain setting (Settings.SPEC) from `set`, or the settings window:
    // checked, stored, saved and applied. False if it was refused or is
    // what it was already.
    function setValue(key, v) {
        var one = {}
        one[key] = v
        return _setValues(one)
    }
    // Several at once, with one save and one relayout (the settings
    // window's Apply).
    function setValues(values) { return _setValues(values) }
    function _setValues(values) {
        var ch = {}, any = false
        for (var key in values) {
            if (key === "disabledMonitors") {
                if (_setDisabled(values[key])) { ch.disabledMonitors = disabledMonitors; any = true }
                continue
            }
            if (key === "monitorSides") {
                var ms = Settings.monitorSides(values[key])
                if (ms === undefined || Settings.sameSides(ms, monitorSides)) continue
                monitorSides = ms
                ch.monitorSides = ms
                any = true
                continue
            }
            if (key === "hotkeys") {
                var hk = Settings.hotkeys(values[key])
                if (hk === undefined || Settings.sameHotkeys(hk, hotkeys)) continue
                hotkeys = hk
                _pushHotkeys()
                any = true
                continue
            }
            var v = Settings.valid(key, values[key])
            if (v === undefined || root[key] === v) continue
            root[key] = v
            ch[key] = v
            any = true
        }
        if (!any) return false
        _save()
        if (!enabled) return true
        var relayout = false
        for (var k in ch) if (_relayoutKeys.indexOf(k) >= 0) relayout = true
        if (ch.clickHold === false) released()
        if (ch.shake !== undefined || ch.stashColor !== undefined) _pushTracking()
        if (ch.stashColor !== undefined) _tidySoon()            // the spines take or drop their colour
        if (ch.spineTitles !== undefined) _tidySoon()           // ... or their windows' titles
        if (ch.badges !== undefined) _tidySoon()                // ... or their apps' badges
        if (ch.hideTaskbar !== undefined) Backend.suppressTaskbar(ch.hideTaskbar)
        if (ch.rail !== undefined || ch.railPosition !== undefined) { _applyTopBar(); relayout = true }
        if (relayout) _relayoutSoon()
        return true
    }
    readonly property var _relayoutKeys: ["ratio", "gutterMax", "sides", "monitorSides", "minHeight", "stageMargin",
                                          "disabledMonitors", "jitter"]

    // The monitors tuck leaves alone (`set disabledMonitors <json or a,b>`,
    // the settings window's Apply, which hands over the whole list): every
    // key in it, connected or not, so an unplugged monitor stays off when it
    // comes back. Refused (false) when it would leave no connected monitor
    // on, or holds the same keys as now (in any order). Switching one off puts its stashes back
    // where they are and frees it; switching one on takes it over as at
    // start. Both happen in the relayout that follows (_relayout).
    function _setDisabled(v) {
        var list = Settings.monitorKeys(v)
        if (list === undefined || Settings.sameMonitors(list, disabledMonitors)) return false
        var connected = (Backend.snapshot().monitors || []).map(function(m) { return Geo.keyOf(m) })
        if (!Settings.monitorsAllowed(list, connected)) return false
        disabledMonitors = list
        return true
    }
    // The settings window's per-monitor switch: one monitor (by its key)
    // on or off. False when refused (the last one on) or nothing changed.
    function setMonitorEnabled(key, on) {
        return setValue("disabledMonitors", Settings.withMonitor(disabledMonitors, key, !!on))
    }
    // What the settings window lists: every connected monitor, as
    // [{ id, key, label, primary, enabled, x, y, w, h }], left to right.
    // `enabled` is what the switch shows: on unless its key is listed (the
    // primary when none is left on counts as on, as the zones do).
    function monitorRows() {
        var ms = Backend.snapshot().monitors || []
        var on = Geo.enabledMonitors(ms, disabledMonitors).map(function(m) { return m.id })
        return ms.map(function(m) {
            return { id: m.id, key: Geo.keyOf(m), label: m.label || m.name || m.id, primary: !!m.primary,
                     enabled: on.indexOf(m.id) >= 0, x: m.x, y: m.y, w: m.w, h: m.h }
        }).sort(function(p, q) { return p.x - q.x || p.y - q.y })
    }

    // The settings window's two gutter toggles. Both off is refused (false),
    // as on the Mac, and the toggle springs back.
    function setSide(side, on) {
        var l = sides !== "right", r = sides !== "left"
        if (side === "left") l = !!on
        else if (side === "right") r = !!on
        else return false
        var v = Settings.sidesFor(l, r)
        if (v === null) return false
        setValue("sides", v)
        return true
    }

    // One gutter of one monitor (by its key) on or off: the Monitors page's
    // strips. The monitor's last gutter can't go (false). A choice that is
    // the same as `sides` is not kept: the monitor follows `sides` again.
    function setMonitorSide(key, side, on) {
        var next = Settings.withMonitorSide(monitorSides, sides, key, side, !!on)
        return next !== null && setValue("monitorSides", next)
    }

    // The Gutters, Stashes and Behaviour settings back to their defaults
    // (Settings.RESET). The mode, the rail's settings, the exclude list,
    // remembered sizes and start at sign-in stay as they are.
    function resetDefaults() {
        var d = {}
        for (var i = 0; i < Settings.RESET.length; i++) d[Settings.RESET[i]] = Settings.DEFAULTS[Settings.RESET[i]]
        _setValues(d)
        return "ok"
    }

    // The settings window's "Never stashed" list. Adding an app puts its
    // stashes back.
    function addExclude(exe) {
        if (!exe) return false
        var e = Settings.excludeFor(exe)
        if (exclude.some(function(x) { return x.toLowerCase() === e })) return false
        exclude = exclude.concat([e])
        _save()
        if (enabled) _query(function(st) {
            var out = Object.keys(records).filter(function(k) { return root.excluded(records[k].exe || "") })
            if (out.length) _unstash(st, out, null)
            // ... and its tiles leave the tiling, staying where they are.
            var loose = _tileAddrs().filter(function(a) { return st.byAddr[a] && root.excluded(st.byAddr[a].exe || "") })
            if (loose.length) { loose.forEach(_removeTile); _afterTiles(st) }
            // ... and it owns no stage any more.
            for (var m in _mains) {
                var mc = st.byAddr[_mains[m]]
                if (mc && root.excluded(mc.exe || "")) delete _mains[m]
            }
        })
        return true
    }
    function removeExclude(entry) {
        if (exclude.indexOf(entry) < 0) return false
        exclude = exclude.filter(function(x) { return x !== entry })
        _save()
        return true
    }
    // The settings window's border colours: `color` "" puts the app back on
    // its icon's colour.
    function setBorderColor(exe, color) {
        exe = ("" + (exe || "")).toLowerCase()
        if (!exe) return false
        var one = {}
        one[exe] = color
        var v = Settings.borderColors(one)
        var next = {}
        for (var k in borderColors) if (k !== exe) next[k] = borderColors[k]
        if (color) {
            if (!v[exe]) return false
            next[exe] = v[exe]
        }
        if (JSON.stringify(next) === JSON.stringify(borderColors)) return false
        borderColors = next
        _save()
        _pushTracking()
        _tidySoon()
        return true
    }
    // What its "Add app" offers: as excludeCandidates, less the programs
    // that have a colour already.
    function borderCandidates() {
        return excludeCandidates().filter(function(a) { return !root.borderColors[a.exe] })
    }

    // What "Add app" offers: [{ exe, name, addr }], one per program with an
    // eligible window open now, not excluded already, sorted by name.
    function excludeCandidates() {
        var raw = Backend.snapshot()
        return Settings.candidates(raw.clients, function(exe) { return root.excluded(exe) },
                                   function(c) { return root._appName(c) })
    }

    // The programs with a window open now, exe (lowercase) -> { name, addr }
    // of its frontmost window: the "Never stashed" list's names and icons.
    function runningApps() {
        var cl = Backend.snapshot().clients, out = {}
        for (var i = 0; i < cl.length; i++) {
            var c = cl[i], exe = ("" + (c.exe || "")).toLowerCase()
            if (exe && !out[exe]) out[exe] = { name: _appName(c), addr: c.addr }
        }
        return out
    }

    // The stashes as the settings window's preview draws them: each with
    // its app's name (as on its spine) and colour (its icon's, or the
    // user's own), the monitor and side it is on, its top edge and its
    // size, in the pile's order. [{ addr, name, color, monitor, side, y, w,
    // h, seq, scaled, resizable, screen, keys }]. One whose window is gone
    // or cloaked (on another virtual desktop) is left out, as in the pile.
    function previewStashes() {
        var out = []
        if (!enabled || !count) return out
        var cl = Backend.snapshot().clients, by = {}
        for (var i = 0; i < cl.length; i++) by[cl[i].addr] = cl[i]
        for (var a in records) {
            var r = records[a], c = by[a]
            if (!c || c.cloaked || !r.rest) continue
            out.push({ addr: a, name: _spineName(c), color: Backend.stashColor(a) || "", monitor: r.monitor,
                       side: r.side, y: r.rest.y, w: r.rest.w, h: r.rest.h, seq: r.z || 0, scaled: !!r.scaled,
                       resizable: !!c.resizable, screen: r.screen || "", keys: _sizeKeys(c) })
        }
        out.sort(function(p, q) { return p.seq - q.seq || (p.addr < q.addr ? -1 : 1) })
        return out
    }

    // Out in front because the pointer (or a click) is on it.
    function isPeeking(addr) { var p = _model.poseOf(addr); return p === "peek" || p === "held" }
    function zoneById(id) { return zones[id] || null }

    // Keyboard entry points. All act on the foreground window, or on `hwnd`
    // when one is named (`tuck-win.exe left 1a2b3c`).
    //
    // Win+Alt+H / L (no `hwnd`) with `stashAppWindows` takes the app along:
    // once the focused window is in, each of its app's other windows on the
    // same monitor's stage follows to the same side, front first, as if
    // stashed one after the other. A named window moves alone.
    function stashActive(side, hwnd) {
        return _onActive(function(st, a, c, rec) { _stashFocused(st, a, c, rec, side, hwnd) }, hwnd)
    }
    // `cy`: where it lands; by default its own height. The app's other
    // windows always land at theirs. A monitor that has no gutter on that
    // side (switched off there, or too narrow for two) hands them on to the
    // nearest monitor that way that has one (Geo.sideZone), at the same
    // share of its height.
    function _stashFocused(st, a, c, rec, side, hwnd, cy) {
        var mon = rec ? rec.monitor : c.monitor, z = zones[mon]
        var to = Geo.sideZone(zones, z, side)
        if ((rec && rec.side === side && rec.monitor === (to && to.id)) || !to) return
        if (cy === undefined) cy = rec ? rec.rest.y + rec.rest.h / 2 : c.at[1] + c.size[1] / 2
        _stashAt(st, a, side, Geo.mapY(z, to, cy), to.id)
        if (hwnd || !stashAppWindows || !records[a] || records[a].side !== side) return
        var along = Geo.appWindows(st.clients, a, function(o) {
            return o.monitor === mon && !o.minimized && !o.cloaked && !records[o.addr]
                && _canMain(o) && _onStage(o, z)
        })
        for (var i = 0; i < along.length; i++) {
            var o = st.byAddr[along[i]]
            _stashAt(st, o.addr, side, Geo.mapY(z, to, o.at[1] + o.size[1] / 2), to.id)
        }
    }
    // A 3-finger swipe, lifted (Touchpad.h): toward a side stashes the
    // focused window there, at the height the swipe's angle aims at, its
    // app along as with Win+Alt+H / L; toward the stage brings a stash out.
    // dx, dy: the swipe's whole movement in mm, y down.
    function swipeAt(dir, dx, dy) {
        if (dir !== "left" && dir !== "right") return "unknown"
        dx = Number(dx); dy = Number(dy)
        return _onActive(function(st, a, c, rec) {
            if (rec) {
                if (rec.side !== dir) _unstash(st, [a], null, true)
                return
            }
            var z = zones[c.monitor], cy
            if (z && !isNaN(dx) && !isNaN(dy) && (dx !== 0 || dy !== 0)) cy = Geo.aimY(z, dx, dy, Math.random())
            _stashFocused(st, a, c, rec, dir, "", cy)
        })
    }
    // Win+Alt+Return: a stash comes out and takes the stage; a normal
    // window takes the stage it is on, and every other window there goes to
    // the stash (as on the Mac).
    function unstashActive(hwnd) {
        return _onActive(function(st, a, c, rec) {
            if (rec) _unstash(st, [a], null, true)
            else _alone(st, c)
        }, hwnd)
    }
    function stashOthersOfActive(hwnd) {
        return _onActive(function(st, a) { _stashOthers(st, a) }, hwnd)
    }
    // A window from the stage shaken while dragged (Hooks' drag tracker): the
    // others go, as with Win+Alt+Space.
    function shaken(hwnd) {
        if (!enabled || !shake) return "off"
        _query(function(st) { if (st.byAddr[hwnd] && !records[hwnd]) _stashOthers(st, hwnd) })
        return "ok"
    }
    // The focused stash trades places with the stage; failing that, the
    // stash under the pointer.
    function swapActive(hwnd) {
        if (!enabled) return "off"
        _query(function(st) {
            var a = hwnd ? _hwndArg(hwnd) : records[st.active] ? st.active
                  : (_ptr.where === "on" && records[_ptr.addr] ? _ptr.addr : "")
            if (records[a]) _swap(st, a)
        })
        return "ok"
    }
    // The rail's window list: a click puts that window on a stage, filling
    // it, and focused, whatever it was doing. Which stage: `monitorId`'s
    // (the rail that was clicked) if tuck runs there; else the window's own
    // monitor's, else the main zone's. A stash on that monitor trades places
    // with the main window (a swap); one from another monitor comes out
    // onto this stage. Anything else (minimized, behind, on another monitor)
    // is restored there. Either way it takes the stage: what lay there goes
    // to the stash (_takeStage). A dialog, or a window of an app that is
    // never stashed, is only shown and focused.
    function present(hwnd, monitorId) {
        if (!enabled) return "off"
        _query(function(st) {
            var c = st.byAddr[hwnd]
            if (!c) return
            _forgetHome(hwnd)
            var z = (monitorId && zones[monitorId]) || zones[c.monitor] || _mainZone()
            var rec = records[hwnd]
            // With tiling it joins the tiling there instead (as on the Mac).
            if (rec && (!z || rec.monitor === z.id) && !_tilingOn()) { _swap(st, hwnd); return }
            if (rec && !z) { _unstash(st, [hwnd], null, true); Backend.focus(hwnd); return }
            if (rec) {
                var S0 = _stage(z)
                _unstash(st, [hwnd], { x: S0.x + S0.w / 2, y: S0.y + S0.h / 2 }, true)
                Backend.focus(hwnd)
                return
            }
            if (_tilingOn() && z && c.resizable && _canMain(c)) {
                _tileWindow(st, c, z)        // shown from minimized too
                Backend.focus(hwnd)
                return
            }
            if (!_tilingOn() && z && _canMain(c)) {
                _takeStage(st, c, z, true)
                Backend.focus(hwnd)
                return
            }
            var op = { hwnd: hwnd, show: true }
            if (z && c.resizable && !c.dialog) {
                if (!_filled(c, z)) op = _fillOp(hwnd, _clampStage(_rectOf(c), z), z)
            } else if (z && c.monitor !== z.id) {
                var S = _stage(z), n = c.normal
                var r = _clampStage({ x: S.x + (S.w - n.w) / 2, y: S.y + (S.h - n.h) / 2, w: n.w, h: n.h }, z)
                op.x = r.x; op.y = r.y; op.w = r.w; op.h = r.h
            }
            Backend.apply([op])
            Backend.focus(hwnd)
        })
        return "ok"
    }
    // Pocket's "Switch to" on a window: a stash comes out as a click on it in
    // the rail brings it (present); any other window is focused and treated
    // as one picked on the taskbar (_picked): it takes its stage.
    function stage(hwnd) {
        var a = _hwndArg(hwnd)
        if (enabled && records[a]) return present(a)
        Backend.focus(a)
        if (enabled) _query(function(st) {
            var c = st.byAddr[a]
            if (c && !root._tilingOn()) root._picked(st, a, !!c.minimized)
        })
        return "ok"
    }
    function restoreAll() {
        if (!enabled) return "off"
        _query(function(st) { _unstash(st, Object.keys(records), null) })
        return "ok"
    }
    // The tray's "Restore all": with the mode off it also brings back what
    // the saved records still hold (a crash left windows half off screen).
    function rescue() {
        if (enabled) return restoreAll()
        _query(function(st) {
            _adopt(st)
            if (count > 0) _unstash(st, Object.keys(records), null)
        })
        return "ok"
    }
    function forgetSizes() { sizeByScreen = ({}); sizeMemory = ({}); _legacySizes = null; _save(); return "ok" }

    // An app's size in the stash on a screen the size of zone z's, in px.
    // Only a size you gave a stash by hand is kept (_handleDrop); the
    // default is never written down.
    function _remember(key, size, z) {
        if (!key || !z || !(size[0] > 0) || !(size[1] > 0)) return
        var screen = Geo.screenKey(z), o = (sizeByScreen[key] || {})[screen]
        if (o && o.w === size[0] && o.h === size[1]) return
        var mem = Object.assign({}, sizeByScreen)
        mem[key] = Object.assign({}, mem[key])
        mem[key][screen] = { w: size[0], h: size[1] }
        sizeByScreen = mem
        _save()
    }
    // What a window's size is remembered under, most specific first. Apps
    // that share an exe (packaged apps in ApplicationFrameHost, installed
    // web apps in their browser) name themselves on the window, so each
    // gets its own size; the bare exe is what sizes were kept under before.
    function _sizeKeys(c) {
        if (!c.exe) return []
        return c.appId ? [c.exe + "|" + ("" + c.appId).toLowerCase(), c.exe] : [c.exe]
    }

    // A handle as `tuck-win.exe <command> 0x1A2B` gives it: our keys are
    // lowercase hex without the 0x.
    function _hwndArg(h) { return ("" + h).toLowerCase().replace(/^0x/, "") }
    function _onActive(fn, hwnd) {
        if (!enabled) return "off"
        _query(function(st) {
            var c = st.byAddr[hwnd ? _hwndArg(hwnd) : st.active]
            if (c) { _forgetHome(c.addr); fn(st, c.addr, c, records[c.addr]) }
        })
        return "ok"
    }

    // From the pointer tracker: the pointer has rested on a stash (where
    // "on"), over the stage, or somewhere else ("edge": an empty gutter, the
    // taskbar). This is what brings a stash out and sends it back.
    function pointer(addr, where) {
        _dbg("pointer", addr, where)
        if (!enabled) return "off"
        _ptr = { addr: addr, where: where }
        if (!dragging) { var ev = _ptrEvent(); if (ev) _event([ev]) }
        return "ok"
    }
    function _ptrEvent() {
        if (_ptr.where === "on") return records[_ptr.addr] ? { type: "enter", target: _ptr.addr } : null
        if (_ptr.where === "stage") return { type: "leaveStage" }
        if (_ptr.where === "edge") return { type: "leaveEdge" }
        return null
    }

    // From the click watch: a press in a stash (addr), or the first press
    // elsewhere after one (""), and the button coming up after a press in a
    // stash. A held stash stays out while you work in it.
    function pressed(addr) {
        _dbg("pressed", addr)
        if (!enabled) return "off"
        _event([addr && records[addr] ? { type: "press", target: addr } : { type: "pressOut" }], true)
        return "ok"
    }
    function released() {
        if (!enabled || clickHold) return "ok"
        _event([{ type: "release" }], true)
        return "ok"
    }

    // Every shortcut for `status`: binding -> its key ("" for none), with
    // " (taken)" after one Windows refused.
    function _hotkeyStatus() {
        var out = {}, taken = Backend.hotkeysTaken || []
        Settings.hotkeyList(hotkeys).forEach(function(b) {
            out[b.id] = b.key + (taken.indexOf(b.id) >= 0 ? " (taken)" : "")
        })
        return out
    }
    function status() {
        return {
            version: Backend.version || "",
            enabled: enabled, count: count, sides: sides, leftOn: leftOn, rightOn: rightOn,
            narrowFallback: narrowFallback, ratio: ratio, hairLeft: hairLeft, hairRight: hairRight,
            compact: compact, scale: s, primary: primaryId, pointer: _ptr, fullscreen: _fsMons,
            disabledMonitors: disabledMonitors, monitorSides: monitorSides, tiling: tiling, tiles: _tiles, mains: _mains,
            hotkeys: _hotkeyStatus(),
            zones: zones, spines: spines, records: records
        }
    }

    // ── Events → poses → windows ──────────────────────────────────
    // Run events through the pose machine, then move every window whose
    // place changed. `replay`: after it, re-apply where the pointer is now
    // (a released hold goes wherever the pointer says). Without one, events
    // that change no pose (the pointer crossing from one stage window to
    // the next) end here, without a snapshot.
    function _event(evs, replay) {
        if (!enabled) return
        if (!replay && !evs.some(_movesAny)) return
        _query(function(st) {
            var changed = {}
            function merge(ch) { for (var a in ch) if (changed[a] === undefined) changed[a] = ch[a] }
            for (var i = 0; i < evs.length; i++) merge(_model.dispatch(evs[i]))
            var pe = replay ? _ptrEvent() : null
            if (pe) merge(_model.dispatch(pe))
            _emit(st, [], changed)
        })
    }

    // The diff: every record's place against where its window is in the
    // snapshot, sent as one batch. `changed` (addr -> previous pose): a
    // window that just came out is raised without activation, one that
    // tucked goes behind the stage (see _lowerOps). `restack`: put the stash
    // back in its depth order even if no pose changed.
    function _emit(st, ops, changed, restack) {
        _pile(st)
        var lower = !!restack, back = []
        for (var a in records) {
            var rec = records[a], c = st.byAddr[a]
            var z = c ? zones[rec.monitor] : null
            if (!z || c.cloaked || c.fullscreen || (dragging && a === dragAddr)) continue   // in the hand: not ours
            var p = Geo.place(rec, z, jitter)
            if (changed && changed[a] !== undefined && _isOut(changed[a]) && !_isOut(rec.pose))
                back.push({ addr: a, from: { x: c.at[0], y: c.at[1], w: c.size[0], h: c.size[1] }, to: p })
            var op = { hwnd: a }, any = false
            if (c.minimized || c.maximized) { op.show = true; any = true }
            if (any || Math.abs(c.size[0] - p.w) > 1 || Math.abs(c.size[1] - p.h) > 1
                    || Math.abs(c.at[0] - p.x) > 1 || Math.abs(c.at[1] - p.y) > 1) {
                op.x = p.x; op.y = p.y; op.w = p.w; op.h = p.h
                any = true
            }
            c.at = [p.x, p.y]; c.size = [p.w, p.h]; c.minimized = false; c.maximized = false
            if (changed && changed[a] !== undefined && !_underFullscreen(a)) {
                if (_isOut(rec.pose) && !_isOut(changed[a])) { op.z = "top"; any = true }
                else lower = true
            }
            if (any) ops.push(op)
        }
        if (lower) {
            // Lowered at once, a stash on its way back would slide under the
            // stage windows for the whole trip: with motion it waits until
            // the move is over, and meanwhile takes its place among the
            // stashes as it leaves (_inLineOps).
            if (motionMs > 0) { _lowerT.restart(); ops = _inLineOps(st, back).concat(ops) }
            else ops = ops.concat(_lowerOps())
        }
        _send(ops)
    }
    // A stash on its way back from a peek goes behind the stashes in front
    // of it (the depth order, _frontOrder) as it leaves, not once it has
    // landed: those whose place its trip crosses come up over it. They hang
    // in their gutter clear of the stage, so up there they cover nothing on
    // it, and they go back down with it once the move is over (_lowerT).
    // back: [{ addr, from, to }], its rect now and where it is going.
    function _inLineOps(st, back) {
        if (!back.length) return []
        var order = _frontOrder(Object.keys(records)), up = {}
        function crosses(r, s) { return r.x < s.x + s.w && s.x < r.x + r.w && r.y < s.y + s.h && s.y < r.y + r.h }
        for (var i = 0; i < back.length; i++) {
            var b = back[i], rec = records[b.addr], z = zones[rec.monitor]
            up[b.addr] = true
            for (var j = 0; j < order.length && order[j] !== b.addr; j++) {
                var k = order[j], o = records[k]
                if (!st.byAddr[k] || o.side !== rec.side || o.monitor !== rec.monitor || _isOut(o.pose)
                        || _underFullscreen(k) || (dragging && k === dragAddr)) continue
                var q = Geo.shown(Geo.place(o, z, jitter))    // what shows of it: a clipped one's strip
                if (!(crosses(q, b.from) || crosses(q, b.to))) continue
                up[k] = true
            }
        }
        // Each to the top in turn, back first, so the front one ends on top.
        return order.filter(function(k) { return up[k] }).reverse().map(function(k) { return { hwnd: k, z: "top" } })
    }
    function _movesAny(ev) {
        for (var a in records) if (_model.transition(a, ev) !== records[a].pose) return true
        return false
    }
    function _isOut(pose) { return pose === "peek" || pose === "held" }

    function _send(ops) {
        _pushClips()
        if (!ops.length) return
        if (motionMs > 0) Backend.animate(ops, motionMs)
        else Backend.apply(ops)
    }

    // A window Windows scales itself (Backend's `scaled`) is kept clear of
    // a shared edge (Geo.keepIn): its record says so.
    function _noteScaled(rec, c) {
        if (c && c.scaled) rec.scaled = true
        else delete rec.scaled
    }

    // The stashes that show as a strip without hanging off the edge: those
    // at rest in a gutter on an edge that touches another monitor
    // (Geo.restClip). Backend hides the windows and draws their strips
    // (src/Clips.h), and makes whole whatever is no longer named: a stash
    // that came out, left the stash, or is in the hand. Sent with every
    // batch of moves, so a strip slides out and in in step with them, and
    // only when it changed. [l, r, x, right]: the strip across the window,
    // where on the screen it is, and whether the shared edge is to the
    // right. The strip is drawn flush with the edge also for a window that
    // itself keeps clear of it (Geo.keepIn): only the window has to.
    property string _clipSig: ""
    function _pushClips() {
        var want = {}
        if (enabled) for (var a in records) {
            var rec = records[a], z = zones[rec.monitor]
            if (!z || (dragging && a === dragAddr)) continue
            var p = Geo.place(rec, z, jitter)
            if (!p.clip) continue
            var w = rec.rest.w, c = Geo.restClip(z, rec.side, rec.addr, w, jitter, 0)
            want[a] = [c.l, c.r, Geo.pileX(z, rec.side, rec.addr, w, jitter, 0) + c.l, rec.side === "right" ? 1 : 0]
        }
        var sig = JSON.stringify(want)
        if (sig === _clipSig) return
        _clipSig = sig
        Backend.setClips(want, motionMs)
    }

    // Bring the model up to date with a fresh snapshot: windows that are
    // gone, and sizes. A size we didn't give it is taken as is, but not
    // remembered for its app: only a hand resize is (_handleDrop). Taken as
    // a preference, an app's own minimum under a swapped-in stash's size, a
    // DPI change or an app resizing itself overwrote the size you gave.
    function _sync(st) {
        for (var f in _fills) if (!st.byAddr[f]) delete _fills[f]
        // A tile whose window is gone gives its tile back.
        var lost = _tileAddrs().filter(function(t) { return !st.byAddr[t] })
        if (lost.length) {
            lost.forEach(_removeTile)
            _afterTiles(st)
        }
        var gone = []
        for (var a in records) {
            var r = records[a], c = st.byAddr[a]
            if (!c) { gone.push(a); continue }
            if (c.fullscreen || c.minimized || c.maximized || c.cloaked || (dragging && a === dragAddr)) continue
            if (_settling()) continue       // Windows rescales windows it moves between monitors: no size of ours
            var dw = c.size[0] - r.rest.w, dh = c.size[1] - r.rest.h
            if (Math.abs(dw) <= 1 && Math.abs(dh) <= 1) continue
            if (r.side === "right") r.rest.x -= dw      // keeps its outer edge
            r.rest.w = c.size[0]; r.rest.h = c.size[1]
        }
        if (!gone.length) return
        // A window that only hid (an app minimizing to its tray icon) goes
        // back on stage while hidden; a destroyed one is skipped by Backend.
        _send(_unstashOps(st, gone, null, "hidden"))
        _model.remove(gone)
        _tidySoon()
    }

    // ── Enable / disable ──────────────────────────────────────────
    function _enable(st) {
        Backend.suppressSnap(true)
        Backend.suppressTaskbar(hideTaskbar)
        _computeZones(st)
        _applyTopBar()
        _applyGutters()
        _adopt(st)
        _adoptFills(st)
        if (tiling) _adoptTiles(st)
        _relayout(st)                    // every zone is new to it: what is maximized fills, or all of it tiles
        _pushTracking()
        _save()
    }

    // Lossless: every stashed window goes back and the gutters are released.
    function _disable(st) {
        var ops = _unstashOps(st, Object.keys(records), null, "").concat(_untileOps(st))
        // Fills go back to being maximized, with their old size as restored.
        for (var a in _fills) {
            var c = st.byAddr[a], f = _fills[a]
            if (c && _filled(c)) ops.push({ hwnd: a, x: f.rect.x, y: f.rect.y, w: f.rect.w, h: f.rect.h, maximize: true })
        }
        _fills = ({})
        _mains = ({}); _owed = ({}); _shown = ({}); _homeOf = ({}); _shifted = ({})
        _model.replace({})
        _send(ops)
        hairLeft = 0; hairRight = 0
        _zoneIds = []
        _applyTopBar()
        _applyGutters()
        dragging = false; ghost = null
        spines = []
        _pushTracking()
        Backend.suppressSnap(false)
        Backend.suppressTaskbar(false)
        _save()
    }

    // After an app restart the windows are still where we put them. Their
    // records come back when the HWND is alive and still belongs to the same
    // program (HWNDs survive an app restart, not a reboot).
    function _adopt(st) {
        var next = {}, from = Object.assign({}, _model.saved, records)
        for (var a in from) {
            var c = st.byAddr[a], o = from[a]
            if (!c || !o || !o.rest || (o.exe && c.exe && o.exe !== c.exe)) continue
            next[a] = _model.adopt(a, c)
        }
        _model.replace(next)
    }

    // ── Zones ─────────────────────────────────────────────────────
    function _primaryOf(monitors) {
        for (var i = 0; i < monitors.length; i++) if (monitors[i].primary) return monitors[i]
        return monitors.length ? monitors[0] : null
    }

    // The constants above are px at the primary's scale (`s`); zonesFor
    // takes them to each monitor's own (its `dpi`).
    function _computeZones(st) {
        var p = _primaryOf(st.monitors)
        if (!p) return
        s = (p.dpi || 96) / 96
        var by = {}
        for (var i = 0; i < st.monitors.length; i++) {
            by[st.monitors[i].id] = st.monitors[i]
            _keys[st.monitors[i].id] = Geo.keyOf(st.monitors[i])
        }
        _monById = by
        var g = edgeGap
        var r = Geo.zonesFor(st.monitors, {
            compactMaxWidth: compactMaxWidth, stageMargin: px(stageMargin),
            ratio: ratio, gutterMin: gutterMin, gutterMax: px(gutterMax),
            sides: sides, monitorSides: monitorSides, minFocusWidth: minFocusWidth, inset: inset,
            spinePad: spinePad, spineW: spineW, castGap: castGap, gaps: { t: g, r: g, b: g, l: g },
            disabled: disabledMonitors, dpi: p.dpi || 96
        })
        if (!r) return
        // Every snapshot comes through here, and a new `zones` object would
        // re-evaluate every binding over it (the backdrops, the rails): only
        // a real change is assigned.
        var sig = JSON.stringify(r) + s
        if (sig !== _zoneSig) {
            _zoneSig = sig
            compact = r.compact; leftOn = r.leftOn; rightOn = r.rightOn; narrowFallback = r.narrowFallback
            zones = r.zones
            primaryId = r.primaryId
        }
        if (enabled) { hairLeft = r.GL; hairRight = r.GR }
    }
    // The zone for anything that names no monitor: the primary's, else the
    // first one (the primary is switched off).
    function _mainZone() {
        if (zones[primaryId]) return zones[primaryId]
        for (var k in zones) return zones[k]
        return null
    }
    // The connected monitor a point is on (zone or not), or null.
    function _monitorAt(x, y) {
        for (var k in _monById) {
            var m = _monById[k]
            if (x >= m.x && x < m.x + m.w && y >= m.y && y < m.y + m.h) return m
        }
        return null
    }

    // Each zone's gutters as AppBars of its own widths; every other monitor
    // (switched off, or the mode off) none.
    function _applyGutters() {
        var list = []
        if (enabled) for (var k in zones) list.push({ id: k, left: zones[k].GL, right: zones[k].GR })
        Backend.setGutters(list)
    }
    // The rail's strip on each zone, at that monitor's scale: its gap at the
    // screen's edge, the rail, and a little air before the stage (whose
    // hairline adds its own inset).
    function _applyTopBar() {
        var list = []
        if (enabled && rail) for (var k in zones) {
            var z = zones[k]
            list.push({ id: k, height: zonePx(z, Theme.railGap) + zonePx(z, Theme.railHeight) + zonePx(z, 2) })
        }
        Backend.setTopBars(list, railPosition === "bottom")
    }

    // What the hooks need: the zones for the drag and pointer trackers, and
    // which windows are stashes.
    // Each zone carries its own sides and whether an arriving window is
    // judged by its centre there (not on a compact one); the top-level
    // byCenter and scale are the main zone's, for a Backend that reads only
    // those.
    function _pushTracking() {
        var zs = []
        for (var k in zones) {
            var z = zones[k]
            zs.push({ id: z.id, x0: z.mx, x1: z.mx + z.mw, y0: z.my, y1: z.my + z.mh, uy: z.uy,
                      fl: z.fl, fr: z.fr, left: z.leftOn, right: z.rightOn, byCenter: !z.compact, scale: z.scale })
        }
        Backend.setTracking({ enabled: enabled, byCenter: !compact, shake: shake, scale: s, zones: zs,
                              stashes: enabled ? Object.keys(records) : [],
                              tiles: _tilingOn() ? _tileAddrs() : [], tiling: _tilingOn(),
                              borders: stashColor === "border",
                              borderColors: borderColors })
    }
    // The shortcuts, every binding with its key (Settings.hotkeyList). The
    // hooks register them while the mode is on.
    function _pushHotkeys() {
        Backend.setHotkeys(Settings.hotkeyList(hotkeys))
    }
    property Connections _recordsWatch: Connections {
        target: root._model
        function onRecordsChanged() { root._pushTracking(); root._pushClips() }
    }

    // Does zone z stash on that side? (Its gutter there is on: `sides`, or
    // the monitor's own in `monitorSides`.)
    function _sideOn(z, side) { return !!z && (side === "left" ? z.leftOn : side === "right" ? z.rightOn : false) }
    function _anySide(z) { return !!z && (z.leftOn || z.rightOn) }

    // The stage of a zone: the work area between the gutters. The hairline
    // runs the zone's `inset` inside it (Backdrop draws it from here), and a
    // fill `fillGap` (at the zone's scale) inside that.
    function _stage(z) {
        return { x: z.fl - z.inset, y: z.uy, w: (z.fr + z.inset) - (z.fl - z.inset), h: z.y1 + z.gap - z.uy }
    }
    function _shrink(r, d) { return { x: r.x + d, y: r.y + d, w: r.w - 2 * d, h: r.h - 2 * d } }
    function hairlineRect(z) { return _shrink(_stage(z), z.inset) }
    function _clampStage(r, z) { return _clampInto(r, _stage(z)) }
    function _clampInto(r, S) {
        var w = Math.min(r.w, S.w), h = Math.min(r.h, S.h)
        return { x: Math.round(Math.max(S.x, Math.min(S.x + S.w - w, r.x))),
                 y: Math.round(Math.max(S.y, Math.min(S.y + S.h - h, r.y))), w: Math.round(w), h: Math.round(h) }
    }
    function _onStage(c, z) {
        if (!z) return false
        var cx = c.at[0] + c.size[0] / 2
        return cx >= z.fl && cx <= z.fr
    }

    // Zones moved (ratio, sides, monitors, DPI, a monitor switched on or
    // off). Each stash keeps its own size and spot, kept inside the zone; on
    // a screen of another size (its monitor unplugged, another resolution)
    // it takes the size its app has there, as an arrival does
    // (_arrivalSize). One whose side was switched off moves
    // to the other side. One whose monitor is gone (unplugged) comes to the
    // monitor its window is on if tuck runs there, else the main zone. One
    // whose monitor was switched off, or whose zone stashes nothing any
    // more, is put back where it is. A monitor tuck now runs on that it
    // didn't (switched on, plugged in) is taken over as at start
    // (_takeOver): the window in focus keeps its stage and the rest go to
    // the stash.
    //
    // An unplugged monitor is remembered. Its stashes note where they were
    // (`home`: the monitor's key, their side and height) and its main
    // window is noted too (`_away`); the main window takes the stage of the
    // monitor it lands on if that is free (filling it, if it filled its
    // own), and goes to the stash there if not. When the monitor is back,
    // the stashes go home, and so does the main window: it has its stage
    // again and fills it, whatever it was meanwhile.
    // Windows moves windows about by itself for a second or so after a
    // monitor comes or goes, so all of it is looked at once more a moment
    // later (_resettleT, _recheckT).
    function _zoneByKey(key) {
        for (var k in zones) if (zones[k].key === key) return zones[k]
        return null
    }
    property Timer _resettleT: Timer {
        interval: 1200
        onTriggered: if (root.enabled) root._query(function(st) {
            root._dbg("relayout: resettle")
            var ops = []
            root._mainsHome(st, ops)
            root._emit(st, ops, null)
        })
    }
    // A main window whose monitor is still there but which Windows moved to
    // another one while monitors came or went (it puts windows back on a
    // monitor it remembers them on): back on its own stage, filling it if it
    // filled it, else at its size in the middle. Its ops go into `ops`.
    function _mainsHome(st, ops) {
        var any = false
        for (var m in _mains) {
            var a = _mains[m], c = st.byAddr[a], z = zones[m]
            if (!c || !z || records[a] || c.minimized || c.cloaked || c.fullscreen || c.monitor === m) continue
            if (_tilingOn() || (dragging && a === dragAddr)) continue
            var f = _fills[a], op = null
            if (f && c.resizable) {
                op = _fillOp(a, _clampStage(f.rect, z), z)
                if (op) _placed[a] = { z: z.id, at: { x: op.x, y: op.y, w: op.w, h: op.h }, left: 2, fill: true }
            } else {
                var r = _rectOf(c), S = _stage(z)
                var mid = _clampStage({ x: S.x + (S.w - r.w) / 2, y: S.y + (S.h - r.h) / 2, w: r.w, h: r.h }, z)
                op = { hwnd: a, show: true, x: mid.x, y: mid.y, w: mid.w, h: mid.h }
            }
            if (!op) continue
            _dbg("relayout: main", a, "moved by Windows to", c.monitor, "goes back to", m, f ? "filling" : "in the middle")
            ops.push(op)
            any = true
        }
        if (any) _recheckT.restart()
        return any
    }
    // Is `a` the main window of a monitor other than `mon`?
    function _mainElsewhere(a, mon) {
        for (var m in _mains) if (_mains[m] === a && m !== mon) return true
        return false
    }
    function _relayout(st) {
        var back = [], moved = false
        _dbg("relayout: zones", Object.keys(zones).join(" ") || "none", "| monitors",
             Object.keys(_monById).join(" ") || "none", "| mains", JSON.stringify(_mains),
             "| stashes", Object.keys(records).length, "| fills", Object.keys(_fills).length)
        for (var a in records) {
            var rec = records[a], c = st.byAddr[a]
            if (!c) { _dbg("relayout: stash", a, "has no window"); continue }
            var hz = rec.home ? _zoneByKey(rec.home.key) : null
            if (hz && _sideOn(hz, rec.home.side)) {
                _dbg("relayout: stash", a, "home again on", hz.id, rec.home.side)
                rec.monitor = hz.id
                rec.side = rec.home.side
                rec.rest.y = rec.home.y
                delete rec.home
                moved = true
            }
            var stranded = !zones[rec.monitor]
            if (stranded && _monById[rec.monitor]) {            // switched off
                _dbg("relayout: stash", a, "monitor", rec.monitor, "switched off, put back")
                back.push(a); continue
            }
            if (stranded) {
                var from = rec.monitor
                if (!rec.home && _keys[rec.monitor]) rec.home = { key: _keys[rec.monitor], side: rec.side, y: rec.rest.y }
                rec.monitor = zones[c.monitor] ? c.monitor : (_mainZone() || {}).id
                _dbg("relayout: stash", a, "stranded from", from, "to", rec.monitor || "nowhere",
                     "(window on", c.monitor + ")", rec.home ? "home " + rec.home.key : "no home")
                moved = true
            }
            var z = zones[rec.monitor]
            if (!z) { _dbg("relayout: stash", a, "no zone", rec.monitor); continue }
            if (!_anySide(z)) { _dbg("relayout: stash", a, "zone", z.id, "stashes nothing, put back"); back.push(a); continue }
            var r = rec.rest
            if (!_sideOn(z, rec.side)) rec.side = z.leftOn ? "left" : "right"
            var screen = Geo.screenKey(z)
            var sz = c.resizable && rec.screen && rec.screen !== screen ? _arrivalSize(z, c) : [r.w, r.h]
            var w = c.resizable ? Math.min(z.compact ? z.right.x1 - z.left.x0 : z.mw, sz[0]) : sz[0]
            var h = c.resizable ? Math.min(z.y1 - z.y0, sz[1]) : sz[1]
            var y = stranded ? Math.round((z.y0 + z.y1) / 2 - h / 2) : r.y
            _noteScaled(rec, c)
            rec.rest = { x: Geo.pileX(z, rec.side, a, w, jitter, Geo.keepIn(rec, z)), y: Geo.restY(z, h, y), w: w, h: h }
            rec.screen = screen
            delete rec.unit; delete rec.uw; delete rec.uh       // what records had before
        }
        var fops = back.length ? _unstashOps(st, back, null, "") : []
        if (back.length) _model.remove(back)
        // A window filling a stage keeps filling it. One whose zone is gone
        // fills the stage of the monitor it is on now if tuck runs there;
        // otherwise (switched off, or unplugged onto a monitor without tuck)
        // it is maximized for real, as switching the mode off does.
        for (var k in _fills) {
            var fc = st.byAddr[k], fl = _fills[k]
            if (!fc || !_filled(fc)) continue
            var fz = zones[fl.mon] || zones[fc.monitor]
            if (!fz) {
                _dbg("relayout: fill", k, "zone", fl.mon, "gone, window on", fc.monitor, "with no zone: maximized")
                fops.push({ hwnd: k, x: fl.rect.x, y: fl.rect.y, w: fl.rect.w, h: fl.rect.h, maximize: true })
                delete _fills[k]
                continue
            }
            var F = _fillRect(fz)
            if (fl.mon !== fz.id) _dbg("relayout: fill", k, "moves from zone", fl.mon, "to", fz.id)
            fl.mon = fz.id
            if (_near(fl.at, F)) continue
            _dbg("relayout: fill", k, "refilled on", fz.id, JSON.stringify(F))
            fops.push({ hwnd: k, x: F.x, y: F.y, w: F.w, h: F.h })
            fl.at = F
        }
        var fresh = Object.keys(zones).filter(function(id) { return _zoneIds.indexOf(id) < 0 })
        _zoneIds = Object.keys(zones)
        // A main window whose monitor tuck no longer runs on (switched off,
        // unplugged, or named anew by Windows) owns the stage of the monitor
        // it is on now, if tuck runs there and that stage is free, and
        // fills it if it filled its own. With that stage taken, one from an
        // unplugged monitor goes to the stash there.
        // Main windows whose own monitor is here (again) claim its stage
        // first: no other window stands in there meanwhile.
        var claimed = {}
        for (var ha in _homeOf) {
            if (!st.byAddr[ha]) { delete _homeOf[ha]; continue }
            var hz0 = _zoneByKey(_homeOf[ha].key)
            if (hz0 && !claimed[hz0.id]) claimed[hz0.id] = ha
        }
        var displaced = []
        for (var mm in _mains) {
            if (zones[mm]) continue
            var ma = _mains[mm], mc = st.byAddr[ma], unplugged = !_monById[mm]
            delete _mains[mm]
            var mf = _fills[ma]
            // Its first home stands: a window standing in elsewhere whose
            // stand-in monitor goes too still belongs where it came from.
            if (mc && unplugged && _keys[mm] && !_homeOf[ma]) _homeOf[ma] = { key: _keys[mm], fill: !!mf }
            if (!mc || records[ma] || mc.minimized) {
                _dbg("relayout: main", ma, "of", mm, unplugged ? "(unplugged)" : "(switched off)", "left:",
                     !mc ? "no window" : records[ma] ? "stashed" : "minimized")
                continue
            }
            var own = _homeOf[ma] ? _zoneByKey(_homeOf[ma].key) : null
            if (own) { _dbg("relayout: main", ma, "of", mm, "goes home to", own.id); continue }
            var mz = zones[mc.monitor] || (unplugged ? _mainZone() : null)
            if (!mz) {
                _dbg("relayout: main", ma, "of", mm, "(switched off) left: window on", mc.monitor, "with no zone")
                continue
            }
            moved = true
            var taken = _hasMain(st, mz.id) || (!!claimed[mz.id] && claimed[mz.id] !== ma)
            _dbg("relayout: main", ma, "of", mm, unplugged ? "(unplugged, home " + (_homeOf[ma] ? _homeOf[ma].key : "none") + ")" : "(switched off)",
                 "window on", mc.monitor, "-> zone", mz.id,
                 !taken ? (mf ? "takes the stage, fill" : "takes the stage") : unplugged ? "stage taken: to the stash" : "stage taken: left")
            if (!taken) {
                _mains[mz.id] = ma
                if (mf && mc.resizable && !_filled(mc, mz)) {
                    var mo = _fillOp(ma, _clampStage(mf.rect, mz), mz)
                    if (mo) {
                        fops.push(mo)
                        _placed[ma] = { z: mz.id, at: { x: mo.x, y: mo.y, w: mo.w, h: mo.h }, left: 2, fill: true }
                        _recheckT.restart()
                    }
                }
            } else if (unplugged) {
                displaced.push({ addr: ma, z: mz, pre: { maximized: !!mf, rect: mf ? mf.rect : _rectOf(mc) } })
            }
        }
        if (_mainsHome(st, fops)) moved = true
        // And the stash in its depth order, which a restart or a new layout
        // may have lost.
        _emit(st, fops, _model.dispatch({ type: "zonesChanged" }), true)
        for (var di = 0; di < displaced.length; di++) {
            var dp = displaced[di], DS = _stage(dp.z)
            if (!_anySide(dp.z) || records[dp.addr]) {
                _dbg("relayout: displaced", dp.addr, "left:", records[dp.addr] ? "already stashed" : "zone " + dp.z.id + " stashes nothing")
                continue
            }
            _dbg("relayout: displaced", dp.addr, "to the stash on", dp.z.id)
            delete _fills[dp.addr]
            _stashAt(st, dp.addr, Geo.stashSide(dp.z, DS.x + DS.w / 2, _sideCounts(dp.z), zonePx(dp.z, _tieSlop)),
                     DS.y + DS.h / 2, dp.z.id, dp.pre)
        }
        // A monitor that is back gets its main window back, from wherever it
        // stood in meanwhile (another stage, or the stash there).
        var homed = {}
        for (var hzId in claimed) {
            var fzz = zones[hzId], aa = claimed[hzId], home = _homeOf[aa]
            delete _homeOf[aa]
            var ac = st.byAddr[aa]
            if (!fzz || !ac || _tilingOn()) {
                _dbg("relayout: back", hzId, "main", aa, "left:", !ac ? "no window" : "tiling")
                continue
            }
            var FS = _stage(fzz), wasStashed = !!records[aa]
            if (wasStashed) _unstash(st, [aa], { x: FS.x + FS.w / 2, y: FS.y + FS.h / 2 }, true)
            else if (!ac.minimized && _canMain(ac)) _takeStage(st, ac, fzz)
            else { _dbg("relayout: back", fzz.id, "main", aa, "left:", ac.minimized ? "minimized" : "can't be main"); continue }
            _dbg("relayout: back", fzz.id, "main", aa, wasStashed ? "unstashed" : "takes the stage")
            homed[fzz.id] = true
            var FF = _fillRect(fzz)
            if (FF && ac.resizable && (home.fill || _fills[aa])) {
                _placed[aa] = { z: fzz.id, at: FF, left: 2, fill: true }
                _recheckT.restart()
            }
        }
        fresh = fresh.filter(function(id) { return !homed[id] })
        _dbg("relayout: done, put back", back.length, "| displaced", displaced.length, "| homed",
             Object.keys(homed).join(" ") || "none", "| take over", fresh.join(" ") || "none",
             (moved || fresh.length || displaced.length) ? "| resettle soon" : "")
        if (moved || fresh.length || displaced.length) {
            _resettleT.restart()
            if (_settling()) _settleFor(_resettleT.interval + 300)   // a display change: held through the resettle
        }
        if (_tilingOn()) _retile(st)
        if (fresh.length) _takeOver(st, fresh)
        _model.touched()
        _tidySoon()
    }
    // The zones as of the last relayout: a new one among them is a monitor
    // to take over (_relayout). Empty while the mode is off, so switching it
    // on takes over every zone.
    property var _zoneIds: []

    // ── Stash / unstash ───────────────────────────────────────────
    function _eligible(c) {
        if (!c || !c.addr || !c.eligible || c.fullscreen) return false
        return !excluded(c.exe)
    }
    // The rail asks for every window on every change: compiled once per edit.
    readonly property var _excludeRe: Settings.BUILTIN_EXCLUDE.concat(exclude).map(function(x) {
        try { return new RegExp("^(" + x + ")$", "i") } catch (e) { return null }
    }).filter(function(re) { return re !== null })
    function excluded(exe) {
        for (var i = 0; i < _excludeRe.length; i++) if (_excludeRe[i].test(exe)) return true
        return false
    }

    // A window arriving in a gutter: the size its app last ended up with
    // there, else the default size; on the tuck line, its centre at height
    // cy, which places it in the pile's order (the pile spaces it out, see
    // _pile). `mon`: the zone it goes to (a drop names it; otherwise the
    // window's own monitor). `pre`: how it was before (a drop knows: where
    // the drag started).
    function _stashAt(st, a, side, cy, mon, pre) {
        var c = st.byAddr[a], prev = records[a]
        if (!c || (!prev && !_eligible(c))) return
        mon = mon || (prev ? prev.monitor : c.monitor)
        var z = zones[mon]
        if (!_sideOn(z, side)) return
        // A tile gives its tile back, and remembers where it was before it
        // joined (where it goes if it comes back with tiling off).
        var tile = !prev ? _tileEntry(a) : null
        if (tile) {
            pre = { maximized: false, rect: tile.pre || (pre ? pre.rect : _rectOf(c)) }
            _removeTile(a)
        }
        // The main window leaves its stage empty.
        if (!prev) _dropMain(a)
        // A window that filled the stage comes back filling it.
        // One still on its way to the fill is a fill too: its rect now is
        // the fill's size at a place of no meaning.
        if (!prev && _fills[a]) {
            if (pre ? _near(pre.rect, _fills[a].at) : _filled(c)) pre = { maximized: true, rect: _fills[a].rect }
            delete _fills[a]
        }
        var rec = prev || { addr: a, exe: c.exe, pre: pre || { maximized: !!c.maximized, rect: _rectOf(c) } }
        var size = _arrivalSize(z, c)
        rec.side = side; rec.monitor = mon; rec.exe = c.exe || rec.exe
        rec.screen = Geo.screenKey(z)
        _noteScaled(rec, c)
        rec.rest = { x: Geo.pileX(z, side, a, size[0], jitter, Geo.keepIn(rec, z)), y: Geo.restY(z, size[1], cy - size[1] / 2),
                     w: size[0], h: size[1] }
        rec.z = _model.nextZ()
        rec.pose = "rest"
        _model.put(rec)
        _emit(st, [], _model.dispatch({ type: "landed", target: a }))
        if (tile) _afterTiles(st)
        Backend.resetPointer()
    }

    // The size window `c` gets arriving in a gutter of z: its own if it
    // can't be resized, else what its app last ended up with there, or the
    // default size.
    function _arrivalSize(z, c) {
        if (!c.resizable) return [c.size[0], c.size[1]]
        return Geo.arrivalSize(z, z.compact, _sizeKeys(c), sizeMemory,
                               { defaultWidth: defaultWidth, defaultHeight: defaultHeight, minHeight: zonePx(z, minHeight) },
                               sizeByScreen)
    }

    // A keyboard arrival joins the pile at its own height (cy). Nothing to
    // step aside from: the pile gives every window its strip.
    function _stashScattered(st, a, side, cy) {
        var c = st.byAddr[a]
        if (!c) return
        var prev = records[a]
        _stashAt(st, a, side, cy, prev ? prev.monitor : c.monitor)
    }

    // Win+Alt+Space, a shake: every other window on the stage of that
    // monitor goes to the stash (_clearStage), and the one kept owns the
    // stage, where and as it is.
    function _stashOthers(st, keep) {
        var held = st.byAddr[keep]
        if (!held) return
        var mon = records[keep] ? records[keep].monitor : held.monitor
        var z = zones[mon]
        if (!_anySide(z)) return
        _clearStage(st, z, keep)
        if (records[keep]) return
        // With tiling the one kept takes the whole tiling.
        if (_tilingOn()) _tileWindow(st, held, z)
        else if (_canMain(held) && !held.minimized) _setMain(z.id, keep)
    }
    readonly property int _tieSlop: 16   // logical px

    // ── The main window ───────────────────────────────────────────
    // One normal window owns each stage: its main window (`_mains`). When
    // another window takes the stage (_takeStage: picked on the taskbar,
    // with Alt+Tab or in Task View, clicked in the rail, opened, taken out
    // of the stash, maximized, Win+Alt+Return, or dropped there from another
    // monitor), every other normal window lying on that stage goes to the
    // stash: the main window before it, and any that came to lie there
    // without taking it (shown again by its app, restored some other way,
    // moved over by Windows when a monitor went). So nothing is left behind
    // the new one. The Mac stashes only the window in front; the rest of
    // the rule is the Mac's.
    //
    // Dialogs and settings-style windows (the snapshot's `dialog`, see
    // Windows::dialogLike) never own a stage and are never sent to the
    // stash by this; neither are the windows of apps that are never
    // stashed. They lie loose over the stage.
    //
    // With `tiling` the tiles together are the stage: a window that would
    // take it joins the tiling instead, and nothing is stashed for it.
    // `_mains` is empty meanwhile.
    //
    // The main window is not kept in place: Windows' AppBars already keep
    // the gutters clear, so it may be moved and resized freely and stays the
    // main window. Not saved either: at start, and on a monitor tuck starts
    // to run on, the window in focus gets the stage (_takeOver).

    // A window that can own a stage (or be a tile, or be sent to the stash
    // on its own): eligible, no dialog and not always on top (a
    // picture-in-picture, a mini player: those float over the stage).
    function _canMain(c) { return _eligible(c) && !c.dialog && !c.topmost }
    // ... and lying loose on monitor z now.
    function _stageCand(c, z) {
        return c.monitor === z.id && !c.minimized && !c.cloaked && !records[c.addr] && _canMain(c)
    }
    function _setMain(mon, a) {
        for (var m in _mains) if (_mains[m] === a && m !== mon) delete _mains[m]
        if (_mains[mon] !== a) _dbg("main", mon, a)
        _mains[mon] = a
    }
    function _dropMain(a) {
        for (var m in _mains) if (_mains[m] === a) delete _mains[m]
    }
    function _isMain(a) {
        for (var m in _mains) if (_mains[m] === a) return true
        return false
    }
    // Is monitor `mon`'s main window still there: open, not stashed,
    // minimized or away on another virtual desktop, and on that monitor.
    function _hasMain(st, mon) {
        var c = st.byAddr[_mains[mon] || ""]
        return !!c && !records[c.addr] && !c.minimized && !c.cloaked && c.monitor === mon
    }
    // A new window reported shown a moment ago: the open path places it,
    // so a pick or a maximize that comes with its opening is not a second
    // taking of the stage.
    function _justShown(h) { return _shown[h] > 0 && Date.now() - _shown[h] < 1500 }
    // How many stashes each side of zone z holds.
    function _sideCounts(z) {
        var n = { left: 0, right: 0 }
        for (var k in records) if (records[k].monitor === z.id) n[records[k].side]++
        return n
    }
    // Every snapshot: a main window that is gone or was stashed owns
    // nothing. One that is on another monitor now (Win+Shift+Arrow, dragged
    // there) owns that stage if it is free, and lies loose there if not.
    // One away on another virtual desktop (cloaked) leaves the stage to
    // the window that has the keyboard on this one, if it lies there: so
    // each desktop shows its own main window, and coming back gives the
    // stage back the same way, with nothing stashed for it.
    // A main window that was fullscreen when another took its stage
    // (`_owed`) is settled once it is a window again: with the keyboard it
    // takes the stage back (and the other goes to the stash), without it
    // it goes to the stash itself, if the stage still has another owner.
    function _syncMains(st) {
        var now = Date.now()
        for (var s in _shown) if (now - _shown[s] > 5000) delete _shown[s]
        for (var m in _mains) {
            var a = _mains[m], c = st.byAddr[a]
            if (!c || records[a]) { delete _mains[m]; continue }
            if (!zones[m]) continue                     // its monitor is gone: _relayout's
            if (_settling()) continue                   // Windows is moving it: _mainsHome's
            if (c.minimized || (dragging && a === dragAddr) || _shifted[a]) continue   // a drop's, or _settleShifted's
            if (c.cloaked) {
                var act = st.byAddr[st.active], az = zones[m]
                if (act && az && act.addr !== a && _stageCand(act, az) && _onStage(act, az)) _mains[m] = act.addr
                continue
            }
            if (c.monitor === m) continue
            delete _mains[m]
            if (zones[c.monitor] && !_hasMain(st, c.monitor)) _mains[c.monitor] = a
        }
        for (var o in _owed) {
            var oc = st.byAddr[o]
            if (!oc || records[o] || oc.minimized || _isMain(o)) { delete _owed[o]; continue }
            if (oc.fullscreen || oc.cloaked || (dragging && o === dragAddr)) continue
            delete _owed[o]
            var oz = zones[oc.monitor]
            if (!oz || _tilingOn() || !_stageCand(oc, oz)) continue
            if (!_hasMain(st, oz.id)) { _mains[oz.id] = o; continue }
            if (!_anySide(oz) || !_onStage(oc, oz)) continue
            if (st.active === o) { _clearStage(st, oz, o); _setMain(oz.id, o); continue }
            _stashScattered(st, o, Geo.stashSide(oz, oc.at[0] + oc.size[0] / 2, _sideCounts(oz), zonePx(oz, _tieSlop)),
                            oc.at[1] + oc.size[1] / 2)
        }
    }
    // Does any of window c show on a connected monitor?
    function _onScreen(c) {
        for (var k in _monById) {
            var m = _monById[k]
            if (c.at[0] < m.x + m.w && m.x < c.at[0] + c.size[0] && c.at[1] < m.y + m.h && m.y < c.at[1] + c.size[1]) return true
        }
        return false
    }

    // Every normal window on the stage of zone z but `keep` goes to the
    // gutter nearest its centre, at its own height. A window as near one as
    // the other (within `_tieSlop`, so a filled one is) goes where fewer
    // are stashed, counting as they go, and to the left when that is even
    // too (Geo.stashSide). `all`: those on that monitor that lie off its
    // stage too (at start), but not one parked off every monitor: that is
    // its app's doing, and nothing to tidy. `spare`: windows left alone
    // (c -> bool). A main window that is fullscreen can't be sent anywhere
    // now: it is owed its trip (`_owed`).
    function _clearStage(st, z, keep, all, spare) {
        if (!_anySide(z)) return
        var old = st.byAddr[_mains[z.id] || ""]
        if (old && old.addr !== keep && old.fullscreen && !records[old.addr] && !_tilingOn()) _owed[old.addr] = true
        var list = st.clients.filter(function(c) {
            return c.addr !== keep && _stageCand(c, z) && !(spare && spare(c))
                && (c.maximized || _onStage(c, z) || (all && _onScreen(c)))
        })
        list.sort(function(p, q) { return (p.at[1] - q.at[1]) || (p.at[0] - q.at[0]) })
        var n = _sideCounts(z)
        for (var i = 0; i < list.length; i++) {
            var c = list[i]
            var side = Geo.stashSide(z, c.at[0] + c.size[0] / 2, n, zonePx(z, _tieSlop))
            n[side]++
            _stashScattered(st, c.addr, side, c.at[1] + c.size[1] / 2)
        }
    }

    // Window `c` (a snapshot's, not a stash) takes the stage of zone z:
    // the others on it go to the stash, and it fills the stage (with its
    // rect before to go back to); one that can't be resized keeps its size,
    // and is centred there if it comes from another monitor. With tiling it
    // joins the tiling instead. `jump`: placed at once, without motion.
    // False if it can't own a stage.
    function _takeStage(st, c, z, jump) {
        if (!c || !z || records[c.addr] || !_canMain(c)) return false
        if (_tilingOn()) return _tileWindow(st, c, z)
        var a = c.addr
        _clearStage(st, z, a)
        _setMain(z.id, a)
        var op = null
        if (c.resizable) {
            var f = _fills[a]
            // A fill that was minimized, or that comes from another
            // monitor's stage (dragged, Win+Shift+Arrow: Windows scales it
            // on the way), goes back to the size it had before it filled,
            // not to the fill.
            if (!_filled(c, z)) {
                var r0 = _rectOf(c)
                op = _fillOp(a, _clampStage(f && (_sized(r0, f.at) || f.mon !== z.id) ? f.rect : r0, z), z)
            }
        } else if (c.monitor !== z.id) {
            var S = _stage(z), n = _rectOf(c)
            var r = _clampStage({ x: S.x + (S.w - n.w) / 2, y: S.y + (S.h - n.h) / 2, w: n.w, h: n.h }, z)
            op = { hwnd: a, show: true, x: r.x, y: r.y, w: r.w, h: r.h }
        } else if (c.minimized) op = { hwnd: a, show: true }
        if (!op) return true
        if (jump) Backend.apply([op])
        else _send([op])
        return true
    }

    // Win+Alt+Return on a normal window: it is left alone on its stage.
    function _alone(st, c) {
        var z = zones[c.monitor]
        if (!z || c.minimized || !_canMain(c)) return
        if (_tilingOn()) _stashOthers(st, c.addr)      // and takes the whole tiling
        else _takeStage(st, c, z)
    }

    // Window `h` (no stash) was picked in one of Windows' switchers:
    // it takes its stage. The main window picked again keeps its place and
    // size, and only what else lies on its stage goes. `restored`: it was
    // minimized; it comes back filling the stage, as a new one opens.
    // With tiling a restored window joins the tiling again, last; one only
    // focused joins by its focus (_tileFocused).
    // A window that has only just opened is the open path's (Opening): a
    // program started from its pinned taskbar button is reported as picked
    // and as opened, and opens once.
    function _picked(st, h, restored) {
        var c = st.byAddr[h], z = c ? zones[c.monitor] : null
        if (!c || !z || records[h] || _opening[h] || _justShown(h)) return
        if (_tilingOn()) {
            if (restored && c.resizable && !c.minimized && _canMain(c)) _tileWindow(st, c, z)
            return
        }
        if (!_canMain(c) || (c.minimized && !restored)) return
        if (c.maximized) return                        // Fill takes it from here (_onMaximized)
        if (!restored && _mains[z.id] === h) { _clearStage(st, z, h); return }
        _takeStage(st, c, z)
    }

    // Taking monitors over (`ids`: the mode switched on, tuck started, a
    // monitor switched on or plugged in), as the Mac does at start: on each
    // the window in focus keeps the stage, else the frontmost one on it, and
    // every other normal window on that monitor goes to the stash. The one
    // kept stays where and as it is; maximized, it fills the stage instead.
    // With tiling the tiles a restart took back (_adoptTiles) stay, the
    // window in focus joins them, and only the rest go; with no tiles to
    // take back, the one kept is the first tile.
    // A monitor that stashes on neither side has nowhere to send them: what
    // is maximized there fills its stage, or all of it tiles, as before.
    function _takeOver(st, ids) {
        var bare = [], ops = []
        for (var i = 0; i < ids.length; i++) {
            var z = zones[ids[i]]
            if (!z) continue
            if (_anySide(z)) _takeOverZone(st, z, ops)
            else bare.push(z.id)
        }
        if (_tilingOn()) {
            if (bare.length) _tileAll(st, bare)
            else _afterTiles(st)
            return
        }
        _send(ops)
        if (bare.length) _fillMaximized(st, bare)
    }
    function _takeOverZone(st, z, ops) {
        var tiles = _tilingOn()
        // Another monitor's main window that Windows put here (a monitor
        // plugged in) is on its way back (_mainsHome): not this one's.
        function away(c) { return root._mainElsewhere(c.addr, z.id) || !!root._homeOf[c.addr] }
        function cand(c) { return root._stageCand(c, z) && (!tiles || c.resizable) && !away(c) }
        function on(c) { return c.maximized || root._onStage(c, z) }
        var keep
        if (tiles) {
            var has = !!_tiles[z.id]
            keep = Geo.stageKeep(st.clients, st.active, "", cand, function(c) { return !has && on(c) })
            // The window in focus stays whatever it is: one that can't be
            // resized is no tile, and lies loose over them.
            _clearStage(st, z, keep ? keep.addr : "", true,
                        function(c) { return root._isTile(c.addr) || c.addr === st.active })
            if (keep && !_isTile(keep.addr)) {
                var kf = _fills[keep.addr]
                _addTile(keep.addr, z.id, kf && _filled(keep) ? kf.rect : keep.maximized ? keep.normal : _rectOf(keep))
            }
            return
        }
        keep = Geo.stageKeep(st.clients, st.active, _mains[z.id] || "", cand, on)
        _clearStage(st, z, keep ? keep.addr : "", true, away)
        if (!keep) { delete _mains[z.id]; return }
        _setMain(z.id, keep.addr)
        if (keep.maximized && keep.resizable) {
            var op = _fillOp(keep.addr, _clampStage(keep.normal, z), z)
            if (op) ops.push(op)
        }
    }

    // ── Dialogs ───────────────────────────────────────────────────
    // A dialog or settings-style window (Windows::dialogLike: one with a
    // title bar that is a real dialog of the window that owns it, or has no
    // owner and no maximize button) opens centred on a stage: that of the
    // monitor it opened on, or its owner's when the owner is on another
    // (a stash's dialog goes to the stage its stash belongs to). Moved
    // only, never resized, and once, when it first shows: after that it is
    // its user's. One too big for the stage is centred anyway and kept
    // inside the screen. Left alone: those of apps that are never stashed,
    // of apps running as administrator (Windows refuses the move), and any
    // that opens on a monitor tuck doesn't run on, wherever its owner is.
    // Menus, tooltips and popups have no title bar, and a window always on
    // top or shown in the middle of a drag never comes here either.
    // Such a window that is in the snapshot (an unowned one) carries
    // `dialog`: it is never filled, tiled, made a main window or sent to the
    // stash by a sweep (_canMain). Stashed by hand (a key, a drag) it is a
    // stash like any other, and comes back at the size it had.
    //
    // An owned one is centred at once. An unowned one is looked at a beat
    // later, with the new app windows (Opening): some programs give a
    // window its maximize button only after showing it, and then it opens
    // as the app window it is.
    function _onDialog(h, owner, x, y) {
        _dbg("dialog shown", h, "owner", owner || "none")
        if (!enabled) return
        if (owner) { _query(function(st) { root._centreDialog(st, h, owner) }); return }
        if (records[h]) return
        _shown[h] = Date.now()
        _opening[h] = { x: x, y: y, dialog: true }
        _openT.restart()
    }
    function _centreDialog(st, h, owner) {
        var d = Backend.dialogInfo(h)
        if (!d || !(d.w > 0) || !d.movable || excluded(d.exe || "")) return
        var z = zones[d.monitor]
        if (!z) return                      // it opened on a monitor tuck is off on
        var o = owner ? st.byAddr[owner] : null
        var om = owner && records[owner] ? records[owner].monitor : o && !o.minimized ? o.monitor : ""
        if (om && zones[om]) z = zones[om]
        var p = Geo.centred({ w: d.w, h: d.h }, _stage(z), { x: z.mx, y: z.my, w: z.mw, h: z.mh })
        _dbg("dialog", h, d.exe, "to", p.x, p.y, "on", z.id)
        if (Math.abs(p.x - d.x) <= 1 && Math.abs(p.y - d.y) <= 1) return
        Backend.moveWindow(h, p.x, p.y)
    }

    // drop: { x, y } when it was dragged out: it lands on the stage of the
    // monitor it was dropped on. `fill`: one window taken out (hotkey, drag,
    // a swap with an empty stage) fills the stage; restore all and switching
    // the mode off put every window back where it was.
    // With tiling, what comes out onto a stage joins the tiling there, last
    // (as on the Mac), instead of filling it or going back where it was.
    // Without, the one window taken out (`fill`) takes the stage it lands
    // on: what lay there goes to the stash (The main window).
    function _unstash(st, addrs, drop, fill) {
        if (!addrs.length) return
        var tiled = [], takers = []
        if (_tilingOn()) {
            addrs = addrs.filter(function(a) {
                var rec = records[a], c = st.byAddr[a]
                var w = rec && c ? _wayBack(rec, c, drop, fill) : null
                if (!w || !w.z || !c.resizable || c.dialog || excluded(c.exe || "")) return true
                tiled.push({ addr: a, z: w.z, pre: rec.pre && rec.pre.rect ? rec.pre.rect : null })
                return false
            })
        } else if (fill && enabled) {
            for (var k = 0; k < addrs.length; k++) {
                var tr = records[addrs[k]], tc = st.byAddr[addrs[k]]
                var tw = tr && tc && _canMain(tc) ? _wayBack(tr, tc, drop, fill) : null
                if (tw && tw.z) takers.push({ addr: addrs[k], z: tw.z })
            }
            for (var t = 0; t < takers.length; t++) _clearStage(st, takers[t].z, takers[t].addr)
        }
        var ops = _unstashOps(st, addrs, drop, "", fill)
        _model.remove(addrs.concat(tiled.map(function(t) { return t.addr })))
        for (var j = 0; j < takers.length; j++) _setMain(takers[j].z.id, takers[j].addr)
        _send(ops)
        for (var i = 0; i < tiled.length; i++) _addTile(tiled[i].addr, tiled[i].z.id, tiled[i].pre)
        if (tiled.length) _afterTiles(st)
        _tidySoon()
    }

    // The way back for one stash (`c`: its window, if known): the `pre`
    // rect clamped to the stage, centred on `drop` when it was dragged out
    // (on the stage of the monitor it was dropped on), or filling the stage
    // if it was maximized before or `fill` asks for it and it can be
    // resized. On a stage with the mode on that is a fill (`r` its size
    // before); anywhere else a real maximize (`max`), with `r` as its
    // restored rect. A stash whose monitor was switched off goes back onto
    // that monitor's work area, where it is: tuck has no stage there.
    // A monitor being switched off, as its work area will be once its bars
    // are gone: the snapshot was taken while its gutters (`base` adds those
    // back) and its rail's strip still held their space.
    function _freedWork(m) {
        var w = m.base || m.work || m, t = Backend.topBar(m.id)
        if (!t || t.h <= 0) return w
        if (t.y + t.h <= w.y + 1) return { x: w.x, y: t.y, w: w.w, h: w.h + (w.y - t.y) }
        if (t.y >= w.y + w.h - 1) return { x: w.x, y: w.y, w: w.w, h: t.y + t.h - w.y }
        return w
    }
    function _wayBack(rec, c, drop, fill) {
        var z = (drop && Geo.zoneAt(zones, drop.x, drop.y)) || zones[rec.monitor] || null
        var off = !z && !drop ? _monById[rec.monitor] : null
        if (!z && !off) z = _mainZone()
        var pre = rec.pre || {}, r = pre.rect || rec.rest
        if (drop) r = { x: drop.x - r.w / 2, y: drop.y - r.h / 2, w: r.w, h: r.h }
        if (z) r = _clampStage(r, z)
        else if (off) r = _clampInto(r, _freedWork(off))
        var resizable = !!c && c.resizable && !c.dialog
        var big = !!pre.maximized || (!!fill && resizable)
        var fills = big && enabled && resizable && !!z
        return { z: z, r: r, fill: fills, max: big && !fills }
    }

    // The ops for the way back. `keep` ("min" | "max" | "hidden"): the
    // window was just put in that state by its user or app; only its
    // restored rect is set.
    function _unstashOps(st, addrs, drop, keep, fill) {
        var ops = []
        for (var i = 0; i < addrs.length; i++) {
            var a = addrs[i], rec = records[a]
            if (!rec) continue
            var w = _wayBack(rec, st.byAddr[a], drop, fill)
            var op = { hwnd: a, x: w.r.x, y: w.r.y, w: w.r.w, h: w.r.h }
            var fo = !keep && w.fill ? _fillOp(a, w.r, w.z) : null
            if (fo) op = fo
            else if (keep) op.keep = keep
            else { op.show = true; if (w.fill || w.max) op.maximize = true }
            ops.push(op)
        }
        return ops
    }

    // A window dropped inside its own gutter: its top edge where it was
    // let go gives its new place in the pile's order (moving it up or down
    // the pile). `keepY`: it was only resized, so it keeps its place.
    function _settle(st, a, keepY) {
        var rec = records[a], c = st.byAddr[a]
        var z = c && rec ? zones[rec.monitor] : null
        if (!z) return
        var w = c.size[0], h = c.size[1]
        var y = keepY ? rec.rest.y : c.at[1]
        _noteScaled(rec, c)
        rec.rest = { x: Geo.pileX(z, rec.side, a, w, jitter, Geo.keepIn(rec, z)), y: Geo.restY(z, h, y), w: w, h: h }
        rec.z = _model.nextZ()
        rec.pose = "rest"
        _emit(st, [], _model.dispatch({ type: "landed", target: a }))
        _model.touched()
        Backend.resetPointer()
    }

    // ── Swap (Win+Alt+click on a stash, or Win+Alt+J) ─────────────
    // The stash and the main window trade places, not sizes: the stash
    // fills the stage and owns it (as any window taken out does; one that
    // can't be resized keeps its size, centred where the main window was),
    // and the main window lands where the stash was (its centre, side and
    // depth) at its own app's size in the stash. Taking the stash's size,
    // it came out the next time at a size nobody gave it. A stage whose
    // main window is gone trades its frontmost window; any other normal
    // window lying there goes to the stash too (_clearStage); an empty
    // stage just takes the stash.
    function _swap(st, a) {
        var S = st.byAddr[a], rec = records[a]
        var z = rec ? zones[rec.monitor] : null
        if (!S || !z) return
        // With tiling the stash takes the place of the tile in front, in the
        // order and so its tile; with no tile there it joins last.
        var tiles = _tilingOn()
        var T = null
        if (tiles) {
            for (var i = 0; i < st.clients.length; i++) {
                var c = st.clients[i]
                if (c.addr === a || records[c.addr] || c.minimized || c.cloaked || c.monitor !== rec.monitor) continue
                if (!_eligible(c) || !_onStage(c, z)) continue
                if (_tileMon(c.addr) !== z.id) continue
                if (!T || c.order < T.order) T = c
            }
        } else {
            T = Geo.stageKeep(st.clients, "", _mains[z.id] || "",
                              function(c) { return root._stageCand(c, z) },
                              function(c) { return c.maximized || root._onStage(c, z) })
            if (T) _clearStage(st, z, a, false, function(c) { return c.addr === T.addr })
        }
        if (!T || (tiles && !S.resizable)) { _unstash(st, [a], null, true); Backend.focus(a); return }
        var t = T.addr, tf = _filled(T)
        var tr = tf ? _fills[t].rect : _rectOf(T)
        var te = tiles ? _tileEntry(t) : null
        if (te && te.pre) tr = te.pre
        delete _fills[t]
        var size = _arrivalSize(z, T)
        // Its place in the pile: the stash's own top edge.
        var nr = {
            addr: t, side: rec.side, monitor: rec.monitor, exe: T.exe, screen: Geo.screenKey(z), z: rec.z,
            rest: { x: Geo.pileX(z, rec.side, t, size[0], jitter, Geo.keepIn(T, z)), y: Geo.restY(z, size[1], rec.rest.y),
                    w: size[0], h: size[1] },
            pre: { maximized: !!T.maximized || tf, rect: tr }, pose: "tucked"
        }
        _noteScaled(nr, T)
        // The stash fills its stage, going back to its own size from before
        // it was stashed.
        var w = _wayBack(rec, S, null, true)
        var ops
        if (tiles) {
            // It takes the tile's slot (laid out below, once it is no stash).
            _tiles[z.id] = Geo.tileReplace(_tiles[z.id], t, a, rec.pre && rec.pre.rect ? rec.pre.rect : null)
            _tileFocus[z.id] = a
            delete _tileAt[t]
            ops = []
        } else if (w.fill) ops = [_fillOp(a, w.r, w.z)]
        else if (w.max) ops = [{ hwnd: a, show: true, x: w.r.x, y: w.r.y, w: w.r.w, h: w.r.h, maximize: true }]
        else {
            var to = _clampStage({ x: tr.x + (tr.w - S.size[0]) / 2, y: tr.y + (tr.h - S.size[1]) / 2,
                                   w: S.size[0], h: S.size[1] }, z)
            ops = [{ hwnd: a, show: true, x: to.x, y: to.y, w: to.w, h: to.h }]
        }
        var next = Object.assign({}, records)
        delete next[a]
        next[t] = nr
        _model.replace(next)
        if (!tiles) {
            _dropMain(t)
            if (_canMain(S)) _setMain(z.id, a)
        }
        var ch = {}
        ch[t] = "rest"           // arrives tucked: behind the stage
        _emit(st, ops, ch)
        if (tiles) _afterTiles(st, a)
        Backend.focus(a)
        Backend.resetPointer()
        _tidySoon()
    }

    // ── Fill ──────────────────────────────────────────────────────
    // Windows 11 squares a maximized window's corners whatever it asks for,
    // so while the mode is on nothing is maximized on a stage: a window that
    // fills one is a normal window just inside the hairline (`fillGap`, so
    // the two don't fight), which keeps its rounded corners. Maximizing one
    // fills; maximizing a fill puts it back to its size before. A monitor
    // tuck doesn't run on is left to Windows: maximized there is maximized.
    function _fillRect(z) {
        return z ? _shrink(hairlineRect(z), zonePx(z, 3)) : null
    }
    function _near(p, q) {
        return !!p && !!q && Math.abs(p.x - q.x) <= 4 && Math.abs(p.y - q.y) <= 4
            && Math.abs(p.w - q.w) <= 4 && Math.abs(p.h - q.h) <= 4
    }
    function _rectOf(c) {
        return c.maximized || c.minimized ? c.normal : { x: c.at[0], y: c.at[1], w: c.size[0], h: c.size[1] }
    }
    function _sized(p, q) { return !!p && !!q && Math.abs(p.w - q.w) <= 4 && Math.abs(p.h - q.h) <= 4 }
    // Still the fill it was given: not moved, resized, minimized or maximized
    // since. With `z`: and filling that zone's stage. One still travelling
    // there counts: with motion a window takes the fill's size at once and
    // only its place travels (Motion.h), so for that long the size alone
    // tells.
    function _filled(c, z) {
        var f = _fills[c.addr]
        if (!f || c.minimized || c.maximized || (z && f.mon !== z.id)) return false
        var r = _rectOf(c)
        return _near(r, f.at) || (_sized(r, f.at) && motionMs > 0 && f.t > 0 && Date.now() - f.t < motionMs + 300)
    }
    // The op that fills z's stage with `a`; `before`: its rect to go back
    // to. A rect the size of the fill is no size to go back to: a window
    // that is a fill already keeps the one it has.
    function _fillOp(a, before, z) {
        var F = _fillRect(z)
        if (!F) return null
        var was = _fills[a]
        if (was && was.rect && _sized(before, F) && !_sized(was.rect, F)) before = was.rect
        _fills[a] = { rect: before, at: F, mon: z.id, t: Date.now() }
        return { hwnd: a, show: true, x: F.x, y: F.y, w: F.w, h: F.h }
    }

    // Maximized by its user (the button, a double click, Win+Up). A stash
    // leaves the stash; on a stage it fills and takes the stage (what else
    // lay there goes to the stash), and a fill goes back to its size before
    // (made up if a restart forgot it), still the main window.
    function _onMaximized(h) {
        if (!enabled) return
        if (records[h]) _release(h, "max")
        _query(function(st) {
            var c = st.byAddr[h], z = c ? zones[c.monitor] : null, F = _fillRect(z)
            if (!c || !c.maximized || !c.resizable || !_eligible(c) || !z || !F) return
            // With tiling it is left alone on the stage, as on the Mac: the
            // others on it go to the stash, and it takes the whole tiling
            // (back to normal, so its corners stay round).
            // Only one the user maximized: in front, and not one just opened
            // (an app maximizing itself late) which only takes its tile.
            if (_tilingOn()) {
                if (st.active === h && !_placed[h] && !_justShown(h)) _stashOthers(st, h)
                _tileWindow(st, c, z)
                return
            }
            var f = _fills[h]
            if (_near(c.normal, F) || (f && _near(c.normal, f.at))) {
                var S = _stage(z)
                var r = f ? _clampStage(f.rect, z)
                          : _clampStage({ x: S.x + S.w / 6, y: S.y + S.h / 8, w: S.w * 2 / 3, h: S.h * 3 / 4 }, z)
                delete _fills[h]
                _send([{ hwnd: h, show: true, x: r.x, y: r.y, w: r.w, h: r.h }])
            } else {
                // Not one that maximized itself as it opened: the open
                // path gave it the stage.
                if (_canMain(c) && !_justShown(h)) { _clearStage(st, z, h); _setMain(z.id, h) }
                _send([_fillOp(h, _clampStage(c.normal, z), z)])
            }
        })
    }

    // After a restart: the fills of the last run whose windows still fill
    // the stage (the same HWND and program, not moved, resized, minimized or
    // maximized since). The rest are gone or were changed while we were down.
    function _adoptFills(st) {
        var from = _savedFills
        _savedFills = ({})
        for (var a in from) {
            var c = st.byAddr[a], f = from[a]
            if (!c || _fills[a] || !f || !f.rect || !f.at || f.exe !== c.exe || c.minimized || c.maximized) continue
            // A file from before monitors had stages of their own names none:
            // that was the primary's.
            if (_near(_rectOf(c), f.at)) _fills[a] = { rect: f.rect, at: f.at, mon: f.mon || primaryId }
        }
    }
    function _saveFills(st) {
        if (!_loaded) return
        var out = {}
        for (var a in _fills) {
            var c = st.byAddr[a]
            if (c) out[a] = { exe: c.exe, rect: _fills[a].rect, at: _fills[a].at, mon: _fills[a].mon }
        }
        _fillStore.save(out)
    }

    // Taking over a monitor that stashes on neither side (_takeOver): what
    // is maximized there fills its stage instead. `ids`: those zones.
    function _fillMaximized(st, ids) {
        var ops = []
        for (var i = 0; i < st.clients.length; i++) {
            var c = st.clients[i], z = zones[c.monitor]
            if (!z || ids.indexOf(z.id) < 0) continue
            if (!c.maximized || !c.resizable || c.cloaked || records[c.addr] || !_eligible(c)) continue
            var op = _fillOp(c.addr, _clampStage(c.normal, z), z)
            if (op) ops.push(op)
        }
        _send(ops)
    }

    // ── Opening ───────────────────────────────────────────────────
    // A new app window (Hooks::onShown: unowned, framed, not a tool window,
    // a popup or a dialog) goes onto the stage of the monitor the pointer is
    // on, filling it, and takes that stage: it fills an empty one, and on
    // one that has a main window it is the main window from now on and the
    // one before goes to the stash (_clearStage). One that can't be resized
    // keeps its size, centred there. Dialogs are only centred (Dialogs).
    // `fillNewWindows` decides the size only: off, the new window keeps the
    // size its app gave it, centred on the stage and kept inside it, and is
    // the main window all the same (one that opens maximized still fills).
    // Wherever the app put it (the spot of a stashed window of the same
    // app, the last monitor it was on) doesn't count. Taken a beat after it
    // shows, so the app has placed it and maximized it if it does: a
    // maximize before then is this, not its user's (onMaximized). Left
    // alone: the pointer on a monitor tuck doesn't run on, a window that is
    // excluded, minimized, fullscreen or stashed by then.
    // Some apps place their window again after it shows (Chromium sets its
    // own bounds once it has moved monitor): it is looked at again twice,
    // and filled again if it no longer is (not while it is in the hand).
    property var _opening: ({})
    property var _placed: ({})
    property Timer _openT: Timer {
        interval: 150
        onTriggered: {
            var list = root._opening
            root._opening = ({})
            root._query(function(st) { for (var h in list) root._openOnStage(st, h, list[h]) })
        }
    }
    property Timer _recheckT: Timer {
        interval: 400
        onTriggered: root._query(function(st) { root._recheckOpened(st) })
    }
    function _onOpened(h, x, y) {
        _dbg("open shown", h, "pointer", x, y, enabled ? "" : "(off)")
        if (!enabled || records[h]) return
        _shown[h] = Date.now()
        _opening[h] = { x: x, y: y }
        _openT.restart()
    }
    function _openPlace(c, z) {
        var r = _rectOf(c), S = _stage(z)
        var mid = _clampStage({ x: S.x + (S.w - r.w) / 2, y: S.y + (S.h - r.h) / 2, w: r.w, h: r.h }, z)
        return c.resizable && !c.dialog && (fillNewWindows || c.maximized)
            ? _fillOp(c.addr, mid, z) : { hwnd: c.addr, show: true, x: mid.x, y: mid.y, w: mid.w, h: mid.h }
    }
    function _openOnStage(st, h, at) {
        var c = st.byAddr[h], z = Geo.zoneAt(zones, at.x, at.y)
        _dbg("open place", h, c ? c.exe + " at " + JSON.stringify(_rectOf(c)) + (c.maximized ? " max" : "")
                                              + (c.resizable ? "" : " fixed") + (_eligible(c) ? "" : " not eligible") : "no window",
                     z ? "zone " + z.id : "no zone")
        if (!enabled) return
        // A dialog is only centred, whichever way it was reported; one
        // reported as a dialog that is an app window after all opens as one.
        if (at.dialog ? !c || c.dialog : !!c && c.dialog) {
            if (!records[h]) _centreDialog(st, h, "")
            return
        }
        // One always on top is its app's to place.
        if (!c || !z || records[h] || c.minimized || c.cloaked || c.topmost || !_eligible(c)) return
        // With tiling it joins the tiling of that stage, last, instead.
        if (_tilingOn() && c.resizable) {
            _tileWindow(st, c, z)
            var t = _tileFrame(h)
            if (t) { _placed[h] = { z: z.id, at: t, left: 2 }; _recheckT.restart() }
            return
        }
        // One that can't be resized is no tile: with tiling it lies loose
        // over the tiles, and nothing is stashed for it.
        if (!_tilingOn() && _canMain(c)) { _clearStage(st, z, h); _setMain(z.id, h) }
        var op = _openPlace(c, z)
        if (!op) return
        Backend.apply([op])
        _placed[h] = { z: z.id, at: { x: op.x, y: op.y, w: op.w, h: op.h }, left: 2 }
        _recheckT.restart()
    }
    function _recheckOpened(st) {
        var again = false
        for (var h in _placed) {
            var p = _placed[h], c = st.byAddr[h], z = zones[p.z]
            p.left--
            if (!c || !z || records[h] || c.minimized || (dragging && dragAddr === h)) { delete _placed[h]; continue }
            var r = _rectOf(c), ok = !c.maximized && _near(r, p.at)
            _dbg("open check", h, JSON.stringify(r), c.maximized ? "max" : "", ok ? "ok" : "moved, again")
            if (!ok && _isTile(h)) {
                // Placed again by its app: back to its slot.
                if (_tilingOn()) { _layoutTiles(st, h); p.at = _tileFrame(h) || p.at }
            } else if (!ok) {
                // `fill`: a main window put back on its stage (_relayout).
                var op = p.fill ? _fillOp(h, _fills[h] ? _fills[h].rect : _rectOf(c), z) : _openPlace(c, z)
                if (op) { Backend.apply([op]); p.at = { x: op.x, y: op.y, w: op.w, h: op.h } }
            }
            if (p.left <= 0) delete _placed[h]
            else again = true
        }
        if (again) _recheckT.restart()
    }

    // ── Fullscreen ────────────────────────────────────────────────
    // Going fullscreen means "just this": what is out tucks, and the
    // monitor's stashes go to the bottom and are not raised while it lasts.
    function _underFullscreen(a) {
        var r = records[a]
        return !!r && isFullscreen(r.monitor)
    }
    // `m`: the monitors' names joined by '|'. Each monitor that just went
    // fullscreen sends its stashes down.
    function _onFullscreen(m) {
        var was = _fsMons, now = m ? m.split("|") : []
        _fsMons = now
        var fresh = now.filter(function(x) { return was.indexOf(x) < 0 })
        if (!enabled || !fresh.length) return
        _query(function(st) {
            var list = Object.keys(records).filter(function(k) { return fresh.indexOf(records[k].monitor) >= 0 && st.byAddr[k] })
            _emit(st, _bottomOps(list), _model.dispatch({ type: "fullscreenChanged" }))
        })
    }

    // ── The pile ──────────────────────────────────────────────────
    // Every emit lays the piles out first (_pile, through _emit); this is
    // for what leaves one without an emit (unstashed, closed, minimized), so
    // the rest close up a beat later.
    property Timer _tidyT: Timer {
        interval: 160
        onTriggered: root._query(function(st) { if (root.enabled) root._emit(st, [], null) })
    }
    function _tidySoon() {
        if (!enabled) { if (spines.length) spines = []; return }
        _tidyT.restart()
    }

    // On a spine: the app's name as Start has it (`name`: a packaged app in
    // the frame they all share is "Microsoft To Do", not "Application Frame
    // Host"), else as its program names itself.
    function _spineName(c) { return c.name && c.name.length <= 32 ? c.name : _appName(c) }
    // After the name, with spineTitles: the window's title, without a last
    // " - Name" that only repeats it ("notes.txt - Notepad"). "" when it
    // says nothing more than the name.
    function _spineTitle(c, name) {
        var t = ("" + (c.title || "")).trim()
        var tail = /\s+[-–—|]\s+([^-–—|]+)$/.exec(t)
        if (tail && tail[1].trim().toLowerCase() === name.toLowerCase()) t = t.slice(0, tail.index).trim()
        return t.toLowerCase() === name.toLowerCase() ? "" : t
    }

    // ── Badges ────────────────────────────────────────────────────
    // A stash's taskbar button, of those Backend read (taskbarButtons), or
    // null. The buttons name an AppUserModelID, the windows may not, so in
    // this order:
    //   1. the id the window names (a web app, an app that sets its own),
    //   2. its process's, when packaged (Teams, To Do, Terminal),
    //   3. its program: the taskbar names an unpackaged app without an id
    //      by its exe's path ("{6D809377-...}\App\app.exe"), and Office by
    //      the exe with a version ("Microsoft.Office.OUTLOOK.EXE.15"),
    //   4. its app's name, as the button shows it ("Outlook (classic)").
    function _buttonFor(c) {
        var bs = taskbarButtons || []
        var ids = [c.appId, c.procAppId]
        for (var i = 0; i < ids.length; i++) {
            if (!ids[i]) continue
            var id = ("" + ids[i]).toLowerCase()
            for (var j = 0; j < bs.length; j++) if (("" + bs[j].appId).toLowerCase() === id) return bs[j]
        }
        var exe = ("" + (c.exe || "")).toLowerCase()
        if (exe) for (var k = 0; k < bs.length; k++) if (_namesExe(bs[k].appId, exe)) return bs[k]
        var names = [c.name, c.app, _appName(c)].filter(function(n) { return !!n })
                                                .map(function(n) { return ("" + n).toLowerCase() })
        for (var m = 0; m < bs.length; m++) {
            var bn = ("" + (bs[m].name || "")).toLowerCase()
            if (bn && names.indexOf(bn) >= 0) return bs[m]
        }
        return null
    }
    // An AppUserModelID that is a program's path, or ends in its file name
    // (a version after it left out).
    function _namesExe(appId, exe) {
        var a = ("" + (appId || "")).toLowerCase().replace(/\.\d+$/, "")
        if (a === exe) return true
        var end = a.slice(-exe.length - 1)
        return end === "\\" + exe || end === "/" + exe || end === "." + exe
    }
    // A count in a window's title, "Inbox (3)": the Mac's fallback for apps
    // whose button says nothing. "" for none or 0; above 99 "99+".
    function _titleBadge(title) {
        var m = /\((\d+)\)/.exec("" + (title || ""))
        if (!m) return ""
        var n = m[1].replace(/^0+/, "")
        return n === "" ? "" : n.length > 2 ? "99+" : n
    }
    // addr -> the badge each stash shows, per app: its taskbar button's
    // count, else a count in the title of any of the app's stashes.
    function _badges(st) {
        var keyOf = {}, byKey = {}, out = {}
        for (var a in records) {
            var c = st.byAddr[a]
            if (!c) continue
            var b = _buttonFor(c)
            var key = b ? "button:" + b.appId + ":" + b.name : "exe:" + (c.exe || a)
            keyOf[a] = key
            if (b && b.badge) byKey[key] = b.badge
        }
        for (var t in keyOf) {
            if (byKey[keyOf[t]]) continue
            var tb = _titleBadge(st.byAddr[t].title)
            if (tb) byKey[keyOf[t]] = tb
        }
        for (var o in keyOf) if (byKey[keyOf[o]]) out[o] = byKey[keyOf[o]]
        return out
    }
    function _appName(c) {
        if (c.app && c.app.length <= 32) return c.app
        var n = ("" + (c.exe || c.cls || "")).replace(/\.exe$/i, "")
        return n.length ? n.charAt(0).toUpperCase() + n.slice(1) : qsTr("Window")
    }

    // Each side of each monitor is a pile (StashGeometry.pile): its windows
    // in the order of their top edges, spaced so each keeps a strip at its
    // top that nothing covers. Writes each record's place (rest.x on the
    // tuck line, rest.y in the pile) and the spines: one along each strip
    // long enough for a few letters, between the window and the hairline.
    // The window in the hand, and one cloaked, keep their spots until they are
    // back.
    function _pile(st) {
        var groups = {}, out = []
        for (var a in records) {
            var r = records[a], c = st.byAddr[a]
            var z = c ? zones[r.monitor] : null
            if (!z || c.cloaked || (dragging && a === dragAddr)) continue
            var g = r.monitor + ":" + r.side
            if (!groups[g]) groups[g] = { z: z, side: r.side, list: [] }
            groups[g].list.push({ addr: a, y: r.rest.y, h: r.rest.h, seq: r.z || 0 })
        }
        // The spines' colours: Backend has the user's own by now
        // (_pushTracking comes before every pile that follows a change).
        var tint = stashColor === "spine", cols = {}
        var marks = badges ? _badges(st) : {}
        var moved = false
        for (var k in groups) {
            var grp = groups[k], z = grp.z, side = grp.side
            var laid = Geo.pile(z, grp.list, zonePx(z, spineMinSpan))
            var rects = []
            for (var i = 0; i < laid.length; i++) {
                var rec = records[laid[i].addr], keep = Geo.keepIn(rec, z)
                var x = Geo.pileX(z, side, rec.addr, rec.rest.w, jitter, keep)
                if (rec.rest.y !== laid[i].y || rec.rest.x !== x) { rec.rest.y = laid[i].y; rec.rest.x = x; moved = true }
                // What shows of it at rest (a clipped one's strip): the
                // spine runs along that.
                var cl0 = Geo.restClip(z, side, rec.addr, rec.rest.w, jitter, keep)
                rects.push(cl0 ? { x: x + cl0.l, y: rec.rest.y, w: cl0.r - cl0.l, h: rec.rest.h }
                               : { x: x, y: rec.rest.y, w: rec.rest.w, h: rec.rest.h })
            }
            for (var j = 0; j < laid.length; j++) {
                var run = laid[j].run, cl = st.byAddr[laid[j].addr]
                if (run.len < zonePx(z, spineMinGlyph)) continue
                var sa = laid[j].addr
                if (tint) cols[sa] = _spineColors[sa] || Backend.stashColor(sa)
                var nm = _spineName(cl)
                out.push({ addr: sa, name: nm, title: spineTitles ? _spineTitle(cl, nm) : "", badge: marks[sa] || "",
                           color: tint ? cols[sa] : "", monitor: z.id,
                           mx: z.mx, my: z.my, side: side, edge: Geo.spineEdge(side, rects, run),
                           y: run.a, h: run.len })
            }
        }
        _spineColors = cols
        if (moved) _model.touched()
        if (JSON.stringify(out) !== JSON.stringify(spines)) spines = out
    }
    // Logical px, at each monitor's own scale: the strip the pile tries to
    // give every window (a glyph and a readable name), and the least that
    // still gets a spine (a few letters).
    readonly property int spineMinSpan:  150
    readonly property int spineMinGlyph: 44

    // The stash's depth order, front first: the pile's, the window lowest
    // down in front (a pile on another side or monitor never overlaps this
    // one, so one order serves them all); equal heights by arrival
    // (`rec.z`), newest in front. Keyboard focus doesn't count: a stash
    // keeps it after it tucks, and one in use is out, so already in front.
    function _frontOrder(addrs) {
        return addrs.slice().sort(function(p, q) {
            return (records[q].rest.y - records[p].rest.y) || (records[q].z || 0) - (records[p].z || 0)
        })
    }
    // Behind the stage, in that order: each goes to the bottom in turn,
    // front first, so the front one ends on top.
    function _bottomOps(addrs) {
        return _frontOrder(addrs).map(function(k) { return { hwnd: k, z: "bottom" } })
    }
    // Whatever isn't out goes back behind the stage in the pile's depth
    // order, so a window that went back into the pile never stays over the
    // strips of the windows below it (one only browsed past stays at rest,
    // and above them it would cover exactly what you aim at next). What is
    // out stays on top. Windows that are gone are skipped by Backend, and
    // the window in the hand is left be.
    function _lowerOps() {
        return _bottomOps(Object.keys(records).filter(function(k) {
            return !_underFullscreen(k) && !(dragging && k === dragAddr) && !_isOut(records[k].pose)
        }))
    }
    property Timer _lowerT: Timer {
        interval: Math.max(1, root.motionMs)
        onTriggered: if (root.enabled) Backend.apply(root._lowerOps())
    }

    // ── Tiling ────────────────────────────────────────────────────
    // With `tiling` on, the windows on a stage share it as Hyprland's dwindle
    // does, as on the Mac (docs/MACOS.md): each window that comes onto a
    // stage (opened, focused there, taken out of the stash, restored) splits
    // the tile the last one got (StashGeometry's Tiling). Tiles sit just
    // inside the hairline as a fill does, `tileGap` apart, and are normal
    // windows, so they keep their rounded corners. A window that can't be
    // resized stays loose; so do dialogs and popups, which the snapshot
    // doesn't list. One that is stashed, closed, minimized or hidden gives
    // its tile back. One cloaked (on another virtual desktop) keeps its place
    // in the order but takes no tile meanwhile; one fullscreen keeps its
    // tile and is left be.
    //
    // Monitor id -> { list: [{ addr, pre }], splits: [share] } (`pre`: where
    // the window was before it joined, for when tiling goes off). Saved, so a
    // restart keeps the order and the splits.
    property var _tiles: ({})
    // addr -> the rect a tile was last given. Only a tile whose rect changes
    // is sent again, so one its app or its user moved is left be until the
    // tiling changes (as on the Mac); a drop puts it back (_tileDrop).
    property var _tileAt: ({})
    // Monitor id -> what the last layout laid out there: { addrs, rects,
    // area, gap }, the tiles shown, in order (what a live resize and the
    // ghost work from without a snapshot).
    property var _laid: ({})
    // Monitor id -> the tile that had the keyboard last there: the one left
    // filling the stage when tiling goes off.
    property var _tileFocus: ({})
    // The tile whose edge is being dragged, while it is.
    property string _resizing: ""

    function _tilingOn() { return enabled && tiling }
    function _tileMon(a) {
        for (var m in _tiles) if (_tiles[m].list.some(function(t) { return t.addr === a })) return m
        return ""
    }
    function _isTile(a) { return _tileMon(a) !== "" }
    function _tileAddrs() {
        var out = []
        for (var m in _tiles) for (var i = 0; i < _tiles[m].list.length; i++) out.push(_tiles[m].list[i].addr)
        return out
    }
    function _tileGapPx(z) { return zonePx(z, tileGap) }
    // Tiles are compared exactly (a pixel for rounding): a gap a few px
    // wider, or a slot a live resize left a step short, still moves.
    function _same(p, q) {
        return !!p && !!q && Math.abs(p.x - q.x) <= 1 && Math.abs(p.y - q.y) <= 1
            && Math.abs(p.w - q.w) <= 1 && Math.abs(p.h - q.h) <= 1
    }
    // A window that can be a tile on zone z: on its stage, resizable, not
    // stashed, not excluded and no dialog. Maximized counts (it is put back
    // to normal in its tile); minimized and cloaked don't.
    function _tileable(c, z) {
        return !!c && !!z && !records[c.addr] && _canMain(c) && c.resizable && !c.minimized && !c.cloaked
            && z.id === c.monitor && (c.maximized || _onStage(c, z))
    }
    // A tile's slot as last laid out, or null.
    function _tileFrame(a) {
        var m = _tileMon(a), L = _laid[m]
        var i = L ? L.addrs.indexOf(a) : -1
        return i >= 0 ? L.rects[i] : null
    }
    // The tile entry of `a`, or null.
    function _tileEntry(a) {
        var m = _tileMon(a)
        if (!m) return null
        return _tiles[m].list.filter(function(t) { return t.addr === a })[0] || null
    }

    // Window `a` shares the stage of monitor `mon`: last, unless it is there
    // already (then it keeps its place). It leaves any other stage's tiling
    // and stops being a fill. `pre`: where it was before.
    function _addTile(a, mon, pre) {
        for (var m in _tiles) if (m !== mon && _tiles[m].list.some(function(t) { return t.addr === a })) {
            _setTiles(m, Geo.tileRemove(_tiles[m], a))
            if (_tileFocus[m] === a) {
                if (_tiles[m]) _tileFocus[m] = _tiles[m].list[_tiles[m].list.length - 1].addr
                else delete _tileFocus[m]
            }
        }
        delete _fills[a]
        _setTiles(mon, Geo.tileAdd(_tiles[mon], a, pre))
        _tileFocus[mon] = a
    }
    // It no longer shares any stage. True if it did.
    function _removeTile(a) {
        var m = _tileMon(a)
        if (!m) return false
        _setTiles(m, Geo.tileRemove(_tiles[m], a))
        if (_tileFocus[m] === a) {
            var t = _tiles[m]
            if (t) _tileFocus[m] = t.list[t.list.length - 1].addr
            else delete _tileFocus[m]
        }
        delete _tileAt[a]
        if (_resizing === a) _resizing = ""
        return true
    }
    function _setTiles(m, t) {
        if (t && t.list.length) _tiles[m] = t
        else { delete _tiles[m]; delete _laid[m] }
    }

    // Window `c` (a snapshot's) joins the tiling of zone z, and the tiles
    // are laid out again. False if it can't be a tile.
    function _tileWindow(st, c, z) {
        if (!_tilingOn() || !c || !z || records[c.addr] || !_canMain(c) || !c.resizable) return false
        var e = _tileEntry(c.addr)
        _addTile(c.addr, z.id, e ? e.pre : c.maximized || c.minimized ? c.normal : _rectOf(c))
        c.minimized = false             // the layout's op shows it
        _afterTiles(st, c.addr)
        return true
    }

    // After any change to who tiles where: the hooks learn the tiles, and
    // the tiles go to their slots. `force`: an addr (or true: every tile)
    // put in its slot even if its slot didn't change.
    function _afterTiles(st, force) {
        _pushTracking()
        _layoutTiles(st, force)
    }

    // Every tile to its slot. A tile whose slot is what it was last given is
    // skipped (unless `force` names it, or is true), and so are the window
    // in the hand, the one being resized and one fullscreen (it keeps its
    // slot for when it comes back). Those minimized or cloaked take no slot
    // meanwhile.
    function _layoutTiles(st, force) {
        if (!_tilingOn()) return
        var ops = []
        for (var m in _tiles) {
            var z = zones[m]
            if (!z) continue
            var shown = _tiles[m].list.filter(function(t) {
                var c = st.byAddr[t.addr]
                return !!c && !c.minimized && !c.cloaked && !records[t.addr]
            }).map(function(t) { return t.addr })
            var area = _fillRect(z), gap = _tileGapPx(z)
            // The splits belong to the whole order: while some of it is away
            // (on another virtual desktop) the rest share the stage evenly,
            // and their edges can't be dragged (`whole`).
            var whole = shown.length === _tiles[m].list.length
            var rects = Geo.dwindle(area, shown.length, gap, whole ? _tiles[m].splits : [])
            _laid[m] = { addrs: shown, rects: rects, area: area, gap: gap, whole: whole }
            for (var i = 0; i < shown.length; i++) {
                var a = shown[i], c = st.byAddr[a], r = rects[i]
                if ((dragging && a === dragAddr) || a === _resizing || c.fullscreen) continue
                var must = force === true || force === a
                var off = c.maximized || !_same(_rectOf(c), r)
                var skip = must ? !off : (_same(_tileAt[a], r) || !off)
                _tileAt[a] = r
                if (!skip) ops.push({ hwnd: a, show: true, x: r.x, y: r.y, w: r.w, h: r.h })
            }
        }
        _send(ops)
    }

    // Every eligible window on a stage becomes a tile there: those tiling
    // already first (a restart's saved tiles), then the one in focus, then
    // the rest by where they are, left to right and top down. The mode or
    // tiling switched on, or a monitor taken over (`ids`: those zones).
    function _tileAll(st, ids) {
        for (var k in zones) {
            var z = zones[k]
            if (ids && ids.indexOf(z.id) < 0) continue
            var loose = st.clients.filter(function(c) { return !_isTile(c.addr) && _tileable(c, z) })
            loose.sort(function(p, q) {
                if (p.addr === st.active) return -1
                if (q.addr === st.active) return 1
                var a = _rectOf(p), b = _rectOf(q)
                return (a.x - b.x) || (a.y - b.y) || (p.order - q.order)
            })
            for (var i = 0; i < loose.length; i++) {
                var c = loose[i], f = _fills[c.addr]
                _addTile(c.addr, z.id, f && _filled(c) ? f.rect : c.maximized ? c.normal : _rectOf(c))
            }
        }
        _afterTiles(st)
    }

    // Tiling switched on or off while the mode is on. On: the windows on
    // each stage share it, and no one owns it. Off: on each stage the tile
    // that had the keyboard last is left filling it (with its size before
    // to go back to) and is its main window; the others stay where they are.
    function _tilingToggled(st) {
        if (tiling) { _mains = ({}); _tileAll(st); return }
        var ops = []
        for (var m in _tiles) {
            var z = zones[m], t = _tiles[m]
            var keep = _tileMon(st.active) === m ? st.active : _tileFocus[m] || t.list[t.list.length - 1].addr
            var c = st.byAddr[keep], e = _tileEntry(keep)
            if (z && c && !c.minimized) {
                var op = _fillOp(keep, _clampStage(e && e.pre ? e.pre : _rectOf(c), z), z)
                if (op) ops.push(op)
                _setMain(m, keep)
            }
        }
        _tiles = ({}); _tileAt = ({}); _laid = ({}); _tileFocus = ({}); _resizing = ""
        _pushTracking()
        _send(ops)
    }

    // The mode going off: a stage with one tile had it filling the stage, and
    // it is maximized (as a fill is), with its size before as its restored
    // one. Several tiles stay where they are.
    function _untileOps(st) {
        var ops = []
        for (var m in _tiles) {
            var t = _tiles[m]
            if (t.list.length !== 1) continue
            var a = t.list[0].addr, c = st.byAddr[a], pre = t.list[0].pre
            // Only one still in its tile (not moved, minimized or away).
            if (c && !c.minimized && !c.cloaked && !c.maximized && pre && _same(_rectOf(c), _tileAt[a])) ops.push({ hwnd: a, x: pre.x, y: pre.y, w: pre.w, h: pre.h, maximize: true })
        }
        _tiles = ({}); _tileAt = ({}); _laid = ({}); _tileFocus = ({}); _resizing = ""
        return ops
    }

    // Zones moved (_relayout): a tiling whose monitor tuck no longer runs on
    // goes to the monitor its windows are on now, if tuck runs there
    // (unplugged: Windows moves them), else it ends. Then every tile goes to
    // its slot on the stages as they are now.
    function _retile(st) {
        for (var m in _tiles) {
            if (zones[m]) continue
            var list = _tiles[m].list
            delete _tiles[m]; delete _laid[m]; delete _tileFocus[m]
            for (var i = 0; i < list.length; i++) {
                var c = st.byAddr[list[i].addr]
                if (c && zones[c.monitor]) _addTile(c.addr, c.monitor, list[i].pre)
                else delete _tileAt[list[i].addr]
            }
        }
        _afterTiles(st)
    }

    // Keyboard focus came to a window: one on a stage that doesn't tile yet
    // (new, or loose so far) joins last there; a tile becomes the one left
    // filling the stage if tiling goes off. Settled a beat late, as focus
    // can sweep through several windows.
    property Timer _tileFocusT: Timer {
        interval: 140
        onTriggered: if (root._tilingOn() && !root.dragging) root._query(function(st) { root._tileFocused(st) })
    }
    // How many more times a tile sent to another monitor is looked at while
    // Windows still has it cloaked on its way there (_onMonitorChanged).
    property int _tileLooks: 0
    function _tileFocused(st) {
        var c = st.byAddr[st.active]
        if (!c || records[c.addr] || _opening[c.addr]) return      // just opened: Opening places it
        var m = _tileMon(c.addr), z = zones[c.monitor]
        if (m && m !== c.monitor && z && c.cloaked && !c.minimized && _tileLooks > 0) {
            _tileLooks--
            _tileFocusT.restart()
            return
        }
        _tileLooks = 0
        // Moved to another monitor by the keyboard (Win+Shift+Arrow): it
        // joins the tiling there. Otherwise, back from another desktop
        // perhaps: its slot again.
        if (m && m !== c.monitor && _tileable(c, z)) { _tileWindow(st, c, z); return }
        if (m) { _tileFocus[m] = c.addr; _layoutTiles(st); return }
        if (_tileable(c, z)) _tileWindow(st, c, z)
    }

    // A tile gone from its stage (minimized, hidden, closed): the others
    // close up.
    function _untile(h) {
        if (!_tilingOn() || !_isTile(h)) return
        _removeTile(h)
        _query(function(st) { _afterTiles(st) })
    }

    // Win+Alt+Shift+H / J / K / L: the focused tile trades places with the
    // one next to it that way.
    function moveFocusedTile(dir) {
        if (!_tilingOn()) return "off"
        _query(function(st) {
            var a = st.active, m = _tileMon(a), L = _laid[m]
            var i = L ? L.addrs.indexOf(a) : -1
            if (i < 0) return
            var j = Geo.neighbor(i, L.rects, dir)
            if (j < 0) return
            _tiles[m] = Geo.tileSwap(_tiles[m], a, L.addrs[j])
            _afterTiles(st)
        })
        return "ok"
    }

    // A tile's edge is being dragged (Hooks: its rect as it goes). The splits
    // its moved edges lay on follow, and the other tiles move with them at
    // once, from what was last laid out (no snapshot per step).
    function _onTileResizing(h, x, y, w, ht) {
        if (!_tilingOn()) return
        var m = _tileMon(h), L = _laid[m], t = _tiles[m]
        var i = L ? L.addrs.indexOf(h) : -1
        if (i < 0) return
        _resizing = h                   // even if nothing follows: the release puts it back
        if (L.addrs.length < 2 || !L.whole) return
        var splits = Geo.resizedTileRatios(L.area, L.addrs.length, L.gap, t.splits, i, { x: x, y: y, w: w, h: ht })
        var was = []
        for (var k = 0; k < splits.length; k++) was.push(k < t.splits.length ? t.splits[k] : 0.5)
        if (JSON.stringify(splits) === JSON.stringify(was)) return
        t.splits = splits
        L.rects = Geo.dwindle(L.area, L.addrs.length, L.gap, splits)
        var ops = []
        for (var j = 0; j < L.addrs.length; j++) {
            var a = L.addrs[j], r = L.rects[j]
            if (a === h || _same(_tileAt[a], r)) continue
            _tileAt[a] = r
            ops.push({ hwnd: a, x: r.x, y: r.y, w: r.w, h: r.h })
        }
        if (ops.length) Backend.apply(ops)
    }

    // The resize is over: the splits from where the edge ended, and every
    // tile exactly in its slot (an outer edge goes back).
    function _tileResized(st, a) {
        var m = _tileMon(a), L = _laid[m], c = st.byAddr[a]
        var i = L ? L.addrs.indexOf(a) : -1
        if (i >= 0 && c && L.addrs.length > 1 && L.whole)
            _tiles[m].splits = Geo.resizedTileRatios(L.area, L.addrs.length, L.gap, _tiles[m].splits, i, _rectOf(c))
        _resizing = ""
        delete _tileAt[a]
        _afterTiles(st, a)
    }

    // A tile let go on a stage: over another tile of the same stage, the two
    // trade places; on another monitor's stage it joins the tiling there,
    // last; anywhere else it goes back to its slot. `z`: the zone under the
    // pointer.
    function _tileDrop(st, a, x, y, z) {
        var m = _tileMon(a)
        var over = z && z.id === m ? _tileUnder(m, x, y, a) : ""
        if (over) _tiles[m] = Geo.tileSwap(_tiles[m], a, over)
        else if (z && z.id !== m) _addTile(a, z.id, (_tileEntry(a) || {}).pre)
        delete _tileAt[a]
        _afterTiles(st, a)
    }
    // The tile at x, y on monitor `m`'s stage, other than `not`, or "".
    function _tileUnder(m, x, y, not) {
        var L = _laid[m]
        if (!L) return ""
        for (var i = 0; i < L.addrs.length; i++) {
            var r = L.rects[i]
            if (L.addrs[i] !== not && x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h) return L.addrs[i]
        }
        return ""
    }
    // Where a tile dragged to x, y lands if let go there (_tileDrop), at the
    // scale of the monitor under it: the tile it is over, its own slot, or
    // the slot it would take last on another stage.
    function _tileGhost(a, x, y) {
        var z = Geo.zoneAt(zones, x, y), m = _tileMon(a)
        if (!z || !m) return null
        var r
        if (z.id === m) {
            var over = _tileUnder(m, x, y, a)
            r = _tileFrame(over || a)
        } else {
            var L = _laid[z.id], n = L ? L.addrs.length : 0
            r = Geo.dwindle(_fillRect(z), n + 1, _tileGapPx(z), _tiles[z.id] && (!L || L.whole) ? _tiles[z.id].splits : [])[n]
        }
        return r ? { x: r.x, y: r.y, w: r.w, h: r.h, scale: z.scale } : null
    }

    // Kept between runs: monitor -> { list: [{ addr, exe, pre }], splits },
    // until _enable takes back what still names the same live window.
    property var _savedTiles: ({})
    property string _tilesSig: ""
    function _saveTiles(st) {
        if (!_loaded) return
        var out = {}
        for (var m in _tiles) {
            out[m] = { splits: _tiles[m].splits, list: _tiles[m].list.map(function(t) {
                var c = st.byAddr[t.addr]
                return { addr: t.addr, exe: c ? c.exe : (t.exe || ""), pre: t.pre }
            }) }
        }
        var sig = JSON.stringify(out)
        if (sig === _tilesSig) return
        _tilesSig = sig
        _tileStore.save(out)
    }
    property StateFile _tileStore: StateFile {
        name: "stage-tiles.json"
        onLoaded: (d) => {
            if (d && typeof d === "object" && !Array.isArray(d)) root._savedTiles = d
            root._loadDone()
        }
    }
    // The saved tilings whose windows are still there (the same HWND and
    // program, not stashed), in their order; the splits only if every
    // window of a tiling still is.
    function _adoptTiles(st) {
        var from = _savedTiles
        _savedTiles = ({})
        for (var m in from) {
            var s = from[m]
            if (!zones[m] || !s || !Array.isArray(s.list)) continue
            var list = s.list.filter(function(t) {
                var c = t && st.byAddr[t.addr]
                return !!c && c.exe === t.exe && !records[t.addr] && !_isTile(t.addr)
                    && c.resizable && !c.dialog && !c.minimized && c.monitor === m
            }).map(function(t) { return { addr: t.addr, pre: t.pre || null, exe: t.exe } })
            if (!list.length) continue
            var splits = list.length === s.list.length && Array.isArray(s.splits) ? s.splits.slice(0, list.length - 1) : []
            _tiles[m] = { list: list, splits: splits }
        }
    }

    // ── Drops ─────────────────────────────────────────────────────
    // One press, one result, decided on release by the whole path. The
    // cursor in a gutter always counts. Past that, a wide screen judges an
    // arriving window by its centre; a stash, and anything on a compact
    // screen, by the cursor alone (a deep tuck puts the centre off screen,
    // and the gutter is too narrow to aim a centre at).
    function dropped(d) {
        _dbg("dropped", JSON.stringify(d))
        if (!enabled) return "off"
        _query(function(st) { root._forgetHome(d.addr); root._handleDrop(st, d) })
        return "ok"
    }

    function _handleDrop(st, d) {
        var rec = records[d.addr], c = st.byAddr[d.addr]
        // A stash that leaves the loop another size than it went in was
        // resized by hand (AltSnap's resizes included, whichever way they
        // were read): that size is its app's in the stash from now on. Not
        // one that ended on another monitor (a DPI change resizes it) or
        // maximized.
        if (rec && c && c.resizable && !c.maximized && !c.minimized && c.monitor === rec.monitor
                && Geo.sizeChanged([d.w0, d.h0], c.size))
            _remember(_sizeKeys(c)[0], c.size, zones[rec.monitor])
        var tile = !rec && _tilingOn() && _isTile(d.addr)
        if (d.resized) {
            // Resized by hand: it stays where it is. A tile's split follows
            // its edge, and the tiles settle into their slots.
            if (rec && c) _settle(st, d.addr, true)
            else if (tile) _tileResized(st, d.addr)
            return
        }
        if (d.maxd < clickSlop) return                                       // a click on the title bar
        if (d.moved < clickSlop) {                                           // out and back: cancelled
            if (tile) { delete _tileAt[d.addr]; _layoutTiles(st, d.addr) }
            else if (c && (Math.abs(c.at[0] - d.ax) > 1 || Math.abs(c.at[1] - d.ay) > 1))
                _send([{ hwnd: d.addr, x: d.ax, y: d.ay, w: c.size[0], h: c.size[1] }])
            return
        }
        // As the drag tracker judged it: the gutter under the cursor, else
        // on a wide screen an arriving window's centre.
        var where = Geo.classify(zones, d.x, d.y)
        var bc = !rec && !(where.zone && where.zone.compact)
        if (bc && where.side !== "left" && where.side !== "right")
            where = Geo.classify(zones, d.cx, d.cy)
        // A stash let go on a monitor tuck doesn't run on leaves the stash
        // and stays where it was dropped.
        if (rec && where.side === "none" && _monitorAt(d.x, d.y)) {
            _model.remove([d.addr])
            _tidySoon()
            Backend.resetPointer()
            return
        }
        // A tile goes by the pointer alone: onto a stage it trades places or
        // joins there (_tileDrop); onto a monitor tuck doesn't run on it
        // leaves the tiling and stays where it was dropped.
        if (tile && where.side !== "left" && where.side !== "right") {
            var under = Geo.zoneAt(zones, d.x, d.y)
            if (under) _tileDrop(st, d.addr, d.x, d.y, under)
            else { _removeTile(d.addr); _afterTiles(st) }
            return
        }
        if (where.side === "left" || where.side === "right") {
            if (rec && rec.side === where.side && rec.monitor === where.zone.id) _settle(st, d.addr)
            else _stashAt(st, d.addr, where.side, d.cy, where.zone.id,
                          { maximized: !!d.maximized0,
                            rect: d.maximized0 && c ? c.normal : { x: d.ax, y: d.ay, w: d.w0, h: d.h0 } })
        } else if (where.side === "focus" && rec) {
            // Let go over the stage after the drag's travel (armed, see
            // Hooks::armTick) takes a stash out; anything shorter goes back.
            if (d.armed) _unstash(st, [d.addr], { x: d.x, y: d.y }, true)
            else _settle(st, d.addr)
        } else if (where.side === "focus" && !rec && c && !_tilingOn()) {
            // A normal window let go with the pointer on another monitor's
            // stage takes that stage and fills it: what lay there goes to
            // the stash, and the stage it came from is left empty. The
            // pointer says which stage, not where most of the window lies.
            // Moved about its own stage, nothing changes.
            var from = _monitorAt(d.ax + d.w0 / 2, d.ay + d.h0 / 2)
            if ((!from || from.id !== where.zone.id) && _canMain(c) && !c.minimized) _takeStage(st, c, where.zone)
        }
    }

    // ── Drag stream ───────────────────────────────────────────────
    function _onIdle() {
        var was = dragging
        dragging = false; dragZone = ""; dragArmed = false; ghost = null
        _dragClient = null; _dragFrom = ""
        _pushClips()
        if (was && enabled) Backend.resetPointer()
    }

    function _onHover(zone, x, y, addr, hcx, hcy, armed) {
        if (!enabled) { _onIdle(); return }
        var prev = dragZone, wasArmed = dragArmed
        if (!dragging || dragAddr !== addr) {
            _dragClient = null; _dragFrom = ""
            if (!records[addr] && !_tilingOn()) {
                var dc = Backend.snapshot().clients.find(function(c) { return c.addr === addr }) || null
                var dm = dc ? _monitorAt(dc.at[0] + dc.size[0] / 2, dc.at[1] + dc.size[1] / 2) : null
                _dragClient = dc
                _dragFrom = dm ? dm.id : ""
            }
        }
        dragging = true
        dragAddr = addr
        dragArmed = armed
        dragZone = zone
        _pushClips()                 // a clipped stash in the hand is whole
        var stashy = function(z) { return z === "left" || z === "right" }
        var rec = records[dragAddr]
        var under = Geo.zoneAt(zones, x, y)
        crossingMonitor = under ? under.id : ""
        // A stash dragged over the stage is armed once it has travelled far
        // enough: the hairline pulses once on ARMING, and once armed the
        // ghost shows where on the stage it will land.
        if (rec && zone === "focus") {
            if (dragArmed && !wasArmed) {
                crossings++
                _ghostClient = Backend.snapshot().clients.find(function(c) { return c.addr === dragAddr }) || null
            }
            ghost = dragArmed ? _outGhost(rec, x, y) : null
            return
        }
        // A tile over a stage shows the slot it lands in (Tiling); without
        // tiling, a normal window over another monitor's stage the stage it
        // would take.
        ghost = rec || zone !== "focus" ? null
              : _tilingOn() ? (_isTile(dragAddr) ? _tileGhost(dragAddr, x, y) : null)
              : _stageGhost(under)
        if (!rec && prev !== "" && prev !== zone && stashy(prev) !== stashy(zone) && zone !== "none" && prev !== "none")
            crossings++
    }

    // Where the normal window in the hand lands if let go with the pointer
    // on zone z's stage (_handleDrop, _takeStage): on another monitor's
    // than it came from it takes that stage and fills it. On its own stage
    // nothing changes, so there is nothing to show; nor for a window that
    // can't own a stage, or one that can't be resized (it keeps its size,
    // and where it ends up goes by how far over it was let go).
    function _stageGhost(z) {
        var c = _dragClient
        if (!c || !z || _dragFrom === z.id || !_canMain(c) || c.minimized || !c.resizable) return null
        var r = _fillRect(z)
        return { x: r.x, y: r.y, w: r.w, h: r.h, scale: z.scale }
    }

    // Where an armed stash goes if let go at x, y (see _unstash: it fills).
    function _outGhost(rec, x, y) {
        var w = _wayBack(rec, _ghostClient, { x: x, y: y }, true)
        if (!w.z) return null
        // With tiling it joins the tiling there, last (_unstash).
        if (_tilingOn() && _ghostClient && _ghostClient.resizable && !_ghostClient.dialog && !excluded(_ghostClient.exe || "")) {
            var L = _laid[w.z.id], n = L ? L.addrs.length : 0
            var whole = !L || L.whole
            var t = Geo.dwindle(_fillRect(w.z), n + 1, _tileGapPx(w.z), _tiles[w.z.id] && whole ? _tiles[w.z.id].splits : [])[n]
            return { x: t.x, y: t.y, w: t.w, h: t.h, scale: w.z.scale }
        }
        var r = w.fill ? _fillRect(w.z) : w.max ? _stage(w.z) : w.r
        return r ? { x: r.x, y: r.y, w: r.w, h: r.h, scale: w.z.scale } : null
    }

    // ── Backend events ────────────────────────────────────────────
    // Keyboard focus on a stage window tucks what is out, unless the pointer
    // is on a stash (then focus moved because of something else, like a
    // dialog). Settled a beat late: focus can sweep through several windows.
    property Timer _focusT: Timer {
        interval: 140
        onTriggered: {
            var ev = { type: "stageFocused" }
            if (!root.enabled || root._ptr.where === "on" || !root._movesAny(ev)) return
            root._query(function(st) {
                var a = st.active
                if (st.byAddr[a] && !root.records[a]) root._emit(st, [], root._model.dispatch(ev))
            })
        }
    }

    property Connections _backend: Connections {
        target: Backend
        function onPointer(h, where) { root.pointer(h, where) }
        function onPressed(h) { root.pressed(h) }
        function onReleased() { root.released() }
        function onDragHover(zone, x, y, h, cx, cy, armed) { root._onHover(zone, x, y, h, cx, cy, armed) }
        function onDragIdle() { root._onIdle() }
        function onDropped(d) { root.dropped(d) }
        function onShaken(h) { root.shaken(h) }
        function onHotkey(n) { root.command(n, []) }
        function onCommand(n, args) { root.command(n, args) }
        function onStageWindow(h) { root.stage(h) }
        function onTouchSwipe(dir, dx, dy) { root.swipeAt(dir, dx, dy) }
        // A stash's title changed (the hooks only report stashes).
        function onTitleChanged(h, t) { if (root.enabled && (root.spineTitles || root.badges) && root.records[h]) root._tidySoon() }
        // The taskbar's buttons say something else now (only while badgePolling).
        function onTaskbarBadges(buttons) {
            root.taskbarButtons = root.badgePolling ? buttons || [] : []
            root._tidySoon()
        }
        function onSwap(h) { if (root.enabled && root.records[h]) root._query(function(st) { root._swap(st, h) }) }
        function onForeground(h) {
            if (root.enabled && !root.records[h] && root._ptr.where !== "on") root._focusT.restart()
            if (root._tilingOn() && !root.records[h]) root._tileFocusT.restart()
        }
        // Minimized by its user, or hidden by its app: it leaves the stash,
        // coming back on stage when it is restored (a tile gives its tile
        // back). Maximized: see Fill.
        function onMinimized(h) {
            // Windows minimizes windows by itself while monitors come and go:
            // a stash stays a stash, and the relayout shows it again (_emit).
            if (root._settling() && root.records[h]) { root._dbg("minimized", h, "while monitors change: still a stash"); return }
            root._untile(h); root._release(h, "min")
        }
        function onTileResizing(h, x, y, w, ht) { root._onTileResizing(h, x, y, w, ht) }
        function onMaximized(h) { if (!root._opening[h]) root._onMaximized(h) }
        function onPicked(h, restored) { root._onPicked(h, restored) }
        function onWindowOpened(h, x, y) { root._onOpened(h, x, y) }
        function onMonitorChanged(h) { root._onMonitorChanged(h) }
        function onDialogOpened(h, owner, x, y) { root._onDialog(h, owner, x, y) }
        function onWindowGone(h, destroyed) {
            root._untile(h)
            if (!root.records[h]) return
            if (destroyed) { root._model.remove([h]); root._tidySoon(); Backend.resetPointer() }
            else root._release(h, "hidden")
        }
        function onFullscreen(m) { root._onFullscreen(m) }
        // A stash's app name or colour came after the spines were drawn.
        function onAppsResolved() { root._tidySoon() }
        function onDisplaysChanging() {
            root._dbg("displays changing: main windows held")
            root._settleFor(3000)
        }
        function onDisplaysChanged() {
            root._dbg("displays changed:", (Backend.monitors || []).map(function(m) { return m.id }).join(" "),
                      root.enabled ? "" : "(off)")
            root._settleFor(2000)
            if (root.enabled) root._relayoutSoon()
        }
    }

    // The window with the keyboard came to lie on another monitor without
    // being dragged there (Win+Shift+Arrow): a main window takes the stage
    // it arrives on, filling it, as one dropped there does. What lay there
    // goes to the stash and the stage it left is empty. A window that owned
    // no stage owns none there either. With tiling it joins the tiling
    // there (_tileFocused). A stash is tuck's and goes back to its place.
    // Not while monitors are coming or going: then Windows is moving
    // everything, and _relayout sorts it out (_relayoutSoon forgets these).
    //
    // Looked at a beat after the hook says so (`_shifted`: the stage it
    // owned when it went, kept its own meanwhile, see _syncMains), not in
    // the same breath: Windows is still at it then, and the window can be
    // cloaked or on its way, which is no window to give a stage to. One
    // still cloaked is looked at again, a few times. And as some apps place
    // their window once more after it has changed monitor (Chromium), the
    // fill is checked afterwards as a new window's is (_recheckOpened).
    property var _shifted: ({})
    property Timer _shiftT: Timer {
        interval: 150
        onTriggered: if (root.enabled) root._query(function(st) { root._settleShifted(st) })
    }
    function _onMonitorChanged(h) {
        var why = !enabled ? "off" : (dragging && dragAddr === h) ? "in the hand" : (_settling() || _relayoutT.running) ? "monitors changing" : ""
        if (why) { _dbg("monitor changed", h, "left:", why); return }
        if (!records[h] && _tilingOn()) { _dbg("monitor changed", h, "tiling"); _tileLooks = 8; _tileFocusT.restart(); return }
        var was = _shifted[h] ? _shifted[h].from : ""
        for (var m in _mains) if (!was && _mains[m] === h) was = m
        if (!was && !records[h]) { _dbg("monitor changed", h, "left: it owns no stage"); return }
        _dbg("monitor changed", h, records[h] ? "a stash" : "main window of " + was)
        _shifted[h] = { from: was, left: 8 }
        _shiftT.restart()
    }
    function _settleShifted(st) {
        var again = false, back = false
        for (var h in _shifted) {
            var p = _shifted[h], c = st.byAddr[h]
            if (c && c.cloaked && !c.minimized && --p.left > 0) { again = true; continue }
            delete _shifted[h]
            if (records[h]) { _dbg("monitor settled", h, "a stash: back to its place"); back = true; continue }
            var z = c ? zones[c.monitor] : null
            var why = !c ? "gone" : c.minimized ? "minimized" : (dragging && dragAddr === h) ? "in the hand"
                    : _tilingOn() ? "tiling" : _mains[p.from] !== h ? "no main window any more"
                    : !zones[p.from] ? "its monitor went" : !z ? "tuck is off there"
                    : z.id === p.from ? "on its own stage" : !_canMain(c) ? "it can't own a stage" : ""
            if (why) { _dbg("monitor settled", h, "left:", why); continue }
            _dbg("monitor settled", h, p.from, "to", z.id)
            _takeStage(st, c, z, true)                 // at once: it has just jumped there
            var f = _fills[h]
            if (c.resizable && f && f.mon === z.id) {
                _placed[h] = { z: z.id, at: f.at, left: 2, fill: true }
                _recheckT.restart()
            }
        }
        // One left on another monitor owns its old stage no more, from now.
        _syncMains(st)
        if (back) _emit(st, [], null)
        if (again) _shiftT.restart()
    }

    // Picked in Windows' own switchers (its taskbar button, Alt+Tab, Task
    // View), where the rail has no say: a stash comes onto the stage as a
    // click on it in the rail brings it (present), instead of only getting
    // the keyboard where it hangs; any other normal window takes its stage
    // (_picked), one that was minimized filling it, as a new one opens.
    function _onPicked(h, restored) {
        _dbg("picked", h, restored ? "restored" : "")
        if (!enabled) return
        _forgetHome(h)
        if (records[h]) {
            // Where it is going: the middle of its stage (carryPointer).
            var pz = zones[records[h].monitor]
            if (pz) { var PS = _stage(pz); Backend.carryPointer(h, Math.round(PS.x + PS.w / 2), Math.round(PS.y + PS.h / 2)) }
            present(h)
            return
        }
        if (!restored && _tilingOn()) return
        _query(function(st) { root._picked(st, h, restored) })
    }

    function _release(h, keep) {
        if (!enabled || !records[h]) return
        _query(function(st) {
            _send(_unstashOps(st, [h], null, keep))
            _model.remove([h])
            _tidySoon()
            Backend.resetPointer()
        })
    }

    // Hotkeys, the tray and `tuck-win.exe <command>` all land here.
    function command(name, args) {
        _dbg("command", name, args.join(" "))
        switch (name) {
        case "left":
        case "right":      return stashActive(name, args[0])
        case "unstash":    return unstashActive(args[0])
        case "swipe":      return swipeAt(args[0], args[1], args[2])
        case "others":     return stashOthersOfActive(args[0])
        case "swap":       return swapActive(args[0])
        case "tileLeft":   return moveFocusedTile("left")
        case "tileRight":  return moveFocusedTile("right")
        case "tileUp":     return moveFocusedTile("up")
        case "tileDown":   return moveFocusedTile("down")
        case "restoreAll": return restoreAll()
        case "rescue":     return rescue()
        case "toggle":     setEnabled(!enabled); return "ok"
        case "enable":     setEnabled(args[0] === "1" || args[0] === "true" || args[0] === "on"); return "ok"
        case "set":        setValue(args[0], args[1]); return "ok"
        case "forgetSizes": return forgetSizes()
        case "status":     Backend.writeJson("status.json", status()); return "ok"
        case "settings":   Backend.showSettings(); return "ok"
        case "quit":       Backend.quit(); return "ok"
        }
        console.warn("[stash] unknown command", name)
        return "unknown"
    }

    // Coalesce bursts (a display change's event storm) into one pass.
    property Timer _relayoutT: Timer {
        interval: 120
        onTriggered: if (root.enabled) root._query(function(st) {
            root._applyTopBar()
            root._applyGutters()
            root._pushTracking()
            root._relayout(st)
        })
    }
    function _relayoutSoon() { _shifted = ({}); _relayoutT.restart() }
    // Monitors coming or going (Backend's displaysChanging, displaysChanged):
    // for a while Windows moves windows about by itself, and none of that is a
    // window going anywhere. Meanwhile each stage keeps its main window,
    // whatever monitor Windows has it on (_syncMains), a window Windows
    // moves takes no stage (_onMonitorChanged), and _relayout and the
    // resettle after it put the main windows back (_mainsHome).
    property double _settleUntil: 0
    function _settleFor(ms) { _settleUntil = Math.max(_settleUntil, Date.now() + ms) }
    function _settling() { return Date.now() < _settleUntil }

    // ── The channel to Windows ────────────────────────────────────
    // A snapshot is synchronous and cheap (one EnumWindows), so every handler
    // takes a fresh one and runs to the end; there is no queue to keep in order.
    function _query(cb) {
        var raw = Backend.snapshot()
        var by = {}
        for (var i = 0; i < raw.clients.length; i++) by[raw.clients[i].addr] = raw.clients[i]
        var st = { clients: raw.clients, byAddr: by, monitors: raw.monitors, active: raw.active }
        if (_legacySizes && _loaded) _convertLegacy(st)
        if (enabled) {
            // Zones follow the work area, which can move without an event
            // reaching us first (a taskbar resized, an app's AppBar).
            var before = _zoneSig
            _computeZones(st)
            if (before !== "" && before !== _zoneSig) {
                _dbg("zones changed:", Object.keys(zones).join(" "), "monitors:", Object.keys(_monById).join(" "))
                _relayoutSoon()
            }
            _sync(st)
            _syncMains(st)
        }
        try { cb(st) } catch (e) { console.warn("[stash]", e, e.stack) }
        _saveFills(st)
        _saveTiles(st)
    }

    // ── Persistence ───────────────────────────────────────────────
    // Settings here; records in the model's own file (they change on every
    // stash). The settings file can be edited by hand while we run.
    property bool _loaded: false
    property int  _pendingLoads: 4          // settings, records, fills, tiles
    function _loadDone() {
        if (--_pendingLoads > 0) return
        _loaded = true
        _boot()
    }

    // An older file comes in through Settings.migrate. Its remembered sizes
    // (gutter units) wait in _legacySizes for a snapshot to convert them
    // with (_convertLegacy); then the file is written again in today's form.
    property var  _legacySizes: null
    property bool _migrated: false
    function _readSettings(d) {
        if (!d) return
        var m = Settings.migrate(d), n = m.settings
        for (var k in Settings.SPEC) {
            var v = Settings.valid(k, n[k])
            if (v !== undefined && root[k] !== v) root[k] = v
        }
        if (Array.isArray(n.exclude)) exclude = n.exclude
        var bc = Settings.borderColors(n.borderColors)
        if (bc !== undefined && JSON.stringify(bc) !== JSON.stringify(borderColors)) borderColors = bc
        var dm = Settings.monitorKeys(n.disabledMonitors)
        if (dm !== undefined && !Settings.sameMonitors(dm, disabledMonitors)) disabledMonitors = dm
        var sd = Settings.monitorSides(n.monitorSides)
        if (sd !== undefined && !Settings.sameSides(sd, monitorSides)) monitorSides = sd
        var hk = Settings.hotkeys(n.hotkeys)
        if (hk !== undefined && !Settings.sameHotkeys(hk, hotkeys)) { hotkeys = hk; _pushHotkeys() }
        if (n.sizeShares !== undefined) sizeMemory = Settings.shares(n.sizeShares)
        if (n.sizesByScreen !== undefined) sizeByScreen = Settings.sizesByScreen(n.sizesByScreen)
        if (m.legacySizes) _legacySizes = m.legacySizes
        if (m.legacySizes || JSON.stringify(n) !== JSON.stringify(d)) _migrated = true
    }
    // The old sizes were multiples of the primary's ratio x usable width
    // (the gutter before the cap, and the unit on a compact screen alike);
    // as shares of its usable area they mean the same size. Shares already
    // remembered win.
    function _convertLegacy(st) {
        var p = _primaryOf(st.monitors)
        if (!p) return
        var u = Geo.usable(p)
        var conv = Settings.convertSizes(_legacySizes, Math.round(ratio * u.uw), u.uw, u.uh)
        _legacySizes = null
        sizeMemory = Object.assign({}, conv, sizeMemory)
        _save()
    }

    property StateFile _store: StateFile {
        name: "settings.json"
        watch: true
        onLoaded: (d) => {
            if (d && d.enabled !== undefined) root.enabled = !!d.enabled
            // A first start (no file at all, not an unreadable one): the
            // mode comes on, as someone who just installed it expects, and
            // the file is written.
            if (!Backend.hasJson("settings.json")) { root.enabled = true; root._migrated = true }
            root._readSettings(d)
            root._loadDone()
        }
        // Edited by hand: take it, then lay out again (or switch).
        onChangedOutside: (d) => {
            var held = root.clickHold
            root._readSettings(d)
            if (d.enabled !== undefined && !!d.enabled !== root.enabled) root.setEnabled(!!d.enabled)
            else if (root.enabled) {
                if (held && !root.clickHold) root.released()
                Backend.suppressTaskbar(root.hideTaskbar)
                root._pushTracking()
                root._applyTopBar()
                root._relayoutSoon()
            }
        }
    }

    // The fills of the last run: addr -> { exe, rect, at }, until _enable
    // adopts what still fills the stage.
    property var _savedFills: ({})
    property StateFile _fillStore: StateFile {
        name: "stage-fills.json"
        onLoaded: (d) => {
            if (d && typeof d === "object" && !Array.isArray(d)) root._savedFills = d
            root._loadDone()
        }
    }

    // On startup: pick up where the last run left off, or, if the mode is
    // off but the records still name live windows (a crash, or switched off
    // while we were down), put them back.
    function _boot() {
        _tray()
        _pushHotkeys()
        if (_migrated) { _migrated = false; _save() }
        _query(function(st) {
            if (enabled) { _enable(st); return }
            Backend.suppressSnap(false)          // a crash left Snap off
            Backend.suppressTaskbar(false)       // ... or the taskbar hidden
            _adopt(st)
            if (count > 0) _unstash(st, Object.keys(records), null)
        })
    }

    function _save() {
        if (!_loaded) return
        var d = { enabled: enabled }
        for (var k in Settings.SPEC) d[k] = root[k]
        d.exclude = exclude
        d.borderColors = borderColors
        d.disabledMonitors = disabledMonitors
        d.monitorSides = monitorSides
        d.hotkeys = hotkeys
        d.sizeShares = sizeMemory
        d.sizesByScreen = sizeByScreen
        if (_legacySizes) d.sizes = _legacySizes      // not converted yet: kept as they were
        _store.save(d)
    }
}
