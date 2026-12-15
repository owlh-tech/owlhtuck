import QtQuick
import QtTest
import "../qml/StashGeometry.js" as Geo

// StashGeometry.js: the gutter cap, one stage per monitor (inner edges,
// switched-off monitors), the default stash size and when a size is worth
// remembering.
TestCase {
    name: "Geometry"

    function opts(extra) {
        var o = { compactMaxWidth: 2560, stageMargin: 100, ratio: 0.16, sides: "both", minFocusWidth: 900,
                  inset: 6, spinePad: 8, spineW: 16, castGap: 3, gaps: { t: 8, r: 8, b: 8, l: 8 },
                  gutterMin: 160, gutterMax: 420 }
        for (var k in extra) o[k] = extra[k]
        return o
    }
    function mon(w) {
        return { id: "A", name: "A", primary: true, x: 0, y: 0, w: w, h: 1440,
                 work: { x: 0, y: 0, w: w, h: 1400 }, base: { x: 0, y: 0, w: w, h: 1400 } }
    }

    function test_gutter_cap() {
        compare(Geo.zonesFor([mon(3440)], opts({})).GL, 420)
        compare(Geo.zonesFor([mon(3440)], opts({ ratio: 0.10 })).GL, 344)
        compare(Geo.zonesFor([mon(3440)], opts({ ratio: 0.30, gutterMax: 800 })).GR, 800)
        compare(Geo.zonesFor([mon(3440)], opts({ ratio: 0.10, gutterMin: 400, gutterMax: 800 })).GL, 400)
        var c = Geo.zonesFor([mon(2560)], opts({}))
        verify(c.compact)
        compare(c.GL, 100)
        var z = Geo.zonesFor([mon(3440)], opts({})).zones["A"]
        compare(z.uw, 3440)
        compare(z.uh, 1400)
    }

    // A monitor at (x, y), w x h, its work area all but 40 px at the bottom.
    function at(id, x, y, w, h, extra) {
        var m = { id: id, name: id, key: "k" + id, primary: false, x: x, y: y, w: w, h: h,
                  work: { x: x, y: y, w: w, h: h - 40 }, base: { x: x, y: y, w: w, h: h - 40 } }
        for (var k in extra) m[k] = extra[k]
        return m
    }

    // One monitor: as it always was, and its zone says so.
    function test_single_monitor() {
        var r = Geo.zonesFor([mon(3440)], opts({}))
        compare(Object.keys(r.zones), ["A"])
        compare(r.primaryId, "A")
        var z = r.zones["A"]
        verify(z.primary && z.leftOn && z.rightOn && !z.compact)
        verify(!z.innerLeft && !z.innerRight && !z.innerTop && !z.innerBottom)
        compare(z.key, "A")                    // no key from Backend: its id
        compare(z.scale, 1)
        compare([z.fl, z.fr, z.GL, z.GR], [426, 3014, 420, 420])
        compare([z.left.x0, z.left.x1, z.right.x0, z.right.x1], [8, 424, 3016, 3432])
        compare([z.y0, z.y1], [8, 1392])
        // A free top and bottom: a stash may hang off either by half.
        compare(Geo.restY(z, 600, -1000), -292)
        compare(Geo.restY(z, 600, 5000), 1092)
    }

    function pair() { return [at("A", 0, 0, 3440, 1440, { primary: true }), at("B", 3440, 0, 3440, 1440)] }

    // Side by side: each laid out as if it were alone, gutters and stage
    // alike. The gutters at the shared edge take stashes too, contained.
    function test_side_by_side() {
        var r = Geo.zonesFor(pair(), opts({}))
        var a = r.zones["A"], b = r.zones["B"]
        verify(a.innerRight && !a.innerLeft && b.innerLeft && !b.innerRight)
        verify(a.leftOn && a.rightOn && b.leftOn && b.rightOn)
        verify(!a.containLeft && a.containRight && b.containLeft && !b.containRight)
        compare([a.sl, a.sr, b.sl, b.sr], [0, 3440, 3440, 6880])
        compare([a.GL, a.GR, b.GL, b.GR], [420, 420, 420, 420])
        // The same stage as on its own: clear of the seam.
        var alone = Geo.zonesFor([mon(3440)], opts({})).zones["A"]
        compare([a.fl, a.fr], [alone.fl, alone.fr])
        compare([b.fl, b.fr], [3440 + alone.fl, 3440 + alone.fr])
        verify(a.primary && !b.primary)
        compare([a.key, b.key, b.label], ["kA", "kB", "B"])
        // A drop is judged by each zone's own sides: the gutters at the
        // shared edge are sides like the outer ones.
        compare(Geo.classify(r.zones, 3440 + 100, 500).side, "left")
        compare(Geo.classify(r.zones, 3440 + 100, 500).zone.id, "B")
        compare(Geo.classify(r.zones, 6880 - 50, 500).side, "right")
        compare(Geo.classify(r.zones, 50, 500).side, "left")
        compare(Geo.classify(r.zones, 3440 - 50, 500).side, "right")
        compare(Geo.classify(r.zones, 3440 - 50, 500).zone.id, "A")
        compare(Geo.classify(r.zones, 9000, 500).side, "none")
    }

    // A stash in a gutter at a shared edge stays on its own monitor: its
    // outer edge on the shared edge, shown as the strip a stash on a
    // free edge shows. Out (peek, held), it is whole and where any stash is.
    function test_contained() {
        var r = Geo.zonesFor(pair(), opts({}))
        var a = r.zones["A"], b = r.zones["B"]
        verify(Geo.contained(a, "right") && !Geo.contained(a, "left"))
        verify(Geo.contained(b, "left") && !Geo.contained(b, "right"))
        // A free edge: hanging off it, on the tuck line, nothing cut.
        compare(Geo.pileX(a, "left", "w", 1000, 0), a.tl - 1000)
        compare(Geo.pileX(b, "right", "w", 1000, 0), b.tr)
        verify(Geo.restClip(a, "left", "w", 1000, 0) === null)
        verify(Geo.restClip(b, "right", "w", 1000, 0) === null)
        // The shared edge: all of the window on its own monitor.
        compare(Geo.pileX(a, "right", "w", 1000, 0), 3440 - 1000)
        compare(Geo.pileX(b, "left", "w", 1000, 0), 3440)
        // What shows is the gutter's strip, from the edge to the tuck line:
        // as wide as the strip on the free side of the same monitor.
        var free = a.tl - a.sl                       // A's left strip
        compare(Geo.restClip(a, "right", "w", 1000, 0), { l: 1000 - free, r: 1000 })
        compare(Geo.restClip(b, "left", "w", 1000, 0), { l: 0, r: free })
        compare(a.sr - a.tr, free)
        // Jitter steps the strip's end out, as it steps a free stash out.
        var e = Geo.tuckEdge(b, "left", "w", 1)
        verify(e <= b.tl)
        compare(Geo.restClip(b, "left", "w", 1000, 1).r, e - b.sl)
        // A window no wider than the strip shows whole.
        verify(Geo.restClip(b, "left", "w", free, 0) === null)
        verify(Geo.restClip(b, "left", "w", free - 20, 0) === null)

        var rec = { addr: "w", side: "left", pose: "rest", rest: { x: 0, y: 300, w: 1000, h: 600 } }
        var p = Geo.place(rec, b, 0)
        compare([p.x, p.y, p.w, p.h], [3440, 300, 1000, 600])
        compare(p.clip, { l: 0, r: free })
        compare(Geo.shown(p), { x: 3440, y: 300, w: free, h: 600 })
        verify(p.x >= b.mx && p.x + p.w <= b.mx + b.mw, "on its own monitor")
        rec.pose = "tucked"
        compare(Geo.place(rec, b, 0).clip, { l: 0, r: free })
        rec.pose = "landing"
        compare(Geo.place(rec, b, 0).clip, { l: 0, r: free })
        // Out: whole, in from the edge by the gap, as on a free side.
        rec.pose = "peek"
        p = Geo.place(rec, b, 0)
        verify(p.clip === undefined)
        compare(p.x, b.left.x0)
        compare(Geo.shown(p), { x: b.left.x0, y: 300, w: 1000, h: 600 })
        rec.pose = "held"
        verify(Geo.place(rec, b, 0).clip === undefined)
        // The right gutter of A, the other way round.
        var q = Geo.place({ addr: "v", side: "right", pose: "rest", rest: { x: 0, y: 100, w: 800, h: 500 } }, a, 0)
        compare(q.x, 3440 - 800)
        compare(q.clip, { l: 800 - free, r: 800 })
        compare(Geo.shown(q), { x: a.tr, y: 100, w: free, h: 500 })
        // A free side places and shows as it always did.
        var f = Geo.place({ addr: "u", side: "left", pose: "rest", rest: { x: 0, y: 100, w: 800, h: 500 } }, a, 0)
        verify(f.clip === undefined)
        compare(f.x, a.tl - 800)
        // The spine runs along the strip's end either way.
        compare(Geo.spineEdge("left", [Geo.shown(p = Geo.place(rec = { addr: "w", side: "left", pose: "rest",
                rest: { x: 0, y: 300, w: 1000, h: 600 } }, b, 0))], { a: 300, len: 600 }), b.tl)
    }

    // A window Windows scales itself stays clear of the shared edge, frame
    // and all: further in by 8 px at the monitor's scale, its strip that
    // much narrower. On a free edge it is like any other.
    function test_scaled_window_keeps_clear_of_the_shared_edge() {
        var r = Geo.zonesFor([at("A", 0, 0, 3440, 1440, { primary: true }), at("B", 3440, 0, 3840, 2160, { dpi: 144 })],
                             opts({ dpi: 96 }))
        var a = r.zones["A"], b = r.zones["B"]
        var rec = { addr: "w", side: "left", pose: "rest", scaled: true, rest: { x: 0, y: 300, w: 1000, h: 600 } }
        compare(Geo.keepIn(rec, b), 12)
        compare(Geo.keepIn(rec, a), 8)
        compare(Geo.keepIn({ addr: "v" }, b), 0)
        var p = Geo.place(rec, b, 0)
        compare(p.x, 3440 + 12)
        compare(p.clip, { l: 0, r: b.tl - b.sl - 12 })
        compare(Geo.shown(p).x + Geo.shown(p).w, b.tl)            // the strip still ends on the tuck line
        var q = Geo.place({ addr: "w", side: "right", pose: "rest", scaled: true, rest: { x: 0, y: 300, w: 1000, h: 600 } }, a, 0)
        compare(q.x + q.w, 3440 - 8)
        compare(Geo.shown(q).x, a.tr)
        compare(Geo.shown(q).w, a.sr - a.tr - 8)
        // Out, and on a free edge: as any window.
        rec.pose = "peek"
        compare(Geo.place(rec, b, 0).x, b.left.x0)
        var f = Geo.place({ addr: "w", side: "left", pose: "rest", scaled: true, rest: { x: 0, y: 300, w: 1000, h: 600 } }, a, 0)
        compare(f.x, a.tl - 1000)
        verify(f.clip === undefined)
    }

    // A monitor's own gutters (monitorSides) stand over `sides`.
    function test_monitor_sides() {
        var r = Geo.zonesFor(pair(), opts({ monitorSides: { kA: "left", kB: "both" } }))
        var a = r.zones["A"], b = r.zones["B"]
        verify(a.leftOn && !a.rightOn && b.leftOn && b.rightOn)
        compare([a.GL, a.GR, b.GL, b.GR], [420, 0, 420, 420])
        verify(!a.containRight && b.containLeft)          // no gutter, nothing to contain
        compare(a.fr, 3440 - 6)                           // the stage runs to that edge
        compare(a.G, 420)                                 // a gutter's width here, on or off
        // `sides` for a monitor without its own; its own even against it.
        r = Geo.zonesFor(pair(), opts({ sides: "right", monitorSides: { kB: "left" } }))
        verify(!r.zones["A"].leftOn && r.zones["A"].rightOn)
        verify(r.zones["B"].leftOn && !r.zones["B"].rightOn)
        // Anything else is no choice: `sides`.
        r = Geo.zonesFor(pair(), opts({ monitorSides: { kA: "none", kB: 3 } }))
        verify(r.zones["A"].leftOn && r.zones["A"].rightOn && r.zones["B"].leftOn && r.zones["B"].rightOn)
        compare(Geo.sidesOf(opts({ sides: "left", monitorSides: { kA: "right" } }), pair()[0]), "right")
        compare(Geo.sidesOf(opts({ sides: "left" }), pair()[0]), "left")
        // Stashing toward a side a monitor has switched off goes on to the
        // nearest one that way that has it.
        r = Geo.zonesFor(pair(), opts({ monitorSides: { kB: "right" } }))
        compare(Geo.sideZone(r.zones, r.zones["B"], "left").id, "A")
        compare(Geo.sideZone(r.zones, r.zones["B"], "right").id, "B")
    }

    // Stashing toward a side a monitor has no gutter on: on to the nearest
    // monitor that way that has one.
    function test_side_zone() {
        var ms = [at("A", 0, 0, 2560, 1440), at("B", 2560, 0, 3440, 1440, { primary: true }), at("C", 6000, 0, 2560, 1440)]
        // Every gutter on: each monitor takes its own.
        var all = Geo.zonesFor(ms, opts({})).zones
        compare(Geo.sideZone(all, all["B"], "left").id, "B")
        compare(Geo.sideZone(all, all["C"], "left").id, "C")
        // B without gutters at the shared edges (it keeps one: its left),
        // C and A with the outer ones only.
        var zs = Geo.zonesFor(ms, opts({ monitorSides: { kA: "left", kB: "left", kC: "right" } })).zones
        compare(Geo.sideZone(zs, zs["B"], "left").id, "B")
        compare(Geo.sideZone(zs, zs["B"], "right").id, "C")
        compare(Geo.sideZone(zs, zs["C"], "left").id, "B")       // the nearest that way
        compare(Geo.sideZone(zs, zs["A"], "left").id, "A")       // its own
        compare(Geo.sideZone(zs, zs["A"], "right").id, "C")      // past B, which has none there
        // Only the left side on: nothing to the right of C takes stashes.
        var l = Geo.zonesFor(ms, opts({ sides: "left" })).zones
        verify(Geo.sideZone(l, l["C"], "right") === null)
        verify(Geo.sideZone(l, null, "left") === null)
        // The same share of the other monitor's height.
        var a = zs["A"], b = Geo.zonesFor([ms[0], at("D", 2560, 400, 1920, 1080)], opts({})).zones["D"]
        compare(Geo.mapY(a, b, a.y0), b.y0)
        compare(Geo.mapY(a, b, a.y1), b.y1)
        compare(Geo.mapY(a, a, 123), 123)
    }

    // Compact side by side: the inner side keeps its stage margin too.
    function test_compact_side_by_side() {
        var ms = [at("A", 0, 0, 1920, 1200, { primary: true }), at("B", 1920, 0, 1920, 1200)]
        var a = Geo.zonesFor(ms, opts({})).zones["A"]
        verify(a.compact && a.leftOn && a.rightOn && a.containRight)
        compare([a.GL, a.GR], [100, 100])
        compare(a.fr, 1920 - 6 - 100)
    }

    // Stacked: left and right are free, but no stash hangs over the shared
    // edge onto the other monitor.
    function test_stacked() {
        var ms = [at("A", 0, 0, 3440, 1440, { primary: true }), at("B", 0, 1440, 3440, 1440)]
        var r = Geo.zonesFor(ms, opts({}))
        var a = r.zones["A"], b = r.zones["B"]
        verify(a.innerBottom && !a.innerTop && b.innerTop && !b.innerBottom)
        verify(!a.innerLeft && !a.innerRight)
        verify(a.leftOn && a.rightOn && b.leftOn && b.rightOn)
        compare(Geo.restY(a, 600, 5000), a.y1 - 600)              // not off A's bottom
        compare(Geo.restY(a, 600, -5000), a.y0 - 300)             // A's top is free
        compare(Geo.restY(b, 600, -5000), b.y0)                   // not off B's top
        compare(Geo.restY(b, 600, 99999), b.y1 - 300)             // B's bottom is free
        // Taller than the zone, with both edges shared: kept to the top.
        var mid = Geo.zonesFor([at("T", 0, -1440, 3440, 1440), ms[0], ms[1]], opts({})).zones["A"]
        verify(mid.innerTop && mid.innerBottom)
        compare(Geo.restY(mid, 2000, 300), mid.y0)
        // A pile never steps over a shared edge either: not off A's
        // bottom, even when the front window would want the room.
        var list = []
        for (var n = 0; n < 9; n++) list.push({ addr: "" + n, y: n, h: 600, seq: n })
        var laid = Geo.pile(a, list, 150)
        verify(laid[8].y + 600 <= a.y1, "front off A's bottom")
        laid = Geo.pile(b, list, 150)
        verify(laid[0].y >= b.y0, "back off B's top")
    }

    // Three in a row: the middle one has neighbours both ways, so both its
    // gutters are contained (its gutters and stage are as if it were
    // alone); a switched-off neighbour still counts as one.
    function test_three_in_a_row() {
        var ms = [at("A", 0, 0, 2560, 1440), at("B", 2560, 0, 3440, 1440, { primary: true }), at("C", 6000, 0, 2560, 1440)]
        var r = Geo.zonesFor(ms, opts({}))
        var b = r.zones["B"]
        verify(b.leftOn && b.rightOn && b.containLeft && b.containRight)
        compare([b.GL, b.GR], [420, 420])
        compare([b.fl, b.fr], [2560 + 6 + 420, 6000 - 6 - 420])
        verify(r.zones["A"].leftOn && r.zones["A"].rightOn && r.zones["A"].containRight && !r.zones["A"].containLeft)
        verify(r.zones["C"].leftOn && r.zones["C"].rightOn && r.zones["C"].containLeft && !r.zones["C"].containRight)
        compare(r.mainId, "B")
        verify(r.leftOn && r.rightOn)                            // the main zone's, as the service shows
        // B switched off: no zone, but A and C still don't hang into it.
        var d = Geo.zonesFor(ms, opts({ disabled: ["kB"] }))
        compare(Object.keys(d.zones).sort(), ["A", "C"])
        verify(d.zones["A"].containRight && d.zones["A"].innerRight)
        verify(d.zones["C"].containLeft && d.zones["C"].innerLeft)
        compare(d.primaryId, "B")                                // still named, without a zone
        compare(d.mainId, "A")                                   // the first zone stands in
        verify(d.leftOn && d.rightOn)
        compare(d.zones["A"].GR, 100)                            // still kept clear of B
    }

    // Each monitor judged on its own width: a wide primary and a laptop.
    function test_compact_per_monitor() {
        var ms = [at("A", 0, 0, 3440, 1440, { primary: true }), at("L", -1920, 200, 1920, 1200)]
        var r = Geo.zonesFor(ms, opts({}))
        var a = r.zones["A"], l = r.zones["L"]
        verify(!a.compact && l.compact)
        verify(!r.compact)
        verify(a.innerLeft && l.innerRight)                       // overlapping only in part
        compare([a.GL, a.GR, l.GL, l.GR], [420, 420, 100, 100])
        verify(a.leftOn && a.rightOn && l.leftOn && l.rightOn)
        verify(a.containLeft && !a.containRight && l.containRight && !l.containLeft)
        // A 4K screen at 150 % shows 2560 px: compact, its sizes at its scale.
        var k = Geo.zonesFor([ms[0], at("K", 3440, 0, 3840, 2160, { dpi: 144 })], opts({ dpi: 96 })).zones["K"]
        verify(k.compact)
        compare(k.scale, 1.5)
        compare([k.GL, k.GR, k.inset], [150, 150, 9])
        compare(k.fr, 3440 + 3840 - 9 - 150)
        compare(a.scale, 1)
    }

    // Every monitor switched off: the primary counts as on.
    function test_none_enabled() {
        var ms = [at("A", 0, 0, 2560, 1440), at("B", 2560, 0, 3440, 1440, { primary: true })]
        var r = Geo.zonesFor(ms, opts({ disabled: ["kA", "kB"] }))
        compare(Object.keys(r.zones), ["B"])
        verify(r.zones["B"].primary)
        verify(r.zones["B"].leftOn && r.zones["B"].containLeft)  // A is still its neighbour
        function ids(list) { return list.map(function(m) { return m.id }) }
        compare(ids(Geo.enabledMonitors(ms, ["kA", "kB"])), ["B"])
        compare(ids(Geo.enabledMonitors(ms, ["kB"])), ["A"])
        compare(ids(Geo.enabledMonitors(ms, [])), ["A", "B"])
        // An object of keys does as well as a list.
        compare(Object.keys(Geo.zonesFor(ms, opts({ disabled: { kA: true } })).zones), ["B"])
        verify(Geo.zonesFor([], opts({})) === null)
    }

    // Too narrow for both gutters: the inner one goes, else the left.
    function test_narrow_fallback() {
        var ms = [at("A", 0, 0, 1600, 1000, { primary: true }), at("B", 1600, 0, 1600, 1000)]
        var o = opts({ compactMaxWidth: 1000, minFocusWidth: 1200 })
        var r = Geo.zonesFor(ms, o)
        verify(r.zones["A"].narrowFallback && r.zones["A"].leftOn && !r.zones["A"].rightOn)
        verify(r.zones["B"].narrowFallback && !r.zones["B"].leftOn && r.zones["B"].rightOn)
        compare([r.zones["A"].GL, r.zones["A"].GR, r.zones["B"].GL, r.zones["B"].GR], [256, 0, 0, 256])
        var one = Geo.zonesFor([ms[0]], o).zones["A"]
        verify(one.narrowFallback && !one.leftOn && one.rightOn)
    }

    function zone() {
        return { uw: 3000, uh: 1500, mw: 3000, mh: 1540, y0: 8, y1: 1492, left: { x0: 8, x1: 500 }, right: { x0: 2500, x1: 2992 } }
    }
    readonly property var defs: ({ defaultWidth: 0.30, defaultHeight: 0.40, minHeight: 120 })

    // The pile: the user's order, the pile's spacing, a strip for each.
    function test_pile() {
        var z = Geo.zonesFor([at("A", 0, 0, 3440, 1440, { primary: true })], opts({})).zones["A"]
        var H = z.y1 - z.y0
        // Alone: where it was put.
        compare(Geo.pile(z, [{ addr: "a", y: 400, h: 500, seq: 1 }], 150)[0].y, 400)
        // Order follows the top edges as put, not arrival.
        var laid = Geo.pile(z, [{ addr: "c", y: 900, h: 500, seq: 1 }, { addr: "a", y: 10, h: 500, seq: 3 },
                                { addr: "b", y: 500, h: 500, seq: 2 }], 150)
        compare(laid.map(function(e) { return e.addr }), ["a", "b", "c"])
        // Spread from the top to the front window's bottom, evenly.
        compare(laid[0].y, z.y0)
        compare(laid[2].y, z.y1 - 500)
        compare(laid[1].y, Math.round(z.y0 + (H - 500) / 2))
        // Ties: the later arrival lower (in front).
        laid = Geo.pile(z, [{ addr: "x", y: 300, h: 400, seq: 5 }, { addr: "y", y: 300, h: 400, seq: 2 }], 150)
        compare(laid[1].addr, "x")
        // Six of them: every strip at least the span, none covered.
        var six = []
        for (var i = 0; i < 6; i++) six.push({ addr: "w" + i, y: i * 100, h: 560, seq: i })
        laid = Geo.pile(z, six, 150)
        for (var k = 0; k < 6; k++) {
            verify(laid[k].run.len >= 150, "strip " + k + ": " + laid[k].run.len)
            if (k) verify(laid[k].y > laid[k - 1].y)
        }
        compare(laid[5].run.len, Math.min(560, z.y1 - laid[5].y))
        // Too many for the span: the front hangs off the bottom (centre in),
        // then the strips shrink evenly, still in order.
        var many = []
        for (var m = 0; m < 14; m++) many.push({ addr: "m" + m, y: m, h: 700, seq: m })
        laid = Geo.pile(z, many, 150)
        verify(laid[13].y + 350 <= z.y1, "front's centre on screen")
        verify(laid[1].run.len > 44 && laid[1].run.len < 150, "shrunk " + laid[1].run.len)
        // The spine runs at the innermost edge over its run.
        var rects = [{ x: 0, y: 0, w: 300, h: 600 }, { x: 0, y: 200, w: 250, h: 600 }]
        compare(Geo.spineEdge("left", rects, { a: 200, len: 100 }), 300)
        compare(Geo.spineEdge("left", rects, { a: 650, len: 100 }), 250)
        compare(Geo.spineEdge("right", [{ x: 3000, y: 0, w: 400, h: 600 }, { x: 3050, y: 0, w: 400, h: 600 }],
                              { a: 0, len: 100 }), 3000)
    }

    // Peek pulls a pile window fully on screen; rest and tucked sit on the
    // tuck line at the pile's height.
    function test_place_pile() {
        var z = Geo.zonesFor([at("A", 0, 0, 3440, 1440, { primary: true })], opts({})).zones["A"]
        var rec = { addr: "p", side: "left", rest: { x: 0, y: z.y1 - 100, w: 900, h: 500 }, pose: "tucked" }
        var t = Geo.place(rec, z, 0)
        compare(t.x, z.tl - 900)
        compare(t.y, z.y1 - 100)
        rec.pose = "peek"
        var p = Geo.place(rec, z, 0)
        compare(p.x, z.left.x0)
        compare(p.y, z.y1 - 500)
        // Jitter steps out, never in.
        rec.pose = "rest"
        verify(Geo.place(rec, z, 1).x <= t.x)
    }

    function test_arrival_size() {
        var z = zone()
        compare(Geo.arrivalSize(z, false, "a.exe", {}, defs), [900, 600])
        // A size you gave is kept past the default's caps (half the width,
        // 90 % of the height), within the screen.
        compare(Geo.arrivalSize(z, false, "a.exe", { "a.exe": { fw: 0.534, fh: 0.8755 } }, defs), [1602, 1313])
        compare(Geo.arrivalSize(z, false, "a.exe", { "a.exe": { fw: 0.7, fh: 0.95 } }, defs), [2100, 1425])
        compare(Geo.arrivalSize(z, false, "a.exe", { "a.exe": { fw: 1.4, fh: 0.5 } }, defs), [3000, 750])
        compare(Geo.arrivalSize(z, false, "a.exe", {}, { defaultWidth: 0.8, defaultHeight: 0.95, minHeight: 120 }),
                [1500, 1350])
        compare(Geo.arrivalSize(z, false, "a.exe", { "a.exe": { fw: 0.2, fh: 0.2 } }, defs), [600, 300])
        // Keys, most specific first: an app inside a shared exe (a UWP app in
        // ApplicationFrameHost, a web app in Chrome), then the exe itself.
        var mem = { "x.exe|app": { fw: 0.2, fh: 0.2 }, "x.exe": { fw: 0.4, fh: 0.4 } }
        compare(Geo.arrivalSize(z, false, ["x.exe|app", "x.exe"], mem, defs), [600, 300])
        compare(Geo.arrivalSize(z, false, ["x.exe|other", "x.exe"], mem, defs), [1200, 600])
        compare(Geo.arrivalSize(z, false, ["y.exe|app", "y.exe"], mem, defs), [900, 600])
        // Another app's memory doesn't count, nor does a broken entry.
        compare(Geo.arrivalSize(z, false, "a.exe", { "b.exe": { fw: 0.2, fh: 0.2 } }, defs), [900, 600])
        compare(Geo.arrivalSize(z, false, "a.exe", { "a.exe": { fw: 0, fh: 0.2 } }, defs), [900, 600])
        compare(Geo.arrivalSize(z, false, "a.exe", {}, { defaultWidth: 0.30, defaultHeight: 0.40, minHeight: 700 }),
                [900, 700])
        // A size given on a screen this size: those pixels, before any
        // share, and only on that screen size.
        var px = { "a.exe": { "1920x1200": { w: 400, h: 300 } } }
        px["a.exe"][Geo.screenKey(z)] = { w: 777, h: 555 }
        compare(Geo.arrivalSize(z, false, "a.exe", { "a.exe": { fw: 0.2, fh: 0.2 } }, defs, px), [777, 555])
        compare(Geo.arrivalSize(z, false, ["a.exe|app", "a.exe"], {}, defs, px), [777, 555])
        var other = zone()
        other.mw = 1111
        compare(Geo.arrivalSize(other, false, "a.exe", { "a.exe": { fw: 0.2, fh: 0.2 } }, defs, px), [600, 300])
        compare(Geo.arrivalSize(other, false, "a.exe", {}, defs, px), [900, 600])
        compare(Geo.arrivalSize(z, false, "b.exe", {}, defs, px), [900, 600])
        // Taller than the zone: kept to it.
        var low = zone()
        low.y1 = 1000
        compare(Geo.arrivalSize(low, false, "a.exe", { "a.exe": { fw: 0.3, fh: 0.9 } }, defs), [900, 992])
        // Compact: never wider than the screen can show at once.
        var narrow = zone()
        narrow.right.x1 = 700
        compare(Geo.arrivalSize(narrow, true, "a.exe", {}, defs)[0], 692)
    }

    function test_app_windows() {
        var clients = [ { addr: "1", exe: "C:\\x\\explorer.exe" }, { addr: "2", exe: "C:\\x\\explorer.exe" },
                        { addr: "3", exe: "C:\\y\\code.exe" }, { addr: "4", exe: "C:\\x\\explorer.exe" } ]
        compare(Geo.appWindows(clients, "1", function(c) { return c.addr !== "4" }), ["2"])
        // Front first, as the snapshot has them; the focused one need not lead.
        compare(Geo.appWindows(clients, "4", function() { return true }), ["1", "2"])
        // A focused window that is gone, or has no exe, takes nothing along.
        compare(Geo.appWindows(clients, "9", function() { return true }), [])
        compare(Geo.appWindows([ { addr: "1", exe: "" }, { addr: "2", exe: "" } ], "1",
                               function() { return true }), [])
    }

    function test_size_changed() {
        verify(!Geo.sizeChanged([800, 600], [808, 600]))
        verify(!Geo.sizeChanged([800, 600], [792, 592]))
        verify(Geo.sizeChanged([800, 600], [809, 600]))
        verify(Geo.sizeChanged([800, 600], [800, 591]))
    }

    // The swipe's angle, with the jitter at its middle (rnd 0.5): the
    // anchors, between them, and clamped past the ends; either way left.
    function test_aim() {
        var z = { y0: 100, y1: 1100 }
        function deg(d) { return [100 * Math.cos(d * Math.PI / 180), -100 * Math.sin(d * Math.PI / 180)] }
        function at(d, rnd) { var v = deg(d); return Geo.aimY(z, v[0], v[1], rnd === undefined ? 0.5 : rnd) }
        compare(at(7), 600)
        compare(at(29), 240)
        compare(at(-31), 960)
        compare(at(52), 100)
        compare(at(80), 100)
        compare(at(-54), 1100)
        compare(at(-80), 1100)
        compare(at(18), 420)
        var v = deg(7)
        compare(Geo.aimY(z, -v[0], v[1], 0.5), 600)
        compare(at(7, 0), 565)
        compare(at(7, 1), 635)
        compare(at(80, 0), 100)
    }
}
