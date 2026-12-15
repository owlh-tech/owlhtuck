# Multi-monitor: the contract

tuck-win today runs its stage, gutters and rail on the primary monitor only
(`docs/WINDOWS.md`: "Stage on every screen | The primary monitor only").
This change gives every monitor where tuck is enabled its own stage, gutters,
stashes and rail, as the spec asks (`docs/SPEC.md`) and as the Mac version
does (`docs/MACOS.md`, the per-screen switch). Four areas are built in
parallel; this file is what they agree on. Only one monitor is attached on
the dev machine: geometry is proven by tests (`tests/tst_geometry.qml`), the
rest by reading and by the owner on two screens.

## Behaviour (the owner's decisions)

1. **Per-monitor switch.** Settings choose on which monitors tuck runs
   (default: all). A disabled monitor gets no gutters, no stage, no rail, no
   backdrop. Disabling one puts its stashes back (unstashes them where they
   are); enabling one takes it over as at start. A stash dragged onto a
   disabled monitor leaves the gutter and stays there. The last connected
   enabled monitor can't be disabled (the settings refuse, the service
   ignores it). If no connected monitor is enabled (the enabled ones were
   unplugged), the primary counts as enabled. The choice is kept per monitor
   by its stable `key` (below), so it holds when a monitor is plugged in
   again.
2. **Each enabled monitor is its own stage.** Its own gutter width,
   compact/wide variant (judged on its own usable width), sides and stashes,
   as the spec's rules applied to that monitor alone.
3. **Inner edges.** A monitor edge that touches another connected monitor
   (enabled or not; they share that edge with any vertical overlap for
   left/right, horizontal overlap for top/bottom) is an *inner edge*.
   Each monitor is laid out as if it were the only one: the same gutters,
   widths and stage. Since 2026-12-15 a gutter on an inner left/right edge
   takes stashes like any other (before, it was kept but stayed empty, and
   an `innerEdges` setting with a "contained" mode had been dropped on
   2026-11-19). A stash there is *contained*: all of the window stays on
   its own monitor, its outer edge on the shared edge, hidden (transparent
   and click-through), and tuck draws a live picture of it (a DWM
   thumbnail) in its strip, which slides out and in as on a free edge
   (`src/Clips.h` says what was measured and why; `StashGeometry.js`
   `contained`, `pileX`, `restClip`). Out (peek, held, dragged) it is the
   window itself again. A stash never hangs off a top or
   bottom edge that touches another monitor (spec 3.3's corner overhang
   only on free edges).
   Which gutters a monitor has: its own choice in `monitorSides` (monitor
   key -> both | left | right; settings, Monitors), else the `sides`
   setting. A monitor keeps at least one gutter.
4. **A rail on every enabled monitor**, the full rail: Start, programs,
   status, tray chevron, clock. A rail's middle shows only the programs whose
   windows are on its monitor (a program with windows on two monitors shows
   on both rails, each listing its own windows). A click on a program puts
   the window on that rail's monitor's stage. Panels (calendar, status, tray,
   window list) open from the rail that was clicked, inside that monitor's
   work area. A rail hides while its own monitor shows a fullscreen window.
5. **Pocket opens on the monitor whose Start button was clicked**, at that
   monitor's scale. Its hotkey still opens it where it opens today.

## Monitor identity (area A provides)

`Backend.monitors` / snapshot `monitors` entries keep `id` (the GDI device
name, e.g. `\\.\DISPLAY6`: the runtime id, what `zones` and clients'
`monitor` use) and gain:

- `key`: stable across reconnects and reboots: the monitor's device path
  from `QueryDisplayConfig` / `DisplayConfigGetDeviceInfo`
  (`DISPLAYCONFIG_TARGET_DEVICE_NAME.monitorDevicePath`), falling back to
  `EnumDisplayDevices(..., EDD_GET_DEVICE_INTERFACE_NAME).DeviceID`, then to
  `id`.
- `label`: a name for people (`monitorFriendlyDeviceName`, e.g.
  "DELL U3419W"; falling back to "Display N").

