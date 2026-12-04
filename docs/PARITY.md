# macOS and Windows parity

Where the two apps differ before the first release, and what was decided.
Differences that stay are documented in `docs/MACOS.md` and `docs/WINDOWS.md`.
The rail is Windows only by design and is not listed.

## Windows: to do

- [x] **One main window per screen.** One normal window owns the stage. When another
      window takes it, the previous one is stashed. Fixes windows getting lost behind
      one another on the stage. Done; the details and where it differs from the Mac are
      in `docs/WINDOWS.md` (the main window row). With it:
  - [x] A taskbar click on a normal window puts it on the stage and stashes the previous one.
        (Alt+Tab, Task View, the rail and Pocket too. Every other normal window on that
        stage goes, not only the one in front.)
  - [x] Win+Alt+Return on a normal window puts it on the stage and stashes every other window on the screen.
  - [x] At start, everything except the focused window on each screen is stashed.
        (Also when the mode is switched on, and on a monitor switched on or plugged in.
        A monitor that was unplugged gets its own stashes and main window back instead;
        while it is away they are on a monitor that is left.
        With tiling on, the tiles a restart took back stay.)
  - [x] With tiling on, the tiles together are the stage.
  - [x] **New windows:** a new window fills the stage if the stage is empty. Otherwise it
        becomes the main window and the previous one is stashed. With tiling on it becomes a tile.
        (Always. `fillNewWindows`, on by default, only decides the size: off, the new
        window keeps the size its app gives it, centred on the stage. The setting was
        called `openOnStage` and switched the whole thing; an old value is carried over.)
  - [x] **Dialogs and settings windows** are never stashed or made main, and they open
        **centred on the stage**: moved only, never resized. See "Dialogs centred on the stage" below.
        (Windows side done. A dialog is a window with a title bar that is a real dialog of
        the window that owns it, class `#32770` or modal, or has no owner and no maximize
        button. Windows that are always on top are left alone too.)
- [x] **Window title on spines**, setting `spineTitles`, off by default.
      (Windows side done. A last " - Name" repeating the app's name is left out.)
- [x] **Arrow keys:** Win+Alt+Left/Right as aliases for the side keys.
      (Windows side done. As on the Mac, no Shift variant: Win+Alt+Shift+H / L stay the tile keys.)
- [ ] **Hairline off by default** (still a toggle).
- [ ] **Unread badges on spines**, as a setting, off by default. Investigate first:
      Windows has no public API for taskbar badges; the taskbar's UI Automation
      names may carry them.
      Investigated 2026-12-04, read only; not built, as no reliable signal was found:
  - The taskbar's buttons (`Taskbar.TaskListButtonAutomationPeer`) carry the app's
    AppUserModelID in their AutomationId (`Appid: Microsoft.Todos_8wekyb3d8bbwe!App`,
    `Appid: Microsoft.Office.OUTLOOK.EXE.15`), so a button maps to an app well. Their Name
    is the app and its window count ("Outlook (classic) - 1 aktivt fönster"); HelpText and
    ItemStatus are empty. Probed: Outlook (classic), Terminal, Microsoft To Do, Helium and
    one of its web apps, Claude, Settings, File Explorer, Remote Desktop.
  - None of them showed a badge at the time (the taskbar drawn showed none either), so
    whether Windows puts a badge or overlay into the Name is still unknown. Only one
    monitor was connected, so the secondary taskbar could not be checked.
  - Packaged apps' badges (Windows' badge notifications) are kept in Windows'
    notification database (`%LOCALAPPDATA%\Microsoft\Windows\Notifications\wpndatabase.db`,
    SQLite, a row of type `badge` per AppUserModelID, payload `<badge value="0"/>`). New
    Teams and To Do had rows, both 0. That database is undocumented and only covers
    packaged apps; Win32 apps (Outlook classic, Electron apps) show unread items with an
    overlay icon (`ITaskbarList3::SetOverlayIcon`), which nothing outside the taskbar can read.
  - Next step: when an app shows a badge or overlay on its taskbar button (Teams with an
    unread chat, say), read the buttons' Names again. If the count or the overlay's text
    is there, the UI Automation route works and this can be built as planned.

