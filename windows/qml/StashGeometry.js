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
// StashModel). `rest` is where the window was put: its size, its top edge,
// and on a widescreen its left edge. On a compact screen the left edge is
// always the tuck line, so only the size and height of `rest` count there.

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
// INNER EDGES: an edge that touches another connected monitor (innerEdgesOf).
// With `innerEdges` "off" there is no gutter on an inner left or right edge,
// so two monitors side by side get one gutter each, on their outer sides,
// and one with neighbours both ways gets none (it still has its stage).
// With "contained" the gutter stays, but a stash there never crosses into
// the neighbour: `containLeft` / `containRight` tell restX, place and
// compactX to keep its outer edge on this monitor. Either way a stash never
// hangs off an inner top or bottom edge (restY): the corner overhang of the
// spec is only for free edges.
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
//      minFocusWidth, inset, spinePad, spineW, castGap, gaps: {t, r, b, l},
//      disabled: [key], innerEdges: "off" | "contained", dpi }
// Returns { zones: id -> zone, primaryId, mainId } plus the main zone's
// compact, leftOn, rightOn, narrowFallback, GL and GR (the main zone: the
// primary's, or the first one when the primary is disabled).
function zonesFor(monitors, o) {
    if (!monitors || !monitors.length) return null
    var on = enabledMonitors(monitors, o.disabled)
    var primary = null
    for (var i = 0; i < monitors.length && !primary; i++) if (monitors[i].primary) primary = monitors[i]
    if (!primary) primary = monitors[0]
    var contained = o.innerEdges === "contained"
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
        var l = o.sides !== "right", r = o.sides !== "left", fb = false
        if (!contained) { if (inner.left) l = false; if (inner.right) r = false }
        // Too narrow for both: one side goes. The inner one if there is one
        // (kept, it can only be contained), else the left, as on one screen.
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
            innerLeft: inner.left, innerRight: inner.right, innerTop: inner.top, innerBottom: inner.bottom,
            // A gutter on an inner edge, kept (innerEdges "contained"): its
            // stashes stay on this monitor.
            containLeft: l && inner.left, containRight: r && inner.right,
            fl: u.ux + inset + GL,                 // hairline edges
            fr: u.ux + u.uw - inset - GR,
            // Compact: where a tucked window's inner edge sits, leaving room
            // between it and the hairline for its spine.
            tl: u.ux + inset + GL - tuckOff,
            tr: u.ux + u.uw - inset - GR + tuckOff,
            // Stashes scale with this when the zones change: the gutter on a
            // widescreen, the gutter it WOULD have on a compact one.
            unit: compact ? Math.round(o.ratio * u.uw) : G,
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

function zoneAt(zones, x, y) {
    for (var k in zones) {
        var z = zones[k]
        if (x >= z.mx && x < z.mx + z.mw && y >= z.my && y < z.my + z.mh) return z
    }
    return null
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

// A side whose stashes must stay on this monitor: a gutter kept on an
// inner edge (zonesFor, innerEdges "contained").
function contained(z, side) { return side === "left" ? !!z.containLeft : !!z.containRight }

// Keep a window of width w at x from crossing a contained side's edge (the
// gutter's outer limit, as a peek keeps to). Elsewhere x as given.
function keepIn(z, side, x, w) {
    if (!contained(z, side)) return x
    return side === "left" ? Math.max(x, z.left.x0) : Math.min(x, z.right.x1 - w)
}

// Compact: a stash at rest always sits on its side's tuck line; on a
// contained side it tucks only as far as the monitor edge allows.
function compactX(z, side, w) { return Math.round(keepIn(z, side, side === "left" ? z.tl - w : z.tr, w)) }

// Centre range [inner, outer] for a window of width w: from the hairline
// out to where its outer edge meets the screen edge, or, for one wider than
// the gutter, out to the gutter's middle. A wide window may hang off the
// edge, but its centre stays on the inner half so the overhang is shared.
// On a contained side nothing hangs off: the centre stays at least half
// the window from the edge, so a wide window reaches further into the stage
// instead (both ends of the range move in).
function centreRange(z, side, w) {
    var r
    if (side === "left") {
        var sl = z.fl - z.left.x0
        r = { inner: z.fl - 1, outer: Math.min(z.fl - 1, z.left.x0 + Math.min(w, sl) / 2) }
        if (z.containLeft) { var lo = z.left.x0 + w / 2; r = { inner: Math.max(r.inner, lo), outer: Math.max(r.outer, lo) } }
        return r
    }
    var sr = z.right.x1 - z.fr
    r = { inner: z.fr + 1, outer: Math.max(z.fr + 1, z.right.x1 - Math.min(w, sr) / 2) }
    if (z.containRight) { var hi = z.right.x1 - w / 2; r = { inner: Math.min(r.inner, hi), outer: Math.min(r.outer, hi) } }
    return r
}

// Left edge at rest for a window of width w whose centre wants to be at cx.
function restX(z, compact, side, w, cx) {
    if (compact) return compactX(z, side, w)
    var r = centreRange(z, side, w)
    var lo = Math.min(r.inner, r.outer), hi = Math.max(r.inner, r.outer)
    return Math.round(Math.max(lo, Math.min(hi, cx)) - w / 2)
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

// Where a scattered arrival's centre lands: 25 to 75 % of the way out
// across the range that window may use, stable per window.
function scatterCx(z, side, addr, w) {
    var r = centreRange(z, side, w)
    return r.inner + (0.25 + 0.50 * unitHash(addr, "x")) * (r.outer - r.inner)
}

// An arrival's size: what you last gave its app in the stash (memory:
// key -> { fw, fh }, shares of the usable width and height; `keys` its
// app's keys, most specific first, or one key), else the default size (o:
// { defaultWidth, defaultHeight, minHeight }), at most half the width and
// 90 % of the height. A size you gave is kept whatever its share: capped,
// a stash wider than half the screen came back narrower every time.
var maxShareW = 0.50, maxShareH = 0.90
function remembered(memory, keys) {
    if (!memory) return null
    keys = Array.isArray(keys) ? keys : [keys]
    for (var i = 0; i < keys.length; i++) {
        var m = keys[i] ? memory[keys[i]] : null
        if (m && m.fw > 0 && m.fh > 0) return m
    }
    return null
}
function arrivalSize(z, compact, keys, memory, o) {
    var m = remembered(memory, keys)
    var w = (m ? m.fw : Math.min(maxShareW, o.defaultWidth)) * z.uw
    var h = (m ? m.fh : Math.min(maxShareH, o.defaultHeight)) * z.uh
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

// Does a window resting at x reach over the hairline into the focus zone?
function overStage(z, side, x, w) { return side === "left" ? x + w > z.fl : x < z.fr }

// Where a tucked window sits on a widescreen: its inner edge recedes past
// the gutter's inner edge by its own amount (0 to 18 % of the gutter width,
// stable per window), so tucked windows don't line up on one rule.
var tuckSpan = 0.18
function tuckX(z, side, addr, w) {
    var sz = z[side]
    var off = Math.round(tuckSpan * (sz.x1 - sz.x0) * unitHash(addr, "tuck"))
    // A contained side: never past the monitor edge, even if that leaves
    // part of a wide window behind the stage windows instead of the hairline.
    return keepIn(z, side, side === "left" ? sz.x1 - off - w : sz.x0 + off, w)
}

// THE geometry: where a record's window belongs for its pose.
//   rest, landing   where it was put
//   tucked          behind the hairline if its rest reaches over the stage
//                   (compact: the tuck line, which is its rest anyway)
//   peek, held      slid in until none of it hangs off the work area; a
//                   stash near a corner comes in diagonally
function place(rec, z, compact) {
    var r = rec.rest, side = rec.side, w = r.w, h = r.h
    var x = compact ? compactX(z, side, w) : r.x, y = r.y
    if (rec.pose === "tucked") {
        if (!compact && overStage(z, side, x, w)) x = tuckX(z, side, rec.addr, w)
    } else if (rec.pose === "peek" || rec.pose === "held") {
        x = side === "left" ? Math.max(x, z.left.x0) : Math.min(x, z.right.x1 - w)
        y = h >= z.y1 - z.y0 ? z.y0 : Math.max(z.y0, Math.min(z.y1 - h, y))
    }
    return { x: Math.round(x), y: Math.round(y), w: w, h: h }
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

// ── Spines (compact screens) ──────────────────────────────────────
// A deep tuck leaves a strip of each window showing, all on one tuck line
// per side, so overlapping windows only cover each other's strips in a
// vertical band. The ONE rule: every window keeps enough of its strip
// uncovered for its name. The spine sits in the longest uncovered run; a
// window with none worth the name steps up or down, the least distance that
// gives it one. Windows that already show their names never move, and when
// a newcomer (`mover`) would cost another its name, the newcomer yields.
//
// groups: [{ z, side, list: [{ addr, depth, y, h, name, title }], minSpan,
// minGlyph }]; a group without its own minSpan / minGlyph (px at its
// monitor's scale) takes the ones given.
// Returns { moves: { addr: y }, spines: [{ addr, name, title, monitor, mx,
// my, side, edge, y, h }] }; `edge` is the x of the strip's inner edge.
function tidy(groups, mover, minSpan, minGlyph) {
    var moves = {}, out = []
    var span0 = minSpan, glyph0 = minGlyph
    for (var g = 0; g < groups.length; g++) {
        var grp = groups[g], z = grp.z, list = grp.list
        minSpan = grp.minSpan > 0 ? grp.minSpan : span0
        minGlyph = grp.minGlyph > 0 ? grp.minGlyph : glyph0
        list.sort(function(p, q) { return q.depth - p.depth })   // front first
        for (var mi = 0; mover && mi < list.length; mi++) {
            if (list[mi].addr !== mover || spansOk(list, z, minSpan)) continue
            var my = yieldingY(list, mi, z, minSpan)
            if (my !== null && Math.abs(my - list[mi].y) > 1) { list[mi].y = my; moves[mover] = my }
        }
        var covered = []
        for (var i = 0; i < list.length; i++) {
            var e = list[i]
            var span = longestRun(e.y, e.h, covered, z)
            var need = Math.min(minSpan, e.h)
            if (span.len < need) {
                var ny = nearestFit(e.y, e.h, covered, z, need)
                if (ny === null) ny = nearestFit(e.y, e.h, covered, z, Math.min(minGlyph, e.h))
                if (ny !== null && Math.abs(ny - e.y) > 1) {
                    e.y = ny
                    moves[e.addr] = ny
                    span = longestRun(e.y, e.h, covered, z)
                }
            }
            covered.push([e.y, e.y + e.h])
            if (span.len >= Math.min(minGlyph, e.h))
                out.push({ addr: e.addr, name: e.name, title: e.title, monitor: z.name, mx: z.mx, my: z.my,
                           side: grp.side, edge: grp.side === "left" ? z.tl : z.tr, y: span.a, h: span.len })
        }
    }
    return { moves: moves, spines: out }
}

// Every window in a front-first list shows a run worth its name.
function spansOk(list, z, minSpan) {
    var covered = []
    for (var i = 0; i < list.length; i++) {
        if (longestRun(list[i].y, list[i].h, covered, z).len < Math.min(minSpan, list[i].h)) return false
        covered.push([list[i].y, list[i].y + list[i].h])
    }
    return true
}

// The top edge nearest where list[i] was put that leaves every window, it
// included, its name. Scanned outward in small steps; null: none.
function yieldingY(list, i, z, minSpan) {
    var e = list[i], y0 = e.y
    var yr = yRange(z, e.h), lo = Math.round(yr.lo), hi = Math.round(yr.hi)
    for (var d = 8; d <= (hi - lo) + 8; d += 8) {
        var cands = [y0 + d, y0 - d]
        for (var c = 0; c < 2; c++) {
            if (cands[c] < lo || cands[c] > hi) continue
            e.y = cands[c]
            if (spansOk(list, z, minSpan)) { e.y = y0; return cands[c] }
        }
    }
    e.y = y0
    return null
}

// The longest part of [y, y+h] on screen and outside every covered band.
function longestRun(y, h, covered, z) {
    var a0 = Math.max(y, z.y0), b0 = Math.min(y + h, z.y1)
    var runs = subtract([[a0, b0]], covered), best = { a: a0, len: 0 }
    for (var i = 0; i < runs.length; i++)
        if (runs[i][1] - runs[i][0] > best.len) best = { a: runs[i][0], len: runs[i][1] - runs[i][0] }
    return best
}

function subtract(runs, covered) {
    for (var j = 0; j < covered.length; j++) {
        var ca = covered[j][0], cb = covered[j][1], next = []
        for (var i = 0; i < runs.length; i++) {
            var a = runs[i][0], b = runs[i][1]
            if (cb <= a || ca >= b) { next.push([a, b]); continue }
            if (ca > a) next.push([a, ca])
            if (cb < b) next.push([cb, b])
        }
        runs = next
    }
    return runs
}

// The top edge closest to y that leaves a window of height h an uncovered
// run of at least `need`, within where it may rest (yRange). null: none.
function nearestFit(y, h, covered, z, need) {
    var gaps = subtract([[z.y0, z.y1]], covered)
    var yr = yRange(z, h), lo = yr.lo, hi = yr.hi, best = null
    for (var i = 0; i < gaps.length; i++) {
        var a = gaps[i][0], b = gaps[i][1]
        if (b - a < need) continue
        var ya = Math.max(lo, a + need - h), yb = Math.min(hi, b - need)
        if (ya > yb) continue
        var cand = Math.max(ya, Math.min(yb, y))
        if (best === null || Math.abs(cand - y) < Math.abs(best - y)) best = cand
    }
    return best === null ? null : Math.round(best)
}
