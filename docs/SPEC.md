# Stash Mode: how tuck's side stashes behave

A behaviour spec of tuck's Stash Mode (Hyprland + Quickshell on Linux), written
so it can be compared with, or ported to, a macOS setup (Hammerspoon now,
maybe native later). It describes **what the user experiences and why**, not
the Linux plumbing. Every rule here exists because a simpler version was tried
and felt wrong; the reasons are kept next to the rules.

The last two sections compare it with the Hammerspoon "sidodockning" v30
script and list what could carry over.

> **If you hand this to an AI:** "Here is a spec of a window stashing system
> that has been refined over many iterations, and my current Hammerspoon
> script. Using the spec as the reference behaviour, suggest and implement
> improvements to my script, within what macOS and Hammerspoon allow. Keep
> the parts of my script that already match the spec. Where macOS can't do
> what the spec says, build the closest translation and tell me the limit."

---

## 1. The idea in one paragraph

The screen has a **stage** in the middle where you work, and two **gutters**
at the sides where windows are **stashed**: still live, mostly off screen,
remembered in place. Rest the pointer on a stash and it slides fully in
(**peek**); move back to the stage and it slides back (**tuck**). Stashing is
a per-window act, not a mode switch for the whole screen: you put things in
the side and take them out, and everything else is left alone. The sides hold
your things; system UI (status, controls, notifications) never lives on a
side edge, so the edges have one meaning only.

## 2. Vocabulary

| Term | Meaning |
| --- | --- |
| Stage (focus zone) | The middle of the screen. Normal windows live and tile here. |
| Gutter | The strip at each side, outside the stage. Width `G` per side. |
| Hairline | A thin outline drawn around the stage, so the boundary is visible. It is the line stashes tuck behind. |
| Stash / stashed window | A window that lives in a gutter. Live, not a screenshot. |
| Rest spot | Where the user (or the arrival rule) put a stash: its size, its top edge, and on a wide screen its horizontal position. The user owns it. |
| Pose | What a stash is doing right now: `rest`, `tucked`, `peek`, `held`, `landing` (section 5). |
| Spine | On a compact screen only: a small glass label with the app's name beside a deeply tucked window's visible strip. |
| Ghost | During a drag: an outline showing exactly where the window will land if you let go now. |

## 3. Geometry

### 3.1 Wide screens

- Gutter width `G = 0.16 × usable screen width` per side (setting, 0.10 to
  0.30). Usable = minus menu bar / rails.
- The stage is the screen minus `G` on each stashing side. The stage is
  **fixed**: it never depends on where stashes are or how big they are.
- Sides: `both`, `left` or `right` (setting). If both sides would leave the
  stage narrower than **900 px**, only one side is used.
- Stashes are **bigger than the gutter** on purpose. A stash is a real,
  usable window that hangs off the screen edge and/or over the hairline; the
  part you see at rest is a preview, a peek shows the whole thing.

### 3.2 Compact screens (laptop)

A screen whose usable width is **2560 logical px or less** can't spare a
sixth of itself per side, so it switches to one adaptive variant (not a
second mode the user picks):

- The stage takes everything except a **stage margin** of 100 px per side
  (setting, 50 to 150).
- Stashes tuck **deep**: they hang off the screen edge with only a strip
  showing, all on one "tuck line" per side.
- Each strip gets a **spine** with the app's name. The one rule: **every
  stashed window keeps enough of its strip uncovered to show its name**
  (about 150 px of height; a few letters, 44 px, as a last resort). A window
  that has no such run moves up or down the least distance that gives it
  one. Windows that already show their names never move; when a newcomer
  would cost another window its name, **the newcomer yields**.
- Spines are labels only: no hover, no click. (Hovering a spine once focused
  its window beside the pointer, and the next tiny movement sent it straight
  home. Only the window itself brings a stash in.)

### 3.3 Vertical placement

- A stash at rest may hang off the top or bottom of the screen (a corner is
  a fine place to keep one) as long as its **centre** stays inside the
  gutter's height.
