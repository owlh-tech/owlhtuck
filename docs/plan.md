# Stash on Windows 11: a standalone port

_Copied from tuck's `docs/windows-stash.md` on 2026-10-10; progress is ticked here, with notes in italics._

A plan to try Stash Mode on Windows 11 as a separate project. Clone tuck to the
Windows machine only as a reference; the Windows code lives in its own
directory and repo (called `tuck-win` here) and never comes back into tuck.

This is an experiment. The goal is to find out whether the stash keeps its
feel without Hyprland, not to reach feature parity.

## Scope

**In:**

- Side gutters reserved from the work area, so maximized and snapped windows
  stay on the stage.
- Stashing to the left or right, unstashing, "stash all others" and "restore
  all", from hotkeys.
- Peek on hover, tuck when the pointer is over the stage, and click to hold,
  all driven by the existing pose machine.
- Dragging a window by its title bar into a gutter stashes it. Dragging a
  stash back onto the stage takes it out only with hold to commit.
- Swap: a stash and the window on stage trade places.
- Overlays: the hairline, the spines on compact screens and the drag ghost.
- Smooth ease-out motion using DWM thumbnails (phase 4).

**Out, and staying out:**

- Virtual desktops. Global scope only: the stash is one shelf across all
  desktops, so tuck's `scope` setting goes away.
- Touchpad gestures and aimed swipes (`Geo.aimY`).
- Shake to stash.
- Opacity on inactive stashes, and stash shadows. DWM owns shadows, and
  layering another app's window breaks Chromium and UWP apps.
- Hyprland's custom animation curves. Phase 4 replaces them.

## What to read in tuck

| File | What it gives you | What to do with it |
| --- | --- | --- |
| `quickshell/services/StashGeometry.js` | Zones, sizes, `place`, tuck spots, scatter, presets | Copy it as is. Delete `aimY` and its anchors. |
| `quickshell/services/StashModel.qml` | Records, the pose table, `dispatch`, `adopt` | Port it nearly unchanged. `addr` becomes the HWND as hex, and `ws` and `pinned` are dropped. |
| `quickshell/services/StashService.qml` | The facade: IPC entry points, `_event` → `_sync` → one batch of moves, drops, swap, fullscreen, relayout | Rewrite it against the backend. Keep the structure: events change poses, then one diff moves only the windows that need it. |
| `hypr/stash.lua` | Drag tracker (zones, hold to commit, travel), pointer tracker (dwell of 3 × 50 ms), click watch | Port the logic into the C++ hooks. The constants carry over: `HOLD_MS 450`, `HOLD_SLOP 12`, `DISARM 48`, `TRAVEL 80`, `clickSlop 6`. |
| `quickshell/bar/StashSpines.qml`, `StashGhost.qml` | How the overlays look | Rebuild them as Qt Quick overlay windows. |
| `quickshell/theme/` | Tokens (radii, opacity, motion) | Copy the values you use. |
| `docs/stash-first.md` | Why the stash works the way it does | Read it first. |

## Architecture

**Qt 6 + QML, with a small C++ backend.** QML runs fine on Windows outside
Quickshell, so the geometry, the pose machine and the look port over. The C++
side does nothing but Win32: it reports events and carries out moves.

```
tuck-win/
  CMakeLists.txt
  src/
    main.cpp            QGuiApplication, DPI awareness, single instance (named mutex)
    Backend.{h,cpp}     the QObject exposed to QML: signals in, Q_INVOKABLEs out
    Hooks.{h,cpp}       WH_MOUSE_LL, SetWinEventHook, RegisterHotKey
    Windows.{h,cpp}     enumeration, eligibility, rects (extended frame bounds), batched moves
    AppBar.{h,cpp}      one AppBar per stashing side, re-registered on TaskbarCreated
    Motion.{h,cpp}      DWM-thumbnail animator (phase 4)
    Store.{h,cpp}       atomic JSON state file
  qml/
    Main.qml
    StashGeometry.js    copied from tuck
    StashModel.qml      ported from tuck
    StashService.qml    rewritten facade
    Hairline.qml, Spines.qml, Ghost.qml
```

