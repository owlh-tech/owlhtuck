.pragma library

// Stash Mode geometry. Pure functions only: nothing here reads QML state,
// talks to Hyprland or keeps anything between calls. StashService feeds in a
// zone and a record and gets numbers back.
//
// Copied from tuck (quickshell/services/StashGeometry.js). Windows changes:
// `usable` reads a Win32 monitor (Backend.snapshot), the primary is the one
// Windows calls primary, monitors can be switched off one by one and know
// which of their edges touch another (zonesFor), the rail reserves its strip
// from the work area like the taskbar (so the gutters simply run from the
// top of the work area on every monitor), and the aimed swipes (aimY) take
// 3 fingers, not 4 (Touchpad.h).
//
// Everything is in Windows' physical virtual-screen coordinates. A zone is one
// monitor's stash layout (see zonesFor); a record is one stashed window (see
// StashModel). `rest` is where the window was put: its size and its top
// edge (which the pile spaces out, see pile). Its left edge is always the
// tuck line (pileX), so only the size and height of `rest` count.

// ── Zones ─────────────────────────────────────────────────────────

// A monitor's box and its usable area: the work area minus the taskbar and
// other apps' AppBars, but NOT ours (`base`), so the gutters don't shrink
// the space they are measured from.
function usable(m) {
    var b = m.base || m.work
    return { mx: m.x, my: m.y, mw: m.w, mh: m.h, ux: b.x, uy: b.y, uw: b.w, uh: b.h }
}

// A monitor's stable key (Backend gives one that survives reconnects and
// reboots; an older snapshot has only the runtime id).
function keyOf(m) { return m.key || m.id }

// The monitors tuck runs on: every one whose key isn't in `disabled` (an
// array of keys, or an object keyed by them). If that leaves none (the
// enabled ones were unplugged), the primary counts as enabled, so there is
// always a stage somewhere.
function enabledMonitors(monitors, disabled) {
    var off = {}
    if (Array.isArray(disabled)) for (var i = 0; i < disabled.length; i++) off[disabled[i]] = true
    else if (disabled && typeof disabled === "object") off = disabled
    var out = monitors.filter(function(m) { return !off[keyOf(m)] })
    if (out.length || !monitors.length) return out
    for (var k = 0; k < monitors.length; k++) if (monitors[k].primary) return [monitors[k]]
    return [monitors[0]]
}

// Which of m's edges touch another connected monitor (enabled or not: a
// window hanging over that edge lands on it either way). Left and right:
// the same x with some vertical overlap; top and bottom: the same y with
// some horizontal overlap. Windows lays monitors out edge to edge, so the
// edges are equal, not merely close; a pixel of slack covers rounding.
function innerEdgesOf(m, monitors) {
    var e = { left: false, right: false, top: false, bottom: false }
    for (var i = 0; i < monitors.length; i++) {
        var n = monitors[i]
        if (n === m || n.id === m.id) continue
        var vOverlap = n.y < m.y + m.h && m.y < n.y + n.h
        var hOverlap = n.x < m.x + m.w && m.x < n.x + n.w
        if (vOverlap && Math.abs(n.x + n.w - m.x) <= 1) e.left = true
        if (vOverlap && Math.abs(m.x + m.w - n.x) <= 1) e.right = true
        if (hOverlap && Math.abs(n.y + n.h - m.y) <= 1) e.top = true
        if (hOverlap && Math.abs(m.y + m.h - n.y) <= 1) e.bottom = true
    }
    return e
}

