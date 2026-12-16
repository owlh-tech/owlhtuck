import QtQuick
import QtTest
import TuckWin
import "../qml/Settings.js" as Settings

// The settings page with a stand-in service (StubService.qml), offscreen:
// it loads without a warning, has its pages in the Mac's order with the
// rows in each, and its controls ask the service for what they should. Run by
// `build.cmd test`, which makes the TuckWin module importable from the
// sources.
Item {
    id: root
    width: 960
    height: 2400

TestCase {
    id: tc
    name: "SettingsWindow"
    when: windowShown

    // A fresh service and page for each test.
    property var svc: null
    property var page: null
    Component { id: stubC; StubService {} }
    Component { id: pageC; SettingsPage { width: 960; height: 2400 } }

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

    function _titles() { return _cards().map(function(c) { return c.title }) }
    // A page, as a click in the navigation pane shows it.
    function _show(title) {
        var e = findChild(page, "nav_" + title)
        verify(e, title)
        mouseClick(e)
        compare(page.currentPane.title, title)
        compare(findChild(page, "pageTitle").text, title)
        waitForRendering(page)
    }

    function test_pages_in_order() {
        compare(page.panes.map(function(p) { return p.title }),
                ["General", "Gutters", "Stashes", "Monitors", "Apps", "Rail", "Keyboard"])
        compare(page.currentPane.title, "General", "it opens on General")
        compare(_titles(),
                ["OwlhTuck", "Releases", "Licence", "Language",
                 "Stash mode", "Start at sign-in",
                 "Keep a stash out after a click", "Shake a window to stash the others",
                 "New windows fill the stage", "Tiling",
                 "Window title on spines", "Unread badges on spines", "App colour", "Animation time"])
        compare(_cards()[4].description, "3 windows stashed")
        verify(_button("Reset to defaults"))
        // Without the app behind it, nothing to check with: the button is
        // there but off, and nothing is sent.
        verify(_button("Check for updates"))
        verify(!_button("Check for updates").enabled)
        verify(!_button("Open release page"))
        _show("Gutters")
        compare(_titles(), ["Sides", "Left gutter", "Right gutter",
                            "Width", "Large screen", "At most (large screen)", "Small screen", "Line around the stage"])
        verify(!_button("Reset to defaults"), "only on General")
        _show("Stashes")
        compare(_titles(), ["Default size", "Width", "Height", "Minimum height", "Stagger", "Remembered sizes"])
        compare(_cards()[5].description, "7 apps")
        _show("Monitors")
        compare(_titles(), ["One monitor"])
        _show("Apps")
        compare(_titles(), ["Apps left alone", "Steam", "Xbox Game Bar", "^game.*", "App colours"])
        _show("Rail")
        compare(_titles(), ["Rail", "Position", "Start button opens", "Start button colour", "Hide the taskbar"])
        _show("Keyboard")
        compare(_titles(), ["Win+Alt+H / L takes all the app's windows",
                            "Stash to the left", "Stash to the right",
                            "Bring the stash out, or leave the window alone on its stage",
                            "Stash all the others", "Swap a stash and the stage", "Put all stashes back",
                            "Swap the stash you click and the stage",
                            "Move a tile left", "Move a tile down", "Move a tile up", "Move a tile right",
                            "Reset all shortcuts"])
        compare(_cards()[0].description, "Its other windows on the same stage go to the same side. Win+Alt+Left / Right too")
        var caps = _all(page, function(c) { return c.objectName === "keyCaps" && c.visible })
        compare(caps[0].keys, ["Win", "Alt", "H"])
        compare(caps[0].Accessible.name, "Win+Alt+H")
        compare(caps[1].keys, ["Win", "Alt", "Left"])
    }

    // ── Shortcuts ───────────────────────────────────────────────
    // A stand-in for Backend's part in recording: the keys Windows won't
    // give (`busy`, as combinations), the ones it refused to register.
    Component {
        id: keysC
        QtObject {
            property var monitors: []
            property bool touchpad: false
            property bool threeFingerFree: true
            property string version: "0.0.0"
            property var updates: null
            property bool autostart: false
            property var hotkeysTaken: []
            property var busy: []
            property var recordCalls: []
            signal keyRecorded(int mods, int vk)
            signal recordingEnded()
            function recordKeys(on) { recordCalls = recordCalls.concat([on]) }
            function hotkeyFree(mods, vk) {
                for (var i = 0; i < busy.length; i++) {
                    var k = Settings.keysOf(busy[i])
                    if (k.mods === mods && k.vk === vk) return false
                }
                return true
            }
            function refreshTouchpad() {}
            function openSettings(p) {}
        }
    }
    readonly property int win: 8
    readonly property int alt: 1
    readonly property int shift: 4
    function _keyboard() {
        var b = createTemporaryObject(keysC, tc)
        page.backend = b
        _show("Keyboard")
        return b
    }
    function _card(title) { return _cards().filter(function(c) { return c.title === title })[0] }

    // Click, press the new keys, Apply.
    function test_record_and_apply() {
        var b = _keyboard()
        var r = findChild(page, "recorder_swap")
        verify(r)
        mouseClick(r)
        compare(page.recording, "swap")
        compare(b.recordCalls, [true], "the hook records, tuck's own keys let go")
        compare(_card("Swap a stash and the stage").description, "Esc cancels, Backspace removes the key")
        b.keyRecorded(win | alt, 0x4E)                     // Win+Alt+N
        compare(page.recording, "")
        compare(b.recordCalls, [true, false])
        compare(page.hotkey("swap"), "Win+Alt+N")
        compare(page.draft.hotkeys, { swap: "Win+Alt+N" })
        compare(svc.hotkeys, {}, "nothing until Apply")
        verify(findChild(page, "reset_swap").visible)
        mouseClick(findChild(page, "applyButton"))
        compare(svc.hotkeys, { swap: "Win+Alt+N" })
        compare(page.pending, 0)
        // Back to the default on that row, and it is the setting's again.
        waitForRendering(page)
        mouseClick(findChild(page, "reset_swap"))
        compare(page.hotkey("swap"), "Win+Alt+J")
        compare(page.draft.hotkeys, {})
    }

    // A key that is taken is refused, and the row keeps its key.
    function test_taken_key_is_refused() {
        var b = _keyboard()
        b.busy = ["Ctrl+Alt+T"]
        page.startRecording("swap")
        b.keyRecorded(win | alt, 0x4B)                     // Win+Alt+K: the microphone
        compare(page.hotkey("swap"), "Win+Alt+J")
        compare(page.recording, "")
        var w = _card("Swap a stash and the stage").warning
        verify(w.indexOf("microphone") >= 0, w)
        verify(w.indexOf("It stays Win+Alt+J") >= 0, w)
        page.startRecording("swap")
        compare(_card("Swap a stash and the stage").warning, "", "a new try starts clean")
        b.keyRecorded(win | alt, 0x48)                     // Win+Alt+H: stashing left has it
        compare(_card("Swap a stash and the stage").warning,
                "Win+Alt+H is already used for stashing to the left. It stays Win+Alt+J")
        page.startRecording("swap")
        b.keyRecorded(2 | alt, 0x54)                       // another program has Ctrl+Alt+T
        verify(_card("Swap a stash and the stage").warning.indexOf("taken by another program") >= 0)
        compare(page.pending, 0, "nothing drafted")
    }

    // A key that can't be one keeps the recording going; Esc cancels,
    // Backspace removes the key.
    function test_record_keys_of_its_own() {
        var b = _keyboard()
        page.startRecording("leftArrow")
        b.keyRecorded(0, 0x48)                             // H alone
        compare(page.recording, "leftArrow", "still waiting")
        verify(_card("Stash to the left").warning.indexOf("Hold Win, Ctrl or Alt") >= 0)
        b.keyRecorded(0, 0x1B)                             // Esc
        compare(page.recording, "")
        compare(page.hotkey("leftArrow"), "Win+Alt+Left")
        page.startRecording("leftArrow")
        b.keyRecorded(0, 0x08)                             // Backspace
        compare(page.hotkey("leftArrow"), "")
        compare(_cards()[0].description, "Its other windows on the same stage go to the same side. Win+Alt+Right too")
        var none = _all(findChild(page, "recorder_leftArrow"), function(c) { return c.text === "None" && c.visible })
        compare(none.length, 1)
        // Clicked again while recording, it stops.
        page.startRecording("right")
        page.startRecording("right")
        compare(page.recording, "")
        // Showing another page ends a recording too.
        page.startRecording("right")
        _show("General")
        compare(page.recording, "")
        compare(b.recordCalls[b.recordCalls.length - 1], false)
    }

    // A key moved off one row is free for another; Reset all puts every
    // key back.
    function test_swap_keys_and_reset_all() {
        var b = _keyboard()
        page.startRecording("left")
        b.keyRecorded(win | alt, 0x59)                     // Win+Alt+Y
        page.startRecording("swap")
        b.keyRecorded(win | alt, 0x48)                     // Win+Alt+H, free now
        compare(page.draft.hotkeys, { left: "Win+Alt+Y", swap: "Win+Alt+H" })
        compare(_cards()[0].title, "Win+Alt+Y / L takes all the app's windows")
        verify(findChild(page, "resetHotkeys").enabled)
        mouseClick(findChild(page, "resetHotkeys"))
        compare(page.pending, 0)
        verify(!findChild(page, "resetHotkeys").enabled)
    }

    // A key Windows refused to register says so on its row, until the row
    // gets another.
    function test_taken_after_apply() {
        var b = _keyboard()
        b.hotkeysTaken = ["others"]
        verify(_card("Stash all the others").warning.indexOf("Another program has Win+Alt+Space") >= 0)
        compare(_card("Stash to the left").warning, "")
        page.putHotkey("others", "Win+Alt+O")
        compare(_card("Stash all the others").warning, "", "the new key isn't known to be taken")
    }

    // The keyboard goes through the pages too, and comes back to the top.
    function test_nav_keys() {
        var nav = findChild(page, "nav")
        nav.forceActiveFocus()
        keyClick(Qt.Key_Down)
        compare(page.currentPane.title, "Gutters")
        keyClick(Qt.Key_End)
        compare(page.currentPane.title, "Keyboard")
        keyClick(Qt.Key_Down)
        compare(page.currentPane.title, "Keyboard", "no further than the last")
        keyClick(Qt.Key_Up)
        compare(page.currentPane.title, "Rail")
        keyClick(Qt.Key_Home)
        compare(page.currentPane.title, "General")
        verify(page.show("Apps"))
        compare(nav.current, 4, "the pane follows a page shown from outside")
    }

    // A page that holds changes has a dot, on every page, until Apply.
    function test_nav_dots() {
        var dots = function() {
            return page.panes.filter(function(p) {
                return findChild(findChild(page, "nav_" + p.title), "navDot").visible
            }).map(function(p) { return p.title })
        }
        compare(dots(), [])
        page.put("ratio", 0.25)
        page.put("startLogo", "colorful")
        page.put("stashAppWindows", false)
        compare(dots(), ["Gutters", "Rail", "Keyboard"])
        page.put("ratio", 0.16)
        compare(dots(), ["Rail", "Keyboard"], "back where the service is")
        _show("Rail")
        mouseClick(findChild(page, "applyButton"))
        compare(dots(), [])
        compare(svc.startLogo, "colorful")
        compare(svc.stashAppWindows, false)
    }

    // The gap shows only with tiling on, and both are drafts until Apply.
    function test_gap_shows_with_tiling() {
        var titles = _titles
        verify(titles().indexOf("Gap between tiles") < 0)
        verify(!findChild(page, "tilingToggle").checked)
        page.put("tiling", true)
        verify(findChild(page, "tilingToggle").checked)
        compare(svc.tiling, false)
        compare(titles().indexOf("Gap between tiles"), titles().indexOf("Tiling") + 1)
        page.discard()
        verify(titles().indexOf("Gap between tiles") < 0)
    }

    function test_both_sides_off_is_refused() {
        _show("Gutters")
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
        _show("Gutters")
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
        _show("Gutters")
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

    function _pvKids(pv, name) { return _all(pv, function(c) { return c.objectName === name }) }
    // The middle of a monitor's stage, in the preview's own px.
    function _stagePoint(pv, scr) {
        var b = pv.layout.bounds, k = pv.scale
        return { x: (scr.hair.x + scr.hair.w / 2 - b.x) * k, y: (scr.hair.y + 40 - b.y) * k }
    }

    function test_preview() {
        _show("Gutters")
        var pv = findChild(page, "preview")
        verify(pv)
        // Stashes has one too, following the same draft.
        verify(findChild(page, "stashesPreview"))
        // It says what it is.
        compare(findChild(pv, "previewCaption").text,
                "A preview of your screens with these settings. Nothing changes until you click Apply.")
        verify(!findChild(page, "previewScreen"), "no picker of made-up screens")
        // Nothing stashed: example windows, and the note says so.
        compare(pv.layout.recs.length, 5)
        verify(pv.layout.recs.every(function(r) { return r.example }))
        verify(findChild(pv, "previewNote").text.indexOf("example windows") >= 0)

        // Your monitors, one to one: both, where they sit, with their names.
        page.monitors = twoMonitors
        waitForRendering(page)
        var mons = _pvKids(pv, "previewMonitor")
        compare(mons.length, 2)
        verify(mons[1].x >= mons[0].x + mons[0].width - 1)
        verify(mons[1].y > mons[0].y)
        verify(mons[1].height < mons[0].height)
        fuzzyCompare(mons[0].width / mons[0].height, 3440 / 1440, 0.02)
        fuzzyCompare(mons[1].width / mons[0].width, 1920 / 3440, 0.02)
        compare(_pvKids(pv, "previewNameText").map(function(t) { return t.text }), ["DELL U3419W", "Display 2"])
        // Each by its own width: the ultrawide wide, the other compact.
        var a = pv.layout.screens[0], b = pv.layout.screens[1]
        verify(!a.z.compact && b.z.compact)
        compare(pv.layout.main.id, a.id)
        // The main monitor has the five examples, the other three.
        compare([a.recs.length, b.recs.length], [5, 3])
        // The rail across each stage, at the top.
        verify(a.rail && b.rail)
        verify(a.rail.y < a.hair.y)

        // It follows the draft at once, on every monitor, and nothing is
        // sent: a narrower gutter moves the wide one's hairline out, the
        // small screen's margin the other's.
        var wide = a.hair.x, small = b.hair.x
        page.put("ratio", 0.10)
        verify(pv.layout.screens[0].hair.x < wide)
        compare(pv.layout.screens[1].hair.x, small)
        page.put("stageMargin", 150)
        verify(pv.layout.screens[1].hair.x > small)
        page.put("railPosition", "bottom")
        verify(pv.layout.screens[0].rail.y > pv.layout.screens[0].hair.y)
        compare(_called("setValue").length + _called("setValues").length, 0)
        page.discard()

        // The taskbar where it is, taking its room, unless it is hidden.
        compare(pv.layout.screens[0].taskbar, null)
        var tall = pv.layout.screens[0].hair.h
        page.taskbars = [{ monitor: twoMonitors[0].id, edge: "bottom", size: 48, reserves: true }]
        var t = pv.layout.screens[0].taskbar
        compare([t.y, t.h], [1440 - 48, 48])
        compare(pv.layout.screens[0].hair.h, tall - 48)
        compare(pv.layout.screens[1].taskbar, null)
        page.put("hideTaskbar", true)
        compare(pv.layout.screens[0].taskbar, null)
        compare(pv.layout.screens[0].hair.h, tall)
        page.discard()
        page.taskbars = []

        // A gutter of one monitor off: its stashes go to the other side.
        verify(page.putMonitorSide("k1", "left", false))
        verify(pv.layout.screens[0].recs.every(function(r) { return r.side === "right" }))
        verify(pv.layout.screens[1].recs.some(function(r) { return r.side === "left" }))
        compare(pv.layout.screens[0].hair.x, 6, "the stage runs to that edge")
        page.discard()
        // A stash at rest in the gutter on the shared edge shows its strip
        // there, never on the other monitor: drawn hanging off the edge.
        var inner = pv.layout.screens[0].recs.filter(function(r) { return r.side === "right" })[0]
        var ir = pv.rectOf(inner)
        verify(ir.x < 3440 && ir.x + ir.w > 3440)

        // Tuck off on a monitor: drawn plain, and it says so.
        verify(page.putMonitor("k2", false))
        waitForRendering(page)
        compare(pv.layout.screens[1].z, null)
        compare(pv.layout.screens[1].recs.length, 0)
        compare(pv.layout.screens[1].rail, null)
        var offs = _pvKids(pv, "previewOff").filter(function(t) { return t.visible })
        compare(offs.length, 1)
        compare(offs[0].text, "tuck is off here")
        page.discard()

        // The windows stashed now, by name and colour, at their own sizes.
        page.stashes = [
            { addr: "a1", name: "Discord", color: "#5865f2", monitor: twoMonitors[0].id, side: "left",
              y: 300, w: 900, h: 700, seq: 1, scaled: false, resizable: true },
            { addr: "a2", name: "Notepad", color: "#c08b00", monitor: twoMonitors[1].id, side: "right",
              y: 500, w: 700, h: 500, seq: 2, scaled: false, resizable: true }
        ]
        waitForRendering(page)
        verify(pv.layout.real)
        compare(pv.layout.recs.map(function(r) { return r.name }), ["Discord", "Notepad"])
        verify(pv.layout.recs.every(function(r) { return !r.example }))
        compare([pv.layout.recs[0].rest.w, pv.layout.recs[0].rest.h], [900, 700])
        verify(findChild(pv, "previewNote").text.indexOf("stashed now") >= 0)
        var wins = _pvKids(pv, "previewStash")
        compare(wins.map(function(w) { return w.title }), ["Discord", "Notepad"])
        verify(Qt.colorEqual(wins[0].tint, "#5865f2"))
        // The default size is for new stashes: these keep theirs.
        page.put("defaultWidth", 0.15)
        compare(pv.layout.recs[0].rest.w, 900)
        // One whose monitor loses tuck is put back: no stash in the preview.
        verify(page.putMonitor("k2", false))
        compare(pv.layout.recs.map(function(r) { return r.name }), ["Discord"])
        page.discard()
        page.stashes = []
        waitForRendering(page)

        // It behaves like the real thing. A stash under the pointer peeks:
        // all of it on its monitor.
        var scr = pv.layout.screens[0], r = scr.recs[3]
        pv.event({ type: "enter", target: r.addr })
        compare(pv.poseOf(r), "peek")
        var p = pv.rectOf(r)
        verify(p.x + p.w <= scr.z.mx + scr.z.mw && p.x >= scr.z.mx)
        // To the stage: it tucks.
        var s = _stagePoint(pv, scr)
        pv.pointAt(s.x, s.y, false)
        compare(pv.poseOf(r), "tucked")
        // The pointer on it brings it out again.
        var q = pv.rectOf(r), bb = pv.layout.bounds
        pv.pointAt((q.x + 10 - bb.x) * pv.scale, (q.y + q.h / 2 - bb.y) * pv.scale, false)
        compare(pv.poseOf(r), "peek")
        pv.pointAt(s.x, s.y, false)
        // A click holds it out while the button is down, without click-hold.
        pv.event({ type: "press", target: r.addr })
        compare(pv.poseOf(r), "held")
        pv.pointAt(s.x, s.y, true)
        compare(pv.poseOf(r), "held", "held over the stage")
        pv.releaseAt(s.x, s.y)
        compare(pv.poseOf(r), "tucked", "the button up, the pointer on the stage")
        // With click-hold it stays out after the button comes up, until a
        // click somewhere else.
        page.put("clickHold", true)
        pv.event({ type: "press", target: r.addr })
        pv.releaseAt(s.x, s.y)
        compare(pv.poseOf(r), "held")
        pv.pressAt(s.x, s.y)
        compare(pv.poseOf(r), "tucked")
        // Click-hold switched off lets a held stash go.
        pv.event({ type: "press", target: r.addr })
        page.put("clickHold", false)
        verify(pv.poseOf(r) !== "held")
    }

    // The preview reads the stashes and the taskbars when its page comes
    // up, from the service and the app.
    function test_preview_reads_the_desktop() {
        var b = createTemporaryObject(deskC, tc)
        page.backend = b
        svc.stashList = [{ addr: "a1", name: "Discord", color: "#5865f2", monitor: twoMonitors[0].id, side: "left",
                           y: 300, w: 900, h: 700, seq: 1, scaled: false, resizable: true }]
        compare(page.stashes.length, 0, "not read on a page without a preview")
        _show("Stashes")
        compare(page.stashes.length, 1)
        compare(page.taskbars.length, 1)
        var pv = findChild(page, "stashesPreview")
        compare(pv.layout.recs.map(function(r) { return r.name }), ["Discord"])
        compare(pv.layout.screens.length, 2)
        verify(pv.layout.screens[0].taskbar)
    }
    Component {
        id: deskC
        QtObject {
            property var monitors: tc.twoMonitors
            property bool touchpad: false
            property bool threeFingerFree: true
            property string version: "0.0.0"
            property var updates: null
            property bool autostart: false
            property var hotkeysTaken: []
            signal keyRecorded(int mods, int vk)
            signal recordingEnded()
            function recordKeys(on) {}
            function refreshTouchpad() {}
            function taskbars() { return [{ monitor: tc.twoMonitors[0].id, edge: "bottom", size: 48, reserves: true }] }
        }
    }

    function test_start_button_combo() {
        _show("Rail")
        var c = findChild(page, "startCombo")
        compare(c.currentIndex, 2)
        c.forceActiveFocus()
        keyClick(Qt.Key_Up)
        compare(page.val("startButton"), "start")
        keyClick(Qt.Key_Up)
        compare(page.val("startButton"), "palette")
    }

    // Only with Pocket on the Start button and more than one monitor: the
    // pointer's, the primary, then each monitor by its key.
    function test_pocket_screen_combo() {
        _show("Rail")
        var c = findChild(page, "pocketScreenCombo")
        verify(!c.visible)
        page.monitors = twoMonitors
        waitForRendering(page)
        verify(c.visible)
        compare(c.model.length, 4)
        compare(c.currentIndex, 0)
        c.forceActiveFocus()
        keyClick(Qt.Key_Down)
        compare(page.val("pocketScreen"), "primary")
        keyClick(Qt.Key_Down)
        compare(page.val("pocketScreen"), twoMonitors[0].key || twoMonitors[0].id)
        // A chosen monitor that's unplugged still shows as chosen.
        page.monitors = [twoMonitors[1]]
        compare(c.model.length, 4)
        compare(c.currentIndex, 3)
        page.put("startButton", "start")
        verify(!c.visible)
    }

    // Without the app behind it the box offers the system's language and
    // English; with it, every language the app has, each under its own
    // name, and a tag on one nobody has checked.
    Component {
        id: i18nC
        QtObject {
            property var i18n: ({ language: "en", systemLanguage: function() { return "sv" },
                                  languages: [{ code: "en", name: "English", verified: true },
                                              { code: "sv", name: "Svenska", verified: true },
                                              { code: "pt-BR", name: "Português (Brasil)", verified: false }] })
            property var monitors: []
            property var updates: null
            property bool autostart: false
            property bool touchpad: false
            property bool threeFingerFree: true
            property string version: "0.0.0"
        }
    }
    function test_language_combo() {
        var c = findChild(page, "languageCombo")
        compare(c.model.map(function(m) { return m.value }), ["system", "en"])
        compare(c.currentValue, "system")
        page.backend = createTemporaryObject(i18nC, tc)
        compare(c.model.map(function(m) { return m.text }),
                ["System (Svenska)", "English", "Svenska", "Português (Brasil)"])
        compare(c.model.map(function(m) { return m.tag || "" }), ["", "", "", "Needs verification"])
        verify(!findChild(c, "comboTag").visible)
        // Picked, it waits for Apply like any setting, with its tag on the box.
        c.activated("pt-BR")
        compare(page.val("language"), "pt-BR")
        compare(svc.language, "system")
        verify(findChild(c, "comboTag").visible)
        compare(findChild(c, "comboTag").text, "Needs verification")
        verify(page.pending)
        // A code this build doesn't know (a newer build's file) is shown as it is.
        svc.language = "fi"
        page.discard()
        compare(c.model[c.model.length - 1].value, "fi")
    }

    function test_rail_position_combo() {
        _show("Rail")
        var c = findChild(page, "railCombo")
        compare(c.currentIndex, 0)
        c.forceActiveFocus()
        keyClick(Qt.Key_Down)
        compare(page.val("railPosition"), "bottom")
        keyClick(Qt.Key_Up)
        compare(page.val("railPosition"), "top")
    }

    function test_never_stashed() {
        _show("Apps")
        var b = findChild(page, "addAppButton"), menu = findChild(page, "addMenu")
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
        compare(_titles()[_titles().indexOf("App colours") - 1], "Notepad")
        waitForRendering(page)     // the rows laid out again
        mouseClick(_all(page, function(c) { return c.accent !== undefined && c.text === "Remove" && c.visible })[0])
        compare(_called("removeExclude"), [["removeExclude", "steam\\.exe", undefined]])
        compare(_cards().filter(function(c) { return c.title === "Steam" }).length, 0)
    }

    function test_border_colours() {
        _show("Apps")
        var b = findChild(page, "addColourButton"), menu = findChild(page, "colourMenu")
        verify(b && menu)
        mouseClick(b)
        verify(menu.shown)
        compare(menu.items.map(function(i) { return i.text }), ["Visual Studio Code", "Notepad"])
        keyClick(Qt.Key_Down)
        keyClick(Qt.Key_Return)
        // A new app starts on the first swatch nobody has.
        compare(_called("setBorderColor"), [["setBorderColor", "code.exe", "#e74856"]])
        verify(_cards().some(function(c) { return c.title === "Code" }))
        waitForRendering(page)
        var sw = findChild(page, "swatch_#0078d4")
        verify(sw)
        mouseClick(sw)
        compare(svc.borderColors, { "code.exe": "#0078d4" })
        waitForRendering(page)     // the row is made again with its new colour
        verify(findChild(page, "swatch_#0078d4").chosen)
        // Offered no more once it has a colour.
        mouseClick(b)
        compare(menu.items.map(function(i) { return i.text }), ["Notepad"])
        keyClick(Qt.Key_Escape)
        // The colour list comes after the apps left alone: its row's Remove is the last.
        var remove = _all(page, function(c) { return c.accent !== undefined && c.text === "Remove" && c.visible }).slice(-1)[0]
        mouseClick(remove)
        compare(svc.borderColors, {})
        compare(_called("removeExclude").length, 0)
    }

    // An ultrawide (the primary) with a 1080p to its right, as
    // Backend.monitors gives them.
    readonly property var twoMonitors: [
        { id: "\\\\.\\DISPLAY1", key: "k1", label: "DELL U3419W", primary: true, x: 0, y: 0, w: 3440, h: 1440 },
        { id: "\\\\.\\DISPLAY2", key: "k2", label: "Display 2", primary: false, x: 3440, y: 180, w: 1920, h: 1080 }
    ]
    function _tiles() {
        var p = findChild(page, "monitorPicker")
        return _all(p, function(c) { return c.objectName === "monitorTile" })
    }

    function test_monitors_only_with_more_than_one() {
        _show("Monitors")
        var p = findChild(page, "monitorPicker"), one = findChild(page, "oneMonitor")
        verify(!p.visible && one.visible)
        page.monitors = [twoMonitors[0]]
        verify(!p.visible && one.visible)
        page.monitors = twoMonitors
        waitForRendering(page)
        verify(p.visible && !one.visible)
        compare(_titles(), [], "no cards: the monitors and their gutters are picked on the drawing")
        // Drawn where they sit: the second to the right of the first, lower
        // down, and smaller.
        var t = _tiles()
        compare(t.length, 2)
        verify(t[1].x > t[0].x + t[0].width - 8)
        verify(t[1].y > t[0].y)
        verify(t[1].height < t[0].height)
        verify(t[0].on && t[1].on)
    }

    function test_monitor_toggle_drafts() {
        _show("Monitors")
        page.monitors = twoMonitors
        waitForRendering(page)
        var t = _tiles()
        // A click on the tile turns tuck off there: into the draft only.
        mouseClick(t[1])
        compare(page.val("disabledMonitors"), ["k2"])
        compare(page.pending, 1)
        compare(svc.disabledMonitors, [])
        verify(!t[1].on)
        // The last one on can't be turned off.
        verify(!t[0].free)
        mouseClick(t[0])
        compare(page.val("disabledMonitors"), ["k2"])
        verify(t[0].on)
        verify(!page.putMonitor("k1", false))
        // The check box turns it back on: back where the service is.
        mouseClick(findChild(t[1], "monitorCheck"))
        compare(page.pending, 0)
        verify(t[1].on && t[0].free)
        // Apply hands it over with the plain settings.
        mouseClick(t[0])
        page.put("motionMs", 200)
        mouseClick(findChild(page, "applyButton"))
        compare(_called("setValues"), [["setValues", { disabledMonitors: ["k1"], motionMs: 200 }, undefined]])
        compare(svc.disabledMonitors, ["k1"])
        compare(page.pending, 0)
        verify(!t[0].on && t[1].on)
        // Discard drops a change.
        mouseClick(t[0])
        compare(page.val("disabledMonitors"), [])
        verify(t[0].on)
        mouseClick(_button("Discard"))
        compare(page.pending, 0)
        verify(!t[0].on)
        // Reset to defaults leaves them alone.
        mouseClick(t[0])
        _show("General")
        mouseClick(_button("Reset to defaults"))
        compare(page.val("disabledMonitors"), [])
    }

    function _strips(tile) { return _all(tile, function(c) { return c.objectName === "gutterStrip" }) }

    // Each monitor with tuck shows its two gutters; a click on one turns
    // it on or off for that monitor, into the draft.
    function test_monitor_gutters() {
        _show("Monitors")
        page.monitors = twoMonitors
        waitForRendering(page)
        var t = _tiles()
        var a = _strips(t[0]), b = _strips(t[1])
        compare([a.length, b.length], [2, 2])
        compare([b[0].side, b[1].side], ["left", "right"])
        verify(a[0].on && a[1].on && b[0].on && b[1].on)
        verify(b[0].x < b[1].x)
        compare(page.gutters["k2"].left, true)
        // The second monitor's left gutter (at the shared edge) off.
        mouseClick(b[0])
        compare(page.val("monitorSides"), { k2: "right" })
        compare(page.pending, 1)
        compare(svc.monitorSides, {})
        verify(!b[0].on && b[1].on && a[0].on && a[1].on)
        // Its last gutter can't go: the strip takes no click.
        verify(!b[1].free && b[0].free)
        mouseClick(b[1])
        compare(page.val("monitorSides"), { k2: "right" })
        verify(!page.putMonitorSide("k2", "right", false))
        verify(!page.putMonitorSide("nope", "left", false))
        // On again: back where the service is.
        mouseClick(b[0])
        compare(page.pending, 0)
        verify(b[0].on && b[1].free)
        // Apply hands it over; the Gutters page says a monitor has its own.
        mouseClick(a[1])
        mouseClick(findChild(page, "applyButton"))
        compare(_called("setValues"), [["setValues", { monitorSides: { k1: "left" } }, undefined]])
        compare(svc.monitorSides, { k1: "left" })
        compare(page.pending, 0)
        verify(a[0].on && !a[1].on)
        compare(page.ownSides, 1)
        // `sides` is for the monitors without a choice of their own.
        page.put("sides", "right")
        verify(a[0].on && !a[1].on && !b[0].on && b[1].on)
        // A choice that says what `sides` says is not kept.
        verify(page.putMonitorSide("k1", "left", false) === false)      // its last
        verify(page.putMonitorSide("k1", "right", true))
        verify(page.putMonitorSide("k1", "left", false))
        compare(page.val("monitorSides"), {})
        page.discard()
        // A monitor without tuck shows no gutters.
        mouseClick(t[1])
        verify(!t[1].on)
        compare(_strips(t[1]).length, 0)
        page.discard()
    }

    function test_monitor_keys_kept() {
        // A monitor unplugged now keeps its choice.
        svc.disabledMonitors = ["gone"]
        page.monitors = twoMonitors
        verify(page.putMonitor("k2", false))
        compare(page.val("disabledMonitors"), ["gone", "k2"])
        // None on (the ones with tuck unplugged): the primary counts as on,
        // and turning another on keeps it on.
        page.discard()
        svc.disabledMonitors = ["k1", "k2"]
        compare(page.monitorsOn, ["k1"])
        var t = _tiles()
        verify(t[0].on && !t[0].free && !t[1].on)
        verify(page.putMonitor("k2", true))
        compare(page.val("disabledMonitors"), [])
        verify(t[0].on && t[1].on)
    }

    function test_buttons() {
        var restore = _button("Restore all")
        verify(restore.enabled)
        page.put("ratio", 0.25)
        page.put("rail", false)
        mouseClick(_button("Reset to defaults"))
        compare(page.val("ratio"), 0.16)
        compare(page.val("rail"), false, "the rail isn't one of the reset settings")
        compare(_called("resetDefaults").length, 0)
        mouseClick(findChild(page, "enabledToggle"))
        compare(_called("setEnabled"), [["setEnabled", false, undefined]])
        verify(!restore.enabled)
        _show("Stashes")
        var forget = _button("Forget")
        verify(forget.enabled)
        mouseClick(forget)
        verify(!forget.enabled)
        compare(_cards()[5].description, "0 apps")
    }
}
}
