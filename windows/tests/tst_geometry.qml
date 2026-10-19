import QtQuick
import QtTest
import "../qml/StashGeometry.js" as Geo

// StashGeometry.js: the gutter cap, the default stash size and when a size
// is worth remembering.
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