- Only a peek clamps the window fully on screen (and below the menu bar /
  rail). A stash near a corner therefore comes in diagonally.

## 4. Sizes and where arrivals land

Stashed windows are **free-floating**. There is no column solver, no equal
heights, no automatic stacking or re-sorting. (Earlier versions had a column
solver; it was removed because it kept moving things the user had placed.)

### 4.1 Size of an arriving window

1. **Size memory per app.** When the user resizes a stash by hand, that size
   is remembered for the app, stored as multiples of the gutter width `G` so
   it scales across screens. Next time that app is stashed it gets that size.
   (The real pain this solved: constantly resizing windows after stashing
   them.) A change of a few px is an app rounding to its own cell size and is
   not taken as a preference.
2. Otherwise a **landscape preset**, chosen by how much of the stage the
   window filled before it was stashed (`<35 %`, `<55 %`, `<80 %`, else):

   | Preset | Width | Aspect |
   | --- | --- | --- |
   | S | 1.15 × G | 3:2 |
   | M | 1.35 × G | 16:10 |
   | L | 1.60 × G | 16:10 |
   | XL | 1.85 × G | 16:9 |

   ...shifted one step up or down by a **stable hash of the window id**, so
   neighbours differ and the same window always gets the same size.
3. Minimum height 120 px (setting). On a compact screen, never wider than the
   screen can show at once, so a peek really shows all of it.

### 4.2 Position of an arriving window

- **Horizontal (wide):** the window's centre lands 25 to 75 % of the way out
  between the hairline and the screen edge, picked by a stable hash of the
  window id. A wide window may hang off the edge, but its centre stays on the
  inner half so the overhang is shared between edge and hairline.
- **Horizontal (compact):** always on the tuck line.
- **Vertical:** the window's own height where it was (keyboard / "stash
  others"), the drop point (drag), or the aimed height (swipe, section 6.3).
- **Collision nudge only:** if the new centre is within 48 px of another
  stash's centre on the same side, step it 72 px, 144 px, ... alternately
  down and up until clear (max 8 tries). Nothing else rearranges.

### 4.3 Where it goes when tucked

When a stash's rest spot reaches over the hairline into the stage, tucking
pulls it back so its inner edge sits behind the gutter's inner edge, recessed
by its own stable amount (0 to 18 % of the gutter width, hashed per window),
so tucked windows don't line up on one rule and the gutter looks organic.
A stash whose rest spot doesn't reach the stage doesn't move when tucked.

## 5. Poses (the state machine)