// One zone per ENABLED monitor (see enabledMonitors), each its own stage as
// the spec asks: everything below is judged on that monitor alone.
//
// The gutter width G is `ratio` of the monitor's usable width, kept between
// `gutterMin` and `gutterMax` (px) as on the Mac, so a very wide screen
// doesn't give a third of itself to the gutters. Everything shifts by G, so
// with the mode off the numbers collapse back to the plain layout: hairline
// at `inset` from the usable edge, tiles at the outer gap. Stashed windows
// mirror the tiles about the hairline.
//
// COMPACT SCREENS: a monitor this wide or narrower (usable) can't spare a
// fifth of itself per side, so its focus zone takes all but `stageMargin`
// on each side and stashed windows tuck DEEP, hanging off the edge with
// only a strip (and a spine with their name) showing.
//
// SIDES: `sides` says which gutters a monitor has (both, left or right), and
// `monitorSides` (monitor key -> both | left | right) says so for one
// monitor in its place (sidesOf). A gutter that is off takes no room: the
// stage runs to that edge.
//
// INNER EDGES: an edge that touches another connected monitor (innerEdgesOf).
// Each monitor is laid out as if it were the only one: its gutters, their
// widths and its stage are the same. A gutter on an inner left or right edge
// is CONTAINED (containLeft / containRight): a stash there can't hang off
// the edge as on a free one, where the part hanging off would show on the
// other monitor and Windows would count the window as being there. It stays
// on its own monitor, up against the shared edge (pileX), and is not shown
// there: what shows is a picture of it in its strip (restClip; StashService
// hands that to Backend, which hides the window and draws the picture:
// src/Clips.h). The strip looks and moves as on a free edge: the window's
// far end, sliding out and in. A stash never hangs off an inner top or bottom edge either
// (restY): the corner overhang of the spec is only for free edges.
//
// Sizes in `o` are px at the scale `o.dpi` (the primary's, as StashService
// makes them). A monitor with its own `dpi` has them all taken to its own
// scale (compactMaxWidth, stageMargin, gutterMin, gutterMax, minFocusWidth,
// inset, the gaps and the spine's parts), so a 4K screen at 150 % next to a
// 100 % one is judged as the 2560 px it shows and its hairline sits as far
// in as it looks on the other. The zone keeps what it used: `scale` (its
// dpi / 96, for anything else drawn or reserved on it), `inset`, `gap` (the
// edge gap) and `spineW`, `castGap`.
//
// o: { compactMaxWidth, stageMargin, ratio, gutterMin, gutterMax, sides,
//      monitorSides: { key: sides }, minFocusWidth, inset, spinePad, spineW,
//      castGap, gaps: {t, r, b, l}, disabled: [key], dpi }
// Returns { zones: id -> zone, primaryId, mainId } plus the main zone's
// compact, leftOn, rightOn, narrowFallback, GL and GR (the main zone: the
// primary's, or the first one when the primary is disabled).
function zonesFor(monitors, o) {
    if (!monitors || !monitors.length) return null
    var on = enabledMonitors(monitors, o.disabled)
    var primary = null
    for (var i = 0; i < monitors.length && !primary; i++) if (monitors[i].primary) primary = monitors[i]
    if (!primary) primary = monitors[0]
    var zones = {}, main = null
    for (var k = 0; k < on.length; k++) {
        var m = on[k], u = usable(m)
        var f = m.dpi > 0 && o.dpi > 0 ? m.dpi / o.dpi : 1
        var sc = function(v) { return Math.round(v * f) }
        var inset = sc(o.inset), spineW = sc(o.spineW), castGap = sc(o.castGap)
        var g = { t: sc(o.gaps.t), r: sc(o.gaps.r), b: sc(o.gaps.b), l: sc(o.gaps.l) }
        var tuckOff = sc(o.spinePad) + spineW + castGap
        var compact = u.uw <= o.compactMaxWidth * f
        var G = compact ? Math.round(o.stageMargin * f) : Math.round(o.ratio * u.uw)
        if (!compact && o.gutterMax > 0) G = Math.min(G, Math.round(o.gutterMax * f))
        if (!compact && o.gutterMin > 0) G = Math.max(G, Math.round(o.gutterMin * f))
        var inner = innerEdgesOf(m, monitors)
        var sides = sidesOf(o, m)
        var l = sides !== "right", r = sides !== "left", fb = false
        // Too narrow for both: one gutter goes. The inner one if there is
        // one (the free edge is the plainer place for a stash), else the
        // left, as on one screen.
        if (l && r && u.uw - 2 * G - 2 * inset < o.minFocusWidth * f) {
            if (inner.right && !inner.left) r = false
            else l = false
            fb = true
        }
        var GL = l ? G : 0, GR = r ? G : 0
        var z = {
            id: m.id, name: m.name, key: keyOf(m), label: m.label || m.name || m.id, primary: m === primary,
            scale: (m.dpi || o.dpi || 96) / 96, inset: inset, gap: g.t, spineW: spineW, castGap: castGap,
            mx: u.mx, my: u.my, mw: u.mw, mh: u.mh,
            uy: u.uy,
            uw: u.uw, uh: u.uh,                    // usable size: what stash sizes are shares of
            compact: compact, leftOn: l, rightOn: r, narrowFallback: fb, GL: GL, GR: GR,
            G: G,                                  // a gutter's width here, on or off
            innerLeft: inner.left, innerRight: inner.right, innerTop: inner.top, innerBottom: inner.bottom,
            // A gutter on an inner edge: its stashes stay on this monitor,
            // shown as their strip only. sl / sr: the usable area's edges,
            // where such a stash's outer edge rests.
            containLeft: l && inner.left, containRight: r && inner.right,
            sl: u.ux, sr: u.ux + u.uw,
            fl: u.ux + inset + GL,                 // hairline edges
            fr: u.ux + u.uw - inset - GR,
            // Compact: where a tucked window's inner edge sits, leaving room
            // between it and the hairline for its spine.
            tl: u.ux + inset + GL - tuckOff,
            tr: u.ux + u.uw - inset - GR + tuckOff,
            left:  { x0: u.ux + g.l,                         x1: u.ux + GL + 2 * inset - g.l },
            right: { x0: u.ux + u.uw - GR - 2 * inset + g.r, x1: u.ux + u.uw - g.r },
            y0: u.uy + g.t,
            y1: u.uy + u.uh - g.b
        }
        zones[m.id] = z
        if (z.primary || !main) main = z
    }
    return { zones: zones, primaryId: primary.id, mainId: main.id,
             compact: main.compact, leftOn: main.leftOn, rightOn: main.rightOn,
             narrowFallback: main.narrowFallback, GL: main.GL, GR: main.GR }
}

