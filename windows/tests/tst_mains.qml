import QtQuick
import QtTest
import "../qml/StashGeometry.js" as Geo

// The main window's pure parts (StashGeometry.js): which gutter a window
// leaving the stage goes to, which window a stage is left to, and where a
// dialog is centred.
TestCase {
    name: "Mains"

    // A stage from x 400 to 1600 (its middle at 1000), both gutters on.
    readonly property var zone: ({ id: "A", fl: 400, fr: 1600, leftOn: true, rightOn: true })
    function win(addr, order, x, extra) {
        return Object.assign({ addr: addr, order: order, at: [x, 100], size: [400, 300], monitor: "A" }, extra || {})
    }
    function onStage(c) { var cx = c.at[0] + c.size[0] / 2; return cx >= zone.fl && cx <= zone.fr }
    function any(c) { return true }

    function test_side_is_the_nearer_gutter() {
        compare(Geo.stashSide(zone, 700, { left: 3, right: 0 }, 16), "left")
        compare(Geo.stashSide(zone, 1300, { left: 0, right: 3 }, 16), "right")
    }

    function test_a_centred_window_goes_where_fewer_are() {
        compare(Geo.stashSide(zone, 1000, { left: 2, right: 1 }, 16), "right")
        compare(Geo.stashSide(zone, 1010, { left: 1, right: 2 }, 16), "left")
        compare(Geo.stashSide(zone, 990, { left: 2, right: 1 }, 16), "right")
    }

    function test_even_piles_take_it_on_the_left() {
        compare(Geo.stashSide(zone, 1000, { left: 1, right: 1 }, 16), "left")
        compare(Geo.stashSide(zone, 1000, { left: 0, right: 0 }, 16), "left")
    }

    function test_one_gutter_takes_everything() {
        var l = Object.assign({}, zone, { rightOn: false }), r = Object.assign({}, zone, { leftOn: false })
        compare(Geo.stashSide(l, 1500, { left: 9, right: 0 }, 16), "left")
        compare(Geo.stashSide(r, 500, { left: 0, right: 9 }, 16), "right")
    }

    function test_the_focused_window_keeps_the_stage() {
        var cl = [win("a", 0, 800), win("b", 1, 800), win("c", 2, 800)]
        compare(Geo.stageKeep(cl, "b", "c", any, onStage).addr, "b")
    }

    function test_without_focus_the_one_that_had_it_keeps_it() {
        var cl = [win("a", 0, 800), win("b", 1, 800), win("c", 2, 800)]
        compare(Geo.stageKeep(cl, "", "c", any, onStage).addr, "c")
        compare(Geo.stageKeep(cl, "gone", "c", any, onStage).addr, "c")
    }

    function test_else_the_frontmost_on_the_stage() {
        // "a" is in front but lies in a gutter.
        var cl = [win("a", 0, -100), win("c", 2, 800), win("b", 1, 800)]
        compare(Geo.stageKeep(cl, "", "", any, onStage).addr, "b")
        compare(Geo.stageKeep(cl, "", "gone", any, onStage).addr, "b")
    }

    function test_a_focused_window_off_the_stage_still_keeps_it() {
        var cl = [win("a", 0, -100), win("b", 1, 800)]
        compare(Geo.stageKeep(cl, "a", "", any, onStage).addr, "a")
    }

    function test_only_candidates_count() {
        var cl = [win("a", 0, 800, { dialog: true }), win("b", 1, 800), win("c", 2, 800, { dialog: true })]
        function normal(c) { return !c.dialog }
        compare(Geo.stageKeep(cl, "a", "c", normal, onStage).addr, "b")
        compare(Geo.stageKeep([cl[0], cl[2]], "a", "c", normal, onStage), null)
        compare(Geo.stageKeep([], "a", "c", any, onStage), null)
    }

    readonly property var stage: ({ x: 400, y: 50, w: 1200, h: 1000 })
    readonly property var screen: ({ x: 0, y: 0, w: 2000, h: 1080 })

    function test_a_dialog_is_centred_on_the_stage() {
        compare(Geo.centred({ w: 400, h: 200 }, stage, screen), { x: 800, y: 450 })
        compare(Geo.centred({ w: 401, h: 201 }, stage, screen), { x: 800, y: 450 })   // whole pixels
    }

    function test_one_wider_than_the_stage_is_centred_anyway() {
        compare(Geo.centred({ w: 1600, h: 200 }, stage, screen), { x: 200, y: 450 })
    }

    function test_it_is_kept_inside_the_screen() {
        // Taller than the stage.
        compare(Geo.centred({ w: 400, h: 1060 }, stage, screen), { x: 800, y: 20 })
        // ... and a stage that sits low on the screen.
        var low = { x: 400, y: 300, w: 1200, h: 780 }
        compare(Geo.centred({ w: 400, h: 1000 }, low, screen), { x: 800, y: 80 })
        // A narrow stage at the far edge of a second screen.
        var second = { x: 2000, y: 0, w: 1000, h: 1080 }
        compare(Geo.centred({ w: 900, h: 200 }, { x: 2600, y: 0, w: 400, h: 1080 }, second), { x: 2100, y: 440 })
    }

    function test_one_bigger_than_the_screen_keeps_its_corner_on_it() {
        compare(Geo.centred({ w: 2400, h: 1200 }, stage, screen), { x: 0, y: 0 })
    }
}
