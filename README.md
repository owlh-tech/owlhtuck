# tuck-win

Stash Mode from [tuck](../tuck) on Windows 11, as a standalone experiment.
The plan is `docs/plan.md` (a copy of tuck's `docs/windows-stash.md`, with
progress ticked). tuck itself is only a reference; nothing here goes back
into it.

The stage is the middle of the primary monitor; two gutters on its sides
(reserved as AppBars, so maximized windows keep to the stage) hold stashed
windows. A stash stays live, peeks fully into view when the pointer rests on
it, tucks back when the pointer goes to the stage, and stays out while you
click in it.

## Build

Needs the MSVC Build Tools (2022) and Qt 6.5+ for MSVC. Qt 6.10.3 was
installed with `aqtinstall` into `C:\Qt`:

```
pip install aqtinstall
python -m aqt install-qt windows desktop 6.10.3 win64_msvc2022_64 -O C:\Qt
```

[Pocket](../pocket), a Windows 11 menu, is a git submodule in `pocket/` and
is built with tuck-win (its library only). After a fresh clone, fetch it
first:

```
git submodule update --init
```

(While the submodule's URL is a local path, git also needs
`-c protocol.file.allow=always` in front of `submodule`.)

Then `build.cmd` (Release; `build.cmd Debug` for a debug build). It runs
`vcvars64`, CMake and Ninja from the Build Tools, and `windeployqt` the first
time. The result is `build\tuck-win.exe`.

## Run

`build\tuck-win.exe` starts one instance (a second start hands its arguments
to the first). It lives in the tray: **Stash mode** (on/off), **Restore all**,
**Open settings file**, **Quit**. Quit keeps stashes where they are; the next
start picks them up again.

| Keys | |
| --- | --- |
| Win+Alt+H / L | stash the focused window left / right |
| Win+Alt+Return | unstash the focused window (it fills the stage) |
| Win+Alt+Space | stash every other window on the stage |
| Win+Alt+U | restore all |
| Win+Alt+J | swap: the focused stash trades places with the window on stage |
| Win+Alt+click on a stash | swap that stash |

Win+Alt+K, the plan's obvious swap key, is Windows 11's microphone mute.
Hotkeys are registered only while the mode is on; any that another app owns
are named in the log.

Drag a window by its title bar into a gutter to stash it. Dragging a stash
over the stage takes it out only if you pause there (hold to commit); the
hairline flashes when it arms, and the ghost outline shows where it will
land. A window taken out of the stash fills the stage; restore all and
switching the mode off put windows back where they were.

Filling is not maximizing: Windows 11 squares a maximized window's corners,
so while the mode is on a window that fills the stage is a normal window
sized to just inside the hairline (a few pixels clear of it), and keeps its
rounded corners. Maximizing a window on the stage (the button, a double
click, Win+Up) fills it; maximizing it again puts it back to its size
before. Switching the mode on turns maximized windows into fills, and
switching it off turns fills back into maximized windows.

The first size an app gets in the stash is its size from then on, for all of
its windows; resizing a stash by its edge (or an app insisting on its own
minimum) updates it. `forgetSizes` clears them.

### The rail

While the mode is on, a rail runs across the top of the stage, tuck's top
rail as a Windows cousin: Start on the left (PowerToys Command Palette, or
Windows' Start with `startButton: "start"` or without Command Palette, or
Pocket with `startButton: "pocket"`, see below);
every open window in the middle (a click puts it on the stage, filling it,
whether it was stashed, minimized or behind);
network, sound and battery on the right (scroll to set the volume), a chevron
for the tray (every app's notification icon, its own picture, in a flyout:
click, double click, right click for its menu), then the date and time
(click for the calendar). It narrows with the hairline, hides
under a fullscreen window, and reserves its strip like the taskbar does.

Windows' own flyouts open where the taskbar would be, so the status group
opens a panel of tuck-win's own under the rail instead: Wi-Fi and Bluetooth
on/off, the networks in range (join, with the password asked for in the
panel; disconnect), brightness, volume and mute, the playback device, the
power mode, the battery, and links to Settings and to Windows' Quick
Settings for the rest.
The tray works by being the taskbar apps hand their icons to: while the
rail shows, tuck-win has a hidden `Shell_TrayWnd` of its own that apps find
first, and passes everything on to Explorer's, so Explorer keeps the same
icons and nothing is lost when tuck-win stops (or dies). Explorer only lets
an AppBar take its place while its own tray is the one found, so for a
second after each of its own AppBar calls tuck-win steps aside, then asks
every app for its icons again. Another program's AppBar (a dock) may need
that moment too, and keeps its old place until it gets it.

Its backdrop is Windows' own material: solid with transparency effects off,
acrylic with them on. `rail: false` in the settings turns it off;
`hideTaskbar: true` hides the taskbar while the mode is on.

### Pocket

With `startButton: "pocket"`, tuck-win runs [Pocket](../pocket) in its own
process and the rail's Start button opens and closes it. Pocket keeps its
own settings (`%APPDATA%\pocket\settings.json`, its hotkey among them) and
follows tuck-win's `motion`. It is made only while the setting is
`"pocket"`, so its hotkey is taken only then, and it goes again (hotkey and
all) when the setting changes. If a standalone `pocket.exe` is already
running, tuck-win makes none and the button opens that one instead; two
Pockets never run at once. On a window, Pocket's **Switch to** brings a
stash out the way a click on it in the rail does (other windows are only
focused), and **Stash left / right** stash it.

### Commands

`tuck-win.exe <command> [hwnd]` while it runs: `left`, `right`, `unstash`,
`others`, `swap` (all take an optional window handle in hex, otherwise the
focused window), `restoreAll`, `rescue` (restore everything in the saved
records, even with the mode off), `toggle`, `enable 0|1`,
`set <key> <value>`, `forgetSizes`, `status` (writes `status.json`).

### State

`%LOCALAPPDATA%\tuck-win\`:

- `settings.json`: `enabled`, `sides` (both | left | right), `ratio`
  (0.10 to 0.30 of the usable width per side, wide screens), `stageMargin`
  (compact screens), `minHeight`, `clickHold`, `motion`, `gutterTint`,
  `rail`, `startButton` (palette | start | pocket), `hideTaskbar`,
  `exclude` (process names as regular expressions), `sizes` (remembered
  sizes). Edits are picked up while it runs.
- `stash-records.json`: the stashes, keyed by window handle. Handles survive
  an app restart, not a reboot; a record only comes back for the same program.
- `tuck-win.log`: warnings. Start with `TUCK_DEBUG=1` to also log pointer,
  clicks, drags and commands.

### Windows settings

- Snap is switched off while the mode is on (it fights drops into the
  gutters) and put back as it was when the mode goes off or tuck-win quits.
  Your setting is kept in `snap.json` meanwhile, so a crash puts it back on
  the next start.
- Title bar window shake: off.

## How it is put together

`src/` is the Win32 half and decides nothing: `Hooks` reports (low-level
mouse hook, WinEvents and hotkeys on their own thread: pointer dwell, click
watch, drag tracker with hold to commit), `Windows` enumerates and moves,
`AppBar` reserves the gutters, `Motion` animates, `Store` writes state files,
`Backend` is the one object QML sees, `PocketHosting` makes and drops
Pocket behind the Start button. `qml/` is the other half, ported from tuck:
`StashGeometry.js` (copied), `StashModel.qml` (the pose machine,
unchanged), `StashService.qml` (the one owner: events change poses, then one
diff moves only the windows that need it), and the overlays (`Backdrop`:
hairline, gutter tint and spines; `Ghost`).