## macOS: to discuss

The Windows owner's proposals for the Mac, to agree on before anything is built.

1. **New windows.** Today a new window opens wherever its app puts it. Proposal: the same
   rule as Windows. A new window fills the stage if the stage is empty; otherwise it
   becomes the main window and the previous main is stashed. Dialogs and settings
   windows never count as new windows.
2. **Dialogs centred on the stage**, as on Windows (below). On the Mac: catch new windows
   with the dialog subroles (`AXDialog`, `AXSystemDialog`) and the settings windows the
   app already recognises by AX identifier; set `AXPosition` only. Sheets are part of
   their parent window and are left alone.
3. **Own colour per app** on spines, as Windows' `borderColors`. The icon colour stays the default.
4. **Hairline as a toggle**, off by default on both.
5. **Settings take effect on Apply**, as on Windows, instead of at once.
6. **Remove the off hotkey (⌘⌥⇧U).** It turns the whole mode off and puts every stash
   back, and it is easy to hit by mistake. Windows will not get it.
7. **A wider screen takes over everything.** Plugging in a screen wider than the others
   moves all stashes and the main window there; unplugging moves them back. The Windows
   owner does not like it. Keep it, make it a setting, or remove it?
8. **Command line.** Windows has `tuck-win.exe <command>` and `status.json`, which let an AI
   agent test without taking focus or injecting input. A Mac counterpart would help the
   same way. Not needed for the release.

## Dialogs centred on the stage (both)

A dialog or settings window opens centred on the stage of the screen its app's window
is on (with no owner, the screen under the pointer). Position only: its size is the
app's. Done on Windows, where the screen is the one the dialog opens on, or its owner's
when the owner is on another: a dialog that opens on a screen tuck is off on is left
alone, and one with no owner stays on the screen its app chose.

- Counts: dialogs with a title bar (Windows: owned windows of class `#32770` or that
  are modal; Mac: dialog subroles and known settings identifiers), plus unowned
  settings windows that the main window work learns to recognise (Windows: any unowned
  window with a title bar and no maximize button).
- Does not count: menus, tooltips, popups, sheets, tuck's own windows, excluded apps,
  windows that are always on top, an app's palettes and other owned windows that are
  no dialogs, anything shown in the middle of a drag.
- Moved once, when it first appears. If the user moves it, it stays.
- Too big for the stage: centred anyway, then kept inside the screen.
- Limits: the dialog may show for a frame at the app's spot before it moves. On Windows
  tuck cannot move windows of apps running as administrator (Windows blocks it), so
  those stay where the app puts them.

## Decided not to port

| Item | Where | Why |
|---|---|---|
| Keep the main window on the stage | Mac only | Windows already reserves the gutters, so maximized and snapped windows stop at the stage |
| Pointer in the menu bar keeps a stash out | Mac only | Windows has no global menu bar |
| Ask to turn off edge tiling | Mac only | Windows switches Snap off itself |
| Size memory only after a press | Mac only | A macOS workaround; Windows knows who resized |
| Touchpad swipes, Pocket, status panel, hide taskbar, coloured window borders | Windows only | Not possible or not meaningful on macOS |
| Fills survive a restart | Windows only | Low value; with a main window per screen the start rule decides what is on the stage |

## To decide together

- **How stashes pile up at the side.** The biggest visible difference.
  - Mac: arrival order, 40 px overlap, a per-window recess of up to 60 px, spines only on compact screens.
  - Windows (trial): ordered by top edge, even spacing, `jitter`, spines on every screen.
  To be decided by trying both side by side; the winner is ported, with its settings.

## Later

- Mac packaging: a `.dmg` or `.zip`, Developer ID signing and notarization.
- README: replace "no prebuilt downloads yet" once both installers exist.
