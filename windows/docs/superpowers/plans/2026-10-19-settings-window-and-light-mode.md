# Settings window, light mode and Mac parity Implementation Plan

**Goal:** Give tuck-win the Mac app's owl icon, a Windows 11 Settings-style settings window, light mode everywhere it draws (Pocket included), and five behaviours the Mac version has; remove gutter tint.

**Architecture:** Pure logic (settings schema and migration, gutter width, default size, which windows belong to an app) moves into `.pragma library` JS files tested with `qmltestrunner`. Colours move from the dark-only `Theme.qml` singleton into a `Palette.qml` component with a `light` input; the shell (rail, panels, overlays) uses one fed by Windows mode, the settings window one fed by App mode. Native code learns the two modes, draws light surfaces, and provides start at sign-in. The settings window is a QML `Window` with the system title bar and a Mica (fallback acrylic, then solid) backdrop.

**Tech Stack:** Qt 6.10.3 (MSVC 2022), QML / Qt Quick, C++20, Win32 + DWM, CMake + Ninja via `windows\build.cmd`, `qmltestrunner` for JS tests, Qt Test (Pocket's existing suites).

**Spec:** `windows/docs/superpowers/specs/2026-10-19-settings-window-and-light-mode-design.md`. Read it first; this plan argues from it and does not repeat its reasons.

## Global Constraints

- Work only in `windows/`. Never touch `macos/`, `linux/` or `docs/SPEC.md`. `docs/WINDOWS.md` is updated in Task 10.
- No em-dashes in any text: code comments, docs, UI copy, commit messages.
- English everywhere (docs, UI, commits).
- Pocket never includes a tuck-win header. Code shared in spirit is copied and adapted (as `Surface` and `Autostart` already are).
- tuck-win runs from `owlhtuck\windows\build\tuck-win.exe` while the owner works. Build in your own worktree; never overwrite the running exe.
- Never inject keyboard or mouse input, and never open a window that takes focus (the settings window, Pocket, panels) on the owner's machine. Visual checks are listed for the owner instead. Pocket visuals may be checked through `pocket-bench` (passive).
- Visible name **OwlhTuck**; exe, state folder `%LOCALAPPDATA%\tuck-win` and CLI stay `tuck-win`.
- Settings keys and ranges (exact): `gutterMax` 160 to 800 px, default 420; `defaultWidth` 0.15 to 0.50, default 0.30; `defaultHeight` 0.20 to 0.90, default 0.40; `stashAppWindows` bool, default true; `motionMs` 0 to 500 in steps of 10, default 500. Existing: `ratio` 0.10 to 0.30 (0.16), `stageMargin` 50 to 150 (100), `minHeight` 80 to 240 (120), `sides` both/left/right, `clickHold` false, `rail` true, `startButton` palette/start/pocket (palette), `hideTaskbar` false.
- Hard caps on the default size: width at most 0.50, height at most 0.90 of the usable area. Gutter floor 160 px. Both in logical px scaled by DPI where px.
- Built-in excludes (always applied, never shown, never saved): `searchhost\.exe`, `startmenuexperiencehost\.exe`, `shellexperiencehost\.exe`, `textinputhost\.exe`, `lockapp\.exe`.
- Size memory threshold: remember only when the actual size differs from the given one by more than 8 px in width or height.
- Run key: value `OwlhTuck` under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`, data the quoted path of the running exe.
- Mode registry values: `SystemUsesLightTheme` (Windows mode) and `AppsUseLightTheme` (App mode) under `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`; missing means dark.
- Solid surface colours: shell flyouts dark `#2c2c2c` / light `#f9f9f9`; base dark `#202020` / light `#f3f3f3`. Accent fallbacks: dark mode `#60cdff`, light mode `#005fb8`.

## Review Focus

1. **Today's `settings.json` on first start of the new build** (`motion: false`, `gutterTint`, `sizes` in gutter units, the five built-ins inside `exclude`): every remembered size and user exclude survives, nothing is shown twice, and the file is rewritten clean. Pinned in Task 4 (`test_migrate_today`).
2. **Both gutters switched off from the window**: refused; the toggle springs back on. Pinned in Task 4 (`test_sides_from_toggles`).
3. **`settings.json` edited by hand with bad or out-of-range values while the window is open**: values clamp, bad ones are ignored, the window shows what was kept. Pinned in Task 4 (`test_valid_new_keys`).
4. **Win+Alt+H on a window whose app has windows on another monitor, minimized, already stashed, or excluded**: only the eligible ones on the primary's stage go along. Pinned in Task 5 (`test_app_windows`).
5. **Windows switches light/dark while the rail, a panel or Pocket is open**: they repaint in place with no restart. Owner check in Tasks 3 and 4b; the plumbing is pinned by Task 3's `refreshTheme` emitting on a mode change.

---

### Task 1: Owl icon

**Files:**
- Create: `windows/assets/owlhtuck.ico` (16, 20, 24, 32, 40, 48, 64, 256 from `macos/assets/AppIcon.png`), `windows/assets/tray-owl.png` (white owl silhouette, 64 px, alpha only, from `macos/Sources/StashApp/Resources/MenuIcon@2x.png` or traced from `AppIcon.png` so it is crisp at 200 %), `windows/src/tuck-win.rc`, `windows/tools/make-icons.ps1` (or `.py`) that regenerates both from the Mac sources
- Modify: `windows/CMakeLists.txt` (add the `.rc`, and a `qt_add_resources` entry for `assets/tray-owl.png`), `windows/src/Backend.cpp:20-35` (`trayIcon`), `windows/src/Backend.cpp:364-370` (tooltip)

**Interfaces:**
- Produces: `QIcon trayIcon(bool on, bool lightTaskbar)` in `Backend.cpp` (anonymous namespace). Task 3 passes the mode.

- [ ] **Step 1:** Write the icon script and run it; commit its outputs.
- [ ] **Step 2:** `tuck-win.rc` with `IDI_ICON1 ICON "../assets/owlhtuck.ico"`; add to `qt_add_executable`.
- [ ] **Step 3:** `trayIcon(on, lightTaskbar)`: load the silhouette, recolour to white (dark taskbar) or black (light), opacity 1.0 when on and 140/255 when off. For now call it with `lightTaskbar = false`.
- [ ] **Step 4:** Tooltip `OwlhTuck: %1 stashed` / `OwlhTuck: off`.
- [ ] **Step 5:** Build in your worktree: `windows\build.cmd`. Expected: builds, no warnings from the `.rc`. Check `build\tuck-win.exe` has the icon: `powershell -c "[System.Drawing.Icon]::ExtractAssociatedIcon('<path>').Size"` reports 32,32 and Explorer shows the owl (owner check).
- [ ] **Step 6:** Commit `Windows: the owl icon, from the Mac app`.

### Task 2: Remove gutter tint

**Files:**
- Modify: `windows/qml/Theme.qml:11`, `windows/qml/StashService.qml:35,70`, `windows/qml/Backdrop.qml:49-64`, `windows/qml/Main.qml:5` (comment), `windows/README.md:131`

- [ ] **Step 1:** Delete the property, the `_settings` entry, the colour token, and the tint rectangles with their fade. Leave `docs/plan.md` as is.
- [ ] **Step 2:** `rg -n -i "gutterTint|gutter tint" windows --glob !windows/docs/plan.md` returns nothing.
- [ ] **Step 3:** Build. Run the built exe from your worktree only if tuck-win is not running; otherwise stop here and list "rail and hairline still draw, no tint" as an owner check.
- [ ] **Step 4:** Commit `Windows: drop gutter tint`.

### Task 3: Light mode in tuck-win

**Files:**
- Create: `windows/qml/Palette.qml` (colour tokens with `light` and accent inputs)
- Modify: `windows/src/Status.h/.cpp` (`refreshTheme`), `windows/src/Surface.h/.cpp`, `windows/src/Backend.cpp` (tray icon mode), `windows/qml/Theme.qml`, `windows/qml/Main.qml`, `windows/qml/Rail.qml`, `windows/qml/StatusPanel.qml`, `windows/qml/TrayPanel.qml`, `windows/qml/Calendar.qml`, `windows/qml/Backdrop.qml`, `windows/CMakeLists.txt` (add `Palette.qml`)

**Interfaces:**
- Produces:
  - `Status`: `Q_PROPERTY(bool lightSystem MEMBER m_lightSystem NOTIFY themeChanged)`, `Q_PROPERTY(bool lightApps MEMBER m_lightApps NOTIFY themeChanged)`, `Q_PROPERTY(QColor accentDarkMode MEMBER ... NOTIFY themeChanged)` (AccentPalette entry 1, fallback `#60cdff`), `Q_PROPERTY(QColor accentLightMode ...)` (AccentPalette entry 4, fallback `#005fb8`). `refreshTheme()` reads all of them and emits when any changed.
  - `Surface`: `static bool lightOn();` (Windows mode). `refresh()` picks `kSolid`/`kTint` and `DWMWA_USE_IMMERSIVE_DARK_MODE` by it.
  - `Palette.qml` (not a singleton): inputs `property bool light`, `property color accentDarkMode`, `property color accentLightMode`. Outputs: every colour token `Theme.qml` has today under the same names (`border`, `borderStrong`, `plate`, `textPrimary`, `textTertiary`, `winText`, `winTextSecond`, `winTextThird`, `winHover`, `winPressed`, `winDivider`, `winSolid`), plus `accent`, `onAccent` (text on accent fills), `flyoutSolid`, `baseSolid`, `cardFill`, `cardStroke`, `controlFill`, `controlStroke`, `subtleFill`, and whatever names the literal sweep in Step 5 needs.
  - `Theme.qml` keeps sizes, fonts and motion; gains `property Palette shell: Palette {}` and `property Palette app: Palette {}`; loses every colour.
  - `Main.qml` binds `Theme.shell.light: Sys.lightSystem`, `Theme.app.light: Sys.lightApps`, and both palettes' accents from `Sys`.
- Consumes: `trayIcon(bool on, bool lightTaskbar)` from Task 1.

- [ ] **Step 1:** `Status::refreshTheme` reads the two mode values and the two accent shades (`HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent`, `AccentPalette`, 32 bytes, RGBA per entry). It already runs on `ImmersiveColorSet` and at start.
- [ ] **Step 2:** `Surface::lightOn()`, light `kSolid` `#f9f9f9` and `kTint` the same colour at today's alpha (`0xB8`), immersive dark mode from the mode. `refreshAll()` already runs on theme change.
- [ ] **Step 3:** `Backend::setTrayState` and the theme handler pass `Surface::lightOn()` to `trayIcon`.
- [ ] **Step 4:** `Palette.qml` with Fluent's dark and light values (WinUI 3 theme resources). Move the colours out of `Theme.qml`.
- [ ] **Step 5:** Replace every `Theme.<colour>` with `Theme.shell.<colour>`, every `Sys.accent` with `Theme.shell.accent`, and every colour literal in the QML with a token. `"#000000"` on accent fills becomes `onAccent`. Allowed literals afterwards: `"transparent"`, `"#01000000"`.
- [ ] **Step 6:** Check: `rg -n "#[0-9a-fA-F]{6,8}\"|Qt\.rgba|Sys\.accent" windows/qml --glob !Palette.qml` shows only `"#01000000"`.
- [ ] **Step 7:** Build. Owner checks (list them in the hand-off): rail, status panel, tray panel, calendar, hairline and spines in light and in dark Windows mode, switched live with each open, with transparency effects on and off; tray icon black on a light taskbar.
- [ ] **Step 8:** Commit `Windows: light mode for the rail, panels and overlays`.

### Task 4b: Light mode in Pocket

(Numbered 4b so Task 4 stays the settings logic; it has no dependency on Tasks 4 to 9.)

**Files:**
- Modify: `windows/pocket/src/win/Desktop.h/.cpp`, `windows/pocket/src/win/Surface.cpp`, `windows/pocket/src/ui/Pocket.h/.cpp`, `windows/pocket/qml/Theme.qml` (and a `Palette.qml` there if that keeps it tidy), every Pocket QML file with a colour literal (`PocketWindow.qml`, `Selection.qml`, `KeyCap.qml`, `ProfileCard.qml`), `windows/pocket/src/win/DwmThumb.cpp:10`, `windows/pocket/src/win/PreviewHost.cpp:23-24`, `windows/pocket/src/app/main.cpp:70`

**Interfaces:**
- Produces: `bool Desktop::lightOn()` (Windows mode), `QColor Desktop::accentColor(bool light)` (entry 1 or entry 4 with the fallbacks above); `Pocket` `Q_PROPERTY(bool light READ light NOTIFY placed)`. Pocket's QML tokens follow `pocket.light`.

- [ ] **Step 1:** Desktop functions; `Pocket::place()` reads them on every open (as it does accent and transparency now).
- [ ] **Step 2:** Pocket's `Surface`: same change as Task 3 Step 2, on its own copy.
- [ ] **Step 3:** Tokens with light and dark values; sweep the literals as in Task 3 Step 5; native backgrounds and Pocket's own tray icon follow the mode.
- [ ] **Step 4:** Run Pocket's tests: `windows\pocket\build.cmd test`. Expected: all 11 suites pass.
- [ ] **Step 5:** `pocket-bench` screenshots in both modes (set `POCKET_BENCH_SHOTS`); attach them for the owner. The bench reads the mode as Pocket does, so take one set now and list "switch Windows mode and run the bench again" as the owner's step, unless the bench can be given the mode (an env var `POCKET_BENCH_LIGHT=1` is fine to add).
- [ ] **Step 6:** Commit `Pocket: light mode`.

### Task 4: Settings schema, migration and geometry (pure, tested)

**Files:**
- Create: `windows/qml/Settings.js` (`.pragma library`), `windows/tests/tst_settings.qml`, `windows/tests/tst_geometry.qml`
- Modify: `windows/qml/StashGeometry.js` (`zonesFor`, replace `presets`/`organicSize`), `windows/build.cmd` (a `test` argument that runs `"%QT_DIR%\bin\qmltestrunner.exe" -input "%~dp0tests"`), `windows/CMakeLists.txt` (add `Settings.js` to the module)

**Interfaces:**
- Produces (`Settings.js`):
  - `var SPEC` : `{ key: [min, max] | [choices...] | "bool" }` for every plain setting (Global Constraints list), and `var DEFAULTS` with their defaults (`enabled` excluded).
  - `var BUILTIN_EXCLUDE` : the five patterns.
  - `function valid(key, v)` : the value to store or `undefined`. Fractions (`ratio`, `defaultWidth`, `defaultHeight`) unrounded; `motionMs` rounded to 10; other numbers rounded.
  - `function sidesFor(left, right)` : `"both" | "left" | "right" | null` (null when both are off).
  - `function migrate(d)` : `{ settings, legacySizes }`. `settings` is `d` with `motion` turned into `motionMs` (false → 0, else 500 unless `motionMs` is already there), `gutterTint` and `motion` removed, built-ins removed from `exclude`. `legacySizes` is `d.sizes` when it is in the old `{rw, rh}` form, else null.
  - `function convertSizes(legacy, unit, uw, uh)` : `{ exe: { fw, fh } }` with `fw = rw*unit/uw`, `fh = rh*unit/uh`, 4 decimals.
  - `function isPlainExe(pattern)` : true for `name\.exe` patterns (shown as an app), false for anything else (shown as written).
- Produces (`StashGeometry.js`):
  - `zonesFor(monitors, o)` takes `o.gutterMin` and `o.gutterMax` (px): on a wide primary `G = clamp(round(ratio*uw), gutterMin, gutterMax)`; compact unchanged. Each zone gains `uw`, `uh` (the usable size).
  - `function arrivalSize(z, compact, exe, memory, o)` : `[w, h]`, replacing `organicSize`. `memory` is `{ exe: { fw, fh } }`; `o` is `{ defaultWidth, defaultHeight, minHeight }`. `fw`/`fh` from memory else defaults, capped at 0.50/0.90, times `z.uw`/`z.uh`; height clamped to `[minHeight, z.y1 - z.y0]`, width to `[minHeight, compact ? z.right.x1 - z.left.x0 : z.mw]` as today. `presets` and the size hash go.
  - `function sizeChanged(given, actual)` : true when either dimension differs by more than 8.

- [ ] **Step 1: Write the failing tests** (`TestCase` in each file, `import "../qml/Settings.js" as S` / `StashGeometry.js as Geo`):
  - `test_valid_new_keys`: `valid("gutterMax", 900) === 800`, `valid("gutterMax", "abc") === undefined`, `valid("defaultWidth", 0.05) === 0.15`, `valid("defaultHeight", 0.333) === 0.333`, `valid("motionMs", 247) === 250`, `valid("motionMs", -5) === 0`, `valid("stashAppWindows", "1") === true`, `valid("gutterTint", true) === undefined`, `valid("motion", false) === undefined`.
  - `test_sides_from_toggles`: `(true,true)→"both"`, `(true,false)→"left"`, `(false,true)→"right"`, `(false,false)→null`.
  - `test_migrate_today`: input `{enabled:true, motion:false, gutterTint:false, ratio:0.16, exclude:[the five built-ins, "steam\\.exe"], sizes:{"code.exe":{rw:2,rh:1.5}}}` gives `settings.motionMs === 0`, no `motion`, no `gutterTint`, `exclude` deep-equals `["steam\\.exe"]`, `legacySizes["code.exe"].rw === 2`; running `migrate` on its own output changes nothing and gives `legacySizes === null` once sizes are in the new form.
  - `test_migrate_motion_default`: `{}` and `{motion:true}` give `motionMs === 500`; `{motionMs: 200, motion:false}` keeps 200.
  - `test_convert_sizes`: `convertSizes({"a.exe":{rw:2,rh:1}}, 400, 3200, 1600)` gives `{fw:0.25, fh:0.25}`.
  - `test_gutter_cap`: one primary monitor, base `{x:0,y:0,w:3440,h:1400}`, `ratio 0.16` → `GL === 420` with `gutterMax 420`; `ratio 0.10` → 344; `gutterMax 800, ratio 0.30` → 800 (1032 capped); `w:2560` (compact) → `GL === stageMargin`.
  - `test_arrival_size`: zone with `uw 3000, uh 1500`, defaults 0.30/0.40 → `[900, 600]`; memory `{fw:0.7, fh:0.95}` → width `0.5*3000`, height `min(0.9*1500, y1-y0)`; `minHeight 700` with defaults → height 700.
  - `test_size_changed`: `([800,600],[808,600])` false; `([800,600],[809,600])` true.
- [ ] **Step 2:** `windows\build.cmd test`. Expected: FAIL (functions missing).
- [ ] **Step 3:** Implement the functions above.
- [ ] **Step 4:** `windows\build.cmd test`. Expected: all pass.
- [ ] **Step 5:** Commit `Windows: settings schema, migration, gutter cap and default size, with tests`.

### Task 5: StashService on the new settings

**Files:**
- Modify: `windows/qml/StashService.qml`, `windows/qml/StashGeometry.js` (`appWindows`), `windows/qml/Backdrop.qml` (spine animation duration), `windows/qml/Theme.qml` (drop `stashMs`), `windows/tests/tst_geometry.qml`

**Interfaces:**
- Consumes: Task 4's `Settings.js` and `StashGeometry.js` functions.
- Produces (on the service, used by Task 8):
  - Properties `gutterMax`, `defaultWidth`, `defaultHeight`, `stashAppWindows`, `motionMs` (defaults from `Settings.DEFAULTS`); `motion` removed.
  - `sizeMemory` now `{ exe: { fw, fh } }`, saved under the key `sizeShares`; `readonly property int rememberedCount`.
  - `exclude` holds only user entries; `excluded(exe)` also applies `Settings.BUILTIN_EXCLUDE`.
  - `function setValue(key, v)` (existing) handles the new keys: `gutterMax` relayouts like `ratio`; `motionMs` re-hosts Pocket.
  - `function setSide(side, on)` : uses `Settings.sidesFor`; a null result is refused and returns false.
  - `function resetDefaults()` : the Gutters, Stashes and Behaviour keys back to `Settings.DEFAULTS` (`sides`, `ratio`, `gutterMax`, `stageMargin`, `defaultWidth`, `defaultHeight`, `minHeight`, `clickHold`, `stashAppWindows`, `motionMs`); one save, one relayout.
  - `function addExclude(exe)`, `function removeExclude(entry)` : `addExclude` stores the escaped exe (`code\.exe`), puts back any stashes of that app, saves.
  - `function excludeCandidates()` : `[{ exe, name, addr }]` from a fresh snapshot: eligible windows' exes, one per exe, minus excluded ones and tuck-win's own, sorted by name (`_appName`).
- Produces (`StashGeometry.js`): `function appWindows(clients, focus, isCandidate)` : addresses of `clients` (snapshot order, front first) with the same `exe` path as `focus`, other than `focus`, for which `isCandidate(c)` is true.

- [ ] **Step 1: Failing test** `test_app_windows` in `tst_geometry.qml`: clients `[{addr:"1",exe:"C:\\x\\explorer.exe"},{addr:"2",exe:"C:\\x\\explorer.exe"},{addr:"3",exe:"C:\\y\\code.exe"},{addr:"4",exe:"C:\\x\\explorer.exe"}]`, focus `"1"`, `isCandidate` rejecting `"4"` → `["2"]`.
- [ ] **Step 2:** `windows\build.cmd test`. Expected: FAIL.
- [ ] **Step 3:** `appWindows`; then in the service: load through `Settings.migrate` (convert `legacySizes` with `Settings.convertSizes` at the first `_computeZones` that has a primary zone, then save); `_valid` and `_settings` replaced by `Settings.valid`/`Settings.SPEC`; `_computeZones` passes `gutterMin: px(160)`, `gutterMax: px(gutterMax)`; `_arrivalSize` calls `Geo.arrivalSize`; `_remember` stores fractions of `z.uw`/`z.uh` and is called only from `_sync` when `Geo.sizeChanged(rest, actual)`; the call in `_stashAt` goes.
- [ ] **Step 4:** `stashActive(side)`: after the focused window lands, when `stashAppWindows` is on and the command came from the hotkey (not from `tuck-win.exe left <hwnd>`), stash each of `Geo.appWindows(st.clients, focused, cand)` with `_stashScattered`, where `cand(c)` is: eligible, on the primary's stage (`_onStage`), not already a record, not minimized. Keep the commands' explicit-hwnd path single.
- [ ] **Step 5:** `motionMs`: `_send` animates with `motionMs` when it is above 0, else `apply`; `_lowerT.interval` and the `if (motion)` at `:367` use it; `Backdrop.qml` spine `dur` reads `service.motionMs`; `_hostPocket` passes `motionMs > 0`.
- [ ] **Step 6:** `windows\build.cmd test` passes; build passes.
- [ ] **Step 7:** CLI round trip, only if tuck-win can be started from your worktree without the owner's copy running (otherwise hand this list to the owner): `tuck-win.exe set gutterMax 300`, `set motionMs 247`, `set defaultWidth 0.9`, `set sides none`, then `tuck-win.exe status`; `%LOCALAPPDATA%\tuck-win\settings.json` shows `300`, `250`, `0.5`, the old `sides`, and has `sizeShares`, no `sizes`, `motion` or `gutterTint`.
- [ ] **Step 8:** Commit `Windows: Mac's gutter cap, default size, app windows on H/L and animation time`.

### Task 6: Start at sign-in, and the settings entry points

**Files:**
- Create: `windows/src/Autostart.h/.cpp` (copied from `windows/pocket/src/win/Autostart.cpp` and adapted: value name `OwlhTuck`)
- Modify: `windows/src/Backend.h/.cpp` (invokables, tray menu, double click, signal), `windows/qml/StashService.qml` (`command`), `windows/CMakeLists.txt`

**Interfaces:**
- Produces:
  - `namespace Autostart { bool enabled(); void setEnabled(bool on); }` : `enabled()` is true only when the value exists and names the running exe's path (case-insensitive, quotes stripped).
  - `Backend`: `Q_PROPERTY(bool autostart READ autostart WRITE setAutostart NOTIFY autostartChanged)`; `signal showSettings()`.
  - Tray menu: first item **Settings** (emits `showSettings`), then the existing items; a tray double click emits `showSettings`.
  - `command("settings")` emits it too (through `Backend`), returning `"ok"`.

- [ ] **Step 1:** Autostart, Backend property, menu item, double click, command.
- [ ] **Step 2:** Build. Do not toggle the Run key on the owner's machine yourself; list "toggle Start at sign-in, check `reg query HKCU\Software\Microsoft\Windows\CurrentVersion\Run /v OwlhTuck`" as an owner check (Task 8 gives it a switch).
- [ ] **Step 3:** Commit `Windows: start at sign-in, and ways to open settings`.

### Task 7: Mica spike (throwaway)

**Files:**
- Create: `windows/tools/spike-mica/` (own `CMakeLists.txt`, `main.cpp`, `Main.qml`), not part of the main build

- [ ] **Step 1:** A bare Qt Quick `Window` (system title bar) with: `DWMWA_SYSTEMBACKDROP_TYPE = DWMSBT_MAINWINDOW`, `DwmExtendFrameIntoClientArea` with margins -1, the QML window colour `"transparent"`, `DWMWA_USE_IMMERSIVE_DARK_MODE` from App mode, and one settings card (fill `rgba(255,255,255,0.05)`, text) on it.
- [ ] **Step 2:** Build it and hand it to the owner (it opens a window): does Mica show through, in both App modes; any flicker or black frames when resizing; are text edges clean (ClearType vs grey).
- [ ] **Step 3:** Record the result in this plan under Task 8 ("Backdrop: Mica" or "Backdrop: acrylic via Surface" or "solid"). If Mica fails, try the same window with the rail's acrylic path (`SetWindowCompositionAttribute`) before falling back to solid. Delete the spike folder after; commit only the note.

### Task 8: The settings window

**Backdrop: Mica, in process, with the software renderer** (spike result, 2026-10-19). The owner tried the spike (`ws-d-mica`, commit 4619b9d, `windows/tools/spike-mica/`): `mica software` and `mica opengl` both look right; `mica d3d11` paints the client white (Mica hidden, dark-mode text on white). tuck-win already forces `QSGRendererInterface::Software` for the whole process (`src/main.cpp:73`), so the settings window lives in tuck-win and copies the spike's setup: `DWMWA_SYSTEMBACKDROP_TYPE = DWMSBT_MAINWINDOW`, `DwmExtendFrameIntoClientArea` margins -1, transparent QML window colour with an alpha buffer, immersive dark mode from App mode, re-applied on `ImmersiveColorSet`. The acrylic and solid fallbacks are not needed except solid when transparency effects are off (Mica goes flat on its own then).

**Files:**
- Create: `windows/qml/settings/SettingsWindow.qml`, `windows/qml/settings/` controls: `SettingsCard.qml`, `SettingsExpander.qml`, `ToggleSwitch.qml`, `FluentSlider.qml`, `FluentComboBox.qml`, `FluentButton.qml`, `SectionHeader.qml` (names may differ; one control per file), `windows/src/SettingsBackdrop.h/.cpp` (whatever Task 7 settled)
- Modify: `windows/qml/Main.qml` (create on `Backend.showSettings`, single instance), `windows/src/Backend.h/.cpp` (`Q_INVOKABLE void initSettingsWindow(QObject *window)` applying the backdrop and dark mode from App mode, and re-applying on theme change), `windows/CMakeLists.txt`

**Interfaces:**
- Consumes: `Theme.app` (Task 3), the service API (Task 5), `Backend.autostart` and `showSettings` (Task 6), `Status.lightApps`.

- [ ] **Step 1:** Controls, drawn to Fluent's WinUI 3 metrics with `Theme.app` tokens: card min height 64 with description / 48 without, padding 16, 4 px radius, 3 px gap; toggle 40×20 with "On"/"Off" label at its left; slider with the value right of it; hover, pressed and keyboard focus states; expanders animate open with `Theme.durFast` only when Windows animations are on.
- [ ] **Step 2:** The page, rows exactly as the spec's Content table, in order, with the spec's copy. Sides toggles call `service.setSide` and spring back on false. Sliders call `setValue` on release and every 150 ms while dragging. The Start button combo shows "Command Palette", "Windows Start", "Pocket". Never stashed: entries from `service.exclude`, app icon and name for plain exes (`Settings.isPlainExe`), the pattern as written otherwise; Add app opens a menu from `service.excludeCandidates()`. Reset to defaults calls `service.resetDefaults()`.
- [ ] **Step 3:** The window: title "OwlhTuck settings", owl icon (from the exe), minimize and close only, width fixed at 680 logical px, height 760 clamped to the work area, centred on the primary, single instance (raise and focus if open), opened from `Backend.showSettings`.
- [ ] **Step 4:** Build. Hand to the owner with checks: opens from the tray item, double click and `tuck-win.exe settings`; every row changes the live behaviour; editing `settings.json` while open updates the window; both gutters off is refused; App mode light/dark switches live; transparency off goes solid; Alt+Tab shows the owl.
- [ ] **Step 5:** Commit `Windows: settings window`.

### Task 9: Hosted Pocket and motion

**Files:**
- Modify: `windows/src/PocketHosting.cpp` only if Task 5's `_hostPocket(..., motionMs > 0, ...)` needs it

- [ ] **Step 1:** Confirm Pocket is still made, dropped and re-hosted when `startButton` and `motionMs` change (`tuck-win.exe set startButton palette`, then `pocket`; `set motionMs 0`, then `500`) by reading the log with `TUCK_DEBUG=1`; no window opens.
- [ ] **Step 2:** Commit only if code changed.

### Task 10: Docs

**Files:**
- Modify: `windows/README.md` (settings list with new keys, `gutterTint` and `motion` gone, `sizes` now `sizeShares`; the settings window and how it opens; `settings` command; light mode; Start at sign-in), `docs/WINDOWS.md` (rows: default size replaces the spec's presets, as on Mac; size memory only on a resize or an app's own size; gutter cap 160 to 420 px default; Win+Alt+H/L takes the app's other windows; animation time 0 to 500 ms; start at sign-in; light mode), `windows/pocket/README.md` (light mode)

- [ ] **Step 1:** Write them.
- [ ] **Step 2:** `rg -n "\x{2014}" windows docs/WINDOWS.md` returns nothing new.
- [ ] **Step 3:** Commit `Docs: settings window, light mode and the Mac behaviours on Windows`.
