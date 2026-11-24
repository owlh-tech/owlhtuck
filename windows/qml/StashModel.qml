import QtQuick
import "Poses.js" as Poses

// Stash Mode's records and poses, ported from tuck's StashModel.qml.
// StashService owns one of these; nothing else should edit it.
//
// A record is one stashed window:
//   { addr, side, monitor, rest: { x, y, w, h }, z, exe, screen,
//     pre: { maximized, rect: { x, y, w, h } }, pose }
//   addr     the HWND as lowercase hex, no 0x
//   monitor  the monitor whose zone it lives in (device name); set when it is
//            stashed or dropped, never inferred from where the window hangs
//   rest     its size, and its top edge in its pile (StashGeometry.place
//            turns it into a position)
//   z        arrival order: in front among stashes at the same height
//   exe      its process, so a restart only re-adopts the same app's window
//   screen   the screen size its size is for (StashGeometry.screenKey): on
//            another one (its monitor unplugged) it takes its app's size there
//   pre      how it was before it was stashed, for the way back
//   pose     rest | tucked | peek | held | landing
//
// POSES. What a stash is doing is decided by the pointer, never inferred from
// keyboard focus.
//   rest     at its rest spot
//   tucked   in its pile, the pointer on the stage (the same place as rest)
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
    // The table and its events are in Poses.js, shared with the settings
    // window's preview.
    readonly property var table: Poses.table

    function transition(addr, ev) {
        var rec = records[addr]
        if (!rec) return ""
        return Poses.next(rec.pose, ev, addr)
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
}
