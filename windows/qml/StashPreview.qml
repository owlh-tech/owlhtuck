pragma ComponentBehavior: Bound
import QtQuick
import "StashGeometry.js" as Geo
import "Poses.js" as Poses

// The settings window's preview: your own monitors, one to one, each laid
// out as tuck would lay it out with the settings as they stand in the
// window, applied or not. Every connected monitor is drawn where it sits,
// at its relative size (as the Monitors page draws them), with its name;
// on each one the stage, the gutters it has, the line around the stage,
// the rail and the taskbar where they are. A monitor tuck is off on is
// drawn plain and says so. The windows stashed now are drawn in their
// piles, by app name and colour, where Apply would leave them; with
// nothing stashed, example windows stand in and the line under the preview
// says so. Nothing on the desktop moves until Apply.
//
// The stashes run the shell's own pose machine (Poses.js): rest the pointer
// on one and it peeks out, go to the stage and they tuck, click one and it
// stays out (until the button comes up, or with "Keep a stash out after a
// click" until a click somewhere else), on the real curve and animation
// time.
//
// Everything is laid out by the shell's own geometry (StashGeometry) in
// Windows' physical virtual-screen px, as StashService does it, and scaled
// to fit.
Item {
    id: pv
    // Every setting by its key (Settings.SPEC), as the page shows them.
    required property var values
    // Backend.monitors: { id, key, label, x, y, w, h, work, base, dpi,
    // primary }. Empty in a test: one plain screen then, so there is
    // something to lay out.
    property var monitors: []
    // The monitors without tuck and the gutters of single monitors, as the
    // window has them (they are kept apart from Settings.SPEC).
    property var disabled: []
    property var monitorSides: ({})
    // The windows stashed now (StashService.previewStashes).
    property var stashes: []
    // Explorer's taskbars (Backend.taskbars).
    property var taskbars: []
    // What the shell runs with now, to tell what of each monitor's work
    // area is the rail's and the taskbar's: { enabled, rail, railPosition,
    // hideTaskbar, zones: [monitor id] }.
    property var applied: ({})

    function px(v) { return Math.round(v * Theme.appScale) }

    // Stand-ins when nothing is stashed. Two of them have a size you gave
    // their app, as on the Mac. The main monitor gets all five, any other
    // the three marked `few`.
    readonly property var examples: [
        { name: "Outlook",  side: "left",  y: 0.22, color: "#0f6cbd", size: null, few: true },
        { name: qsTr("Calendar"), side: "left",  y: 0.58, color: "#c4314b", size: { fw: 0.22, fh: 0.30 }, few: false },
        { name: "Spotify",  side: "left",  y: 0.86, color: "#1db954", size: null, few: true },
        { name: "Teams",    side: "right", y: 0.30, color: "#5b5fc7", size: { fw: 0.24, fh: 0.36 }, few: true },
        { name: qsTr("Notepad"),  side: "right", y: 0.74, color: "#c08b00", size: null, few: false }
    ]
    readonly property var _fallback: [{ id: "screen", key: "screen", label: qsTr("This screen"), primary: true,
                                        x: 0, y: 0, w: 2560, h: 1440, dpi: 96 }]

    // Every monitor as these settings lay it out, and every stash's rest
    // spot, as StashService works them out:
    // { r (zonesFor's answer), screens: [{ m, id, key, label, scale, z (its
    // zone, null without tuck), stage, hair, fill, rail, taskbar (rects, or
    // null), recs }], main (the main zone's screen), recs: [{ addr, name,
    // color, example, monitor, side, rest, z, scaled }], real, bounds }.
    readonly property var layout: {
        var v = values, ms = monitors && monitors.length ? monitors : _fallback
        var a = applied || {}, nowZones = a.zones || [], jit = v.jitter || 0
        var off = disabled || []
        var on = Geo.enabledMonitors(ms, off).map(function(m) { return m.id })
        var primary = null, i
        for (i = 0; i < ms.length && !primary; i++) if (ms[i].primary) primary = ms[i]
        primary = primary || ms[0]
        var dpi = primary.dpi || 96, s = dpi / 96
        function q(x) { return Math.round(x * s) }
        var bars = {}
        for (i = 0; i < (taskbars || []).length; i++) bars[taskbars[i].monitor] = taskbars[i]

        // Each monitor's work area with these settings: what is there now,
        // less the rail's strip and the taskbar as they are now, plus both
        // as the window has them. What is left over is another program's
        // bar, which stays.
        var laid = [], info = {}
        for (i = 0; i < ms.length; i++) {
            var m = ms[i], sc = (m.dpi || dpi) / 96
            var b0 = m.base || m.work || { x: m.x, y: m.y, w: m.w, h: m.h }
            var ins = { top: b0.y - m.y, bottom: m.y + m.h - b0.y - b0.h, left: b0.x - m.x, right: m.x + m.w - b0.x - b0.w }
            var strip = Math.round(Theme.railGap * sc) + Math.round(Theme.railHeight * sc) + Math.round(2 * sc)
            if (a.enabled && a.rail && nowZones.indexOf(m.id) >= 0) ins[a.railPosition === "bottom" ? "bottom" : "top"] -= strip
            var tb = bars[m.id] || null, room = !!tb && !!tb.reserves && tb.size > 0
            if (room && !(a.enabled && a.hideTaskbar)) ins[tb.edge] -= tb.size
            for (var e in ins) ins[e] = Math.max(0, ins[e])
            var bar = null
            if (room && !v.hideTaskbar) {
                bar = tb.edge === "top" ? { x: m.x, y: m.y, w: m.w, h: tb.size }
                    : tb.edge === "left" ? { x: m.x, y: m.y, w: tb.size, h: m.h }
                    : tb.edge === "right" ? { x: m.x + m.w - tb.size, y: m.y, w: tb.size, h: m.h }
                    : { x: m.x, y: m.y + m.h - tb.size, w: m.w, h: tb.size }
                ins[tb.edge] += tb.size
            }
            var railAt = null
            if (v.rail && on.indexOf(m.id) >= 0) {
                var low = v.railPosition === "bottom", gap = Math.round(Theme.railGap * sc), rh = Math.round(Theme.railHeight * sc)
                railAt = low ? m.y + m.h - ins.bottom - gap - rh : m.y + ins.top + gap
                ins[low ? "bottom" : "top"] += strip
            }
            var area = { x: m.x + ins.left, y: m.y + ins.top,
                         w: Math.max(1, m.w - ins.left - ins.right), h: Math.max(1, m.h - ins.top - ins.bottom) }
            laid.push(Object.assign({}, m, { work: area, base: area }))
            info[m.id] = { scale: sc, taskbar: bar, railY: railAt, railH: Math.round(Theme.railHeight * sc) }
        }

        // The shell's own numbers (StashService's constants, at the
        // primary's scale), as the Monitors page's drawing uses them.
        var r = Geo.zonesFor(laid, {
            compactMaxWidth: q(2560), stageMargin: q(v.stageMargin), ratio: v.ratio, gutterMin: q(160),
            gutterMax: q(v.gutterMax), sides: v.sides, monitorSides: monitorSides || {},
            minFocusWidth: q(900), inset: q(6), spinePad: q(8), spineW: q(16), castGap: q(3),
            gaps: { t: q(8), r: q(8), b: q(8), l: q(8) }, disabled: off, dpi: dpi
        })
        var zones = r ? r.zones : {}

        // The stashes: the real ones where Apply would leave them (each
        // keeps its size and height, kept inside its zone; one whose side
        // is off goes to the other; one whose monitor loses tuck is put
        // back, so it is no stash here), else the examples.
        var recs = [], real = (stashes || []).length > 0, k, z
        function fits(z, w, h, resizable) {
            return resizable === false ? [w, h]
                 : [Math.min(z.compact ? z.right.x1 - z.left.x0 : z.mw, w), Math.min(z.y1 - z.y0, h)]
        }
        if (real) {
            for (i = 0; i < stashes.length; i++) {
                var st = stashes[i]
                z = zones[st.monitor]
                if (!z || !(z.leftOn || z.rightOn)) continue
                var sd = st.side === "right" ? "right" : "left"
                if (!(sd === "left" ? z.leftOn : z.rightOn)) sd = z.leftOn ? "left" : "right"
                var wh = fits(z, st.w, st.h, st.resizable), keep = st.scaled ? Geo.keepIn({ scaled: true }, z) : 0
                recs.push({ addr: st.addr, name: st.name || qsTr("Window"), color: st.color || "#808080", example: false,
                            monitor: z.id, side: sd, z: i, seq: st.seq || i, scaled: !!st.scaled,
                            rest: { x: Geo.pileX(z, sd, st.addr, wh[0], jit, keep), y: Geo.restY(z, wh[1], st.y), w: wh[0], h: wh[1] } })
            }
        } else {
            for (k in zones) {
                z = zones[k]
                if (!(z.leftOn || z.rightOn)) continue
                var memory = {}, zsc = z.scale || 1
                for (i = 0; i < examples.length; i++) {
                    var ex = examples[i], side = ex.side
                    if (z.id !== r.mainId && !ex.few) continue
                    if (side === "left" && !z.leftOn) side = "right"
                    if (side === "right" && !z.rightOn) side = "left"
                    if (ex.size) memory[ex.name] = ex.size
                    var size = Geo.arrivalSize(z, z.compact, ex.name, memory,
                                               { defaultWidth: v.defaultWidth, defaultHeight: v.defaultHeight,
                                                 minHeight: Math.round(v.minHeight * zsc) })
                    var cy = z.y0 + ex.y * (z.y1 - z.y0), addr = z.id + ":" + ex.name
                    recs.push({ addr: addr, name: ex.name, color: ex.color, example: true, monitor: z.id, side: side,
                                z: i, seq: i, scaled: false,
                                rest: { x: Geo.pileX(z, side, addr, size[0], jit), y: Geo.restY(z, size[1], cy - size[1] / 2),
                                        w: size[0], h: size[1] } })
                }
            }
        }
        // Each side of each monitor a pile, as StashService._pile lays
        // them out: the order of their heights, the one lowest down in
        // front.
        var by = {}, groups = {}
        for (i = 0; i < recs.length; i++) {
            by[recs[i].addr] = recs[i]
            var g = recs[i].monitor + "|" + recs[i].side
            if (!groups[g]) groups[g] = []
            groups[g].push({ addr: recs[i].addr, y: recs[i].rest.y, h: recs[i].rest.h, seq: recs[i].seq })
        }
        for (var gk in groups) {
            var gz = zones[by[groups[gk][0].addr].monitor]
            var piled = Geo.pile(gz, groups[gk], Math.round(150 * (gz.scale || 1)))
            for (var d = 0; d < piled.length; d++) { by[piled[d].addr].rest.y = piled[d].y; by[piled[d].addr].z = d }
        }

        var screens = [], main = null
        var x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity
        for (i = 0; i < laid.length; i++) {
            var lm = laid[i], inf = info[lm.id]
            z = zones[lm.id] || null
            var scr = { m: lm, id: lm.id, key: lm.key || lm.id, label: lm.label || lm.name || lm.id, scale: inf.scale,
                        z: z, stage: null, hair: null, fill: null, rail: null, taskbar: inf.taskbar, recs: [] }
            if (z) {
                // The stage (StashService._stage), its hairline and a
                // window filling it.
                var f = Math.round(3 * inf.scale)
                scr.stage = { x: z.fl - z.inset, y: z.uy, w: z.fr - z.fl + 2 * z.inset, h: z.y1 + z.gap - z.uy }
                scr.hair = { x: z.fl, y: z.uy + z.inset, w: z.fr - z.fl, h: scr.stage.h - 2 * z.inset }
                scr.fill = { x: scr.hair.x + f, y: scr.hair.y + f, w: scr.hair.w - 2 * f, h: scr.hair.h - 2 * f }
                if (inf.railY !== null) scr.rail = { x: z.fl, y: inf.railY, w: z.fr - z.fl, h: inf.railH }
                scr.recs = recs.filter(function(c) { return c.monitor === z.id })
                if (z.id === r.mainId) main = scr
            }
            screens.push(scr)
            x0 = Math.min(x0, lm.x); y0 = Math.min(y0, lm.y)
            x1 = Math.max(x1, lm.x + lm.w); y1 = Math.max(y1, lm.y + lm.h)
        }
        return { r: r, screens: screens, main: main, recs: recs, real: real,
                 bounds: { x: x0, y: y0, w: Math.max(1, x1 - x0), h: Math.max(1, y1 - y0) } }
    }
    function screenOf(id) {
        for (var i = 0; i < layout.screens.length; i++) if (layout.screens[i].id === id) return layout.screens[i]
        return null
    }

    // ── Poses ──────────────────────────────────────────────────────
    // addr -> pose, run through the shell's pose machine. The pointer's
    // events are sent as the service sends them: enter (on a stash),
    // leaveStage, leaveEdge, press / pressOut, release (the button up, only
    // without click-hold).
    property var poses: ({})
    property string front: ""          // the last stash the pointer took: on top
    property string _region: ""
    // A move the pointer caused runs on the shell's curve and time; one a
    // setting caused is quick, so a slider stays responsive.
    property bool _byPointer: false

    // Preview px per physical px: as wide as the card, at most 300 high.
    readonly property real scale: Math.max(0.0001, Math.min((col.width - 2) / layout.bounds.w, px(300) / layout.bounds.h))
    // Untouched, the pointer is on your work: the stashes are tucked.
    function poseOf(rec) { return poses[rec.addr] || "tucked" }
    function _isOut(pose) { return pose === "peek" || pose === "held" }
    function event(ev) {
        var n = {}
        for (var i = 0; i < layout.recs.length; i++) {
            var a = layout.recs[i].addr
            n[a] = Poses.next(poses[a] || "tucked", ev, a)
        }
        poses = n
        _byPointer = true
    }
    // A new layout puts them back the way they rest when you aren't
    // looking: tucked, unless one is held out.
    onLayoutChanged: { event({ type: "zonesChanged" }); event({ type: "leaveStage" }); _byPointer = false }
    // Click-hold switched off: a stash held out goes back, as in the shell.
    readonly property bool _hold: !!values.clickHold
    on_HoldChanged: if (!_hold) event({ type: "release" })

    // Where a stash is drawn for its pose (physical px). In a gutter on an
    // edge shared with another monitor the shell shows a stash at rest as
    // its strip only (Geo.restClip): the window's far end, up against that
    // edge. Drawn here as the window hanging off the edge, which the
    // monitor's own picture cuts off: the same strip.
    function rectOf(rec) {
        var scr = screenOf(rec.monitor)
        if (!scr || !scr.z) return { x: 0, y: 0, w: 0, h: 0 }
        var p = Geo.place({ addr: rec.addr, side: rec.side, rest: rec.rest, pose: poseOf(rec), scaled: rec.scaled },
                          scr.z, values.jitter || 0)
        if (!p.clip) return p
        return { x: rec.side === "left" ? p.x + p.clip.r - p.w : p.x + p.clip.l, y: p.y, w: p.w, h: p.h }
    }
    function zOf(rec) { return _isOut(poseOf(rec)) ? (rec.addr === front ? 101 : 100) : rec.z }
    // A point of the drawing (preview px) on the desktop (physical px).
    function _at(x, y) { return { x: layout.bounds.x + x / scale, y: layout.bounds.y + y / scale } }
    function _screenAt(p) {
        for (var i = 0; i < layout.screens.length; i++) {
            var m = layout.screens[i].m
            if (p.x >= m.x && p.x < m.x + m.w && p.y >= m.y && p.y < m.y + m.h) return layout.screens[i]
        }
        return null
    }
    function hitAt(x, y) {
        var p = _at(x, y), scr = _screenAt(p)
        if (!scr) return ""
        var order = scr.recs.slice().sort(function(a, b) { return pv.zOf(b) - pv.zOf(a) })
        for (var i = 0; i < order.length; i++) {
            var q = rectOf(order[i])
            if (p.x >= q.x && p.x < q.x + q.w && p.y >= q.y && p.y < q.y + q.h) return order[i].addr
        }
        return ""
    }
    function pointAt(x, y, again) {
        var hit = hitAt(x, y), p = _at(x, y), scr = _screenAt(p)
        var region = hit ? "s:" + hit
                   : scr && scr.hair && p.x >= scr.hair.x && p.x < scr.hair.x + scr.hair.w ? "stage:" + scr.id : "edge"
        if (region === _region && !again) return
        _region = region
        if (hit) { if (!_isOut(poses[hit])) front = hit; event({ type: "enter", target: hit }) }
        else event({ type: region === "edge" ? "leaveEdge" : "leaveStage" })
    }
    function pressAt(x, y) {
        var hit = hitAt(x, y)
        if (hit) { front = hit; event({ type: "press", target: hit }) }
        else event({ type: "pressOut" })
        pointAt(x, y, true)
    }
    function releaseAt(x, y) {
        if (values.clickHold) return
        event({ type: "release" })
        pointAt(x, y, true)
    }

    implicitHeight: col.implicitHeight + 2 * px(16)

    // A card, like the rows under it.
    Rectangle {
        anchors.fill: parent
        radius: pv.px(Theme.radiusControl)
        color: Theme.app.cardFill
        border.width: 1
        border.color: Theme.app.cardStroke
    }

    Column {
        id: col
        x: pv.px(16)
        y: pv.px(16)
        width: pv.width - 2 * pv.px(16)
        spacing: pv.px(12)

        // What it is, in one line.
        Text {
            objectName: "previewCaption"
            width: parent.width
            text: qsTr("A preview of your screens with these settings. Nothing changes until you click Apply.")
            wrapMode: Text.Wrap
            font.family: Theme.fontSans
            font.pixelSize: pv.px(14)
            color: Theme.app.winText
        }

        // The monitors, where they sit, centred in the card.
        Item {
            id: desk
            objectName: "previewDesk"
            width: col.width
            height: Math.round(pv.layout.bounds.h * pv.scale)
            Accessible.role: Accessible.Graphic
            Accessible.name: qsTr("Preview of your screens")

            Item {
                id: arr
                width: Math.round(pv.layout.bounds.w * pv.scale)
                height: parent.height
                x: Math.round((desk.width - width) / 2)

                Repeater {
                    model: pv.layout.screens
                    Item {
                        id: mon
                        objectName: "previewMonitor"
                        required property var modelData
                        readonly property var scr: modelData
                        readonly property real k: pv.scale
                        readonly property bool on: scr.z !== null
                        // How large the windows' parts are drawn here.
                        readonly property real u: Math.max(0.6, Math.min(1, k * scr.scale / (0.16 * Theme.appScale)))
                        function lx(v) { return (v - scr.m.x) * k }
                        function ly(v) { return (v - scr.m.y) * k }
                        x: Math.round((scr.m.x - pv.layout.bounds.x) * k)
                        y: Math.round((scr.m.y - pv.layout.bounds.y) * k)
                        width: Math.round(scr.m.w * k)
                        height: Math.round(scr.m.h * k)
                        clip: true

                        Wallpaper { anchors.fill: parent; opacity: mon.on ? 1 : 0.35 }

                        // The hairline, and a window filling the stage inside it.
                        Rectangle {
                            visible: mon.on && pv.values.hairline !== false
                            readonly property var r: mon.scr.hair || { x: 0, y: 0, w: 0, h: 0 }
                            x: mon.lx(r.x); y: mon.ly(r.y)
                            width: r.w * mon.k; height: r.h * mon.k
                            radius: Theme.radiusHairline * mon.scr.scale * mon.k
                            color: "transparent"
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, Theme.app.light ? 0.75 : 0.35)
                        }
                        PreviewWindow {
                            visible: mon.on
                            readonly property var r: mon.scr.fill || { x: 0, y: 0, w: 0, h: 0 }
                            x: mon.lx(r.x); y: mon.ly(r.y)
                            width: r.w * mon.k; height: r.h * mon.k
                            u: mon.u
                            tint: Theme.app.accent
                            title: qsTr("Your work")
                            stage: true
                        }

                        Repeater {
                            model: mon.scr.recs
                            PreviewWindow {
                                id: win
                                objectName: "previewStash"
                                required property var modelData
                                readonly property var r: pv.rectOf(modelData)
                                readonly property int dur: !Theme.appMotion ? 0 : pv._byPointer ? pv.values.motionMs : 200
                                z: 10 + pv.zOf(modelData)
                                x: mon.lx(r.x); y: mon.ly(r.y)
                                width: r.w * mon.k; height: r.h * mon.k
                                u: mon.u
                                tint: modelData.color
                                title: modelData.name
                                titleRight: modelData.side === "left"
                                out: pv._isOut(pv.poseOf(modelData))
                                held: pv.poseOf(modelData) === "held"
                                Behavior on x { NumberAnimation { duration: win.dur; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.stashCurve } }
                                Behavior on y { NumberAnimation { duration: win.dur; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.stashCurve } }
                            }
                        }

                        // The monitor's name: on the stage, or with a line
                        // saying tuck is off here.
                        Rectangle {
                            id: tag
                            objectName: "previewName"
                            z: 5
                            readonly property var st: mon.scr.fill
                            readonly property real room: (mon.on && st ? st.w * mon.k : mon.width) - pv.px(12)
                            visible: room > pv.px(24)
                            x: Math.round((mon.on && st ? mon.lx(st.x) + st.w * mon.k / 2 : mon.width / 2) - width / 2)
                            y: Math.round((mon.on && st ? mon.ly(st.y) + st.h * mon.k / 2 : mon.height / 2) - height / 2)
                            width: Math.min(room, Math.max(nameText.implicitWidth, offText.visible ? offText.implicitWidth : 0) + pv.px(16))
                            height: tagCol.implicitHeight + pv.px(8)
                            radius: pv.px(Theme.radiusControl)
                            color: Theme.app.light ? Qt.rgba(1, 1, 1, 0.86) : Qt.rgba(0, 0, 0, 0.62)
                            Column {
                                id: tagCol
                                anchors.centerIn: parent
                                width: tag.width - pv.px(16)
                                Text {
                                    id: nameText
                                    objectName: "previewNameText"
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: mon.scr.label
                                    font.family: Theme.fontSans
                                    font.pixelSize: pv.px(12)
                                    font.weight: Font.DemiBold
                                    color: Theme.app.winText
                                }
                                Text {
                                    id: offText
                                    objectName: "previewOff"
                                    visible: !mon.on
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: qsTr("tuck is off here")
                                    font.family: Theme.fontSans
                                    font.pixelSize: pv.px(11)
                                    color: Theme.app.winTextSecond
                                }
                            }
                        }

                        // The rail across the stage: Start, a few windows, the clock.
                        Rectangle {
                            id: rail
                            objectName: "previewRail"
                            visible: mon.scr.rail !== null
                            readonly property var r: mon.scr.rail || { x: 0, y: 0, w: 0, h: 0 }
                            z: 200
                            x: mon.lx(r.x); y: mon.ly(r.y)
                            width: r.w * mon.k; height: Math.max(4, r.h * mon.k)
                            radius: height / 2
                            color: Theme.app.light ? Qt.rgba(0.98, 0.98, 0.99, 0.82) : Qt.rgba(0.13, 0.13, 0.15, 0.82)
                            border.width: 1
                            border.color: Theme.app.light ? Qt.rgba(0, 0, 0, 0.06) : Qt.rgba(1, 1, 1, 0.08)
                            Row {
                                x: rail.height * 0.4
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: rail.height * 0.25
                                Repeater {
                                    model: ["#0f6cbd", "#c4314b", "#5b5fc7", "#1db954"]
                                    Rectangle {
                                        required property string modelData
                                        width: rail.height * 0.42; height: width
                                        radius: width * 0.3
                                        color: modelData
                                    }
                                }
                            }
                            Rectangle {
                                anchors.right: parent.right
                                anchors.rightMargin: rail.height * 0.45
                                anchors.verticalCenter: parent.verticalCenter
                                width: rail.height * 1.2; height: Math.max(1, rail.height * 0.16)
                                radius: height / 2
                                color: Theme.app.winTextSecond
                            }
                        }
                        // The taskbar where it is, unless hidden: centred
                        // icons, as Windows 11's.
                        Rectangle {
                            id: taskbar
                            objectName: "previewTaskbar"
                            visible: mon.scr.taskbar !== null
                            readonly property var r: mon.scr.taskbar || { x: 0, y: 0, w: 0, h: 0 }
                            readonly property bool across: r.w >= r.h
                            readonly property real thick: across ? height : width
                            z: 200
                            x: mon.lx(r.x); y: mon.ly(r.y)
                            width: across ? r.w * mon.k : Math.max(4, r.w * mon.k)
                            height: across ? Math.max(4, r.h * mon.k) : r.h * mon.k
                            color: Theme.app.light ? Qt.rgba(0.95, 0.95, 0.96, 0.88) : Qt.rgba(0.11, 0.11, 0.12, 0.88)
                            Grid {
                                anchors.centerIn: parent
                                columns: taskbar.across ? 5 : 1
                                spacing: taskbar.thick * 0.3
                                Repeater {
                                    model: ["#0078d4", "#f2c811", "#0f6cbd", "#5b5fc7", "#1db954"]
                                    Rectangle {
                                        required property string modelData
                                        width: taskbar.thick * 0.5; height: width
                                        radius: width * 0.25
                                        color: modelData
                                    }
                                }
                            }
                        }

                        // The monitor's own edge: a thin bezel, so two that
                        // touch read as two.
                        Rectangle {
                            anchors.fill: parent
                            z: 400
                            color: "transparent"
                            border.width: pv.px(2)
                            border.color: Theme.app.light ? "#e8e8e8" : "#1b1b1b"
                        }
                        Rectangle {
                            anchors.fill: parent
                            z: 400
                            color: "transparent"
                            border.width: 1
                            border.color: Qt.rgba(0, 0, 0, Theme.app.light ? 0.18 : 0.5)
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    z: 300
                    hoverEnabled: true
                    onPositionChanged: (e) => pv.pointAt(e.x, e.y, false)
                    onPressed: (e) => pv.pressAt(e.x, e.y)
                    onReleased: (e) => pv.releaseAt(e.x, e.y)
                    // Off the preview is back on your work.
                    onExited: { pv._region = ""; pv.event({ type: "leaveStage" }) }
                }
            }
        }

        Text {
            objectName: "previewNote"
            width: parent.width
            // Three sentences, each translated whole.
            text: [pv.layout.real ? qsTr("These are the windows stashed now, at the sizes they have.")
                                  : qsTr("Nothing is stashed now, so these are example windows."),
                   qsTr("Rest the pointer on a stash and it peeks out. Move to the stage and they tuck away."),
                   pv.values.clickHold ? qsTr("Click one and it stays out until you click somewhere else.")
                                       : qsTr("Click one and it stays out while you hold the button.")].join(" ")
            wrapMode: Text.Wrap
            font.family: Theme.fontSans
            font.pixelSize: pv.px(12)
            color: Theme.app.winTextSecond
        }
    }

    // Windows 11's Bloom, roughly: a deep blue field with two soft petals.
    component Wallpaper: Item {
        id: wall
        clip: true
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0; color: Theme.app.light ? "#cfe0f7" : "#0a1633" }
                GradientStop { position: 1; color: Theme.app.light ? "#9cbdf0" : "#122a63" }
            }
        }
        Repeater {
            model: [{ x: 0.30, y: 0.20, w: 0.70, h: 1.15, r: -28, a: "#5b8ef0", b: "#1f4fc4" },
                    { x: 0.42, y: 0.32, w: 0.55, h: 0.95, r: 24, a: "#8fb6ff", b: "#3a6fe0" }]
            Rectangle {
                required property var modelData
                x: wall.width * modelData.x; y: wall.height * modelData.y
                width: wall.width * modelData.w; height: wall.height * modelData.h
                radius: Math.min(width, height) / 2
                rotation: modelData.r
                opacity: Theme.app.light ? 0.55 : 0.75
                gradient: Gradient {
                    GradientStop { position: 0; color: modelData.a }
                    GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0) }
                }
            }
        }
    }

    // A window in the preview, drawn as Windows 11's: rounded corners, a
    // soft shadow, a title bar in the window's own surface with the app's
    // icon, its name and the caption buttons, and some content in the app's
    // colour. `out`: peeking or held, so on top with a deeper shadow; `held`
    // also gets the accent outline, as the window with focus.
    component PreviewWindow: Item {
        id: pw
        property color tint: "gray"
        property string title: ""
        property bool stage: false
        property bool out: false
        property bool held: false
        // A left-side stash shows its right part: its name goes there, by
        // the caption buttons.
        property bool titleRight: false
        // How large its parts are drawn, of their full size: smaller on a
        // monitor drawn small (several of them, side by side).
        property real u: 1
        function d(v) { return Math.max(1, Math.round(pv.px(v) * pw.u)) }
        readonly property bool light: Theme.app.light
        readonly property real r: pw.d(5)
        readonly property real bar: pw.d(13)
        readonly property color surface: light ? "#f9f9f9" : "#272727"
        readonly property color ink: light ? Qt.rgba(0, 0, 0, 0.82) : Qt.rgba(1, 1, 1, 0.86)
        function wash(a) { return Qt.rgba(pw.tint.r, pw.tint.g, pw.tint.b, a) }
        function line(a) { return pw.light ? Qt.rgba(0, 0, 0, a) : Qt.rgba(1, 1, 1, a) }

        // Shadow: a wide faint layer and a tight darker one, lower when out.
        Rectangle {
            x: -pw.d(3); y: (pw.out ? pw.d(4) : pw.d(1)) - pw.d(2)
            width: pw.width + pw.d(6); height: pw.height + pw.d(6)
            radius: pw.r + pw.d(3)
            color: Qt.rgba(0, 0, 0, pw.out ? 0.16 : 0.08)
        }
        Rectangle {
            x: -1; y: pw.out ? pw.d(2) : 1
            width: pw.width + 2; height: pw.height + 1
            radius: pw.r + 1
            color: Qt.rgba(0, 0, 0, pw.out ? 0.22 : 0.14)
        }

        Rectangle {
            anchors.fill: parent
            radius: pw.r
            color: pw.surface
            border.width: 1
            border.color: pw.held ? Theme.app.accent : pw.line(pw.light ? 0.12 : 0.10)
            clip: true

            // Title bar: icon, name, caption buttons.
            Item {
                id: bar
                width: parent.width
                height: pw.bar
                Row {
                    id: name
                    readonly property real room: pw.titleRight ? caps.x - pw.d(10) : caps.x - pw.d(9)
                    x: pw.titleRight ? caps.x - pw.d(6) - width : pw.d(5)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: pw.d(4)
                    Rectangle {
                        id: icon
                        visible: !pw.stage
                        anchors.verticalCenter: parent.verticalCenter
                        width: pw.d(7); height: width
                        radius: pw.d(2)
                        gradient: Gradient {
                            GradientStop { position: 0; color: Qt.lighter(pw.tint, 1.25) }
                            GradientStop { position: 1; color: pw.tint }
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, Math.min(implicitWidth, name.room - (icon.visible ? icon.width + name.spacing : 0)))
                        elide: Text.ElideRight
                        text: pw.title
                        font.family: Theme.fontSans
                        font.pixelSize: Math.max(pv.px(6), pw.d(8))
                        color: pw.ink
                    }
                }
                Row {
                    id: caps
                    anchors.right: parent.right
                    anchors.rightMargin: pw.d(5)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: pw.d(6)
                    Repeater {
                        model: ["", "", ""]
                        Text {
                            required property string modelData
                            text: modelData
                            font.family: Theme.fontIcons
                            font.pixelSize: pw.d(5)
                            color: pw.line(0.6)
                        }
                    }
                }
            }

            // Content: a sidebar when there is room, a header in the app's
            // colour and lines of text.
            Rectangle {
                id: side
                visible: pw.width > pw.d(90)
                x: 1; y: pw.bar
                width: visible ? Math.round(pw.width * 0.26) : 0
                height: pw.height - pw.bar - 1
                color: pw.wash(pw.light ? 0.07 : 0.12)
                Column {
                    x: pw.d(5); y: pw.d(5)
                    spacing: pw.d(4)
                    Repeater {
                        model: [0.75, 0.55, 0.65, 0.45, 0.6]
                        Rectangle {
                            required property real modelData
                            required property int index
                            width: (side.width - pw.d(10)) * modelData
                            height: pw.d(3)
                            radius: height / 2
                            color: index === 0 ? pw.wash(0.7) : pw.line(0.14)
                        }
                    }
                }
            }
            Column {
                id: body
                x: side.x + side.width + pw.d(6)
                y: pw.bar + pw.d(5)
                width: pw.width - x - pw.d(6)
                spacing: pw.d(4)
                Rectangle {
                    width: body.width
                    height: Math.min(pw.d(16), Math.max(pw.d(6), pw.height * 0.14))
                    radius: pw.d(3)
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: pw.wash(pw.stage ? 0.30 : 0.55) }
                        GradientStop { position: 1; color: pw.wash(pw.stage ? 0.10 : 0.25) }
                    }
                }
                Repeater {
                    model: [0.92, 0.78, 0.86, 0.6, 0.9, 0.7, 0.82, 0.5, 0.88, 0.66, 0.8, 0.58]
                    Rectangle {
                        required property real modelData
                        width: body.width * modelData
                        height: pw.d(3)
                        radius: height / 2
                        color: pw.line(0.11)
                    }
                }
            }
        }
    }
}