// Which gutters monitor m has: its own choice (o.monitorSides, by its key)
// if it has one, else the one for every monitor (o.sides).
function sidesOf(o, m) {
    var own = o.monitorSides ? o.monitorSides[keyOf(m)] : undefined
    return own === "both" || own === "left" || own === "right" ? own : o.sides
}

function zoneAt(zones, x, y) {
    for (var k in zones) {
        var z = zones[k]
        if (x >= z.mx && x < z.mx + z.mw && y >= z.my && y < z.my + z.mh) return z
    }
    return null
}

// The zone a window on zone z goes to when it is stashed toward `side`: z
// itself if its gutter there takes stashes, else the nearest zone that way
// (wholly left of z for "left", right of it for "right") whose gutter on
// that side does, by the distance between them; null if there is none.
function sideZone(zones, z, side) {
    if (!z) return null
    if (side === "left" ? z.leftOn : z.rightOn) return z
    var best = null, bd = Infinity
    for (var k in zones) {
        var o = zones[k]
        if (o === z || !(side === "left" ? o.leftOn : o.rightOn)) continue
        var d = side === "left" ? z.mx - (o.mx + o.mw) : o.mx - (z.mx + z.mw)
        if (d < 0 || d >= bd) continue
        best = o; bd = d
    }
    return best
}

// A height y on zone a as the same share of zone b's (between y0 and y1).
function mapY(a, b, y) {
    if (a === b || !a || !b) return y
    var t = (y - a.y0) / Math.max(1, a.y1 - a.y0)
    return Math.round(b.y0 + t * (b.y1 - b.y0))
}

// "left" | "right" | "focus" | "none" for a point, by the gutters of the
// zone it is in (a monitor without tuck, or off every monitor: "none").
function classify(zones, x, y) {
    var z = zoneAt(zones, x, y)
    if (!z) return { zone: null, side: "none" }
    if (z.leftOn && x < z.fl)  return { zone: z, side: "left" }
    if (z.rightOn && x > z.fr) return { zone: z, side: "right" }
    return { zone: z, side: "focus" }
}

// ── Placement ─────────────────────────────────────────────────────

// Stable per window: the same address always gives the same number, so a
// window gets the same spot every time it is stashed.
function hash(s, salt) {
    var h = 2166136261, t = salt + ":" + s
    for (var i = 0; i < t.length; i++) { h ^= t.charCodeAt(i); h = Math.imul(h, 16777619) >>> 0 }
    return h
}
function unitHash(s, salt) { return (hash(s, salt) % 1000) / 999 }

// A side whose stashes must stay on this monitor: a gutter on an inner edge
// (zonesFor's containLeft / containRight).
function contained(z, side) { return side === "left" ? !!z.containLeft : !!z.containRight }

