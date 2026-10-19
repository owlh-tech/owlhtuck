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
        compare(svc.sides, "right")
        verify(!left.checked)
        mouseClick(right)
        compare(svc.sides, "right")
        verify(right.checked, "the right gutter springs back on")
        mouseClick(left)
        compare(svc.sides, "both")
    }

    function test_slider_applies_on_release() {
        var s = findChild(page, "ratioSlider")
        svc.calls = []
        // Half way along the track (150 px, a 20 px thumb): 0.20.
        mousePress(s, 75, s.height / 2)
        for (var x = 75; x <= 95; x += 2) mouseMove(s, x, s.height / 2)
        compare(_called("setValue").length, 0, "nothing while the drag is quick")
        mouseMove(s, 75, s.height / 2)
        mouseRelease(s, 75, s.height / 2)
        compare(_called("setValue"), [["setValue", "ratio", 0.2]])
        compare(svc.ratio, 0.2)
        // A slow drag hands values on as it goes.
        svc.calls = []
        mousePress(s, 75, s.height / 2)
        mouseMove(s, 140, s.height / 2)
        wait(400)
        verify(_called("setValue").length >= 1)
        mouseRelease(s, 140, s.height / 2)
        compare(svc.ratio, 0.3)
        // Keys step.
        s.forceActiveFocus()
        keyClick(Qt.Key_Left)
        compare(svc.ratio, 0.29)
    }

    function test_start_button_combo() {
        var c = findChild(page, "startCombo")
        compare(c.currentIndex, 2)
        c.forceActiveFocus()
        keyClick(Qt.Key_Up)
        compare(svc.startButton, "start")
        keyClick(Qt.Key_Up)
        compare(svc.startButton, "palette")
    }

    function test_rail_position_combo() {
        var c = findChild(page, "railCombo")
        compare(c.currentIndex, 0)
        c.forceActiveFocus()
        keyClick(Qt.Key_Down)
        compare(svc.railPosition, "bottom")
        keyClick(Qt.Key_Up)
        compare(svc.railPosition, "top")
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
        mouseClick(_button("Reset to defaults"))
        compare(_called("resetDefaults").length, 1)
        mouseClick(forget)
        verify(!forget.enabled)
        compare(_cards()[12].description, "0 apps")
        mouseClick(findChild(page, "enabledToggle"))
        compare(_called("setEnabled"), [["setEnabled", false, undefined]])
        verify(!restore.enabled)
    }
}
}
