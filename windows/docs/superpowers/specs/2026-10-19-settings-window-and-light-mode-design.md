# tuck-win: settings window, light mode, Mac parity

_2026-10-19. Design for the Windows implementation in `windows/` (tuck-win and
the Pocket it hosts). Nothing here touches `macos/`, `linux/` or
`docs/SPEC.md`._

## Why

OwlhTuck now has one repo with a Mac and a Windows version. The owner wants
the two to behave as much alike as possible, and wants tuck-win to feel like
a native Windows 11 app. Today tuck-win has no settings UI (you edit
`settings.json`), draws a placeholder tray icon, and is dark only.

The mockup the owner approved is
`.superpowers/brainstorm/347-1792403155/content/settings-v2-fluent.html`
(local only, not committed). The content of the window was approved as shown,
minus gutter tint.

## Goals

1. **Icon.** tuck-win uses the Mac app's owl.
2. **Gutter tint is gone**, from the UI and from the code.
3. **Light mode.** Every surface tuck-win draws follows Windows' light/dark
   choice: the new settings window, the rail, its panels (status, tray,
   calendar), the stage overlays, the tray icon, and Pocket.
4. **A settings window** that looks and feels like Windows 11 Settings, with
   the Mac settings window's sections, order and names (in English).
5. **Five Mac behaviours** that the window exposes and Windows doesn't have
   yet: a gutter width cap, a default stash size, start at sign-in, Win+Alt+H/L
   taking all of an app's windows, and an animation time.

## Non-goals

- No changes to the Mac version or to `docs/SPEC.md`. Where Windows now
  deviates from the spec, `docs/WINDOWS.md` says so (see "Docs").
- Mac settings that exist because the Mac version works differently are not
  ported: stack overlap, spread in the gutter, drag snap zone, red badges.
- tuck's (Linux) settings pane is not a reference for this round.
- Pocket's own settings stay where they are (`%APPDATA%\pocket\settings.json`);
  they don't get a page in this window.
- No accent colour, font size or high contrast work beyond what follows from
  light/dark.

## Anti-goals

- A window that looks like a Qt app or a web page rather than Settings
  (wrong fonts, square corners, fake title bar, no Mica).
- Any half of the app staying dark while the other half goes light.
- Losing what the owner has today: remembered sizes and the exclude list must
  survive the change of format (see "Migration").
- Stealing focus while testing: the owner works at the machine. Anything that
  opens a window or takes focus is checked by the owner, not driven by Claude.

## 1. Icon

- Source: `macos/assets/AppIcon.png` (1024 px, owl on navy, rounded square)
  and `macos/Sources/StashApp/Resources/MenuIcon.png` / `MenuIcon@2x.png`
  (black owl silhouette on transparent, 18/36 px, a template image).
- **Exe icon:** a multi-size `.ico` (16, 20, 24, 32, 40, 48, 64, 256) made
  from `AppIcon.png`, committed under `windows/assets/`, linked through a
  `.rc` file in `windows/CMakeLists.txt`. It shows in Explorer, the settings
  window's title bar, the taskbar and Alt+Tab. How the `.ico` is generated
  (a script in `windows/tools/` or a one-off) is the builder's call; if a
  script, commit it.
- **Tray icon:** the owl silhouette replaces the drawn bars in
  `trayIcon()` (`src/Backend.cpp`). It is recoloured at run time: white on a
  dark taskbar, black on a light one (Windows mode, see section 3). Mode off
  keeps today's look: the same icon at reduced opacity. Load the silhouette
  at a size that stays crisp at 125 to 200 % scale (render from the 36 px
  source or from a larger mask the builder makes from `AppIcon.png`).
- Tooltip and visible names say **OwlhTuck** ("OwlhTuck: 3 stashed",
  "OwlhTuck: off"). The exe, the state folder and the CLI stay `tuck-win`.
  _(Claude's call: the product name the owner and friend use, without
  breaking paths.)_
- Pocket's own icons are unchanged.

## 2. Remove gutter tint

Every reference goes:

- `qml/Theme.qml:11` (`gutterTint` colour)
- `qml/StashService.qml:35` (property) and `:70` (in `_settings`)
- `qml/Backdrop.qml:49-64` (the tint rectangles and their fade)
- `README.md:131` (settings list); `docs/plan.md:178` is history, leave it.

An existing `settings.json` with `gutterTint` must still load; the key is
simply ignored and dropped on the next save.

## 3. Light mode

### Which Windows setting

Windows has two: "Windows mode" (`SystemUsesLightTheme`, the taskbar, Start
and shell flyouts) and "App mode" (`AppsUseLightTheme`, apps such as
Settings), both under
`HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`.

