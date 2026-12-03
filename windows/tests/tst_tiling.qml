import QtQuick
import QtTest
import "../qml/StashGeometry.js" as Geo

// Tiling on the stage (StashGeometry.js, the dwindle part): the same cases,
// and numbers, as the Mac's Tests/StashCoreTests/TilingTests.swift.
TestCase {
    name: "Tiling"

    readonly property var stage: ({ x: 100, y: 0, w: 1608, h: 1000 })
    function rc(x, y, w, h) { return { x: x, y: y, w: w, h: h } }
    function inter(a, b) { return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h }
    function addrs(t) { return t.list.map(function(m) { return m.addr }) }
    function tiles() {
        var t = null
        for (var i = 0; i < arguments.length; i++) t = Geo.tileAdd(t, arguments[i], null)
        return t
    }

    function test_one_window_fills_the_stage() {
        compare(Geo.dwindle(stage, 1, 8), [stage])
        compare(Geo.dwindle(stage, 0, 8), [])
    }

    function test_two_side_by_side_on_a_wide_stage() {
        var r = Geo.dwindle(stage, 2, 8)
        compare(r[0], rc(100, 0, 800, 1000))
        compare(r[1], rc(908, 0, 800, 1000))
    }

    function test_third_splits_the_last_over_and_under() {
        var r = Geo.dwindle(stage, 3, 8)
        compare(r[0], rc(100, 0, 800, 1000))
        compare(r[1], rc(908, 0, 800, 496))
        compare(r[2], rc(908, 504, 800, 496))
    }

    function test_third_goes_over_and_under_on_an_ultrawide_too() {
        var wide = rc(0, 0, 3008, 1000)        // the half is still wider than tall
        var r = Geo.dwindle(wide, 3, 8)
        compare(r[1], rc(1508, 0, 1500, 496))
        compare(r[2], rc(1508, 504, 1500, 496))
        compare(Geo.dwindle(wide, 4, 8)[3].h, 496)   // the fourth goes side by side again
    }

    function test_a_tall_stage_starts_over_and_under() {
        var r = Geo.dwindle(rc(0, 0, 1000, 1600), 2, 8)
        compare(r[0], rc(0, 0, 1000, 796))
        compare(r[1], rc(0, 804, 1000, 796))
    }

    function test_tiles_stay_inside_and_do_not_overlap() {
        for (var n = 1; n <= 7; n++) {
            var r = Geo.dwindle(stage, n, 8)
            compare(r.length, n)
            for (var i = 0; i < n; i++) {
                var a = r[i]
                verify(a.x >= stage.x && a.y >= stage.y && a.x + a.w <= stage.x + stage.w && a.y + a.h <= stage.y + stage.h)
                for (var j = i + 1; j < n; j++) verify(!inter(a, r[j]), n + ": " + JSON.stringify(a) + " " + JSON.stringify(r[j]))
            }
        }
    }

    function test_ratios_move_the_split() {
        var r = Geo.dwindle(stage, 2, 8, [0.25])
        compare(r[0], rc(100, 0, 400, 1000))
        compare(r[1], rc(508, 0, 1200, 1000))
    }

    function test_dragging_the_middle_of_two_moves_the_split() {
        // The left window's right edge dragged from 900 to 1300.
        compare(Geo.resizedTileRatios(stage, 2, 8, [], 0, rc(100, 0, 1200, 1000)), [0.75])
        // The same line from the right window's left edge.
        var right = Geo.resizedTileRatios(stage, 2, 8, [], 1, rc(1308, 0, 400, 1000))
        compare(right, [0.75])
        compare(Geo.dwindle(stage, 2, 8, right)[1], rc(1308, 0, 400, 1000))
    }

    function test_outer_edges_and_still_edges_change_nothing() {
        // The left window's top edge lies on the stage's edge.
        compare(Geo.resizedTileRatios(stage, 2, 8, [0.3], 0, rc(100, 100, 480, 900)), [0.3])
    }

    function test_each_edge_moves_its_own_split() {
        // A | (B / C). B's left edge moves split 0, its bottom edge split 1.
        var b = Geo.resizedTileRatios(stage, 3, 8, [], 1, rc(508, 0, 1200, 746))
        compare(b[0], 0.25)
        // What is left is wider than tall but still splits over and under.
        compare(Geo.dwindle(stage, 3, 8, b)[1], rc(508, 0, 1200, 746))
        // C's top edge moves split 1, not 0.
        var c = Geo.resizedTileRatios(stage, 3, 8, [], 2, rc(908, 254, 800, 746))
        compare(c[0], 0.5)
        compare(Geo.dwindle(stage, 3, 8, c)[2], rc(908, 254, 800, 746))
    }

    function test_ratios_are_clamped() {
        compare(Geo.resizedTileRatios(stage, 2, 8, [], 0, rc(100, 0, 20, 1000)), [Geo.TILE_RATIO_MIN])
        compare(Geo.resizedTileRatios(stage, 2, 8, [], 0, rc(100, 0, 1600, 1000)), [Geo.TILE_RATIO_MAX])
    }

    function test_splits_follow_as_windows_come_and_go() {
        var t = tiles("1", "2", "3")
        t = Geo.tileResized(t, "1", stage, 8, rc(100, 0, 1200, 1000))
        compare(t.splits, [0.75, 0.5])
        compare(Geo.dwindle(stage, 3, 8, t.splits)[1], rc(1308, 0, 400, 496))
        t = Geo.tileSwap(t, "1", "2")                   // the tiles stay, the windows trade
        compare(addrs(t), ["2", "1", "3"])
        compare(t.splits, [0.75, 0.5])
        t = Geo.tileRemove(t, "3")                      // last: the split before it goes
        compare(t.splits, [0.75])
        t = Geo.tileRemove(t, "1")
        compare(t.splits, [])
        t = Geo.tileAdd(t, "4", null)
        compare(Geo.dwindle(stage, t.list.length, 8, t.splits)[1], rc(908, 0, 800, 1000))
    }

    function test_removing_the_first_takes_its_own_split() {
        var t = { list: tiles("1", "2", "3").list, splits: [0.3, 0.7] }
        t = Geo.tileRemove(t, "1")
        compare(addrs(t), ["2", "3"])
        compare(t.splits, [0.7])
    }

    function test_order_is_kept_and_adding_again_changes_nothing() {
        var t = tiles("1", "2", "3")
        var same = Geo.tileAdd(t, "1", null)
        compare(addrs(same), ["1", "2", "3"])
        t = Geo.tileRemove(t, "1")
        compare(addrs(t), ["2", "3"])
        compare(Geo.tileRemove(t, "9"), t)
    }

    function test_a_swapped_in_stash_takes_the_tiles_place() {
        var t = Geo.tileReplace(tiles("1", "2"), "1", "9", rc(0, 0, 500, 500))
        compare(addrs(t), ["9", "2"])
        compare(t.list[0].pre, rc(0, 0, 500, 500))
    }

    function test_the_functions_never_change_what_they_are_given() {
        var t = tiles("1", "2")
        Geo.tileAdd(t, "3", null); Geo.tileRemove(t, "1"); Geo.tileSwap(t, "1", "2")
        Geo.tileResized(t, "1", stage, 8, rc(100, 0, 1200, 1000))
        compare(addrs(t), ["1", "2"])
        compare(t.splits, [])
    }

    // A | B over C: A = 0, B = 1, C = 2.
    readonly property var three: Geo.dwindle(rc(0, 0, 1608, 1000), 3, 8)

    function test_neighbor_left_and_right() {
        compare(Geo.neighbor(0, three, "right"), 1)   // B and C as near: B, whose middle is nearest
        compare(Geo.neighbor(1, three, "left"), 0)
        compare(Geo.neighbor(2, three, "left"), 0)
        compare(Geo.neighbor(0, three, "left"), -1)
    }

    function test_neighbor_up_and_down() {
        compare(Geo.neighbor(1, three, "down"), 2)
        compare(Geo.neighbor(2, three, "up"), 1)
        compare(Geo.neighbor(0, three, "up"), -1)
        compare(Geo.neighbor(0, three, "down"), -1)
    }
}
