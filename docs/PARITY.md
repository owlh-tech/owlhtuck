# macOS and Windows parity

Where the two apps differ before the first release, and what was decided.
Differences that stay are documented in `docs/MACOS.md` and `docs/WINDOWS.md`.
The rail is Windows only by design and is not listed.

**Who does what.** Lucas owns the macOS work (the "macOS: to do" list below), Oliwer
the Windows work. All points were decided by both on 2026-12-04; nothing here is open
for discussion any more, except where a point says so.

## Status for the first release

| Platform | Left to do |
|---|---|
| Windows | Unread badges (blocked on an investigation, below) |
| macOS | Points M1 to M8 below (M1 is a check only) |

## macOS: to do (Lucas)

For Lucas and his Claude. Each point says what was decided, how Windows does it (the
reference), what the Mac does today, and what to do. Follow `macos/CLAUDE.md` as
usual. When a point is done:

- tick it here,
- add or change its row in `docs/MACOS.md` (or remove the row, when the Mac now
  follows the spec),
- leave `windows/` alone; the Windows code is named only so it can be read.

The Windows code worth reading: `windows/qml/StashService.qml` (the policy),
`windows/qml/StashGeometry.js` (pure geometry, tested in `windows/tests/tst_geometry.qml`),
`windows/qml/SettingsPage.qml` (the settings window). `docs/WINDOWS.md` has a row per
behaviour with the reason.

- [ ] **M1. New windows take the stage (check only).** Lucas reports this already
      works on the Mac; check it against the rule and add a row to `docs/MACOS.md`.
  - The rule (Windows today): a new window fills the stage if the stage is empty.
    Otherwise it becomes the main window and the previous main window is stashed,
    on the side with fewest stashes. With tiling on it becomes a tile instead.
  - Dialogs and settings windows never count as new windows, so a Save dialog never
    stashes your work (they get M2 instead).
  - Windows also has `fillNewWindows` (on by default): off, a new window keeps the
    size its app gives it and is centred on the stage instead of filling it. Add the
    same setting if the Mac doesn't have it.

- [ ] **M2. Dialogs centred on the stage.** Build. The full rule is in "Dialogs centred
      on the stage (both)" further down. On the Mac: catch new windows with the dialog
      subroles (`AXDialog`, `AXSystemDialog`) and the settings windows the app already
      recognises by AX identifier ("setting" or "preference"), and set `AXPosition` only,
      once, when the window first appears. Sheets are part of their parent window and
      are left alone.

- [ ] **M3. Own colour per app.** Build. The icon colour stays the default.
  - Windows: setting `borderColors`, a map of app to `#rrggbb`. The settings window has
    a card "App colours" ("Your own colour for an app, in place of its icon's") with an
    add button listing the running apps, a colour per row, and a way to remove a row.
    Removing one gives the app its icon colour back.
  - Mac today: the spine colour always comes from the icon (`spineColors`).
  - Key the map by bundle identifier on the Mac (Windows keys by program name).

- [ ] **M4. Hairline: a toggle, off by default.** Build.
  - Windows: setting `hairline`, off by default since 2026-12-04: a thin outline drawn
    around the stage, inset 6 px from the stage edge. Stashes tuck behind the same line
    whether it is drawn or not, and the spines stay.
  - Mac today: no hairline at all (`docs/MACOS.md`, "Hairline runt scenen: Av").
  - Add the toggle (off by default) and draw the line when it is on. Update the
    MACOS.md row to say it is a toggle.

- [ ] **M5. Settings take effect on Apply.** Build.
  - Windows: every setting is edited in a draft. The controls show the draft's value
    if it has one, and the gutter preview follows the draft, but nothing moves a real
    window until **Apply**, which hands the whole draft over in one go (one save, one
    relayout). **Discard** drops it. The Apply / Discard bar comes up from the bottom
    of the window only while the draft holds something, and says how many changes it
    holds. Ctrl+S applies (on the Mac: ⌘S). "Reset to defaults" also goes into the
    draft, so it can be looked at first.
  - Actions are not settings and still happen at once: the mode on/off, Restore all,
    Forget saved sizes, Start at sign-in, the excluded apps list.
  - The monitors without tuck are drafted and applied the same way.
  - Mac today: every change applies at once. Reason for the change: a slider dragged
    across its range moved every window on the screen at every step.