- The **rail, its panels, the stage overlays, the tray icon and Pocket**
  follow **Windows mode**: they stand in for the taskbar, its flyouts and
  Start.
- The **settings window** follows **App mode**, like Settings itself.

_(Claude's call; most people set both the same. If the owner wants one
switch for everything, use App mode for all.)_

Changes are picked up live: tuck-win already gets `WM_SETTINGCHANGE` with
`"ImmersiveColorSet"` (`src/AppBar.cpp:160-167` → `Backend.cpp:61` →
`Status::refreshTheme`). That path reads the two values as well and exposes
them to QML next to `Sys.transparency` and the accent.

### Tokens

Today both `qml/Theme.qml` and `pocket/qml/Theme.qml` hold dark values only,
and there are about 40 colour literals in the QML (most in
`StatusPanel.qml`, `PocketWindow.qml`, `TrayPanel.qml`, `Calendar.qml`).

- Each Theme gets a `light` flag (bound to the right mode) and every colour
  token gets a light and a dark value. Use Fluent's (WinUI 3) light and dark
  theme resources for text (primary, secondary, tertiary, disabled), subtle
  fills (hover, pressed), card fill and stroke, dividers, control fills and
  strokes, and the solid base (dark `#202020`, light `#f3f3f3`; the flyout
  base is `#2c2c2c` / `#f9f9f9`).
- Accent: dark mode uses the light accent shade (today's `AccentPalette`
  entry, fallback `#60cdff`) with black text on accent fills; light mode uses
  the dark shade (fallback `#005fb8`) with white text. Today several places
  hardcode `#000000` on accent fills; they take a token.
- Every hardcoded literal moves to a token. The only literals left are
  `"transparent"` and the `"#01000000"` hit-test fill.
- Pocket stays independent: it never includes a tuck-win header, so it reads
  the mode itself (it already re-reads accent and transparency on every open
  in `pocket/src/ui/Pocket.cpp:258-264`, and standalone Pocket needs this
  anyway). Its native backgrounds (`pocket/src/win/DwmThumb.cpp:10`,
  `pocket/src/win/PreviewHost.cpp:23-24`) and its tray icon
  (`pocket/src/app/main.cpp:70`) follow the mode too.

### Native surfaces

Both `src/Surface.cpp` and `pocket/src/win/Surface.cpp`:

