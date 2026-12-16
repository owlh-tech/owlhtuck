# tuck-win

Stash Mode from tuck on Windows 11, the Windows part of OwlhTuck. The shared
spec is [../docs/SPEC.md](../docs/SPEC.md); where this differs from it, and
why, is [../docs/WINDOWS.md](../docs/WINDOWS.md). The original port plan is
`docs/plan.md` (a copy of tuck's `docs/windows-stash.md`, with progress
ticked).

The stage is the middle of each monitor tuck runs on; two gutters on its sides
(reserved as AppBars, so maximized windows keep to the stage) hold stashed
windows. A stash stays live, peeks fully into view when the pointer rests on
it, tucks back when the pointer goes to the stage, and stays out while you
click in it.

## Install

For anyone who just wants to use it: download `OwlhTuck-Setup.exe` from the
[releases](https://github.com/owlh-tech/owlhtuck/releases) and run it. It
installs for the current user (no admin rights) under
`%LOCALAPPDATA%\Programs\OwlhTuck`, adds OwlhTuck to the Start menu, starts it
at sign-in (a checkbox in the installer; "Start at sign-in" in the settings
later) and starts it when done. Everything it needs comes along (Qt, the C++
runtime, Pocket). The first start turns stash mode on, with Pocket on the
rail's Start button. It is not signed, so SmartScreen warns the first time:
**More info**, then **Run anyway**. Uninstall from Settings > Apps; settings
(`%LOCALAPPDATA%\tuck-win`, `%APPDATA%\pocket`) are kept.

To make the installer: `package.cmd`. The version is the one in
`CMakeLists.txt` (`set(TUCK_VERSION "...")`), the only place it is
written: the exe, its file properties, About in the settings window, `status`
and the installer's name all take it from there. Work towards a release
carries a suffix (`0.2.0-beta`), which the update check counts as older than
the release; drop it when tagging. It runs
`build.cmd Release test` in `dist\build` (so a tuck-win running from `build`
doesn't stop it), stages a self-contained copy in `dist\stage` and
compiles `installer\owlhtuck.iss` with [Inno Setup 6](https://jrsoftware.org/isinfo.php)
(`winget install JRSoftware.InnoSetup`) into `dist\OwlhTuck-Setup-<version>.exe`,
copied as `dist\OwlhTuck-Setup.exe`: the name a release carries it under, as
the Mac's `OwlhTuck-mac.dmg`, so
`releases/latest/download/OwlhTuck-Setup.exe` always finds the newest.
Installing over a running copy asks it to quit first (`tuck-win.exe quit`).
The installer puts `THIRD-PARTY-NOTICES.txt` next to `tuck-win.exe`: Qt
(LGPL-3.0, dynamically linked, so it can be swapped for another build of the
same version), the code inside Qt, Mesa, the DirectX compilers and the C++
runtime, with the licence texts. `installer\notices.py` writes it from Qt's
SBOM (`<Qt>\sbom`) and the texts in `installer\licenses\texts`; `package.cmd`
runs it when Python is there, so a new Qt or Qt module updates it.

## Build

Needs the MSVC Build Tools (2022) and Qt 6.5+ for MSVC. Qt 6.10.3 was
installed with `aqtinstall` into `C:\Qt`:

```
pip install aqtinstall
python -m aqt install-qt windows desktop 6.10.3 win64_msvc2022_64 -O C:\Qt
```

[Pocket](pocket), a Windows 11 menu, lives in `pocket/` and is built with
tuck-win (its library only). On its own it builds with `pocket\build.cmd`
(add `test` to run its tests), which also makes the standalone `pocket.exe`.

`build.cmd` (Release; `build.cmd Debug` for a debug build; with
`TUCK_BUILD_DIR` set it builds into that folder instead of `build`, for a
second build beside a tuck-win.exe that is running). A tuck-win running from
the folder it builds into is quit first (`tuck-win quit`, stashes put back)
and started again on the new exe afterwards, so the copy login starts is
never older than the source. `package.cmd` builds from an empty
`dist\build` every time. It runs
`vcvars64`, CMake and Ninja from the Build Tools, and `windeployqt` the first
time. The result is `build\tuck-win.exe`. `build.cmd Release test` also runs
the QML tests in `tests/` (settings, geometry, the settings window), offscreen.
`tools/make-icons.py` makes the exe's icon and the tray owl from the Mac
app's icon.

## Run

`build\tuck-win.exe` starts one instance (a second start hands its arguments
to the first). It lives in the tray as the owl: **Settings** (also a double
click on the owl), **Stash mode** (on/off), **Restore all**, **Open settings
file**, **Quit**. Quit keeps stashes where they are; the next start picks them
up again.

### Settings

The settings window looks like Windows 11's Settings app (Mica behind it,
a navigation pane on the left, settings cards) and holds what
`settings.json` does, on the Mac version's pages and in its order, plus the
rail: **General** (stash mode and Restore all, start at sign-in; pointer and
drag: keep a stash out after a click, shake, touchpad swipes; the stage:
new windows fill it, tiling and its gap; appearance: the window's title and
unread badges on spines, the app colour, animation time; Reset to
defaults), **Gutters** (sides, width on large and small screens, the cap on
large screens, the line around the stage), **Stashes** (default size,
minimum height, stagger, remembered sizes), **Monitors** (drawn as they are
arranged, each with its gutters as strips on its sides; a click on a monitor
switches tuck on or off there, a click on a strip that gutter; with one
monitor connected it says so), **Apps** (apps that are never stashed, and your own
app colours; Add app lists the apps with a window open), **Rail** (the rail,
its position, the Start button, where Pocket opens, hiding the taskbar) and
**Keyboard** (Win+Alt+H / L taking the app's windows, and every shortcut
tuck listens to: click one, press the new keys, Apply).
A preview at the top of Gutters and Stashes draws your own monitors, in
their real arrangement and proportions and with their names, each laid out
by the shell's own geometry with the settings in the window: the stage, its
gutters, the line around it, the rail and the taskbar where they are. A
monitor tuck is off on is drawn plain and says so. The windows stashed now
are drawn in their piles by app name and colour (example windows, said to
be examples, when nothing is stashed). Its stashes run the shell's own pose
machine: rest the pointer on one and it peeks, move to the stage and they
tuck, click one and it stays out (until a click elsewhere with "Keep a
stash out after a click"). Settings are changed in the window first: the preview follows at
once, and the shell only when you click Apply (or press Ctrl+S) in the bar
that comes up across the window; a page holding changes has a dot in the
navigation pane, and Discard drops the changes. Stash mode, Restore all,
Forget, Start at sign-in and the app lists are actions and happen at once. Edits to
`settings.json` show in the window while it is open. Reset to defaults resets
the gutters, stashes and behaviour, not stash mode, the rail, the app list or
remembered sizes, and waits for Apply like any change. Start at sign-in is
the `OwlhTuck` value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`.

### Light and dark

Everything tuck-win draws follows Windows. The rail, its panels, the
hairline, the spines, the tray owl and Pocket follow the Windows mode (as the
taskbar and Start do); the settings window follows the app mode (as Settings
does). A change applies at once.

The keys below are the defaults; each can be changed on the Keyboard page
(Win+Alt+click excepted).

| Keys | |
| --- | --- |
| Win+Alt+H / L, Win+Alt+Left / Right | stash the focused window left / right (with `stashAppWindows`, its app's other windows on the stage go too) |
| Win+Alt+Return | the focused window takes the stage, filling it: a stash comes out, and every other window on the stage is stashed |
| Win+Alt+Space | stash every other window on the stage (the one kept is not resized) |
| Win+Alt+U | restore all |
| Win+Alt+J | swap: the focused stash trades places with the main window |
| Win+Alt+click on a stash | swap that stash |
| Win+Alt+Shift+H / J / K / L | with `tiling`: the focused tile trades places with the one left / below / above / right of it |

Each stage has one main window: the one normal window that owns it. When
another window takes the stage, what lay there goes to the stash, so no
window ends up behind another. A window takes the stage when you pick it on
the taskbar, with Alt+Tab or in Task View (a stash trades places with the
main window; a minimized one comes back filling the stage), click it in the
rail, open it, take it out of the stash, maximize it, press Win+Alt+Return
on it, drop it on another monitor's stage or send it there with
Win+Shift+Arrow. When tuck
starts, the window in focus keeps its stage and the rest are stashed. A
monitor that is unplugged hands its stashes and its main window to one that
is left, and gets them back when it is plugged in again. With
`tiling` the tiles together are the stage and nothing is stashed for a
window that joins them.

Dialogs and settings-style windows (a title bar, and either a real dialog of
the window that owns them or unowned and without a maximize button) are left
out of all that: they never own a stage and are never stashed for one, and
they open centred on the stage of the monitor they open on (their owner's,
if that is another), moved but never resized. Windows that are always on top
never own a stage either. The details are in
[docs/WINDOWS.md](../docs/WINDOWS.md).

Win+Alt+K, the plan's obvious swap key, is Windows 11's microphone mute.
Hotkeys are registered only while the mode is on. A new key is recorded
through tuck's keyboard hook, so Windows' own shortcuts don't take it first;
one Windows or another program keeps (Win+Alt+K, Xbox Game Bar's keys, or
any key RegisterHotKey refuses) or that another shortcut has is refused, and
the row says why. One another program takes later is named on its row, in
`status` and in the log.

On a Precision Touchpad, swipe 3 fingers toward a side and lift to stash the
focused window there; the swipe's angle picks the height it lands at (aim at
the spot on the edge). Swipe a stash toward the stage to bring it out. This
works only while Windows' Three-finger gestures > Swipes is set to "Nothing"
(the settings window says so and links there). `tuck-win.exe swipe left -30
-10` does the same without a touchpad (dx, dy in mm, y down).

Drag a window by its title bar into a gutter to stash it. Dragging a stash
over the stage and letting go takes it out, once it has been dragged 80 px;
the hairline flashes when it arms, and an outline fades in where it will land.
A shorter drag puts it back.
A window taken out of the stash fills the
stage and is its main window; restore all and switching the mode off put
windows back where they were.

Shake a window from the stage side to side while dragging it (by its title
bar, or anywhere with AltSnap) to stash every other window, as Win+Alt+Space
does: each goes to the gutter nearest its centre; one in the middle goes
where fewer are stashed, and to the left when that is even. Setting `shake`
turns it off.

Filling is not maximizing: Windows 11 squares a maximized window's corners,
so while the mode is on a window that fills the stage is a normal window
sized to just inside the hairline (a few pixels clear of it), and keeps its
rounded corners. Maximizing a window on the stage (the button, a double
click, Win+Up) fills it; maximizing it again puts it back to its size
before. Switching the mode on turns maximized windows into fills, and
switching it off turns fills back into maximized windows.

A new app's stash is `defaultWidth` by `defaultHeight` of the usable area
(30 by 40 %, as on the Mac). Resizing a stash by its edge by more than 8 px
(or an app insisting on its own minimum) makes that its app's size from then
on, for all of its windows. `forgetSizes` clears them.

### The rail

While the mode is on, a rail runs across the top of the stage, tuck's top
rail as a Windows cousin: Start on the left (Pocket, see below; PowerToys
Command Palette with `startButton: "palette"`, Windows' Start with `"start"`
or when Command Palette isn't there);
every open program in the middle, one icon each (a click puts its window on
the stage, filling it, whether it was stashed, minimized or behind; with
several windows, the one used last, or the next when one is in front, and
hovering lists them by title);
network, sound and battery on the right (scroll to set the volume), a chevron
for the tray (every app's notification icon, its own picture, in a flyout:
click, double click, right click for its menu), then the date and time
(click for the calendar). It narrows with the hairline, hides
under a fullscreen window, and reserves its strip like the taskbar does.
`railPosition: "bottom"` puts it along the bottom of the stage instead; its
panels then open above it.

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

With `startButton: "pocket"` (the default), tuck-win runs [Pocket](pocket) in its own
process and the rail's Start button opens and closes it. Where it opens
is `pocketScreen`, for the button and Pocket's hotkey alike: the monitor
under the pointer (`cursor`, the default; a click on a rail is that rail's
monitor), the `primary`, or one monitor by its key (the primary while that
one isn't connected). The settings window offers it on the Rail page, under
the Start button, with more than one monitor. A standalone `pocket.exe` ignores it. Pocket keeps its
own settings (`%APPDATA%\pocket\settings.json`, its hotkey among them) and
moves instantly when tuck-win's `motionMs` is 0. It is made only while the setting is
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
`set <key> <value>`, `forgetSizes`, `settings` (opens the settings window),
`status` (writes `status.json`, with the running `version`), `quit` (as the tray's Quit).

### State

`%LOCALAPPDATA%\tuck-win\`:

- `settings.json`: `enabled`, `sides` (both | left | right), `ratio`
  (0.10 to 0.30 of the usable width per side, wide screens), `gutterMax`
  (160 to 800 px, wide screens), `stageMargin` (compact screens),
  `defaultWidth` (0.15 to 0.50) and `defaultHeight` (0.20 to 0.90),
  `minHeight`, `jitter` (0 to 1: how far each stash steps out past the tuck
  line, by its own amount; 0 by default), `hairline` (the line around the
  stage drawn or not; off by default), `stashColor` (border | spine | none: where a stash shows its app's
  colour, taken from its icon: its window border, its spine's background,
  or nowhere; border by default), `borderColors`
  (program -> `#rrggbb`: your own colour for an app, set under
  App colours in the settings), `clickHold`, `stashAppWindows`, `fillNewWindows` (a new app window always opens on the stage of
  the pointer's monitor as its main window, the one before stashed; on, it fills the stage; off, it keeps
  the size its app gives it, centred there; an `openOnStage` from an older file is read as this), `tiling` (the windows on a stage share it in
  tiles, as on the Mac; off by default; see docs/WINDOWS.md), `tileGap` (0
  to 40 px between tiles; 4 by default), `motionMs` (0 to 500; 0:
  windows jump), `rail`, `railPosition` (top | bottom), `startButton`
  (pocket | palette | start; pocket by default), `startLogo` (accent |
  colorful: the Start button's squares in the accent colour or Windows' four
  colours), `pocketScreen` (cursor | primary | a monitor's key: where
  Pocket opens), `disabledMonitors` (monitor device paths tuck is off on),
  `monitorSides` (monitor device path -> both | left | right, for the
  monitors whose gutters differ from `sides`), `hotkeys` (shortcut ->
  keys, such as `{"swap": "Win+Alt+N"}`, only those that differ from the
  defaults; "" for none),
  `hideTaskbar`, `exclude` (process names as regular expressions; Windows'
  own shell is always left alone on top of these), `sizesByScreen` (remembered
  sizes in px, per app and screen size), `sizeShares` (sizes remembered
  before that, as shares of the usable area; only read). Edits are picked up while it runs.
- `borders.json`: the windows whose border tuck has coloured, so the next
  start can give them Windows' own border back after a crash.
  A file from before (`motion`, `gutterTint`, `sizes` in gutter units) is
  converted on the first start.
- `stash-records.json`: the stashes, keyed by window handle. Handles survive
  an app restart, not a reboot; a record only comes back for the same program.
- `tuck-win.log`: warnings. Start with `TUCK_DEBUG=1` to also log pointer,
  clicks, drags and commands, and a `[slow]` line whenever the Qt thread was
  held up for more than half a second, with where it stood (module and
  offset, innermost first). `build.cmd RelWithDebInfo` builds with
  `tuck-win.pdb`, which names the `tuck-win.exe+0x...` in those.

### Windows settings

- Snap is switched off while the mode is on (it fights drops into the
  gutters) and put back as it was when the mode goes off or tuck-win quits.
  Your setting is kept in `snap.json` meanwhile, so a crash puts it back on
  the next start.
- Title bar window shake: off.

## How it is put together

`src/` is the Win32 half and decides nothing: `Hooks` reports (low-level
mouse hook, WinEvents and hotkeys on their own thread: pointer dwell, click
watch, drag tracker with release to commit), `Windows` enumerates and moves,
`AppBar` reserves the gutters (on a `SideThread`: calls Explorer or the
shell can take seconds to answer run beside the Qt thread, which waits for
them only a moment), `Motion` animates, `Store` writes state files,
`Backend` is the one object QML sees, `PocketHosting` makes and drops
Pocket behind the Start button, and `Autostart` and `Mica` serve the settings
window. `qml/` is the other half, ported from tuck:
`StashGeometry.js` (copied), `Settings.js` (the settings: ranges, defaults,
reading older files), `StashModel.qml` (the records; the pose machine,
unchanged, is `Poses.js`), `StashService.qml` (the one owner: events change poses, then one
diff moves only the windows that need it), and the overlays (`Backdrop`:
hairline and spines; `Ghost`: where an armed stash, a tile or a window bound for another monitor's stage lands), the rail and its panels, and the settings window
(`SettingsWindow`, `SettingsPage`, `StashPreview` and the `Fluent*`
controls). Colours come
from `Palette.qml` through `Theme`: one palette for the shell (Windows mode),
one for the settings window (app mode).
