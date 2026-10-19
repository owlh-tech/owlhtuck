# Deviations from the tuck spec on Windows

The Windows implementation lives in [windows/](../windows/) (formerly the
wintuck repo, history kept). Its original port plan, with what was tried and
learned, is [windows/docs/plan.md](../windows/docs/plan.md).

| Spec | Here | Why |
| --- | --- | --- |
| Super+Alt hotkeys, Super+click = swap | Win+Alt, plus Win+Alt+J to swap the focused stash; Win+Alt+click on a stash swaps it (swallowed by the mouse hook) | Super is the Win key. Win+Alt+K, the obvious swap key, is Windows 11's microphone mute |
| Super + drag | Ordinary title bar drag, no modifier; hold to commit and the ghost as in the spec | Windows' own move loop is the drag; the MOVESIZE WinEvents mark it |
| Super+Alt+H / L stashes the focused window | With `stashAppWindows` (default on) the app's other windows on the primary's stage go to the same side too | As on the Mac |
| Scope per workspace or global | Global only, one shelf across virtual desktops | Virtual desktops were left out of the port |
| Stage on every screen | The primary monitor only | Only one screen was available to test on |
| Stage is the screen minus `G` | The work area, with the gutters reserved as AppBars | So maximized and snapped windows keep to the stage on their own |
| `G` = 16 % of the usable width (10 to 30 %) | The same, kept between 160 px and `gutterMax` (default 420 px) on wide screens | As on the Mac, so very wide screens don't get very wide gutters |
| Unstash restores the old frame, or retiles | A window taken out of the stash fills the stage; one that was maximized before fills it too | Windows doesn't tile; filling was the owner's preference |
| Maximized windows | While the mode is on, a window that fills the stage is a normal window sized to just inside the hairline, not maximized. Maximizing fills; maximizing again restores. Mode on turns maximized windows into fills, mode off turns them back | Windows 11 squares a maximized window's corners |
| Size presets S to XL by how much of the stage the window filled, hashed per window | A fixed default size, `defaultWidth` by `defaultHeight` of the usable area (30 by 40 %, at most 50 by 90 %), set in the settings | As on the Mac, so both platforms behave alike |
| Size memory from hand resizes, in gutter units | Remembered when the stash ends up more than 8 px off what it was given (a resize, or an app's own minimum), as shares of the usable area. `forgetSizes` clears it | As on the Mac. Before, the first size given was remembered, which would freeze every app at the default |
| 85 % opacity, shadows on every window | None | DWM owns shadows, and layering another app's window breaks Chromium and UWP apps |
| Motion: DWM-level bezier over 500 ms | Same curve, by stepping the real window (posted `SetWindowPos` at about 120 Hz); a size change lands at once and only the position travels. The length is `motionMs`, 0 to 500, default 500; 0 makes moves instant | The DWM thumbnail spike couldn't be verified. The Mac's slider runs 80 to 400 ms with 180 as default; the two could agree on one number |
| Trackpad 4-finger swipes, aimed swipes | 3-finger swipes left and right, aimed as in the spec, on a Precision Touchpad, and only while Windows' Three-finger gestures > Swipes is set to "Nothing" (the settings window says so). Decided on the lift: 3 fingers down within 200 ms of the first, at least 10 mm, within 60° of horizontal, no 4th finger. No pinch | Windows keeps 4 fingers for its desktops; 3 are free once set to Nothing. tuck only listens to the touchpad (raw input) and can't take a swipe from Windows, so Windows' setting is the switch |
| Shake to stash | As in the spec, for a window from the stage, dragged by its title bar or anywhere with AltSnap (it announces its moves as a move loop). Setting `shake`, on by default | Windows has its own title bar shake, which minimizes the others: keep it off (Windows 11's default) |
| "Stash others": the side nearest each window's centre | The same, and a window as near one gutter as the other (within 16 px, so a filled one is) goes where fewer are stashed on that monitor, counting as they go; to the left when that is even too | The owner's rule; the spec leaves the tie open |
| Eligibility | Also excludes elevated windows when not elevated, cloaked windows and tool windows; `exclude` matches exe names, and Windows' own shell parts are always excluded | An unelevated process can't move elevated windows and isn't told |
| (not in the spec) | Snap is switched off while the mode is on and put back after, even after a crash | Snap takes an edge drag before the drop sees it |
| (not in the spec) | A rail across the top (or, with `railPosition`, the bottom) of the stage: Start (Command Palette, Windows Start or Pocket), open windows, status (own panel for Wi-Fi, Bluetooth, sound, brightness, power), the tray icons and the clock. `hideTaskbar` hides the taskbar meanwhile | tuck's top rail, as a Windows cousin; Windows' flyouts open where the taskbar would be |
| (not in the spec) | [Pocket](../windows/pocket/), a Windows 11 menu, opens from the rail's Start button | Owner's addition |
| (not in the spec) | `tuck-win.exe <command>` CLI to a running instance (`left`, `right`, `swap`, `rescue`, `set`, `status` and more) | Scripting and testing without input injection |
| (not in the spec) | A settings window in Windows 11's Settings style (Mica, settings cards), with the Mac settings window's sections and order, and Start at sign-in | Owner's addition; the Mac version has one |
| (not in the spec) | Light and dark: the rail, panels, overlays, tray icon and Pocket follow the Windows mode, the settings window the app mode | Native look; the spec's visuals assume one dark theme |
