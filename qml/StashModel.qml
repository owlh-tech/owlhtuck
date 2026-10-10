import QtQuick

// Stash Mode's records and poses, ported from tuck's StashModel.qml.
// StashService owns one of these; nothing else should edit it.
//
// A record is one stashed window:
//   { addr, side, monitor, rest: { x, y, w, h }, z, exe, unit,
//     pre: { maximized, rect: { x, y, w, h } }, pose }
//   addr     the HWND as lowercase hex, no 0x
//   monitor  the monitor whose zone it lives in (device name); set when it is
//            stashed or dropped, never inferred from where the window hangs
//   rest     where it was put (StashGeometry.place turns it into a position)
//   z        canonical depth, arrival order, for the compact restack
//   exe      its process, so a restart only re-adopts the same app's window
//   unit     the gutter unit its size was set against, so a relayout scales it
//   pre      how it was before it was stashed, for the way back
//   pose     rest | tucked | peek | held | landing
//
// POSES. What a stash is doing is decided by the pointer, never inferred from
// keyboard focus.
//   rest     at its rest spot
//   tucked   behind the hairline (where its rest would cover the stage)
//   peek     the pointer is on it: fully on screen, in front
//   held     a click in it: stays out while you work in it (drag a file out)
//   landing  just put there with the pointer on it: no peek until the
//            pointer has left it once
QtObject {
    id: model

    property var records: ({})
    property int count: 0
    // Bumped on every change, so bindings over `records` re-evaluate even
    // when a record was edited in place.
    property int revision: 0
    property int zSeq: 0
    // Records read from disk that no live window has claimed yet (an app
    // restart keeps HWNDs; a reboot doesn't).
    property var saved: ({})

    signal ready()

    // ── The pose machine ──────────────────────────────────────────
    // One table, unchanged from tuck. Events (ev.type), with ev.target for
    // the targeted ones:
    //   enter       the pointer rests on a stash      (self / other)
    //   leaveStage  the pointer rests over the stage, off every stash
    //   leaveEdge   the pointer left the stashes, but not for the stage
    //   press       a click in a stash                (self / other)
    //   pressOut    a click anywhere but a stash
    //   release     the button came up (click-hold off) or the hold ended
    //   stageFocused  keyboard focus went to a window on the stage
    //   landed      it was just put down              (self only)
    //   zonesChanged, fullscreenChanged
    // A targeted event reads as `type` for its target and `type:other` for
    // every other record. Anything not in a pose's row leaves it alone.
    readonly property var table: ({
        rest:    { "enter": "peek", "leaveStage": "tucked", "stageFocused": "tucked", "press": "held",
                   "fullscreenChanged": "tucked", "landed": "landing" },
        tucked:  { "enter": "peek", "press": "held", "landed": "landing" },
        peek:    { "enter:other": "rest", "leaveStage": "tucked", "stageFocused": "tucked", "press": "held",
                   "press:other": "rest", "pressOut": "tucked", "zonesChanged": "rest",
                   "fullscreenChanged": "tucked", "landed": "landing" },
        held:    { "release": "peek", "press:other": "peek", "pressOut": "peek", "landed": "landing" },
        landing: { "enter:other": "rest", "leaveEdge": "rest", "leaveStage": "tucked", "stageFocused": "tucked",
                   "press": "held", "pressOut": "tucked", "zonesChanged": "rest", "fullscreenChanged": "tucked" }
    })

    function transition(addr, ev) {
        var rec = records[addr]
        if (!rec) return ""
        var key = ev.target === undefined ? ev.type : ev.target === addr ? ev.type : ev.type + ":other"
        var row = table[rec.pose] || table.rest
        return row[key] || rec.pose
    }

    // Run one event through every record. Returns { addr: previous pose }
    // for the ones that changed.
    function dispatch(ev) {
        var changed = {}
        for (var a in records) {
            var to = transition(a, ev)
            if (to && to !== records[a].pose) { changed[a] = records[a].pose; records[a].pose = to }
        }
        if (Object.keys(changed).length) revision++
        return changed
    }

    function poseOf(addr) { revision; var r = records[addr]; return r ? r.pose : "" }

    // ── Records ───────────────────────────────────────────────────
    function put(rec) {
        var next = Object.assign({}, records)
        next[rec.addr] = rec
        records = next
        _changed()
    }
    function remove(addrs) {
        var next = Object.assign({}, records), any = false
        for (var i = 0; i < addrs.length; i++) if (next[addrs[i]]) { delete next[addrs[i]]; any = true }
        if (!any) return false
        records = next
        _changed()
        return true
    }
    function replace(map) { records = map; _changed() }
    function nextZ() { return ++zSeq }
    function touched() { revision++; save() }

    function _changed() {
        count = Object.keys(records).length
        revision++
        save()
    }

    // A record for a live window that was stashed before this run: the saved
    // one, with the live size (it may have been resized while we were down).
    // A right-side rest keeps its outer edge.
    function adopt(addr, c) {
        var rec = JSON.parse(JSON.stringify(records[addr] || saved[addr]))
        rec.addr = addr
        if (rec.side === "right") rec.rest.x += rec.rest.w - c.size[0]
        rec.rest.w = c.size[0]
        rec.rest.h = c.size[1]
        rec.pose = "tucked"
        if (!(rec.z > 0)) rec.z = ++zSeq
        else if (rec.z > zSeq) zSeq = rec.z
        return rec
    }

    // ── Persistence ───────────────────────────────────────────────
    // { version: 1, records: { addr: record } }
    property StateFile _store: StateFile {
        name: "stash-records.json"
        delay: 300
        onLoaded: (d) => {
            if (d && typeof d === "object" && d.version === 1) model.saved = d.records || {}
            model.ready()
        }
    }

    function save() {
        var keep = {}
        for (var a in records) keep[a] = records[a]
        saved = keep
        _store.save({ version: 1, records: keep })
    }
    function saveNow() { save(); _store.flush() }
}