- [ ] **M6. Remove the off hotkey (⌘⌥⇧U).** Remove it, with its menu hint and
      README line. It turns the whole mode off and puts every stash back, it is easy
      to hit by mistake, and undoing it means stashing everything again by hand.
      The mode can still be switched from the menu. Windows does not have it.

- [ ] **M7. No takeover by a wider screen: do as Windows does.** Remove the takeover
      (`docs/MACOS.md`: "En ny skärm som är bredare än alla befintliga tar över allt")
      and use the Windows rule:
  - Each screen keeps its own stage, gutters, stashes and main window. Nothing moves to
    another screen by itself because a screen is wider.
  - **Unplugged:** a screen's windows come to a screen that is left. Its stashes are
    stashes there, **on the same side** they were on. Its main window takes that
    screen's stage if the stage is free (filling it, if it filled its own) and is
    stashed there if not.
  - **Plugged in again:** its stashes go back to their sides and heights, and its main
    window has its stage again and fills it, whatever it was meanwhile. Any other
    screen that comes is taken over as at start.
  - What is remembered about an unplugged screen is not saved: a restart in between
    forgets it.
  - Reference: the "Stage on every screen" row in `docs/WINDOWS.md`.

- [ ] **M8. How stashes pile up at the side: Windows' pile wins, port it.** The
      biggest visible change. Port it with its setting, and drop the Mac's arrival
      order, 40 px overlap and per-window recess (and their settings).
  - Each side of each screen is a **pile**, on every screen size. Horizontally every
    stash rests on the tuck line, hanging off the edge with room for its spine before
    the stage. `jitter` (0 to 1, default 0) steps each one further out by its own
    stable amount (a hash of the window), up to 18 % of the gutter.
  - Vertically the pile keeps the order of the windows' top edges as the user puts them
    (a drop, a drag within the pile, a stash at the window's own height) and owns the
    spacing: the first top at the top of the gutter, the front window ending at its
    bottom, the rest evenly between. When the strips get under 150 px the front window
    may hang off the bottom (its centre stays on screen), then the strips shrink evenly.
    A window alone stays where it was put.
  - Depth follows height: the one lowest down is in front, so every window keeps its
    top strip (its title bar) uncovered. A window going back into the pile drops
    behind the ones below it at once.
  - Every strip of 44 px or more gets a spine, on every screen (the Mac today shows
    spines on compact screens only).
  - Why: with free placement only 2 or 3 windows a side could be found reliably; 4 to 6
    are wanted, and the pile gives every window a strip that shows what it is and is
    easy to hit.
  - Reference: `pile()`, `pileX()` and `spineEdge()` in `windows/qml/StashGeometry.js`
    with their tests in `windows/tests/tst_geometry.qml`, `_pile()` in
    `windows/qml/StashService.qml`, and the "Free-floating stashes" row in
    `docs/WINDOWS.md`. On the Mac the geometry belongs in `StashCore`, as pure
    functions with tests.
  - Once both apps pile this way, the pile moves into `docs/SPEC.md` (sections 3.2,
    4.2, 4.3, 5.5) and the deviation rows go from both MACOS.md and WINDOWS.md. Whoever
    finishes last does that, in one commit.

Not for the first release: **a command line** on the Mac, like Windows'
`tuck-win.exe <command>` and `status.json`, so an AI agent can test tuck without
taking focus or pressing keys. Decided: yes, later.

## Windows: to do (Oliwer)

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
      (Windows side done. As on the Mac, no Shift variant: Win+Alt+Shift+H / L stay the tile keys.
      On the owner's machine another app holds Win+Alt+Left/Right, so tuck can't take them there.)
- [x] **Hairline off by default** (still a toggle). Done 2026-12-04.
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

## Later

- Mac command line (see the end of "macOS: to do").
- Mac packaging: a `.dmg` or `.zip`, Developer ID signing and notarization.
- README: replace "no prebuilt downloads yet" once both installers exist.