// THE PILE, horizontally: on every screen a stash rests on its side's tuck
// line, hanging off the screen edge with only a strip showing and room for
// its spine between it and the hairline (zonesFor's tl / tr). `jitter` (0
// to 1, a setting) steps each window further out by its own stable amount,
// up to 18 % of the gutter, so the pile can look organic instead of ruled.
// tuckEdge: where a stash's strip ends toward the stage.
var jitterSpan = 0.18
function tuckEdge(z, side, addr, jitter) {
    var sz = z[side]
    var off = jitter > 0 ? Math.round(jitterSpan * jitter * (sz.x1 - sz.x0) * unitHash(addr, "tuck")) : 0
    return side === "left" ? z.tl - off : z.tr + off
}
// On a contained side the window can't hang off the edge: its outer edge
// rests on the usable area's (sl / sr), all of it on this monitor, and
// restClip says how wide its strip is. `keep` (px, optional) holds it that
// far in from the shared edge (keepIn).
function pileX(z, side, addr, w, jitter, keep) {
    if (contained(z, side)) return Math.round(side === "left" ? z.sl + (keep || 0) : z.sr - (keep || 0) - w)
    var e = tuckEdge(z, side, addr, jitter)
    return Math.round(side === "left" ? e - w : e)
}
// The strip of a stash of width w at rest on a contained side: { l, r },
// px across the window from its left edge (as wide as from the shared edge
// to the tuck line, at least `minStrip` px). Null when all of it shows: on
// a free edge, or a window no wider than its strip.
var minStrip = 8
function restClip(z, side, addr, w, jitter, keep) {
    if (!contained(z, side)) return null
    var e = tuckEdge(z, side, addr, jitter), x = pileX(z, side, addr, w, jitter, keep)
    var strip = Math.max(minStrip, Math.round(side === "left" ? e - x : x + w - e))
    if (strip >= w) return null
    return side === "left" ? { l: 0, r: strip } : { l: w - strip, r: w }
}
// A window Windows scales itself (rec.scaled: its program doesn't follow
// each monitor's scale) must not reach over a shared edge at all, not even
// with the invisible frame around it: Windows then gives it another size
// and place altogether (measured: 790 px wide asked for, 1384 got). Such a
// stash stays this far in from the edge, more than that frame is wide. Its
// strip is drawn flush with the edge all the same (StashService._pushClips).
function keepIn(rec, z) { return rec && rec.scaled ? Math.ceil(8 * (z.scale || 1)) : 0 }
// The part of a placed window (place's result) that shows: all of it, or
// its strip when it is clipped.
function shown(p) {
    return p.clip ? { x: p.x + p.clip.l, y: p.y, w: p.clip.r - p.clip.l, h: p.h } : { x: p.x, y: p.y, w: p.w, h: p.h }
}

// Top edge at rest. A stash may hang off the top or bottom (a corner is a
// fine place to keep one) as long as its centre stays inside the zone; only
// a peek brings it fully on screen. Not off an edge that touches another
// monitor (innerTop / innerBottom): there it would hang onto that screen.
// yRange: the top edges a stash of height h may rest at, [lo, hi].
function yRange(z, h) {
    var lo = z.innerTop ? z.y0 : z.y0 - h / 2
    var hi = z.innerBottom ? z.y1 - h : z.y1 - h / 2
    return { lo: lo, hi: Math.max(lo, hi) }
}
function restY(z, h, y) { var r = yRange(z, h); return Math.round(Math.max(r.lo, Math.min(r.hi, y))) }

// A screen size, as sizes are remembered under: the monitor's resolution.
function screenKey(z) { return z.mw + "x" + z.mh }

// An arrival's size: what you last gave its app in the stash on a screen
// this size (sized: key -> { "3440x1440": { w, h } }, px; `keys` its app's
// keys, most specific first, or one key), else the default size (o:
// { defaultWidth, defaultHeight, minHeight }), at most half the width and
// 90 % of the height. A size you gave is kept whatever its share: capped,
// a stash wider than half the screen came back narrower every time.
// `memory` is what was remembered before sizes were kept per screen size
// (key -> { fw, fh }, shares of the usable width and height): it counts
// for an app until a size is given on this screen size.
var maxShareW = 0.50, maxShareH = 0.90
function rememberedPx(sized, keys, screen) {
    if (!sized) return null
    keys = Array.isArray(keys) ? keys : [keys]
    for (var i = 0; i < keys.length; i++) {
        var e = keys[i] && sized[keys[i]] ? sized[keys[i]][screen] : null
        if (e && e.w > 0 && e.h > 0) return e
    }
    return null
}
function remembered(memory, keys) {
    if (!memory) return null
    keys = Array.isArray(keys) ? keys : [keys]
    for (var i = 0; i < keys.length; i++) {
        var m = keys[i] ? memory[keys[i]] : null
        if (m && m.fw > 0 && m.fh > 0) return m
    }
    return null
}
function arrivalSize(z, compact, keys, memory, o, sized) {
    var p = rememberedPx(sized, keys, screenKey(z))
    var m = p ? null : remembered(memory, keys)
    var w = p ? p.w : (m ? m.fw : Math.min(maxShareW, o.defaultWidth)) * z.uw
    var h = p ? p.h : (m ? m.fh : Math.min(maxShareH, o.defaultHeight)) * z.uh
    h = Math.max(o.minHeight, Math.min(z.y1 - z.y0, h))
    // Compact: never wider than the screen can show at once, so a peek
    // really brings all of it in.
    w = Math.max(o.minHeight, Math.min(compact ? z.right.x1 - z.left.x0 : z.mw, w))
    return [Math.round(w), Math.round(h)]
}

