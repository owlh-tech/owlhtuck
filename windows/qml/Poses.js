.pragma library

// Stash Mode's pose machine, from StashModel (ported from tuck's): pure, so
// the settings window's preview (StashPreview) runs the same rules on its
// sample stashes without a model of its own.
//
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
var table = {
    rest:    { "enter": "peek", "leaveStage": "tucked", "stageFocused": "tucked", "press": "held",
               "fullscreenChanged": "tucked", "landed": "landing" },
    tucked:  { "enter": "peek", "press": "held", "landed": "landing" },
    peek:    { "enter:other": "rest", "leaveStage": "tucked", "stageFocused": "tucked", "press": "held",
               "press:other": "rest", "pressOut": "tucked", "zonesChanged": "rest",
               "fullscreenChanged": "tucked", "landed": "landing" },
    held:    { "release": "peek", "press:other": "peek", "pressOut": "peek", "landed": "landing" },
    landing: { "enter:other": "rest", "leaveEdge": "rest", "leaveStage": "tucked", "stageFocused": "tucked",
               "press": "held", "pressOut": "tucked", "zonesChanged": "rest", "fullscreenChanged": "tucked" }
}

// The pose a stash in `pose` goes to for event `ev`; `addr` is the stash's.
function next(pose, ev, addr) {
    var key = ev.target === undefined ? ev.type : ev.target === addr ? ev.type : ev.type + ":other"
    var row = table[pose] || table.rest
    return row[key] || pose
}
