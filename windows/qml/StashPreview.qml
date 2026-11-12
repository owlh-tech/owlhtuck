pragma ComponentBehavior: Bound
import QtQuick
import "StashGeometry.js" as Geo
import "Poses.js" as Poses

// The settings window's preview, ported from the Mac settings window's
// StashPreview: a small screen with the gutters, the hairline, the rail, the
// taskbar and five stashes, laid out by the shell's own geometry
// (StashGeometry) from the settings as they stand in the window, applied or
// not. The stashes run the shell's own pose machine (Poses.js): rest the
// pointer on one and it peeks out, go to the stage and they tuck, click one
// and it stays out (until the button comes up, or with "Keep a stash out
// after a click" until a click somewhere else), on the real curve and
// animation time. The screen can be the primary monitor or a common size,
// so a setting can be seen on a laptop and an ultrawide before it is
// applied.
//
// Logical px throughout (the shell's numbers at 100 %), scaled to fit.
Item {
    id: pv
    // Every setting by its key (Settings.SPEC), as the page shows them.
    required property var values
    // Backend.monitors, for "This screen"; empty in the tests.
    property var monitors: []

    function px(v) { return Math.round(v * Theme.appScale) }

    // Two of them have a size you gave their app, as on the Mac.
    readonly property var apps: [
        { name: "Outlook",  side: "left",  y: 0.22, color: "#0f6cbd", size: null },
        { name: "Calendar", side: "left",  y: 0.58, color: "#c4314b", size: { fw: 0.22, fh: 0.30 } },
        { name: "Spotify",  side: "left",  y: 0.86, color: "#1db954", size: null },
        { name: "Teams",    side: "right", y: 0.30, color: "#5b5fc7", size: { fw: 0.24, fh: 0.36 } },
        { name: "Notepad",  side: "right", y: 0.74, color: "#c08b00", size: null }
    ]

    readonly property var screens: {
        var out = []
        for (var i = 0; i < monitors.length; i++) {
            var m = monitors[i]
            if (!m.primary) continue
            var k = 96 / (m.dpi || 96)
            var w = Math.round(m.w * k), h = Math.round(m.h * k)
            out.push({ text: "This screen (" + w + " × " + h + ")", w: w, h: h })
        }
        return out.concat([{ text: "Ultrawide (3440 × 1440)", w: 3440, h: 1440 },
                           { text: "4K at 150 % (2560 × 1440)", w: 2560, h: 1440 },
                           { text: "Laptop (1920 × 1200)", w: 1920, h: 1200 }])
    }
    property int screenIndex: 0
    readonly property var screen: screens[Math.min(screenIndex, screens.length - 1)]

    // The zones and every stash's rest spot for these settings on this
    // screen, as StashService works them out.
    readonly property var layout: {
        var v = values, sw = screen.w, sh = screen.h
        var bar = v.rail ? Theme.railGap + Theme.railHeight + 2 : 0
        var top = v.rail && v.railPosition !== "bottom" ? bar : 0
        var bottom = (v.hideTaskbar ? 0 : 48) + (v.rail && v.railPosition === "bottom" ? bar : 0)
        var mon = { id: "p", name: "p", primary: true, x: 0, y: 0, w: sw, h: sh,
                    work: { x: 0, y: top, w: sw, h: sh - top - bottom } }
        var r = Geo.zonesFor([mon], {
            compactMaxWidth: 2560, stageMargin: v.stageMargin, ratio: v.ratio, gutterMin: 160,
            gutterMax: v.gutterMax, sides: v.sides, minFocusWidth: 900, inset: 6,
            spinePad: 8, spineW: 16, castGap: 3, gaps: { t: 8, r: 8, b: 8, l: 8 }
        })
        var z = r.zones.p, memory = {}, recs = []
        for (var i = 0; i < apps.length; i++) {
            var a = apps[i], side = a.side
            if (side === "left" && !r.leftOn) side = "right"
            if (side === "right" && !r.rightOn) side = "left"
            if (a.size) memory[a.name] = a.size
            var size = Geo.arrivalSize(z, r.compact, a.name, memory,
                                       { defaultWidth: v.defaultWidth, defaultHeight: v.defaultHeight, minHeight: v.minHeight })
            var cy = z.y0 + a.y * (z.y1 - z.y0)
            recs.push({ addr: a.name, side: side, z: i,
                        rest: { x: Geo.pileX(z, side, a.name, size[0], v.jitter || 0),
                                y: Geo.restY(z, size[1], cy - size[1] / 2), w: size[0], h: size[1] } })
        }
        // Each side a pile, as StashService._pile lays them out: the order
        // of their heights, the one lowest down in front.
        var by = {}
        for (var j = 0; j < recs.length; j++) by[recs[j].addr] = recs[j]
        ;["left", "right"].forEach(function(sd) {
            var laid = Geo.pile(z, recs.filter(function(q) { return q.side === sd })
                                      .map(function(q) { return { addr: q.addr, y: q.rest.y, h: q.rest.h, seq: q.z } }), 150)
            for (var d = 0; d < laid.length; d++) { by[laid[d].addr].rest.y = laid[d].y; by[laid[d].addr].z = d }
        })
        // The stage (StashService._stage), its hairline and a window filling it.
        var st = { x: z.fl - 6, y: z.uy, w: z.fr - z.fl + 12, h: z.y1 + 8 - z.uy }
        var hair = { x: st.x + 6, y: st.y + 6, w: st.w - 12, h: st.h - 12 }
        return { r: r, z: z, recs: recs, hair: hair, fill: { x: hair.x + 3, y: hair.y + 3, w: hair.w - 6, h: hair.h - 6 },
                 rail: v.rail ? { x: hair.x, y: v.railPosition === "bottom" ? sh - bottom + 2 : Theme.railGap,
                                  w: hair.w, h: Theme.railHeight } : null,
                 taskbar: v.hideTaskbar ? null : { x: 0, y: sh - 48, w: sw, h: 48 } }
    }

    // ── Poses ──────────────────────────────────────────────────────
    // addr -> pose, run through the shell's pose machine. The pointer's
    // events are sent as the service sends them: enter (on a stash),
    // leaveStage, leaveEdge, press / pressOut, release (the button up, only
    // without click-hold).
    property var poses: ({})
    property string front: ""          // the last stash the pointer took: on top
    property string _region: ""
    // A move the pointer caused runs on the shell's curve and time; one a
    // setting caused is quick, so a slider stays responsive.
    property bool _byPointer: false

    readonly property real scale: screenBox.k     // preview px per logical px
    // Untouched, the pointer is on your work: the stashes are tucked.
    function poseOf(rec) { return poses[rec.addr] || "tucked" }
    function _isOut(pose) { return pose === "peek" || pose === "held" }
    function event(ev) {
        var n = {}
        for (var i = 0; i < layout.recs.length; i++) {
            var a = layout.recs[i].addr
            n[a] = Poses.next(poses[a] || "tucked", ev, a)
        }
        poses = n
        _byPointer = true
    }
    // A new layout puts them back the way they rest when you aren't
    // looking: tucked, unless one is held out.
    onLayoutChanged: { event({ type: "zonesChanged" }); event({ type: "leaveStage" }); _byPointer = false }
    // Click-hold switched off: a stash held out goes back, as in the shell.
    readonly property bool _hold: !!values.clickHold
    on_HoldChanged: if (!_hold) event({ type: "release" })

    function rectOf(rec) {
        return Geo.place({ addr: rec.addr, side: rec.side, rest: rec.rest, pose: poseOf(rec) }, layout.z, values.jitter || 0)
    }
    function zOf(rec) { return _isOut(poseOf(rec)) ? (rec.addr === front ? 101 : 100) : rec.z }
    function hitAt(x, y) {
        var k = screenBox.k, p = { x: x / k, y: y / k }
        var order = layout.recs.slice().sort(function(a, b) { return pv.zOf(b) - pv.zOf(a) })
        for (var i = 0; i < order.length; i++) {
            var q = rectOf(order[i])
            if (p.x >= q.x && p.x < q.x + q.w && p.y >= q.y && p.y < q.y + q.h) return order[i].addr
        }
        return ""
    }
    function pointAt(x, y, again) {
        var hit = hitAt(x, y), k = screenBox.k
        var region = hit ? "s:" + hit
                   : x / k >= layout.hair.x && x / k < layout.hair.x + layout.hair.w ? "stage" : "edge"
        if (region === _region && !again) return
        _region = region
        if (hit) { if (!_isOut(poses[hit])) front = hit; event({ type: "enter", target: hit }) }
        else event({ type: region === "stage" ? "leaveStage" : "leaveEdge" })
    }
    function pressAt(x, y) {
        var hit = hitAt(x, y)
        if (hit) { front = hit; event({ type: "press", target: hit }) }
        else event({ type: "pressOut" })
        pointAt(x, y, true)
    }
    function releaseAt(x, y) {
        if (values.clickHold) return
        event({ type: "release" })
        pointAt(x, y, true)
    }

    implicitHeight: col.implicitHeight + 2 * px(16)

    // A card, like the rows under it.
    Rectangle {
        anchors.fill: parent
        radius: pv.px(Theme.radiusControl)
        color: Theme.app.cardFill
        border.width: 1
        border.color: Theme.app.cardStroke
    }

    Column {
        id: col
        x: pv.px(16)
        y: pv.px(16)
        width: pv.width - 2 * pv.px(16)
        spacing: pv.px(12)

        Item {
            width: parent.width
            height: pick.height
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Preview"
                font.family: Theme.fontSans
                font.pixelSize: pv.px(14)
                color: Theme.app.winText
            }
            FluentComboBox {
                id: pick
                objectName: "previewScreen"
                anchors.right: parent.right
                model: pv.screens.map(function(s, i) { return { text: s.text, value: i } })
                currentValue: Math.min(pv.screenIndex, pv.screens.length - 1)
                onActivated: (v) => pv.screenIndex = v
            }
        }

        // The screen, as large as fits the card and a sensible height, in a
        // thin bezel with a soft shadow under it.
        Item {
            id: screenBox
            readonly property real bezel: pv.px(5)
            readonly property real drop: pv.px(8)
            readonly property real corner: pv.px(6)
            readonly property real k: Math.min((col.width - 2 * bezel - 2 * drop) / pv.screen.w,
                                               pv.px(280) / pv.screen.h)
            width: col.width
            height: Math.round(pv.screen.h * k) + 2 * bezel + drop

            // Shadow: a wide faint layer and a tight darker one, both lower.
            Rectangle {
                x: frame.x - pv.px(4); y: frame.y + pv.px(3)
                width: frame.width + pv.px(8); height: frame.height + pv.px(4)
                radius: frame.radius + pv.px(4)
                color: Qt.rgba(0, 0, 0, Theme.app.light ? 0.06 : 0.18)
            }
            Rectangle {
                x: frame.x - 1; y: frame.y + pv.px(2)
                width: frame.width + 2; height: frame.height
                radius: frame.radius + 1
                color: Qt.rgba(0, 0, 0, Theme.app.light ? 0.10 : 0.28)
            }
            Rectangle {
                id: frame
                x: shot.x - screenBox.bezel; y: 0
                width: shot.width + 2 * screenBox.bezel; height: shot.height + 2 * screenBox.bezel
                radius: screenBox.corner + screenBox.bezel
                color: Theme.app.light ? "#e8e8e8" : "#1b1b1b"
                border.width: 1
                border.color: Theme.app.cardStroke
            }

            Item {
                id: shot
                width: Math.round(pv.screen.w * screenBox.k)
                height: Math.round(pv.screen.h * screenBox.k)
                anchors.horizontalCenter: parent.horizontalCenter
                y: screenBox.bezel
                clip: true

                Wallpaper { anchors.fill: parent }

                // The hairline, and a window filling the stage inside it.
                Rectangle {
                    visible: pv.values.hairline !== false
                    readonly property var r: pv.layout.hair
                    x: r.x * screenBox.k; y: r.y * screenBox.k
                    width: r.w * screenBox.k; height: r.h * screenBox.k
                    radius: Theme.radiusHairline * screenBox.k
                    color: "transparent"
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, Theme.app.light ? 0.75 : 0.35)
                    Behavior on x { enabled: Theme.appMotion; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                    Behavior on width { enabled: Theme.appMotion; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                }
                PreviewWindow {
                    readonly property var r: pv.layout.fill
                    x: r.x * screenBox.k; y: r.y * screenBox.k
                    width: r.w * screenBox.k; height: r.h * screenBox.k
                    tint: Theme.app.accent
                    title: "Your work"
                    stage: true
                    Behavior on x { enabled: Theme.appMotion; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                    Behavior on width { enabled: Theme.appMotion; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                }

                Repeater {
                    model: pv.layout.recs
                    PreviewWindow {
                        id: win
                        required property var modelData
                        required property int index
                        readonly property var app: pv.apps[index]
                        readonly property var r: pv.rectOf(modelData)
                        readonly property int dur: !Theme.appMotion ? 0 : pv._byPointer ? pv.values.motionMs : 200
                        z: pv.zOf(modelData)
                        x: r.x * screenBox.k; y: r.y * screenBox.k
                        width: r.w * screenBox.k; height: r.h * screenBox.k
                        tint: app.color
                        title: app.name
                        titleRight: modelData.side === "left"
                        out: pv._isOut(pv.poseOf(modelData))
                        held: pv.poseOf(modelData) === "held"
                        Behavior on x { NumberAnimation { duration: win.dur; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.stashCurve } }
                        Behavior on y { NumberAnimation { duration: win.dur; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.stashCurve } }
                        Behavior on width { NumberAnimation { duration: win.dur; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.stashCurve } }
                        Behavior on height { NumberAnimation { duration: win.dur; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.stashCurve } }
                    }
                }

                // The rail across the stage: Start, a few windows, the clock.
                Rectangle {
                    id: rail
                    visible: pv.layout.rail !== null
                    readonly property var r: pv.layout.rail || { x: 0, y: 0, w: 0, h: 0 }
                    z: 200
                    x: r.x * screenBox.k; y: r.y * screenBox.k
                    width: r.w * screenBox.k; height: Math.max(4, r.h * screenBox.k)
                    radius: height / 2
                    color: Theme.app.light ? Qt.rgba(0.98, 0.98, 0.99, 0.82) : Qt.rgba(0.13, 0.13, 0.15, 0.82)
                    border.width: 1
                    border.color: Theme.app.light ? Qt.rgba(0, 0, 0, 0.06) : Qt.rgba(1, 1, 1, 0.08)
                    Row {
                        x: rail.height * 0.4
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: rail.height * 0.25
                        Repeater {
                            model: ["#0f6cbd", "#c4314b", "#5b5fc7", "#1db954"]
                            Rectangle {
                                required property string modelData
                                width: rail.height * 0.42; height: width
                                radius: width * 0.3
                                color: modelData
                            }
                        }
                    }
                    Rectangle {
                        anchors.right: parent.right
                        anchors.rightMargin: rail.height * 0.45
                        anchors.verticalCenter: parent.verticalCenter
                        width: rail.height * 1.2; height: Math.max(1, rail.height * 0.16)
                        radius: height / 2
                        color: Theme.app.winTextSecond
                    }
                }
                // The taskbar, unless hidden: centred icons, as Windows 11's.
                Rectangle {
                    id: taskbar
                    visible: pv.layout.taskbar !== null
                    readonly property var r: pv.layout.taskbar || { x: 0, y: 0, w: 0, h: 0 }
                    z: 200
                    x: 0; y: r.y * screenBox.k
                    width: parent.width; height: Math.max(4, r.h * screenBox.k)
                    color: Theme.app.light ? Qt.rgba(0.95, 0.95, 0.96, 0.88) : Qt.rgba(0.11, 0.11, 0.12, 0.88)
                    Rectangle { width: parent.width; height: 1; color: Theme.app.light ? Qt.rgba(0, 0, 0, 0.06) : Qt.rgba(1, 1, 1, 0.06) }
                    Row {
                        anchors.centerIn: parent
                        spacing: taskbar.height * 0.3
                        Repeater {
                            model: ["#0078d4", "#f2c811", "#0f6cbd", "#5b5fc7", "#1db954"]
                            Rectangle {
                                required property string modelData
                                width: taskbar.height * 0.5; height: width
                                radius: width * 0.25
                                color: modelData
                            }
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    z: 300
                    hoverEnabled: true
                    onPositionChanged: (e) => pv.pointAt(e.x, e.y, false)
                    onPressed: (e) => pv.pressAt(e.x, e.y)
                    onReleased: (e) => pv.releaseAt(e.x, e.y)
                    // Off the preview is back on your work.
                    onExited: { pv._region = ""; pv.event({ type: "leaveStage" }) }
                }
            }
            // The bezel again, over the picture: its border's rounded inner
            // edge rounds the screen's corners.
            Rectangle {
                anchors.fill: shot
                anchors.margins: -screenBox.bezel
                radius: frame.radius
                color: "transparent"
                border.width: screenBox.bezel
                border.color: frame.color
            }
            // The screen's own edge.
            Rectangle {
                anchors.fill: shot
                radius: screenBox.corner
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(0, 0, 0, Theme.app.light ? 0.18 : 0.5)
            }
        }

        Text {
            width: parent.width
            text: "Rest the pointer on a stash and it peeks out. Move to the middle and they tuck away. "
                + (pv.values.clickHold ? "Click one and it stays out until you click somewhere else."
                                       : "Click one and it stays out while you hold the button.")
            wrapMode: Text.Wrap
            font.family: Theme.fontSans
            font.pixelSize: pv.px(12)
            color: Theme.app.winTextSecond
        }
    }

    // Windows 11's Bloom, roughly: a deep blue field with two soft petals.
    component Wallpaper: Item {
        id: wall
        clip: true
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0; color: Theme.app.light ? "#cfe0f7" : "#0a1633" }
                GradientStop { position: 1; color: Theme.app.light ? "#9cbdf0" : "#122a63" }
            }
        }
        Repeater {
            model: [{ x: 0.30, y: 0.20, w: 0.70, h: 1.15, r: -28, a: "#5b8ef0", b: "#1f4fc4" },
                    { x: 0.42, y: 0.32, w: 0.55, h: 0.95, r: 24, a: "#8fb6ff", b: "#3a6fe0" }]
            Rectangle {
                required property var modelData
                x: wall.width * modelData.x; y: wall.height * modelData.y
                width: wall.width * modelData.w; height: wall.height * modelData.h
                radius: Math.min(width, height) / 2
                rotation: modelData.r
                opacity: Theme.app.light ? 0.55 : 0.75
                gradient: Gradient {
                    GradientStop { position: 0; color: modelData.a }
                    GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0) }
                }
            }
        }
    }

    // A window in the preview, drawn as Windows 11's: rounded corners, a
    // soft shadow, a title bar in the window's own surface with the app's
    // icon, its name and the caption buttons, and some content in the app's
    // colour. `out`: peeking or held, so on top with a deeper shadow; `held`
    // also gets the accent outline, as the window with focus.
    component PreviewWindow: Item {
        id: pw
        property color tint: "gray"
        property string title: ""
        property bool stage: false
        property bool out: false
        property bool held: false
        // A left-side stash shows its right part: its name goes there, by
        // the caption buttons.
        property bool titleRight: false
        readonly property bool light: Theme.app.light
        readonly property real r: pv.px(5)
        readonly property real bar: pv.px(13)
        readonly property color surface: light ? "#f9f9f9" : "#272727"
        readonly property color ink: light ? Qt.rgba(0, 0, 0, 0.82) : Qt.rgba(1, 1, 1, 0.86)
        function wash(a) { return Qt.rgba(pw.tint.r, pw.tint.g, pw.tint.b, a) }
        function line(a) { return pw.light ? Qt.rgba(0, 0, 0, a) : Qt.rgba(1, 1, 1, a) }

        // Shadow: a wide faint layer and a tight darker one, lower when out.
        Rectangle {
            x: -pv.px(3); y: (pw.out ? pv.px(4) : pv.px(1)) - pv.px(2)
            width: pw.width + pv.px(6); height: pw.height + pv.px(6)
            radius: pw.r + pv.px(3)
            color: Qt.rgba(0, 0, 0, pw.out ? 0.16 : 0.08)
        }
        Rectangle {
            x: -1; y: pw.out ? pv.px(2) : 1
            width: pw.width + 2; height: pw.height + 1
            radius: pw.r + 1
            color: Qt.rgba(0, 0, 0, pw.out ? 0.22 : 0.14)
        }

        Rectangle {
            anchors.fill: parent
            radius: pw.r
            color: pw.surface
            border.width: 1
            border.color: pw.held ? Theme.app.accent : pw.line(pw.light ? 0.12 : 0.10)
            clip: true

            // Title bar: icon, name, caption buttons.
            Item {
                id: bar
                width: parent.width
                height: pw.bar
                Row {
                    id: name
                    readonly property real room: pw.titleRight ? caps.x - pv.px(10) : caps.x - pv.px(9)
                    x: pw.titleRight ? caps.x - pv.px(6) - width : pv.px(5)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: pv.px(4)
                    Rectangle {
                        id: icon
                        visible: !pw.stage
                        anchors.verticalCenter: parent.verticalCenter
                        width: pv.px(7); height: width
                        radius: pv.px(2)
                        gradient: Gradient {
                            GradientStop { position: 0; color: Qt.lighter(pw.tint, 1.25) }
                            GradientStop { position: 1; color: pw.tint }
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, Math.min(implicitWidth, name.room - (icon.visible ? icon.width + name.spacing : 0)))
                        elide: Text.ElideRight
                        text: pw.title
                        font.family: Theme.fontSans
                        font.pixelSize: pv.px(8)
                        color: pw.ink
                    }
                }
                Row {
                    id: caps
                    anchors.right: parent.right
                    anchors.rightMargin: pv.px(5)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: pv.px(6)
                    Repeater {
                        model: ["", "", ""]
                        Text {
                            required property string modelData
                            text: modelData
                            font.family: Theme.fontIcons
                            font.pixelSize: pv.px(5)
                            color: pw.line(0.6)
                        }
                    }
                }
            }

            // Content: a sidebar when there is room, a header in the app's
            // colour and lines of text.
            Rectangle {
                id: side
                visible: pw.width > pv.px(90)
                x: 1; y: pw.bar
                width: visible ? Math.round(pw.width * 0.26) : 0
                height: pw.height - pw.bar - 1
                color: pw.wash(pw.light ? 0.07 : 0.12)
                Column {
                    x: pv.px(5); y: pv.px(5)
                    spacing: pv.px(4)
                    Repeater {
                        model: [0.75, 0.55, 0.65, 0.45, 0.6]
                        Rectangle {
                            required property real modelData
                            required property int index
                            width: (side.width - pv.px(10)) * modelData
                            height: pv.px(3)
                            radius: height / 2
                            color: index === 0 ? pw.wash(0.7) : pw.line(0.14)
                        }
                    }
                }
            }
            Column {
                id: body
                x: side.x + side.width + pv.px(6)
                y: pw.bar + pv.px(5)
                width: pw.width - x - pv.px(6)
                spacing: pv.px(4)
                Rectangle {
                    width: body.width
                    height: Math.min(pv.px(16), Math.max(pv.px(6), pw.height * 0.14))
                    radius: pv.px(3)
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: pw.wash(pw.stage ? 0.30 : 0.55) }
                        GradientStop { position: 1; color: pw.wash(pw.stage ? 0.10 : 0.25) }
                    }
                }
                Repeater {
                    model: [0.92, 0.78, 0.86, 0.6, 0.9, 0.7, 0.82, 0.5, 0.88, 0.66, 0.8, 0.58]
                    Rectangle {
                        required property real modelData
                        width: body.width * modelData
                        height: pv.px(3)
                        radius: height / 2
                        color: pw.line(0.11)
                    }
                }
            }
        }
    }
}