// A stash that came out of a move or resize another size than it went in
// (by more than an app rounding to its own cell size): resized by hand.
// Only then is the size remembered for its app.
function sizeChanged(given, actual) {
    return Math.abs(actual[0] - given[0]) > 8 || Math.abs(actual[1] - given[1]) > 8
}

// Win+Alt+H / L with `stashAppWindows`: the other windows of the focused
// one's app (the same exe) that `isCandidate` lets go along, in the
// snapshot's order (front first).
function appWindows(clients, focus, isCandidate) {
    var exe = ""
    for (var i = 0; i < clients.length; i++) if (clients[i].addr === focus) exe = clients[i].exe
    if (!exe) return []
    var out = []
    for (var k = 0; k < clients.length; k++) {
        var c = clients[k]
        if (c.addr !== focus && c.exe === exe && isCandidate(c)) out.push(c.addr)
    }
    return out
}

// ── The main window ───────────────────────────────────────────────
// One normal window owns each stage (StashService's "The main window").
//
// The gutter a window leaving the stage goes to, its centre at `cx`: the
// only side that stashes, else the nearer one; one as near one as the other
// (within `slop`, so a window filling the stage is) goes where fewer are
// stashed (`counts`: { left, right }), and to the left when that is even.
function stashSide(z, cx, counts, slop) {
    if (!(z.leftOn && z.rightOn)) return z.leftOn ? "left" : "right"
    var off = cx - (z.fl + z.fr) / 2
    if (off < -slop) return "left"
    if (off > slop) return "right"
    return counts.right < counts.left ? "right" : "left"
}

// The window a stage is left to, among those `isCandidate` lets count
// (clients as in the snapshot, `order` 0 in front): the one with the
// keyboard (`active`), else the one that had the stage (`tracked`), else the
// frontmost that `onStage` says lies on it. Null if there is none.
function stageKeep(clients, active, tracked, isCandidate, onStage) {
    var a = null, t = null, top = null
    for (var i = 0; i < clients.length; i++) {
        var c = clients[i]
        if (!isCandidate(c)) continue
        if (active && c.addr === active) a = c
        if (tracked && c.addr === tracked) t = c
        if (onStage(c) && (!top || c.order < top.order)) top = c
    }
    return a || t || top
}

// Where a dialog of `size` ({ w, h }) goes: centred on `stage`, then kept
// inside `screen` (one too big for the stage still is; one too big for the
// screen keeps its top left corner on it). Its size is never changed.
function centred(size, stage, screen) {
    var x = stage.x + (stage.w - size.w) / 2, y = stage.y + (stage.h - size.h) / 2
    x = Math.max(screen.x, Math.min(screen.x + screen.w - size.w, x))
    y = Math.max(screen.y, Math.min(screen.y + screen.h - size.h, y))
    return { x: Math.round(x), y: Math.round(y) }
}

// THE geometry: where a record's window belongs for its pose.
//   rest, landing,  in its place in the pile: on the tuck line (pileX), at
//   tucked          the top edge the pile gave it (pile)
//   peek, held      slid in until none of it hangs off the work area; a
//                   stash near a corner comes in diagonally
// On a contained side a window at rest is clipped: `clip` ({ l, r }, as
// restClip) is its strip; a window that shows whole has none.
function place(rec, z, jitter) {
    var r = rec.rest, side = rec.side, w = r.w, h = r.h, keep = keepIn(rec, z)
    var x = pileX(z, side, rec.addr, w, jitter || 0, keep), y = r.y
    var out = rec.pose === "peek" || rec.pose === "held"
    if (out) {
        x = side === "left" ? Math.max(x, z.left.x0) : Math.min(x, z.right.x1 - w)
        y = h >= z.y1 - z.y0 ? z.y0 : Math.max(z.y0, Math.min(z.y1 - h, y))
    }
    var p = { x: Math.round(x), y: Math.round(y), w: w, h: h }
    var clip = out ? null : restClip(z, side, rec.addr, w, jitter || 0, keep)
    if (clip) p.clip = clip
    return p
}