The same rule as in tuck applies: **one owner**. `StashService` is the only
thing that decides where a stashed window goes. The hooks only report what
happened, and the backend only does what it is told.

### Backend surface (draft)

QML → C++:

- `snapshot()` returns every eligible top-level window as
  `{ hwnd, cls, exe, title, rect, maximized, minimized, fullscreen, monitor }`
  plus the monitors (`{ id, rect, work, dpi, primary }`). This replaces
  `_query` / `hyprctl clients`.
- `apply(batch)` takes a list of `{ hwnd, x, y, w, h, z }`, plus restore or
  maximize ops, and runs them in one `BeginDeferWindowPos` /
  `EndDeferWindowPos`. This replaces the Lua batch in `_emit`.
- `setGutters(left, right)` sizes the AppBars (0 removes one).
- `setDragZones(zones)` gives the drag tracker the zone list, the equivalent
  of `_G.tuck_stash`.
- `animate(moves, ms)` is used in phase 4.

C++ → QML (signals):

- `pointer(hwnd, where)`, where `where` is `on`, `stage` or `edge`, already
  debounced like `pointer_tick`.
- `pressed(hwnd)`, `released()`, the click watch.
- `dragHover(zone, y, armed)` and `dropped(hwnd, x, y, moved, cx, cy, maxd,
  ax, ay, armed)`, the same arguments as tuck's `dropped`.
- `hotkey(name)` for `left`, `right`, `unstash`, `others`, `restoreAll` and
  `swap`.
- `windowGone(hwnd)`, `foreground(hwnd)`, `fullscreen(monitor, on)`,
  `displaysChanged()`.

## Win32 mapping

- **Gutters.** One AppBar per side (`SHAppBarMessage` with `ABM_NEW`,
  `ABM_QUERYPOS`, `ABM_SETPOS`) on the primary monitor. Each is ratio × the
  usable width, the same as `zonesFor`. The AppBar window can host the
  hairline. Explorer drops AppBars when it restarts, so listen for the
  registered `TaskbarCreated` message and register them again.
- **The stage** is the work area. Windows doesn't tile, so "unstash" means:
  restore the window's `pre` rect clamped to the stage, or maximize it if it
  was maximized before. `pre` keeps `{ maximized, rect }` in place of
  `{ floating, at, size }`.
- **Stashing.** Restore the window if it is minimized or maximized, then
  `SetWindowPos` it to `place(rec)`. It may hang off the screen edge.
  Use `SWP_NOACTIVATE` everywhere except where focus is the point.
- **Rects.** Do every calculation in visible bounds
  (`DWMWA_EXTENDED_FRAME_BOUNDS`), and convert to `GetWindowRect` space only
  when moving. Windows 11 windows have an invisible frame of about 7 px, and
  without this they land off by that much.
- **Pointer.** `WH_MOUSE_LL` → `WindowFromPoint` → `GetAncestor(GA_ROOT)`.
  If that root is a stash, the pointer is `on` it. Otherwise it is `stage` or
  `edge`, classified against the zones. Keep the 3-sample dwell, but drive it
  from hook events plus one 50 ms timer that runs only while a candidate is
  pending, not from constant polling. Keep the hook callback tiny: Windows
  silently removes a low-level hook that takes too long
  (`LowLevelHooksTimeout`).
- **Clicks.** Button down and up come from the same hook, for `pressed`
  and `released`.
- **Drag.** `SetWinEventHook(EVENT_SYSTEM_MOVESIZESTART, EVENT_SYSTEM_MOVESIZEEND)`
  marks the drag; the mouse hook samples it in between. `MOVESIZE` fires for
  resizes too, so a drag whose window size changed is a resize: report it as
  a settle, never as a drop.