## Backend API (area A provides, B and C call)

All sizes physical px, as today.

- `Backend.setGutters(list)`: `list` = `[{ id, left, right }]`; each listed
  monitor gets AppBars of those widths on its sides (0 = none), every other
  monitor none. Replaces `setGutters(left, right)`.
- `Backend.setTopBars(list, bottom)`: `list` = `[{ id, height }]`; the rail's
  strip on each listed monitor (top, or bottom when `bottom`), none
  elsewhere. Replaces `setTopBar(height, bottom)`.
- `Backend.topBar(id)` -> `{ x, y, w, h }` of that monitor's rail strip
  (all 0 when it has none). Replaces `topBar()`.
- `Backend.openShell(what, monitorId)`: `monitorId` optional; for
  `"pocket"` Pocket opens on that monitor (work area and scale of that
  monitor); without it, as today. Other values ignore it.
- `monitorsChanged` still fires when any of this changes the work areas.

## Service API (area B provides, C and D use)

- `service.zones`: id -> zone, **only enabled monitors**. Each zone keeps
  its fields and gains `key`, `label`, `primary` (bool), `compact` (bool),
  `leftOn`, `rightOn` (bool: whether that monitor has that gutter, after
  `sides` and `monitorSides`; `GL` / `GR` are their widths), `innerLeft`,
  `innerRight`, `innerTop`, `innerBottom` (bool), and `containLeft`,
  `containRight` (bool: that gutter is on an inner edge, its stashes are
  contained). Consumers use the zone's own flags, not global ones.
- `service.zoneById(id)`, `service.primaryId`, `service.fullscreenMonitor`:
  as today. `primaryId` names the primary monitor even if it is disabled.
- `service.present(hwnd, monitorId)`: `monitorId` optional; the window goes
  on that monitor's stage (as `present` does today for the primary). Without
  it: the window's own monitor if enabled, else the primary's zone, else the
  first zone.
- Settings (in `Settings.js`, saved in `settings.json`, settable with
  `set <key> <value>` and through the settings window exactly as `exclude`
  and the plain keys are today):
  - `disabledMonitors`: array of monitor `key`s, default `[]`. Kept apart
    like `exclude` (not a plain SPEC key). `service.disabledMonitors` holds
    it. Not part of "Reset to defaults".

## File ownership

Each area changes only its files. Anything else needed: say so in the
report instead of changing it.

| Area | Owns |
| --- | --- |
| A, backend (C++) | `src/*`, `pocket/src/ui/Pocket.*`, `pocket/src/win/Desktop.*` if needed, `CMakeLists.txt` |
| B, stage (geometry and service) | `qml/StashGeometry.js`, `qml/StashService.qml`, `qml/StashModel.qml`, `qml/Settings.js`, `qml/Backdrop.qml`, `qml/Ghost.qml`, `qml/StashPreview.qml`, `tests/tst_geometry.qml`, `tests/tst_settings.qml` |
| C, rails (QML) | `qml/Main.qml`, `qml/Rail.qml`, `qml/WindowList.qml`, `qml/Calendar.qml`, `qml/StatusPanel.qml`, `qml/TrayPanel.qml` |
| D, settings window | `qml/SettingsPage.qml`, `qml/SettingsWindow.qml`, `qml/Settings*.qml`, `qml/Fluent*.qml`, `tests/tst_settingswindow.qml`, `tests/StubService.qml` |

Docs (`README.md`, `docs/WINDOWS.md`) are updated at merge, not by the areas.

## Rules for every area

- Read `CLAUDE.md` (repo root) and `windows/README.md` first. English in
  code and comments, written like the code around it. No em-dashes anywhere.
- Never use superpowers skills.
- Work on your branch in your worktree. Build there with `build.cmd Release
  test` (its own `build` folder); never touch `owlhtuck\windows\build`, where
  the owner's tuck-win runs. Never start tuck-win.exe or any GUI: the owner
  is working at this machine. No input injection, no focus changes.
- Commit on your branch when done (end the message with
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`). Don't push.
- Report: what you changed, what you could not verify, and anything another
  area must know.