// ── Aimed swipes ──────────────────────────────────────────────────
// A 3-finger swipe's angle picks the height it lands at: look at a spot on
// the edge, swipe toward it. Copied from tuck, whose anchors are the owner's
// own swipes (Oct 1, 17 aimed swipes): aiming at the middle comes out ~7°
// up, the top ~+29°, the bottom ~-31°. Linear in between, easing on toward
// the edge past an anchor; a small random nudge keeps two equal swipes from
// stacking. dx, dy: the swipe's movement, y down (any unit, mm here).
var aimAnchors = [ [ 52, 0.0 ], [ 29, 0.14 ], [ 7, 0.5 ], [ -31, 0.86 ], [ -54, 1.0 ] ]
var aimJitter = 0.035
function aimY(z, dx, dy, rnd) {
    var deg = Math.atan2(-dy, Math.abs(dx)) * 180 / Math.PI
    var A = aimAnchors, v = deg >= A[0][0] ? A[0][1] : A[A.length - 1][1]
    for (var i = 0; i + 1 < A.length; i++) {
        var hi = A[i], lo = A[i + 1]
        if (deg <= hi[0] && deg >= lo[0]) { v = hi[1] + (lo[1] - hi[1]) * (hi[0] - deg) / (hi[0] - lo[0]); break }
    }
    v = Math.max(0, Math.min(1, v + (rnd * 2 - 1) * aimJitter))
    return Math.round(z.y0 + v * (z.y1 - z.y0))
}

// ── The pile, vertically ─────────────────────────────────────────
// The stashes on one side of one monitor form a pile, like a stack of
// papers shifted over: the one highest up is deepest, each one lower lies on
// top of the one above it, and the one nearest the bottom is in front,
// whole. So every window keeps a strip at its top (its title bar, the part
// that says what it is) that nothing can cover.
//
// The user owns the ORDER: it is the order of the windows' top edges as they
// were put (dropped, stashed at their own height, aimed by a swipe). The
// pile owns the SPACING: the first top at the top of the gutter, the front
// window ending at its bottom, the rest evenly between. When that leaves a
// strip under `minSpan` the front window may hang off the bottom (its centre
// stays in, as yRange allows) to make room; past that the strips shrink
// evenly. A window alone stays where it was put.
//
// list: [{ addr, y, h, seq }] (seq: arrival, breaking ties, later lower).
// Returns the same windows top to bottom (back to front) as
// [{ addr, y, run: { a, len } }]: its top edge, and its uncovered run on
// screen (where its spine goes).
function pile(z, list, minSpan) {
    var L = list.slice().sort(function(p, q) { return (p.y - q.y) || ((p.seq || 0) - (q.seq || 0)) })
    var n = L.length, tops = []
    if (n === 1) tops = [restY(z, L[0].h, L[0].y)]
    else if (n > 1) {
        var last = L[n - 1]
        var step = (Math.max(z.y0, z.y1 - last.h) - z.y0) / (n - 1)
        if (step < minSpan) step = Math.min(minSpan, (yRange(z, last.h).hi - z.y0) / (n - 1))
        step = Math.max(0, step)
        for (var i = 0; i < n; i++) tops.push(Math.round(z.y0 + i * step))
    }
    var out = []
    for (var k = 0; k < n; k++) {
        var a = Math.max(tops[k], z.y0)
        var b = Math.min(tops[k] + L[k].h, z.y1, k + 1 < n ? tops[k + 1] : Infinity)
        out.push({ addr: L[k].addr, y: tops[k], run: { a: a, len: Math.max(0, b - a) } })
    }
    return out
}

// Where a pile's spine runs along: the inner edge, at that height, of the
// innermost window over its run (the backdrop is under every window, so a
// deeper one reaching further in would cover it). rects: the pile's tucked
// rects, run: { a, len }.
function spineEdge(side, rects, run) {
    var edge = null
    for (var i = 0; i < rects.length; i++) {
        var r = rects[i]
        if (r.y >= run.a + run.len || r.y + r.h <= run.a) continue
        var e = side === "left" ? r.x + r.w : r.x
        if (edge === null || (side === "left" ? e > edge : e < edge)) edge = e
    }
    return edge
}