- **Swap.** Win+Alt+click on a stash, caught in the mouse hook and swallowed.
  If the Start menu opens on the Win key release, send the usual unassigned
  key (`VK 0xE8`) first. Also give it a hotkey, `swap`, that swaps the focused
  stash.
- **Hotkeys.** `RegisterHotKey`: Win+Alt+H, L, Return, Space and U, as in
  `stash.lua`, plus a swap key. Log any that fail to register (Game Bar and
  others own a few Win+Alt combos) instead of failing quietly.
- **Window lifecycle.** WinEvents: `EVENT_OBJECT_DESTROY` and
  `EVENT_OBJECT_HIDE` → `windowGone`; `EVENT_SYSTEM_FOREGROUND` →
  `stageFocused` when the new window is on the stage;
  `EVENT_SYSTEM_MINIMIZESTART` on a stash → unstash it (the user chose to
  minimize). A stash the user maximizes is unstashed the same way.
- **Fullscreen.** A foreground window whose rect equals its monitor's, or
  `SHQueryUserNotificationState`. This feeds `fullscreenChanged`, as now.
- **Displays.** `WM_DISPLAYCHANGE`, `WM_DPICHANGED` and
  `WM_SETTINGCHANGE` (work area) → recompute the zones → `zonesChanged`.
- **Eligibility** (`_eligible`): visible, unowned, not `WS_EX_TOOLWINDOW`,
  not cloaked (`DWMWA_CLOAKED`, which hides UWP ghosts and windows on other
  desktops), not our own windows, not elevated when we aren't
  (`OpenProcessToken` + `TokenElevation`: moves would fail silently), and not
  matched by the exclude list (exe names this time, not classes).
- **Overlays.** Qt Quick windows with `Qt::Tool | Qt::FramelessWindowHint |
  Qt::WindowStaysOnTopHint | Qt::WindowTransparentForInput`, plus
  `WS_EX_NOACTIVATE` set on `winId()`. For blur use
  `DWMWA_SYSTEMBACKDROP_TYPE` = acrylic, which needs a backdrop-capable
  window, so test it early.
- **State.** `%LOCALAPPDATA%\tuck-win\stash-records.json` and
  `settings.json`, written atomically (temp file + `MoveFileExW` with
  `MOVEFILE_REPLACE_EXISTING`), with saves ignored until the read finishes,
  as `StateFile` does. Records are keyed by HWND: a restart of the app
  re-adopts live windows (check that the exe still matches), and a reboot
  discards them.
- **DPI.** Make the process PerMonitorV2 aware in the manifest. Work in
  physical pixels throughout, and scale the pixel constants in the geometry
  options (`minHeight`, `stageMargin`, `spineW`, the drag slops) by the
  monitor's DPI / 96. Hyprland's logical coordinates don't map over directly.

## Settings kept

`enabled`, `sides`, `ratio`, `clickHold`, `minHeight`, `stageMargin`,
`exclude`, `sizeMemory`, and optionally `gutterTint`. Dropped: `scope`,
`shadows`, `shake*`. For the MVP the UI is a tray icon (Enable, Restore all,
Open settings file, Quit) plus the JSON file.

## Windows settings to change on the test machine

- **Settings > System > Multitasking > Snap windows:** turn off "drag windows
  to the screen edge" snapping and the snap layouts flyout at the top. Drag
  to the edge otherwise snaps a half-screen window before our drop sees it.
- **Title bar window shake:** off. It does nothing for us, but it minimizes
  everything when a drag wobbles.
- Turn off Game Bar shortcuts if they take any of the hotkeys.

## Phases

### Phase 0: spikes (a day, throwaway code)

Each spike answers one question. If one fails, rethink before building on it.

- [ ] AppBars on both sides of one monitor: maximize and Snap Layouts respect
      both, and they survive an Explorer restart.
      _Both sides reserve and maximize respects them. Explorer restart (TaskbarCreated) is handled in code but not tried: it would have closed open Explorer windows on this machine._
