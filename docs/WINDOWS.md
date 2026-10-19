# Deviations from the tuck spec on Windows

The Windows implementation lives in [windows/](../windows/) (formerly the
wintuck repo, history kept). Its original port plan, with what was tried and
learned, is [windows/docs/plan.md](../windows/docs/plan.md).

| Spec | Here | Why |
| --- | --- | --- |
| Super+Alt hotkeys, Super+click = swap | Win+Alt, plus Win+Alt+J to swap the focused stash; Win+Alt+click on a stash swaps it (swallowed by the mouse hook) | Super is the Win key. Win+Alt+K, the obvious swap key, is Windows 11's microphone mute |
| Super + drag | Ordinary title bar drag, no modifier; hold to commit and the ghost as in the spec | Windows' own move loop is the drag; the MOVESIZE WinEvents mark it |
| Scope per workspace or global | Global only, one shelf across virtual desktops | Virtual desktops were left out of the port |
| Stage on every screen | The primary monitor only | Only one screen was available to test on |
| Stage is the screen minus `G` | The work area, with the gutters reserved as AppBars | So maximized and snapped windows keep to the stage on their own |
| Unstash restores the old frame, or retiles | A window taken out of the stash fills the stage; one that was maximized before fills it too | Windows doesn't tile; filling was the owner's preference |
| Maximized windows | While the mode is on, a window that fills the stage is a normal window sized to just inside the hairline, not maximized. Maximizing fills; maximizing again restores. Mode on turns maximized windows into fills, mode off turns them back | Windows 11 squares a maximized window's corners |
| Size memory only from hand resizes | The first size an app gets in the stash is its size from then on; a resize (or an app's own minimum) updates it. `forgetSizes` clears it | Constant resizing after stashing was the pain; this removes it from the first stash |
| 85 % opacity, shadows on every window | None | DWM owns shadows, and layering another app's window breaks Chromium and UWP apps |
| Motion: DWM-level bezier over 500 ms | Same curve and duration, by stepping the real window (posted `SetWindowPos` at about 120 Hz); a size change lands at once and only the position travels. `motion: false` makes moves instant | The DWM thumbnail spike couldn't be verified |
| Trackpad 4-finger swipes, aimed swipes | None | Windows owns the gestures |
| Shake to stash | None | Windows has its own title bar shake (switch it off) |
| Eligibility | Also excludes elevated windows when not elevated, cloaked windows and tool windows; `exclude` matches exe names | An unelevated process can't move elevated windows and isn't told |
| (not in the spec) | Snap is switched off while the mode is on and put back after, even after a crash | Snap takes an edge drag before the drop sees it |
| (not in the spec) | A rail across the top of the stage: Start (Command Palette, Windows Start or Pocket), open windows, status (own panel for Wi-Fi, Bluetooth, sound, brightness, power), the tray icons and the clock. `hideTaskbar` hides the taskbar meanwhile | tuck's top rail, as a Windows cousin; Windows' flyouts open where the taskbar would be |
| (not in the spec) | [Pocket](../windows/pocket/), a Windows 11 menu, opens from the rail's Start button | Owner's addition |
| (not in the spec) | `tuck-win.exe <command>` CLI to a running instance (`left`, `right`, `swap`, `rescue`, `set`, `status` and more) | Scripting and testing without input injection |