// ── Tiling ────────────────────────────────────────────────────────
// With `tiling` on, the windows on a stage share it as Hyprland's dwindle
// does (ported from the Mac's StashCore/Geometry.swift and Model.swift, with
// the same numbers and the same tests): each new window splits the tile the
// last one got. The first split runs along the stage's longest side (wider
// than tall: side by side, else over and under), then the direction
// alternates, so three windows on an ultrawide give one half split over and
// under. `gap` px between tiles. Split k gives window k the share ratios[k]
// of what is left (missing: the middle). Returns `count` rects in the
// windows' order, inside `area`. Each split keeps the direction it has at
// the middle, so dragging it far never flips it (Hyprland's preserve_split).
function dwindle(area, count, gap, ratios) {
    if (!(count > 0)) return []
    ratios = ratios || []
    var across = dwindleAcross(area, count, gap)
    var out = [], rest = { x: area.x, y: area.y, w: area.w, h: area.h }
    for (var k = 0; k < count - 1; k++) {
        var r = k < ratios.length ? ratios[k] : 0.5
        if (across[k]) {
            var w = Math.floor((rest.w - gap) * r)
            out.push({ x: rest.x, y: rest.y, w: w, h: rest.h })
            rest = { x: rest.x + w + gap, y: rest.y, w: rest.w - w - gap, h: rest.h }
        } else {
            var h = Math.floor((rest.h - gap) * r)
            out.push({ x: rest.x, y: rest.y, w: rest.w, h: h })
            rest = { x: rest.x, y: rest.y + h + gap, w: rest.w, h: rest.h - h - gap }
        }
    }
    out.push(rest)
    return out
}

// For each split: side by side (true) or over and under. The first by the
// stage's longest side, then alternating.
function dwindleAcross(area, count, gap) {
    var out = [], rest = { x: area.x, y: area.y, w: area.w, h: area.h }
    for (var k = 0; k < Math.max(count - 1, 0); k++) {
        if (k === 0 ? rest.w >= rest.h : !out[k - 1]) {
            var w = Math.floor((rest.w - gap) / 2)
            rest = { x: rest.x + w + gap, y: rest.y, w: rest.w - w - gap, h: rest.h }
            out.push(true)
        } else {
            var h = Math.floor((rest.h - gap) / 2)
            rest = { x: rest.x, y: rest.y + h + gap, w: rest.w, h: rest.h - h - gap }
            out.push(false)
        }
    }
    return out
}

// The least and most a split can give when its edge is dragged.
var TILE_RATIO_MIN = 0.1
var TILE_RATIO_MAX = 0.9

// Window i of the tiling now has the rect `got` (an edge is being dragged).
// The splits whose line a moved edge lay on follow it; outer edges and
// edges that stood still change nothing. Returns the new shares, one per
// split (count - 1).
function resizedTileRatios(area, count, gap, ratios, i, got) {
    if (count < 2 || i < 0 || i >= count) return []
    ratios = ratios || []
    var old = dwindle(area, count, gap, ratios)[i]
    var out = []
    for (var n = 0; n < count - 1; n++) out.push(n < ratios.length ? ratios[n] : 0.5)
    var moved = 1
    var across = dwindleAcross(area, count, gap)
    function cut(r, ratio, wide) {
        if (wide) {
            var w = Math.floor((r.w - gap) * ratio)
            return { line: r.x + w + gap, rest: { x: r.x + w + gap, y: r.y, w: r.w - w - gap, h: r.h } }
        }
        var h = Math.floor((r.h - gap) * ratio)
        return { line: r.y + h + gap, rest: { x: r.x, y: r.y + h + gap, w: r.w, h: r.h - h - gap } }
    }
    var was = area      // what was left as it lay, to see which line an edge lay on
    var now = area      // what is left with the new shares, which the new edge is measured against
    for (var k = 0; k < Math.min(i + 1, count - 1); k++) {
        var wide = across[k]
        var c = cut(was, out[k], wide)
        var start = wide ? now.x : now.y
        var len = (wide ? now.w : now.h) - gap
        var first = null
        if (k === i) {      // the window is the first part: its far edge is the line
            var o = wide ? old.x + old.w : old.y + old.h, g = wide ? got.x + got.w : got.y + got.h
            if (Math.abs(g - o) > moved) first = g - start
        } else {            // the window is in the rest: its near edge is the line, if it lies on it
            var o2 = wide ? old.x : old.y, g2 = wide ? got.x : got.y
            if (Math.abs(o2 - c.line) <= moved && Math.abs(g2 - o2) > moved) first = g2 - gap - start
        }
        if (first !== null && len > 0)
            out[k] = Math.min(Math.max(first / len, TILE_RATIO_MIN), TILE_RATIO_MAX)
        was = c.rest
        now = cut(now, out[k], wide).rest
    }
    return out
}