- [x] `SetWindowPos` with a Chrome, an Electron (VS Code) and a classic Win32
      (Notepad) window hanging half off the left and right edges: they stay
      live, render and keep their position.
      _Chromium (Helium), Windows Terminal, Explorer, Notepad and Charmap stay put half off both edges. VS Code itself wasn't tried._
- [x] A click-through, no-activate, topmost Qt Quick window: it never takes
      focus and never blocks a click.
      _Yes, with the software renderer (layered windows via UpdateLayeredWindow)._
- [ ] DWM thumbnail of a window parked off-screen (not minimized): does it
      keep rendering live? Phase 4 depends on this.
      _Not answered: GDI screen capture doesn't show DWM thumbnails, so it can't be checked from a screenshot. `tools/spike-thumbnail.ps1 <hwnd hex> 0|1` (1: layered, click-through destination) shows one for 9 s; look at it by eye. Phase 4 went with stepping the real windows instead._
- [x] `WH_MOUSE_LL` + MOVESIZE WinEvents on a title-bar drag of Chrome, which
      draws its own title bar: do the events fire?
      _Yes. Chromium starts its move loop only after a few px of travel, so the press point is a little late._

### Phase 1: stash from the keyboard

- [x] CMake project, Qt 6, manifest (PerMonitorV2), single-instance mutex,
      tray icon.
- [x] `StashGeometry.js` copied, `aimY` removed; `zonesFor` fed from
      `snapshot()` monitors.
- [x] `StashModel.qml` ported (HWND keys, no `ws` or `pinned`), with the
      store.
- [x] Backend: `snapshot`, `apply` (deferred batch), eligibility.
- [x] AppBars sized from `ratio` and `sides`; removed when the mode is off.
- [x] Hotkeys: left, right, unstash, others, restoreAll.
- [x] `StashService`: enable/disable, `_stashScattered`, `_unstash`,
      `_stashOthers`, `restoreAll`, `_sync` diffing.
- [x] Window gone, minimized or maximized → record removed or unstashed.
- [x] Re-adopt live stashes on app restart.

### Phase 2: peek, tuck and hold

- [x] Pointer reporting with the dwell, from the mouse hook.
- [x] Click watch: `pressed` and `released`, with `clickHold`.
- [x] Foreground → `stageFocused`; fullscreen → `fullscreenChanged`;
      display changes → `zonesChanged` + relayout.
      _Display changes: wired (WM_DISPLAYCHANGE, WM_SETTINGCHANGE work area, WM_DPICHANGED, Qt screen signals) and relayout tested through `sides`/`ratio`; an actual scale change wasn't tried._
- [x] Z-order: a peeking stash comes to the front with `SWP_NOACTIVATE`; a
      tucked one goes behind the stage windows.
      _HWND_TOP from a background process stops below the foreground window; the raise goes through HWND_TOPMOST and straight back to HWND_NOTOPMOST._
- [x] Hairline overlay.

### Phase 3: drag, drop and swap

- [x] Drag tracker: travel, hold to commit, `dragHover` stream, `dropped`.
- [x] `_handleDrop` ported: settle, stash at, armed unstash, cancelled drag
      put back at its press position.
- [x] Resizes are told apart from moves.
      _By where the window was grabbed (its edge band), not by the size: Snap resizes a moved window just before the move ends._
- [x] Ghost overlay following `dragHover`.
- [x] Swap (Win+Alt+click and the hotkey), in tuck's version: the stash takes
      the stage window's rect, and the stage window takes the stash's rest,
      size and depth.
- [x] Spines on compact screens (primary ≤ 2560 px wide, scaled by DPI).
- [x] `sizeMemory`: a stash the user resizes remembers that app's size.

### Phase 4: motion