**The pose is decided by the pointer, never inferred from keyboard focus.**
This is the most important rule in the whole system. Focus lands on stashes
for many reasons that are not "the user wants to look at it": the last
window on a workspace closed, a workspace switch, a panel released its focus
grab, an app activated itself. Every one of those was a real bug ("a stash
peeked for no reason, then tucked again") until the model was rebuilt so
that only the pointer brings a stash out.

### 5.1 The poses

| Pose | Meaning | Where the window is |
| --- | --- | --- |
| `rest` | Idle, nobody is on the stage | Its rest spot |
| `tucked` | The user is working on the stage | Behind the hairline (if the rest spot reaches the stage), else rest |
| `peek` | The pointer is resting on it | Slid in until no part is off screen, raised to front |
| `held` | A click inside it | Same as peek, and stays out while you work in it |
| `landing` | Just put there, pointer still on it | Its rest spot; no peek until the pointer has left it once |

### 5.2 Events

| Event | Fires when |
| --- | --- |
| `enter` | The pointer has rested on a stash (targeted at it) |
| `leaveStage` | The pointer rests over the stage, on no stash |
| `leaveEdge` | The pointer left the stashes but not for the stage (empty gutter, menu bar, rail) |
| `press` | Mouse button down inside a stash (targeted) |
| `pressOut` | Mouse button down anywhere that isn't a stash |
| `release` | The button came up after a press in a stash |
| `stageFocused` | Keyboard focus moved to a stage window while the pointer is not on a stash, settled 140 ms |
| `landed` | The window was just stashed or dropped (targeted) |
| `zonesChanged` | Screen layout, gutter width, sides changed |
| `fullscreenChanged` | A window went fullscreen on that screen |

A targeted event reads as `X` for its target and `X:other` for every other
stash. Every event runs through **every** record. Anything not in a pose's
row leaves it alone.

### 5.3 The transition table

```
rest:    enter→peek  leaveStage→tucked  stageFocused→tucked  press→held
         fullscreenChanged→tucked  landed→landing
tucked:  enter→peek  press→held  landed→landing
peek:    enter:other→rest  leaveStage→tucked  stageFocused→tucked  press→held
         press:other→rest  pressOut→tucked  zonesChanged→rest
         fullscreenChanged→tucked  landed→landing
held:    release→peek  press:other→peek  pressOut→peek  landed→landing
landing: enter:other→rest  leaveEdge→rest  leaveStage→tucked
         stageFocused→tucked  press→held  pressOut→tucked  zonesChanged→rest
         fullscreenChanged→tucked
```

Things worth noticing:

- **A peek survives overshoot.** `peek` has no `leaveEdge` row: moving the
  pointer past the window to the screen edge, the menu bar or an empty bit
  of gutter does not send it back. It goes back when the pointer rests on
  the stage, on another stash, or you click elsewhere.
- **Moving between stashes:** entering B sends A to `rest` (not `tucked`),
  so the gutter stays as arranged while you browse it.
- **`held` (drag a file out of a stash):** a click inside a stash keeps it
  out while the button is down, so dragging a file out across the stage
  doesn't tuck it mid-drag. When the button comes up, the pose falls back to
  `peek` and then the current pointer position is replayed, so it goes
  wherever the pointer now says. Optional setting `clickHold`: held until
  you click somewhere else instead of until release (default off; quick
  glances should still tuck).
- **`landing`:** a window that was just stashed is under (or near) the
  pointer and usually still focused. Without this pose it would instantly
  peek back out. It only becomes peekable after the pointer has left it once.

### 5.4 Pointer sampling

- Sample what is under the pointer every **50 ms** while the mode is on.
- Classify it as: on a stash (which one), on the stage, or elsewhere.
- **Dwell:** a new state must hold for **3 samples (150 ms)** before it is
  reported, so a pointer sweeping across a gutter doesn't bring out every
  window it passes.
- **Only changes are reported.**
- **Which stash is under the pointer:** the window that's actually on top
  there, using real window frames, not computed rectangles. If a non-stash
  window (a dialog) is on top at that point, that hides the stash under it.
- **Re-report without movement:** when what is under the pointer changes
  without the pointer moving (a window landed under it, a workspace/space
  switched, a window closed), clear "last sent" so the next sample reports
  again.
- Pause the hover tracker while a drag is in progress (the drag has its own).

### 5.5 Raising and depth

- A window that comes out (`peek`/`held`) is raised to the front.
- Each stash has a **canonical depth** (arrival order). On a compact screen,
  once nothing is out any more, the stashes are restacked once into that
  order, so hovering around never reshuffles which spines show.
- Focus without moving the cursor: when the system focuses a stash, it must
  never warp the pointer (a stash is mostly off screen; a warp would throw
  the pointer to the edge).

## 6. Input

Everything a mouse can do, the keyboard and the trackpad can do too.

### 6.1 Keyboard (on the focused window)

| Keys | Action |
| --- | --- |
| Super+Alt+H / L | Stash the focused window left / right |
| Super+Alt+Return | Unstash the focused window |
| Super+Alt+Space | Stash every other stage window on this workspace |
| Super+Alt+U | Unstash everything |

"Stash others" sends each stage window to the side nearest its own centre,
at its own height, ordered top to bottom. Floating dialogs and pickers stay.

### 6.2 Mouse drag (Super + drag)

- While dragging, a **ghost** outline shows exactly where the window will
  land; the hairline flashes once when the drop would change sides.
- **Wide screen, window arriving:** judged by the **window's centre**
  (it follows the pointer from where it was grabbed). **Compact screen,** or
  **a window that is already stashed:** judged by the **cursor**. (A stash is
  wider than its gutter, so its centre is over the stage while it peeks;
  judging it by centre made every pause while rearranging drop it on the
  stage.)
- **Drop in a gutter:** it stays exactly where it was dropped (centre kept
  between hairline and edge). Same side: just a new rest spot. Other side or
  from the stage: stashed at that point.
- **Release to commit:** an already-stashed window dragged over the stage
  leaves the stash when it is **let go with the pointer over the stage**,
  after at least 80 px of total travel. It is armed the moment both hold:
  the ghost moves from the stash spot to the stage and the hairline pulses
  once. Let go short of 80 px, or back in the gutter, and it goes back into
  the stash; a click or a nudge on a peeking stash never throws it onto the
  stage. (Earlier builds made the pointer rest still over the stage for
  450 ms first. That hold only guarded against a pause while rearranging,
  which judging a stash by the cursor already prevents; with the release
  deciding, a pause means nothing. A deeper "exit line" was tried and
  rejected too: "it only shifts the problem deeper onto the screen".)
- **Click versus drag** is decided on release by the whole path: never
  moved more than 6 px = a click; out and back to the start = a cancelled
  move (the window goes back exactly where it was).
- **Super+click on a stash = swap:** the stash and the most recently used
  stage window trade places. The stash takes the tile's place; the tile takes
  the stash's rest spot, size and depth. An empty stage just takes the stash.
- **Shake** a window while dragging (4 horizontal reversals within 700 ms,
  each leg at least 60 px, mostly horizontal, 1 s cooldown) = stash every
  other window.

### 6.3 Trackpad (4 fingers)

- Swipe toward a side: stash the focused window there. Swipe inward on a
  stash: unstash it.
- **Aimed:** the whole swipe's angle picks the landing height. "Look at a
  spot on the edge, swipe toward it." Calibrated from the owner's real
  swipes: aiming at the middle comes out about +7° (people swipe slightly
  upward), top about +29°, bottom about -31°; piecewise linear between,
  clamped past the ends, with ±3.5 % random jitter so two equal swipes don't
  stack exactly.
- Pinch in: stash others. Pinch out: unstash all.
- Nothing moves until the fingers lift.

### 6.4 Unstashing

- A window that was **tiled** before goes back into the tiling.
- A window that was **floating** before gets its old size back, at its old
  position, or **centred on the drop point** if it was dragged out.
- Tiling a stash by hand (toggling float) counts as unstashing it.
- Turning the mode off is **lossless**: everything goes back, gaps and
  hairline return, every marker is cleared, including on windows the system
  lost track of.

## 7. Edge cases that are handled

- **Eligibility:** not fullscreen, not hidden/minimised, not on a special
  workspace, not already pinned (picture-in-picture and friends), not in the
  exclude list (regexes on app class: the shell itself, games).
- **New windows are not auto-stashed.** They open on the stage.
- **Scope:** per workspace (default) or global (stashes follow you across
  workspaces, a "shelf"). Switching scope converts the existing stashes.
- **Fullscreen means "just this":** while a screen shows a fullscreen
  window, its stashes are sent behind it, nothing raises them, and global
  stashes are temporarily un-pinned (the intent is remembered and restored).
- **Screen changes** (resolution, gutter width, sides, primary screen, a
  monitor added or removed): each stash keeps its own shape and spot, scaled
  by the new gutter width and clamped into the zone. A stash whose side was
  switched off moves to the other side. Bursts of events (slider drags,
  hotplug storms) are coalesced into one relayout (120 ms).
- **Unplugged monitor:** stashes on it are rescued onto the primary screen's
  active workspace.
- **Restart survival:** records are saved to disk (atomically). After a
  restart of the shell, live windows are re-adopted with their saved rest
  spot, side and depth; their live size wins if it changed meanwhile. If the
  mode is off at startup but windows are still marked as stashed, they are
  put back.
- **Visuals:** unfocused stashes at 85 % opacity, focused 100 %. While the
  mode is on, every window casts a soft shadow (stage tiles too, so the stage
  reads as the lifted working surface). Optional gutter tint.
- **Motion:** while the mode is on, every window move uses one long
  ease-out: cubic-bezier(0.23, 1, 0.32, 1) over 500 ms. It leaves at once
  (answers the hand) and spends the rest settling (never lands with a thud).
  No springs, no overshoot.

## 8. How it is built (principles that transfer)

- **One owner.** One module decides where every stashed window belongs.
  Nothing else moves a stashed window. Input sources (hotkeys, gestures, drag
  tracker, pointer sampler) only report intent or pointer state.
- **Model, then diff.** State is a set of records:
  `{ id, side, rest: {x,y,w,h}, pose, depth, appClass, unitAtStash, pre: {floating, frame}, scope }`.
  After every event: run it through the pose table, compute each record's
  target frame with one pure function `place(record, zone)`, compare against
  the window's **actual** frame, and send only the differences (>1 px), as
  one batch.
- **Geometry is pure.** Zones, sizes, rest/tuck/peek positions, scatter and
  the spine solver are plain functions with no state. Easy to test, easy to
  port.
- **No timers as fixes.** If something needs "wait 300 ms and then check",
  that's a missing state or event. The only delays left are a 140 ms focus
  settle, the 150 ms hover dwell, short coalescing of event bursts, and one
  frame after a drop so the window system has finished moving things.
- **Events over polling,** except the pointer sampler, which is cheap where it
  runs.
- **Deterministic randomness.** Every "organic" choice (size step, scatter,
  tuck recess) comes from a hash of the window id: varied across windows,
  identical every time for the same window.
- **The user owns the rest spot.** Limits (fully on screen, below the menu
  bar) apply only while a stash peeks. Never "correct" where the user put it.

## 9. Constants at a glance

| Constant | Value |
| --- | --- |
| Gutter width (wide) | 16 % of usable width per side (10 to 30 %) |
| Compact threshold | usable width ≤ 2560 logical px |
| Stage margin (compact) | 100 px per side (50 to 150) |
| Minimum stage width | 900 px, else one side only |
| Pointer sample / dwell | 50 ms / 3 samples |
| Focus settle | 140 ms |
| Click slop | 6 px |
| Release to commit | let go over the stage after 80 px travel |
| Shake | 4 reversals in 700 ms, legs ≥ 60 px, 1 s cooldown |
| Collision nudge | within 48 px; steps of 72 px alternating |
| Scatter | centre 25 to 75 % across the allowed range |
| Tuck recess | 0 to 18 % of gutter width per window |
| Min stash height | 120 px |
| Inactive opacity | 0.85 |
| Motion | bezier (0.23, 1, 0.32, 1), 500 ms |
| Spine run needed | ~150 px (44 px last resort) |

---

## 10. Comparing with the Hammerspoon v30 script

v30 already shares the core idea (main window in the middle, windows parked
mostly off screen at the sides, hover to slide in). The differences below are
ordered by how much they would likely improve how it feels.

1. **Stop re-laying out the stack.** `layoutSide` forces every docked window
   to `dockW × dockH`, re-sorts by height and restacks top to bottom on every
   relayout. That breaks spatial memory (a window isn't where you left it)
   and fights apps that refuse sizes. tuck's answer: free-floating stashes,
   a rest spot per window that the user owns, a size per app remembered from
   the user's own resizes, and only a small collision nudge for arrivals.
2. **Make the main frame fixed.** `mainFrame()` grows the main window to the
   docked windows' real edges, so the main window moves whenever a dock
   changes size or an app refuses a size. In tuck the stage is a fixed rect
   (screen minus gutter width), and stashes may reach into it at rest but
   tuck behind its edge while you work there.
3. **Add hover dwell and only act on changes.** v30 reveals the moment the
   pointer is within `HIT_PAD` of a rect (throttled to 30 ms, but no dwell),
   so sweeping across a side reveals each window it passes. Require the same
   target for ~150 ms first. Also hit-test with **real frames, front-most
   first**, not computed `dockedFrame` rects padded by 20 px (they overlap
   neighbours and drift from reality when an app refuses a size).
4. **Add `held`.** In v30, dragging a file out of a revealed window tucks it
   300 ms after the pointer leaves. A mouse-down inside the revealed window
   should keep it out until mouse-up (an `hs.eventtap` on
   `leftMouseDown`/`leftMouseUp` that doesn't consume the event).
5. **Add `landing`.** After `setMain` or a dock, a window that ends up under
   the pointer can be revealed at once. Mark it as just landed and don't
   reveal it until the pointer has left it once.
6. **Replace the `OUT_DELAY` timer with pointer state.** Instead of "300 ms
   after leaving the rect", go back when the pointer rests on the stage (or
   on another stash, or a click lands elsewhere), and stay out when it
   overshoots to the screen edge, menu bar or Dock. Same dwell as above.
7. **Distinguish rest from tucked.** v30 has one docked position (a fixed
   visible sliver). tuck lets a window show more of itself at rest and only
   tucks it behind the stage edge while you're working on the stage.
8. **Don't auto-dock new windows.** The `windowCreated` handler sends every
   new window to a side after 0.3 s, so a new window you just opened flies
   away. In tuck new windows open on the stage. On macOS with one main
   window, a reasonable translation: the new window becomes main, or opens
   where macOS put it and is left alone until you stash it.
9. **Persist state across reloads.** Window ids survive a Hammerspoon reload
   while the app runs. Save records (side, rest frame, original frame, main
   id) with `hs.settings` and re-adopt live windows on load, instead of
   needing "undock all before Reload Config".
10. **Diff before you set.** Only call `setFrame` when the target differs
    from the real frame by more than a pixel. Accessibility calls are slow;
    v30 calls `setSize` and `setFrame` on every docked window on every
    relayout, which is likely a large part of the jank.
11. **Per-window stash, not only "set main".** Hotkeys to stash the focused
    window left/right exist (`moveSide`), but the main loop is "pick a main,
    dock everything else". Consider "stash this" / "stash others" as the
    primary verbs and "unstash" returning a window to the stage.
12. **Unstash by dragging out, with hold to commit,** and restore the
    original size centred on the drop point. Needs a modifier-drag tracker
    on `leftMouseDragged`.
13. **Deterministic variety.** Hash the window id for size steps, scatter
    and tuck recess so the sides look arranged by a person, not a grid.
14. **One function decides every frame.** v30 computes frames in several
    places (`dockedFrame`, `layoutSide`, `reveal`, `mainFrame`). One pure
    `place(record, zone)` plus one "apply the diff" step removes a whole
    class of "it ended up in the wrong spot" bugs.

## 11. macOS translation notes and limits

- **No tiling compositor.** The "stage" is just a rect; with one main window
  the main window fills it. Several stage windows would need their own
  layout or can simply overlap.
- **Z-order without focus.** macOS has no public API to raise a window
  without activating it across apps. `hs.window:raise()` (AXRaise) is worth
  trying for the peek, but it may only raise within its own app, which is why
  v30 focuses windows to raise them. Expect the "restack once when nothing
  is out" step to be the only place where a burst of focus changes is
  acceptable.
- **No per-window opacity or shadow control** without private APIs (yabai
  with SIP partially off can do some of it). Skip the 85 % opacity; consider a
  tinted overlay (`hs.canvas`) in the gutters instead if a "periphery" look
  is wanted.
- **Motion.** Hammerspoon's own frame animation is choppy, so instant moves
  (v30's `ANIM = 0`) are a fair choice. A native app could do better but
  still moves other apps' windows through Accessibility, frame by frame.
- **Off-screen limits.** macOS and some apps clamp how far a window can sit
  off screen (vertically under the menu bar especially). Always read the
  frame back after setting it, and store the rest spot the window really
  took.
- **Gestures.** 4-finger swipes are claimed by the system (Spaces, Mission
  Control). Hotkeys and modifier-drags translate directly; aimed swipes may
  need a different trigger or a native app.
- **Focus follows mouse** isn't a macOS concept, which makes the
  pointer-driven model a natural fit: pose from the pointer, focus only when
  a window comes out, never infer anything from focus changes.