- `DWMWA_USE_IMMERSIVE_DARK_MODE` set from the mode instead of always TRUE.
- `kSolid` and `kTint` (acrylic tint) get light values (solid `#f9f9f9`,
  tint the same colour at today's alpha) and switch with the mode, on the
  existing `refreshAll()` path.
- The hairline and spines (`Backdrop.qml`) sit on the wallpaper; in light
  mode they take the light tokens. _(Claude's call.)_
- The tray menus (`QMenu`, tuck-win and Pocket) follow Qt's Windows 11 style,
  which already follows the system scheme; check it and fix only if it
  doesn't.

## 4. Settings window

### Look

As the approved mockup: a Windows 11 Settings page, one column, no
navigation pane.

- A real top-level window with Windows' own title bar (owl icon, "OwlhTuck
  settings", minimize and close, no maximize), rounded corners, snap, and a
  taskbar and Alt+Tab entry while open. Resizable in height, fixed or
  clamped width around 640 to 800 logical px. Opens centred on the primary
  monitor, single instance: opening it again brings it to the front.
- **Mica** backdrop (`DWMWA_SYSTEMBACKDROP_TYPE` = `DWMSBT_MAINWINDOW`,
  Windows 11 22H2+), with the client area drawn transparent so Mica shows,
  and the title bar dark or light by App mode. With transparency effects off,
  or where Mica isn't available, the window is solid (`#202020` / `#f3f3f3`),
  as Settings is. This is the riskiest part of the build: Qt Quick has to
  render into a window that DWM backs with Mica. Spike it first (a bare
  window, Mica, one card, both modes, resize) before building the page.
  **If Mica can't be made to work well** (no show-through, flicker or black
  frames on resize, broken text edges), the window uses the acrylic the rail
  already uses (`Surface`'s `SetWindowCompositionAttribute` path), and solid
  where that fails too. It stays in Qt either way; switching toolkits is out.
  _(Owner's decision, 2026-10-19.)_
- Page title "OwlhTuck" in Segoe UI Variable Display, 28 px semibold.
  Section headers 14 px semibold. Settings cards: 4 px radius, Fluent card
  fill and stroke, 3 px between cards, a Segoe Fluent Icons glyph, title,
  optional grey description, control on the right. Expanders for grouped rows
  (header card with a chevron, sub-rows indented). Controls drawn to Fluent's
  spec: toggle switch with "On"/"Off" to its left, slider with the value
  beside it, combo box, standard and accent buttons. Thin overlay scrollbar
  as in Settings.
- Hover and press states on cards and controls, keyboard focus visuals and
  Tab order, as Settings has. Motion on the expanders and toggles follows
  Windows' "animation effects" setting.
- All colours from the theme tokens in section 3.

### How it opens

- Tray menu: a new first item **Settings**, and a double click on the tray
  icon. "Open settings file" stays in the menu.
- CLI: `tuck-win.exe settings`.
- It works whether stash mode is on or off.

### Content

In this order. "Live" means a change applies at once, through the existing
`StashService.setValue` path (validate, store, apply). The window also
reflects edits made to `settings.json` or through `tuck-win.exe set` while it
is open.

| Section | Row | Control | Setting |
| --- | --- | --- | --- |
| (top) | Stash mode, description "N windows stashed" | Restore all button + toggle | `enabled` |
| Gutters | Sides (expander): Left gutter, Right gutter | two toggles | `sides`; turning both off is refused, as on Mac |
| Gutters | Width (expander), description "A small screen is up to 2560 px wide, like a laptop": Large screen, At most (large screen), Small screen | sliders | `ratio` 10 to 30 %; `gutterMax` (new) 160 to 800 px; `stageMargin` 50 to 150 px |
| Stashes | Default size (expander), "For apps that don't have a remembered size yet": Width, Height, Minimum height | sliders | `defaultWidth` (new) 15 to 50 %; `defaultHeight` (new) 20 to 90 %; `minHeight` 80 to 240 px |
| Stashes | Remembered sizes, "N apps" | Forget button | `forgetSizes` |
| Behaviour | Start at sign-in | toggle | Run key (new), see 5.3 |
| Behaviour | Keep a stash out after a click, "Until you click somewhere else" | toggle | `clickHold` |
| Behaviour | Win+Alt+H / L takes all the app's windows | toggle | `stashAppWindows` (new) |
| Behaviour | Animation time, "0 makes windows jump" | slider | `motionMs` (new) 0 to 500 ms |
| Rail | Rail across the top, "Start, open windows, status and the clock" | toggle | `rail` |
| Rail | Start button opens | combo: Command Palette, Windows Start, Pocket | `startButton` |
| Rail | Hide the taskbar, "While stash mode is on" | toggle | `hideTaskbar` |
| Never stashed | Apps left alone, "Their stashes are put back. Windows' own shell is always left alone." + Add app; one sub-row per app with its icon, name and Remove | button, list | `exclude` |
| (bottom) | Reset to defaults | button | see below |

- **Add app** opens a flyout menu of apps that have a window open now
  (eligible windows' exes, minus those already listed and tuck-win itself),
  each with its icon and friendly name (the exe's file description, else the
  exe name). Picking one adds it.
- **Reset to defaults** resets the Gutters, Stashes and Behaviour settings to
  their defaults, as Mac's reset covers the same group. It leaves stash mode
  on/off, the Rail section, the exclude list, remembered sizes and start at
  sign-in alone. _(Claude's call: resetting `enabled` would put every stash
  back, and resetting the rail would switch the Start button away from
  Pocket.)_
- Sliders apply live, but a geometry relayout happens on release (or after a
  short pause while dragging), not on every step.

## 5. The Mac behaviours

### 5.1 Gutter cap (`gutterMax`)

On a wide (non-compact) screen the gutter is
`clamp(round(ratio × usable width), 160, gutterMax)`, in logical px scaled by
DPI, as Mac's `Zones.init`. Default 420. Compact screens ignore it (they use
`stageMargin`). Goes into `zonesFor` in `qml/StashGeometry.js`; the
`narrowFallback` rule is unchanged.

### 5.2 Default stash size (`defaultWidth`, `defaultHeight`)

Replaces the spec's presets (`presets` and `organicSize` in
`StashGeometry.js:145-166`), as Mac does:

- A window arriving in the stash with no remembered size gets
  `defaultWidth × usable width` by `defaultHeight × usable height` of the
  primary monitor (defaults 30 % and 40 %), clamped to at most 50 % / 90 %,
  height at least `minHeight`. No hash jitter. The existing compact-screen
  clamp (never wider than the screen can show) stays.
- **Size memory changes meaning, to match Mac:** a size is remembered only
  when the stash ends up a different size from what tuck-win gave it, by more
  than 8 px: the user resized it, or the app insisted on its own minimum.
  Today tuck-win also remembers the first size it gives an app; that goes,
  since with a fixed default it would freeze every app at the default of the
  day.
- Remembered sizes are stored as fractions of the usable width and height
  (Mac stores fractions of the screen), keyed by exe as today.
- Non-resizable windows keep their own size, as today.

### 5.3 Start at sign-in

A value `OwlhTuck` under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`
holding the quoted path of the running `tuck-win.exe`. The toggle reads the
registry, not a stored setting (as Mac reads the real login item). Off by
default, no prompt on first start. Pocket's `pocket/src/win/Autostart.cpp`
does the same thing and can be copied and adapted (not shared: Pocket stays
independent). If the exe has moved since the value was written (the old
`wintuck\build` path is the likely case), the toggle shows off.

### 5.4 Win+Alt+H / L takes all the app's windows (`stashAppWindows`)

Default on, as on Mac. When Win+Alt+H or L stashes the focused window:

1. The focused window is stashed as today. If it isn't eligible, nothing else
   happens.
2. With the setting on, every other eligible window of the same app that is
   on the stage of the primary monitor and not already stashed goes to the
   same side, in z-order (front first). "Same app" means the same exe path.
3. Each uses the normal arrival path (default or remembered size, scatter,
   collision nudge), as if stashed one after the other, then one sync.

Only the hotkeys do this. Dragging, "stash others", swap and the CLI
`left`/`right` with an explicit hwnd move one window.

### 5.5 Animation time (`motionMs`)

Replaces `motion` (bool) and `Theme.stashMs`. 0 to 500 ms in steps of 10,
**default 500** (the spec's value, today's feel). 0 means moves are instant
(today's `motion: false`). It drives `Backend.animate` (`StashService.qml:381`),
the lower timer (`:367`, `:934`) and the spine animations in `Backdrop.qml`.
Pocket's hosted motion is on when `motionMs > 0`, as `motion` does today.
_(Claude's call: Mac's range is 80 to 400 ms with a default of 180 ms;
keeping 500 keeps Windows feeling as it does now and as the spec says. Worth
raising with the friend, since this is a place the two platforms could agree
on one number.)_

## Migration

On the first load of an old `settings.json` (no harm if it runs again):

- `motion: false` → `motionMs: 0`; `motion: true` or absent → 500. Drop
  `motion`.
- `gutterTint` dropped.
- `sizes` in gutter units (`{rw, rh}`) are converted to fractions of the
  usable area with the current zones, then stored in the new form under a new
  key; the old key is dropped.
- `exclude`: the five built-in shell entries (`searchhost`,
  `startmenuexperiencehost`, `shellexperiencehost`, `textinputhost`,
  `lockapp`) move into a constant that is always applied and never shown.
  Entries the user added stay. The UI lists entries by exe; anything that
  isn't a plain exe name (a real regex the owner typed by hand) is shown as
  written and can be removed but not edited.

## Docs

- `windows/README.md`: settings list (new keys, `gutterTint` and `motion`
  gone), the settings window, the tray menu, `settings` command, light mode.
- `docs/WINDOWS.md`: update the rows this changes (motion, size memory), and
  add rows for the default size (replaces the spec's presets, as on Mac), the
  gutter cap, the app's other windows on H/L, and start at sign-in.
- `windows/pocket/README.md`: light mode.

## Testing

- Pure geometry (gutter cap, default size, memory threshold, migration of
  sizes) gets tests where the code allows it (`StashGeometry.js` is pure).
  Pocket's test suite (`windows/pocket/build.cmd test`) must still pass.
- Settings round trip through the CLI (`tuck-win.exe set <key> <value>`,
  `status`) for every new key, including clamping of bad values.
- Light mode and the settings window are visual: the builder may take
  screenshots, but anything that opens or focuses a window (the settings
  window, Pocket, panels) is handed to the owner to check, with a list of
  what to look at. Never inject input. Pocket visuals go through
  `pocket-bench` as before.
- tuck-win runs from `windows\build` while the owner works; build in a
  worktree and don't overwrite the running exe.

## Order

Each step leaves a working app:

1. Icon, and gutter tint removed.
2. Light mode (tokens, surfaces, tray icons, Pocket).
3. Mica spike for the settings window.
4. The five behaviours and the migration, with their settings keys (usable
   through `set` before there is a window).
5. The settings window.
6. Docs.

## Left to the builder

- Exact Fluent token values (take them from WinUI 3's theme resources).
- Glyph choice per card.
- How the `.ico` is produced, and how the tray silhouette is made crisp.
- The internal shape of the window code (a new QML file per control is
  fine), as long as it uses the shared tokens.