- [ ] `Motion`: for each window that moves, register a DWM thumbnail in a
      transparent topmost overlay, park the real window off-screen, animate
      the thumbnail from the old rect to the new one on tuck's curve
      (cubic-bezier 0.23, 1, 0.32, 1 over 500 ms), then `SetWindowPos` the
      real window into place and remove the overlay one frame later.
      _Not built: the thumbnail spike couldn't be verified. `Motion` steps the real window instead (posted SetWindowPos at ~120 Hz on the same curve and duration; a size change lands at the start, around the centre, and only the position travels). That covers every window, not only classic Win32 ones._
- [ ] Peeks are short and frequent: check that they still feel instant, and
      animate them with a shorter duration or not at all if they don't.
      _Same 500 ms curve for now; it covers most of the distance in the first ~100 ms. Needs a human verdict. `motion: false` in settings makes every move instant._
- [x] An event that arrives mid-animation retargets from the thumbnail's
      current rect; nothing waits for an animation to finish.
      _Retargets from the window's current rect._
- [x] Fallback: if the thumbnail spike failed, `SetWindowPos` stepping for
      classic Win32 windows only, and instant moves for everything else.
      _Stepping is the main path, for all windows._

## Traps

- **Focus stealing.** `SetForegroundWindow` is refused unless we own the
  last input. Peek and tuck never need focus. Unstash and swap do: call it
  from inside the hotkey or click handling, where we do own the input.
- **Elevated windows** can't be moved by an unelevated process, and the call
  doesn't say so. Exclude them in `_eligible`.
- **Restored vs real rect.** A maximized window's `GetWindowPlacement` holds
  its restored rect. Save that in `pre`, not the maximized one.
- **Low-level hooks** run on the thread that installed them and need a
  message loop. Keep them on a dedicated thread and hand events to the Qt
  thread with queued signals.
- **The app's own windows** (overlays, AppBars, tray menu) must never show up
  as stash candidates or under the pointer as a "window".
- **Crashing with stashes out.** If the app dies, windows stay half off
  screen. On startup with the mode off, and from the tray's "Restore all",
  bring back everything in the saved records.

## Done means

On one Windows 11 machine with a mix of Chrome, VS Code, Explorer and a
classic Win32 app: stash from hotkeys and by dragging, peek and tuck from the
pointer, swap, restart the app without losing stashes, change the display
scale without the gutters breaking, and the motion doesn't stutter.

## Status (2026-10-10)

Phases 1 to 3 are built and were driven end to end on this machine (one
2560×1600 monitor at 125 %, a compact screen) with Notepad, Charmap,
Explorer, Windows Terminal and Helium (Chromium): stash and unstash from
hotkeys and the CLI, maximized windows round-tripping, peek and tuck from the
pointer, drag into a gutter, hold-to-commit drag out, a quick drag that goes
back, swap from the hotkey and from Win+Alt+click (no Start menu), stash all
others and restore all, minimize and maximize releasing a stash, a closed
stash dropping out, fullscreen keeping stashes down, kill and restart keeping
stashes, start with the mode off bringing them back, settings edited live,
size memory. Phase 4 runs as real-window stepping.

Not tried: an Explorer restart, a display scale change, a second monitor,
elevated windows, VS Code itself, a wide (non-compact) screen.

Since then (same day): a window taken out of the stash fills the stage
(maximized); Snap is off while the mode is on and restored after; the first
size an app gets in the stash is remembered for it; the pointer and drag
ticks moved from WM_TIMER (starved by a busy app's WinEvents, peeks took
over a second) to waitable timers the hook thread waits on.

Learned on the way:
- During a title-bar move Windows keeps the cursor inside the work area, so
  it stops at the gutter's inner edge. That still reads as the gutter (the
  hairline sits `inset` further in), and wide screens judge an arriving
  window by its centre anyway.
- Win11 Notepad's title bar is mostly tabs; dragging a tab tears it off and
  is not a window move.
- A JS object handed to a `QVariant` parameter arrives as a `QJSValue`.