// The tile nearest `dir` ("left" | "right" | "up" | "down") from tile i (y
// grows down), to trade places with. Only tiles wholly that way count.
// First those that overlap in the other direction (beside it, not
// diagonal), then the nearest edge, then the nearest middle across. -1 if
// there is none.
function neighbor(i, rects, dir) {
    if (i < 0 || i >= rects.length) return -1
    var a = rects[i], slack = 1
    var horizontal = dir === "left" || dir === "right"
    function beyond(b) {
        if (dir === "left") return b.x + b.w <= a.x + slack
        if (dir === "right") return b.x >= a.x + a.w - slack
        if (dir === "up") return b.y + b.h <= a.y + slack
        return b.y >= a.y + a.h - slack
    }
    function score(b) {
        var overlaps = horizontal ? (b.y < a.y + a.h && a.y < b.y + b.h) : (b.x < a.x + a.w && a.x < b.x + b.w)
        var gap = dir === "left" ? a.x - (b.x + b.w) : dir === "right" ? b.x - (a.x + a.w)
                : dir === "up" ? a.y - (b.y + b.h) : b.y - (a.y + a.h)
        var off = horizontal ? Math.abs((b.y + b.h / 2) - (a.y + a.h / 2)) : Math.abs((b.x + b.w / 2) - (a.x + a.w / 2))
        return [overlaps ? 0 : 1, gap, off]
    }
    function less(p, q) { return p[0] !== q[0] ? p[0] < q[0] : p[1] !== q[1] ? p[1] < q[1] : p[2] < q[2] }
    var best = -1, bs = null
    for (var j = 0; j < rects.length; j++) {
        if (j === i || !beyond(rects[j])) continue
        var s = score(rects[j])
        if (best < 0 || less(s, bs)) { best = j; bs = s }
    }
    return best
}

// One stage's tiling: { list: [{ addr, pre }], splits: [share] }, in the
// windows' order (`pre`: where the window was before it joined, or null).
// These return a new one and never change the one given.
// Added: a window already there keeps its place; else it goes last (dwindle:
// it splits the last window's tile).
function tileAdd(t, addr, pre) {
    t = t || { list: [], splits: [] }
    if (t.list.some(function(m) { return m.addr === addr })) return t
    return { list: t.list.concat([{ addr: addr, pre: pre || null }]), splits: t.splits.slice() }
}
// Removed: the split it was the first part of goes; if it was last, the
// split before it.
function tileRemove(t, addr) {
    if (!t) return t
    var i = -1
    for (var k = 0; k < t.list.length; k++) if (t.list[k].addr === addr) i = k
    if (i < 0) return t
    var rest = t.list.filter(function(m) { return m.addr !== addr })
    var sp = t.splits.slice(), j = Math.min(i, t.list.length - 2)
    if (j >= 0 && j < sp.length) sp.splice(j, 1)
    return { list: rest, splits: rest.length < 2 ? [] : sp.slice(0, rest.length - 1) }
}
// Two windows trade places in the order, and so tiles; the tiles stay.
function tileSwap(t, a, b) {
    var i = -1, j = -1
    for (var k = 0; k < t.list.length; k++) {
        if (t.list[k].addr === a) i = k
        if (t.list[k].addr === b) j = k
    }
    if (i < 0 || j < 0 || i === j) return t
    var list = t.list.slice(), m = list[i]
    list[i] = list[j]; list[j] = m
    return { list: list, splits: t.splits.slice() }
}
// Window `addr` takes the place of `old` in the order (a stash swapped in
// for a tile).
function tileReplace(t, old, addr, pre) {
    var list = t.list.map(function(m) { return m.addr === old ? { addr: addr, pre: pre || null } : m })
    return { list: list, splits: t.splits.slice() }
}
// The shares after window `addr`'s rect became `got` (its edge dragged).
function tileResized(t, addr, area, gap, got) {
    var i = -1
    for (var k = 0; k < t.list.length; k++) if (t.list[k].addr === addr) i = k
    if (i < 0 || t.list.length < 2) return t
    return { list: t.list.slice(), splits: resizedTileRatios(area, t.list.length, gap, t.splits, i, got) }
}
