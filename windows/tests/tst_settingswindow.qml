import QtQuick
import QtTest
import TuckWin

// The settings page with a stand-in service (StubService.qml), offscreen:
// it loads without a warning, has the spec's rows in the spec's order, and
// its controls ask the service for what they should. Run by
// `build.cmd test`, which makes the TuckWin module importable from the
// sources.
Item {
    id: root
    width: 680
    height: 2400

TestCase {
    id: tc
    name: "SettingsWindow"
    when: windowShown

    // A fresh service and page for each test.
    property var svc: null
    property var page: null
    Component { id: stubC; StubService {} }
    Component { id: pageC; SettingsPage { width: 680; height: 2400 } }

    function init() {
        failOnWarning(/.*/)
        Theme.appMotion = false
        Theme.appScale = 1
        svc = createTemporaryObject(stubC, tc)
        page = createTemporaryObject(pageC, root, { service: svc })
        verify(page)
        waitForRendering(page)
    }

    function _all(item, pred, out) {
        out = out || []
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (pred(c)) out.push(c)
            _all(c, pred, out)
        }
        return out
    }
    function _cards() { return _all(page, function(c) { return c.sub !== undefined && c.title !== undefined && c.visible }) }
    function _button(text) {
        var b = _all(page, function(c) { return c.accent !== undefined && c.text === text && c.visible })
        return b.length ? b[0] : null
    }
    function _called(name) { return svc.calls.filter(function(c) { return c[0] === name }) }

    function test_rows_in_order() {
        compare(_cards().map(function(c) { return c.title }),
                ["Stash mode", "Sides", "Left gutter", "Right gutter",
                 "Width", "Large screen", "At most (large screen)", "Small screen",
                 "Default size", "Width", "Height", "Minimum height", "Remembered sizes",
                 "Start at sign-in", "Keep a stash out after a click",
                 "Win+Alt+H / L takes all the app's windows", "Shake a window to stash the others",
                 "Animation time",
                 "Rail", "Position", "Start button opens", "Hide the taskbar",
                 "Apps left alone", "Steam", "Xbox Game Bar", "^game.*"])
        var head = _cards()[0]
        compare(head.description, "3 windows stashed")
        compare(_cards()[12].description, "7 apps")
        verify(_button("Reset to defaults"))
    }

    function test_both_sides_off_is_refused() {
        var left = findChild(page, "leftToggle"), right = findChild(page, "rightToggle")
        verify(left.checked && right.checked)
        mouseClick(left)
        compare(page.val("sides"), "right")
        verify(!left.checked)
        mouseClick(right)
        compare(page.val("sides"), "right")
        verify(right.checked, "the right gutter springs back on")
        mouseClick(left)
        compare(page.val("sides"), "both")
        compare(page.pending, 0, "back where the service is: nothing to apply")
        compare(svc.sides, "both")
    }

    function test_slider_edits_the_draft() {
        var s = findChild(page, "ratioSlider")
        // Half way along the track (150 px, a 20 px thumb): 0.20.
        mousePress(s, 75, s.height / 2)
        for (var x = 75; x <= 95; x += 2) mouseMove(s, x, s.height / 2)
        mouseMove(s, 75, s.height / 2)
        mouseRelease(s, 75, s.height / 2)
        compare(page.val("ratio"), 0.2)
        compare(svc.ratio, 0.16, "the shell hasn't heard")
        // A slow drag hands values on as it goes.
        mousePress(s, 75, s.height / 2)
        mouseMove(s, 140, s.height / 2)
        wait(400)
        compare(page.val("ratio"), 0.3)
        mouseRelease(s, 140, s.height / 2)
        // Keys step.
        s.forceActiveFocus()
        keyClick(Qt.Key_Left)
        compare(page.val("ratio"), 0.29)
        compare(_called("setValue").length + _called("setValues").length, 0)
    }

    function test_apply_and_discard() {
        var bar = findChild(page, "applyBar")
        verify(!bar.visible)
        mouseClick(findChild(page, "rightToggle"))
        page.put("motionMs", 200)
        page.put("startButton", "pocket")       // what the service has: not a change
        compare(page.pending, 2)
        tryVerify(function() { return bar.visible && bar.y === page.height - bar.height })
        compare(bar.children.filter(function(c) { return c.text !== undefined })[0].text, "2 changes not applied yet")
        mouseClick(findChild(page, "applyButton"))
        compare(_called("setValues"), [["setValues", { sides: "left", motionMs: 200 }, undefined]])
        compare(svc.sides, "left")
        compare(svc.motionMs, 200)
        compare(page.pending, 0)
        tryVerify(function() { return !bar.visible })
        // Discard drops the draft; the controls show the service again.
        page.put("ratio", 0.25)
        verify(page.pending)
        mouseClick(_button("Discard"))
        compare(page.pending, 0)
        compare(findChild(page, "ratioSlider").value, 0.16)
        compare(_called("setValues").length, 1)
    }

    function test_preview() {
        var pv = findChild(page, "preview")
        verify(pv)
        compare(pv.layout.recs.length, 5)
        // Each screen lays out; the ultrawide is wide, the laptop compact.
        pv.screenIndex = 0
        verify(!pv.layout.r.compact)
        var wide = pv.layout.hair.x
        pv.screenIndex = 2
        verify(pv.layout.r.compact)
        pv.screenIndex = 0
        // It follows the draft: a wider gutter moves the hairline in.
        page.put("ratio", 0.10)
        verify(pv.layout.hair.x < wide)
        // One side only: every stash goes to the other.
        page.put("sides", "right")
        verify(pv.layout.recs.every(function(r) { return r.side === "right" }))
        // A stash under the pointer peeks: all of it on the screen.
        var r = pv.layout.recs[3]
        pv.event({ type: "enter", target: r.addr })
        compare(pv.poseOf(r), "peek")
        var p = pv.rectOf(r)
        verify(p.x + p.w <= pv.layout.z.mw && p.x >= 0)
        // To the stage: it tucks.
        var k = pv.scale, sx = (pv.layout.hair.x + pv.layout.hair.w / 2) * k, sy = (pv.layout.hair.y + 40) * k
        pv.pointAt(sx, sy, false)
        compare(pv.poseOf(r), "tucked")
        // A click holds it out while the button is down, without click-hold.
        pv.event({ type: "press", target: r.addr })
        compare(pv.poseOf(r), "held")
        pv.pointAt(sx, sy, true)
        compare(pv.poseOf(r), "held", "held over the stage")
        pv.releaseAt(sx, sy)
        compare(pv.poseOf(r), "tucked", "the button up, the pointer on the stage")
        // With click-hold it stays out after the button comes up, until a
        // click somewhere else.
        page.put("clickHold", true)
        pv.event({ type: "press", target: r.addr })
        pv.releaseAt(sx, sy)
        compare(pv.poseOf(r), "held")
        pv.pressAt(sx, sy)
        compare(pv.poseOf(r), "tucked")
        // Click-hold switched off lets a held stash go.
        pv.event({ type: "press", target: r.addr })
        page.put("clickHold", false)
        verify(pv.poseOf(r) !== "held")
    }

    function test_start_button_combo() {
        var c = findChild(page, "startCombo")
        compare(c.currentIndex, 2)
        c.forceActiveFocus()
        keyClick(Qt.Key_Up)
        compare(page.val("startButton"), "start")
        keyClick(Qt.Key_Up)
        compare(page.val("startButton"), "palette")
    }

    function test_rail_position_combo() {
        var c = findChild(page, "railCombo")
        compare(c.currentIndex, 0)
        c.forceActiveFocus()
        keyClick(Qt.Key_Down)
        compare(page.val("railPosition"), "bottom")
        keyClick(Qt.Key_Up)
        compare(page.val("railPosition"), "top")
    }

    function test_never_stashed() {
        var b = _button("Add app"), menu = findChild(page, "addMenu")
        verify(b && menu)
        mouseClick(b)
        verify(menu.shown)
        compare(menu.items.map(function(i) { return i.text }), ["Visual Studio Code", "Notepad"])
        // Opened by the pointer, nothing is highlighted yet: Down takes the
        // first row, Down again the second.
        compare(menu.current, -1)
        keyClick(Qt.Key_Down)
        keyClick(Qt.Key_Down)
        keyClick(Qt.Key_Return)
        verify(!menu.shown)
        compare(_called("addExclude"), [["addExclude", "notepad.exe", undefined]])
        compare(_cards().slice(-1)[0].title, "Notepad")
        waitForRendering(page)     // the rows laid out again
        mouseClick(_all(page, function(c) { return c.accent !== undefined && c.text === "Remove" && c.visible })[0])
        compare(_called("removeExclude"), [["removeExclude", "steam\\.exe", undefined]])
        compare(_cards().filter(function(c) { return c.title === "Steam" }).length, 0)
    }

    function test_buttons() {
        var forget = _button("Forget"), restore = _button("Restore all")
        verify(forget.enabled && restore.enabled)
        page.put("ratio", 0.25)
        page.put("rail", false)
        mouseClick(_button("Reset to defaults"))
        compare(page.val("ratio"), 0.16)
        compare(page.val("rail"), false, "the rail isn't one of the reset settings")
        compare(_called("resetDefaults").length, 0)
        mouseClick(forget)
        verify(!forget.enabled)
        compare(_cards()[12].description, "0 apps")
        mouseClick(findChild(page, "enabledToggle"))
        compare(_called("setEnabled"), [["setEnabled", false, undefined]])
        verify(!restore.enabled)
    }
}
}
