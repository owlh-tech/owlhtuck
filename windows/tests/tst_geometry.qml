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
        compare(z.unit, 420)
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
        verify(!z.containLeft && !z.containRight)
        compare(z.key, "A")                    // no key from Backend: its id
        compare(z.scale, 1)
        compare([z.fl, z.fr, z.GL, z.GR], [426, 3014, 420, 420])
        compare([z.left.x0, z.left.x1, z.right.x0, z.right.x1], [8, 424, 3016, 3432])
        compare([z.y0, z.y1], [8, 1392])
        // A free top and bottom: a stash may hang off either by half.
        compare(Geo.restY(z, 600, -1000), -292)
        compare(Geo.restY(z, 600, 5000), 1092)
        // The same with innerEdges "contained": nothing to contain.
        compare(JSON.stringify(Geo.zonesFor([mon(3440)], opts({ innerEdges: "contained" })).zones),
                JSON.stringify(r.zones))
    }

    function pair() { return [at("A", 0, 0, 3440, 1440, { primary: true }), at("B", 3440, 0, 3440, 1440)] }

    // Side by side, "off": one gutter each, on the outer sides.
    function test_side_by_side_off() {
        var r = Geo.zonesFor(pair(), opts({}))
        var a = r.zones["A"], b = r.zones["B"]
        verify(a.innerRight && !a.innerLeft && b.innerLeft && !b.innerRight)
        verify(a.leftOn && !a.rightOn && !b.leftOn && b.rightOn)
        compare([a.GL, a.GR, b.GL, b.GR], [420, 0, 0, 420])
        compare(a.fr, 3440 - 6)
        compare(b.fl, 3440 + 6)
        verify(a.primary && !b.primary)
        compare([a.key, b.key, b.label], ["kA", "kB", "B"])
        // A drop is judged by each zone's own sides: B's left edge is stage.
        compare(Geo.classify(r.zones, 3440 + 100, 500).side, "focus")
        compare(Geo.classify(r.zones, 6880 - 50, 500).side, "right")
        compare(Geo.classify(r.zones, 50, 500).side, "left")
        compare(Geo.classify(r.zones, 3440 - 50, 500).side, "focus")
        compare(Geo.classify(r.zones, 9000, 500).side, "none")
    }

    // Side by side, "contained": the inner gutters stay, and a stash there
    // never crosses into the other monitor.
    function test_side_by_side_contained() {
        var r = Geo.zonesFor(pair(), opts({ innerEdges: "contained" }))
        var a = r.zones["A"], b = r.zones["B"]
        verify(a.leftOn && a.rightOn && b.leftOn && b.rightOn)
        verify(a.containRight && !a.containLeft && b.containLeft && !b.containRight)
        compare([a.GL, a.GR, b.GL, b.GR], [420, 420, 420, 420])
        // A wide stash on A's inner side: its right edge at the gutter's
        // outer limit at most, reaching further into the stage instead.
        compare(Geo.restX(a, false, "right", 1500, 99999), 3432 - 1500)
        // The free side still hangs it off the edge, centre on the inner half.
        compare(Geo.restX(a, false, "left", 1500, -99999), 217 - 750)
        // B's inner side is its left.
        compare(Geo.restX(b, false, "left", 1500, -99999), 3440 + 8)
        // Scattered arrivals land inside the monitor too.
        for (var i = 0; i < 20; i++) {
            var cx = Geo.scatterCx(a, "right", "w" + i, 1200)
            verify(Geo.restX(a, false, "right", 1200, cx) + 1200 <= 3432, "scatter " + i)
        }
        // Tucked behind the stage, still not past the edge.
        var rec = { addr: "x", side: "right", rest: { x: 1932, y: 100, w: 1500, h: 600 }, pose: "tucked" }
        verify(Geo.place(rec, a, false).x + 1500 <= 3432)
        // Off: the inner side is no gutter at all.
        verify(!Geo.zonesFor(pair(), opts({})).zones["A"].containRight)
    }

    // Compact and contained: a stash tucks only as far as the edge allows.
    function test_compact_contained() {
        var ms = [at("A", 0, 0, 1920, 1200, { primary: true }), at("B", 1920, 0, 1920, 1200)]
        var a = Geo.zonesFor(ms, opts({ innerEdges: "contained" })).zones["A"]
        verify(a.compact && a.containRight)
        compare(a.GR, 100)
        compare(Geo.compactX(a, "right", 800), 1912 - 800)
        compare(Geo.compactX(a, "left", 800), a.tl - 800)       // the free side tucks deep
        compare(Geo.place({ addr: "x", side: "right", rest: { x: 0, y: 0, w: 800, h: 400 }, pose: "rest" }, a, true).x,
                1912 - 800)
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
        // A spine stepping aside never steps over a shared edge either.
        var res = Geo.tidy([{ z: b, side: "left", list: [{ addr: "1", depth: 1, y: b.y0, h: 600, name: "a", title: "" },
                                                          { addr: "2", depth: 2, y: b.y0, h: 600, name: "b", title: "" }] }],
                           "2", 150, 44)
        verify(Object.keys(res.moves).length > 0)
        for (var k in res.moves) verify(res.moves[k] >= b.y0, "spine move " + k)
    }

    // Three in a row, "off": the middle one has neighbours both ways, so no
    // gutters (it still has its stage); a switched-off neighbour still
    // counts as one.
    function test_three_in_a_row() {
        var ms = [at("A", 0, 0, 2560, 1440), at("B", 2560, 0, 3440, 1440, { primary: true }), at("C", 6000, 0, 2560, 1440)]
        var r = Geo.zonesFor(ms, opts({}))
        var b = r.zones["B"]
        verify(!b.leftOn && !b.rightOn)
        compare([b.GL, b.GR], [0, 0])
        compare([b.fl, b.fr], [2566, 5994])
        verify(r.zones["A"].leftOn && !r.zones["A"].rightOn)
        verify(!r.zones["C"].leftOn && r.zones["C"].rightOn)
        compare(r.mainId, "B")
        verify(!r.leftOn && !r.rightOn)                          // the main zone's, as the service shows
        // B switched off: no zone, but A and C still don't hang into it.
        var d = Geo.zonesFor(ms, opts({ disabled: ["kB"] }))
        compare(Object.keys(d.zones).sort(), ["A", "C"])
        verify(!d.zones["A"].rightOn && d.zones["A"].innerRight)
        verify(!d.zones["C"].leftOn && d.zones["C"].innerLeft)
        compare(d.primaryId, "B")                                // still named, without a zone
        compare(d.mainId, "A")                                   // the first zone stands in
        verify(d.leftOn && !d.rightOn)
        // Contained: every gutter is kept, the middle one's both contained.
        var c = Geo.zonesFor(ms, opts({ innerEdges: "contained" })).zones["B"]
        verify(c.leftOn && c.rightOn && c.containLeft && c.containRight)
    }

    // Each monitor judged on its own width: a wide primary and a laptop.
    function test_compact_per_monitor() {
        var ms = [at("A", 0, 0, 3440, 1440, { primary: true }), at("L", -1920, 200, 1920, 1200)]
        var r = Geo.zonesFor(ms, opts({}))
        var a = r.zones["A"], l = r.zones["L"]
        verify(!a.compact && l.compact)
        verify(!r.compact)
        verify(a.innerLeft && l.innerRight)                       // overlapping only in part
        compare([a.GL, a.GR, l.GL, l.GR], [0, 420, 100, 0])
        compare(l.unit, Math.round(0.16 * 1920))
        // A 4K screen at 150 % shows 2560 px: compact, its sizes at its scale.
        var k = Geo.zonesFor([ms[0], at("K", 3440, 0, 3840, 2160, { dpi: 144 })], opts({ dpi: 96 })).zones["K"]
        verify(k.compact)
        compare(k.scale, 1.5)
        compare([k.GL, k.GR, k.inset], [0, 150, 9])
        compare(k.fr, 3440 + 3840 - 9 - 150)
        compare(a.scale, 1)
    }

    // Every monitor switched off: the primary counts as on.
    function test_none_enabled() {
        var ms = [at("A", 0, 0, 2560, 1440), at("B", 2560, 0, 3440, 1440, { primary: true })]
        var r = Geo.zonesFor(ms, opts({ disabled: ["kA", "kB"] }))
        compare(Object.keys(r.zones), ["B"])
        verify(r.zones["B"].primary)
        verify(!r.zones["B"].leftOn && r.zones["B"].rightOn)     // A is still its neighbour
        function ids(list) { return list.map(function(m) { return m.id }) }
        compare(ids(Geo.enabledMonitors(ms, ["kA", "kB"])), ["B"])
        compare(ids(Geo.enabledMonitors(ms, ["kB"])), ["A"])
        compare(ids(Geo.enabledMonitors(ms, [])), ["A", "B"])
        // An object of keys does as well as a list.
        compare(Object.keys(Geo.zonesFor(ms, opts({ disabled: { kA: true } })).zones), ["B"])
        verify(Geo.zonesFor([], opts({})) === null)
    }

    // Too narrow for both sides: the inner side goes (contained), else the left.
    function test_narrow_fallback() {
        var ms = [at("A", 0, 0, 1600, 1000, { primary: true }), at("B", 1600, 0, 1600, 1000)]
        var o = opts({ compactMaxWidth: 1000, minFocusWidth: 1200, innerEdges: "contained" })
        var r = Geo.zonesFor(ms, o)
        verify(r.zones["A"].narrowFallback && r.zones["A"].leftOn && !r.zones["A"].rightOn)
        verify(r.zones["B"].narrowFallback && !r.zones["B"].leftOn && r.zones["B"].rightOn)
        var one = Geo.zonesFor([ms[0]], o).zones["A"]
        verify(one.narrowFallback && !one.leftOn && one.rightOn)
    }

    function zone() {
        return { uw: 3000, uh: 1500, mw: 3000, y0: 8, y1: 1492, left: { x0: 8, x1: 500 }, right: { x0: 2500, x1: 2992 } }
    }
    readonly property var defs: ({ defaultWidth: 0.30, defaultHeight: 0.40, minHeight: 120 })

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
